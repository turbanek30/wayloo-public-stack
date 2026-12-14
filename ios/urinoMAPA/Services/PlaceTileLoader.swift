import Foundation

/// Fetches and caches the tiles of the water and baby-changing layers
/// (`docs/places-api.md`, `docs/map-layers-plan.md` section 3.7). `DataStore` decides which
/// tiles the viewport needs; this class loads the missing ones.
///
/// - One cache per layer (`PlaceTileCache`, 200 tiles, LRU, device `max-age` as TTL).
/// - One request per tile key at a time (in-flight dedupe) and at most four in flight.
/// - A tile that fails is never recorded as loaded, so a later viewport asks again.
/// - 429 stops the queue for `Retry-After`; 404 / 405 mean this Worker has no places API
///   and silence the layers for an hour; 503 and network errors pause with backoff.
/// - A wanted tile that failed is remembered as failed until it lands (`isRetrying`), so the
///   layer can say it is trying again instead of loading for ever.
/// - A queued tile is dropped, not fetched, once the viewport no longer wants it.
@MainActor
final class PlaceTileLoader {
    static let concurrency = 4
    static let capacityPerLayer = 200
    /// How long a Worker without `/places` is left alone.
    static let unsupportedWindow: TimeInterval = 3600
    /// Pause after a 429 without a usable `Retry-After`.
    static let defaultRateLimitDelay: TimeInterval = 60
    /// Pause after the 1st, 2nd, ... consecutive failure (503, network, 5xx); the last repeats.
    static let backoffDelays: [TimeInterval] = [2, 5, 15, 30, 60]

    /// Replaced by tests, to make TTLs and pauses deterministic.
    var clock: () -> Date = { Date() }
    /// A tile has just been stored.
    var onTileLanded: ((TileKey) -> Void)?

    private let api: CloudflareService
    private var caches: [PlaceCategory: PlaceTileCache] = [:]

    private var inFlight: [TileKey: Task<Void, Never>] = [:]
    private var running = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    /// The tiles the current viewport wants. A queued tile outside it is skipped.
    private(set) var wanted: Set<TileKey> = []
    private(set) var unsupportedUntil: Date?
    private(set) var pausedUntil: Date?
    /// Wanted tiles whose last request failed (429, 503, 5xx, malformed, network); each
    /// leaves when it lands or when the viewport stops wanting it.
    private var failed: Set<TileKey> = []
    private var failureStreak = 0
    /// Tile requests that were actually sent (diagnostics and tests).
    private(set) var requestCount = 0

    init(api: CloudflareService) {
        self.api = api
    }

    // MARK: State

    func cache(for category: PlaceCategory) -> PlaceTileCache {
        if let existing = caches[category] { return existing }
        let created = PlaceTileCache(capacity: Self.capacityPerLayer)
        caches[category] = created
        return created
    }

    /// `/places` answered 404 / 405 not long ago: this Worker predates the layers.
    var isUnsupported: Bool {
        guard let unsupportedUntil else { return false }
        return unsupportedUntil > clock()
    }

    /// Seconds until the queue may run again after a 429, 503 or network failure; nil when
    /// it is not stopped.
    var pauseRemaining: TimeInterval? {
        guard let pausedUntil else { return nil }
        let remaining = pausedUntil.timeIntervalSince(clock())
        return remaining > 0 ? remaining : nil
    }

    /// Nothing is being fetched or waiting for a slot.
    var isIdle: Bool { inFlight.isEmpty }

    /// Some tile in `keys` has failed and is still waiting for another try, or the queue is
    /// stopped by a failure (a 429 pause covers tiles that were never sent). The retry is
    /// already scheduled by the caller of `load`; this is what lets the UI say so.
    func isRetrying(_ keys: [TileKey]) -> Bool {
        pauseRemaining != nil || keys.contains { failed.contains($0) }
    }

    func setWanted(_ keys: Set<TileKey>) {
        wanted = keys
        failed.formIntersection(keys)
    }

    func isFresh(_ key: TileKey) -> Bool {
        cache(for: key.category).isFresh(key, now: clock())
    }

    func missing(_ keys: [TileKey]) -> [TileKey] {
        keys.filter { !isFresh($0) }
    }

    // MARK: Loading

    /// Loads the tiles in `keys` that are missing or stale (fresh ones need nothing), up to
    /// four at a time, and returns when each has landed, failed or been skipped.
    ///
    /// Returns the delay after which the caller should try again when wanted tiles are still
    /// missing because the queue is stopped (429, 503, network); nil when there is nothing
    /// more to do (everything landed, or the Worker has no places API).
    func load(_ keys: [TileKey]) async -> TimeInterval? {
        if isUnsupported { return nil }
        let needed = missing(keys)
        guard !needed.isEmpty else { return nil }
        if let remaining = pauseRemaining { return remaining }

        let tasks = needed.map(task(for:))
        for task in tasks { await task.value }

        if isUnsupported { return nil }
        let stillMissing = needed.contains { wanted.contains($0) && !isFresh($0) }
        // The pause a failure started may have run out while slower tiles of this batch were
        // still loading. Nil then meant "nothing more to do" and the failed tile stayed empty.
        return stillMissing ? max(pauseRemaining ?? 0, 1) : nil
    }

    private func task(for key: TileKey) -> Task<Void, Never> {
        if let existing = inFlight[key] { return existing }
        let task = Task { [self] in
            await acquireSlot()
            defer {
                releaseSlot()
                inFlight[key] = nil
            }
            // Re-checked after the wait: the viewport may have moved on, the layer been
            // switched off, or another request may have stopped the queue.
            guard wanted.contains(key), !isFresh(key), !isUnsupported, pauseRemaining == nil else { return }
            await fetch(key)
        }
        inFlight[key] = task
        return task
    }

    private func acquireSlot() async {
        if running < Self.concurrency {
            running += 1
            return
        }
        // The slot is handed over by `releaseSlot`, so `running` stays as it is.
        await withCheckedContinuation { waiters.append($0) }
    }

    private func releaseSlot() {
        if waiters.isEmpty {
            running -= 1
        } else {
            waiters.removeFirst().resume()
        }
    }

    private func fetch(_ key: TileKey) async {
        requestCount += 1
        do {
            let response = try await api.fetchPlacesTile(category: key.category, z: key.z, x: key.x, y: key.y)
            // An empty tile is a real answer and is stored like any other.
            let maxAge = response.maxAge ?? PlaceTiling.defaultMaxAge(z: key.z)
            cache(for: key.category).store(response.features, for: key, maxAge: maxAge, now: clock())
            failed.remove(key)
            failureStreak = 0
            onTileLanded?(key)
        } catch let error as PlacesTileError {
            switch error {
            case .unsupported:
                unsupportedUntil = clock().addingTimeInterval(Self.unsupportedWindow)
            case .rateLimited(let retryAfter):
                failed.insert(key)
                pause(for: retryAfter ?? Self.defaultRateLimitDelay)
            case .unavailable(let retryAfter):
                failed.insert(key)
                pauseAfterFailure(retryAfter: retryAfter)
            case .failed, .malformed:
                failed.insert(key)
                pauseAfterFailure(retryAfter: nil)
            }
        } catch {
            // A cancelled request (the app going to the background) is not a failure.
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            failed.insert(key)
            pauseAfterFailure(retryAfter: nil)
        }
    }

    private func pauseAfterFailure(retryAfter: TimeInterval?) {
        // Four tiles failing together are one failure, not four: only the first of a
        // burst moves the backoff along.
        let isFirstOfBurst = pauseRemaining == nil
        let step = Self.backoffDelays[min(failureStreak, Self.backoffDelays.count - 1)]
        if isFirstOfBurst { failureStreak += 1 }
        pause(for: retryAfter ?? step)
    }

    private func pause(for delay: TimeInterval) {
        let until = clock().addingTimeInterval(max(0, delay))
        if let pausedUntil, pausedUntil > until { return }
        pausedUntil = until
    }
}
