import Combine
import CoreLocation
import Foundation
import GoogleSignIn
import RevenueCat

private struct MapViewportBounds {
    let minLat: Double
    let maxLat: Double
    let minLng: Double
    let maxLng: Double

    init?(bbox: [String: Double]) {
        guard
            let rawMinLat = bbox["minLat"],
            let rawMaxLat = bbox["maxLat"],
            let rawMinLng = bbox["minLng"],
            let rawMaxLng = bbox["maxLng"]
        else { return nil }

        minLat = max(-90, rawMinLat)
        maxLat = min(90, rawMaxLat)
        guard minLat < maxLat else { return nil }

        // A viewport straddling the antimeridian arrives either wrapped (minLng > maxLng,
        // e.g. 179 … -179) or unwrapped (170 … 190, or -200 … -185 once the map has been
        // panned across it). Clamping an unwrapped range can leave minLng >= maxLng and
        // silently skip the fetch, so shift it back into [-180, 180] first. If it still
        // crosses, widen to the full longitude range — the latitude bounds keep the
        // result set small.
        var lowerLng = rawMinLng
        var upperLng = rawMaxLng
        if lowerLng > upperLng || upperLng - lowerLng >= 360 {
            lowerLng = -180
            upperLng = 180
        } else {
            let wraps = ((lowerLng + 180) / 360).rounded(.down)
            lowerLng -= wraps * 360
            upperLng -= wraps * 360
            if upperLng > 180 {
                lowerLng = -180
                upperLng = 180
            }
        }
        minLng = lowerLng
        maxLng = upperLng
        guard minLng < maxLng else { return nil }
    }

    var dictionary: [String: Double] {
        [
            "minLat": minLat,
            "maxLat": maxLat,
            "minLng": minLng,
            "maxLng": maxLng,
        ]
    }

    var center: CLLocationCoordinate2D {
        CLLocationCoordinate2D(
            latitude: (minLat + maxLat) / 2,
            longitude: (minLng + maxLng) / 2
        )
    }

    func expanded(by fraction: Double) -> MapViewportBounds {
        let latPadding = (maxLat - minLat) * fraction
        let lngPadding = (maxLng - minLng) * fraction
        return MapViewportBounds(
            bbox: [
                "minLat": max(-90, minLat - latPadding),
                "maxLat": min(90, maxLat + latPadding),
                "minLng": max(-180, minLng - lngPadding),
                "maxLng": min(180, maxLng + lngPadding),
            ]
        ) ?? self
    }

    func contains(_ other: MapViewportBounds) -> Bool {
        minLat <= other.minLat
            && maxLat >= other.maxLat
            && minLng <= other.minLng
            && maxLng >= other.maxLng
    }

    func contains(_ coordinate: CLLocationCoordinate2D) -> Bool {
        coordinate.latitude >= minLat
            && coordinate.latitude <= maxLat
            && coordinate.longitude >= minLng
            && coordinate.longitude <= maxLng
    }
}

@MainActor
final class DataStore: ObservableObject {
    // Deliberately not @Published: no view renders this working set (search is
    // server-side and the map draws `mapFeatures`). Publishing it re-rendered every
    // DataStore observer in the app after each map fetch, and fed a Combine filter
    // pipeline that re-filtered it on every change.
    //
    // Toilet pins only: the layers (drinking water, baby changing) have their own
    // storage, and this feeds `nearestToilet`'s offline fallback.
    private(set) var toilets: [Toilet] = []
    /// What the map draws: the active layer's loaded features.
    /// Written only by `recomposeMapFeatures()`.
    @Published private(set) var mapFeatures: [MapFeature] = []
    /// The toilet layer's loaded features (the old `mapFeatures`). Kept while another layer
    /// is active, so switching back to Toilets can reuse them. Every change recomposes.
    private var toiletFeatures: [MapFeature] = [] {
        didSet { recomposeMapFeatures() }
    }
    /// The zoom bucket `toiletFeatures` was loaded for. Switching back to Toilets after a zoom
    /// on another layer drops features from a bucket this far off, instead of drawing them at
    /// the old density until the refetch turns them into clusters.
    private var toiletFeaturesZoomBucket: Double?
    // Water and baby-changing layers (the tile client). Tiles live in `placeTiles`; the
    // raw features of each layer are derived from them, and `recomposeMapFeatures()`
    // shows those of the active layer.
    let placeTiles: PlaceTileLoader
    private var placeLayerFeatures: [PlaceCategory: [MapFeature]] = [:]
    /// The tiles each layer needs for the current viewport, nearest the centre first.
    private var placeRequiredTiles: [PlaceCategory: [TileKey]] = [:]
    /// The tiles `placeLayerFeatures` was built from.
    private var placeShownTiles: [PlaceCategory: Set<TileKey>] = [:]
    private var placeViewport: MapViewportBounds?
    /// The active layer (water or baby changing) when the map is zoomed out too far to show
    /// it: the UI hints "Zoom in to see ...". Written only when it changes, since it
    /// republishes.
    @Published private(set) var zoomHintLayer: PlaceCategory?

    /// Why the active layer has nothing on the map: still loading, loaded and empty here, or
    /// a request it needs failed and is waiting for its retry. `idle` whenever it has something
    /// to show, and while the zoom hint explains instead (the Toilets layer shows `failed` even
    /// with pins on screen: they are from before, and the area in view may not be loaded).
    enum LayerStatus: Equatable {
        case idle
        case loading(PlaceCategory)
        case empty(PlaceCategory)
        /// Offline, 429 or 5xx. Clears when the tile, or the toilets of the viewport, land.
        case failed(PlaceCategory)
    }
    /// Recomputed from the store's own state (`refreshLayerStatus`), never set and cleared by
    /// a pair of events, so a late tile or an outdated load cannot leave it stuck. Written
    /// only when it changes, since it republishes.
    @Published private(set) var layerStatus: LayerStatus = .idle
    private var placeLoadTask: Task<Void, Never>?
    private var placeRetryTask: Task<Void, Never>?
    private var recomposeTask: Task<Void, Never>?
    private var lastRecompose = Date.distantPast
    /// Tiles landing one by one publish `mapFeatures` at most this often.
    private static let recomposeInterval: TimeInterval = 0.15
    /// Per non-toilet layer, visible features first. The toilet layer keeps its own cap.
    private let maxRenderedLayerFeatures = 300
    @Published private(set) var isAddingToilet = false
    private var deletedToiletIds: Set<String> = []
    private var deletingToiletIds: Set<String> = []
    @Published var isLoading = false {
        didSet { if isLoading != oldValue { refreshLayerStatus() } }
    }
    @Published var isInitialLoading = true
    @Published var isAuthenticating = false
    /// The root alert for a failure no screen of its own can show (design review S39): a failed
    /// sign-in on the guest screen, a session that ended. A request the person made from a sheet or
    /// a form is answered there instead (`ActionResult`); a load they did not ask for says nothing.
    @Published var errorAlert: AlertText?
    /// The root alert for something that went well and needs a word, which is not an error.
    @Published var infoAlert: AlertText?
    @Published var currentSession: AppSession?
    @Published var currentUser: AppUser?
    /// How this device signed in, kept next to the session (design review S53). Nil when nobody is
    /// signed in, and for a session made before the app kept it.
    @Published private(set) var signInMethod: SignInMethod?
    /// This device just deleted the account. The guest screen it lands on confirms it until the
    /// person closes the line or signs in again (design review V33).
    @Published private(set) var accountDeletedNotice = false
    @Published var highlightedToilet: Toilet?
    /// A place chosen in Search (design review S50): the map goes there and shows the toilets around it.
    @Published var highlightedPlace: PlaceFocus?
    /// The toilet just reported, hidden on this iPhone, for the line over the map that offers
    /// Undo (design review S29). Clears itself after a few seconds.
    @Published var hiddenPinNotice: HiddenPinNotice?

    @Published var ownToilets: [Toilet] = []
    @Published var userStats: UserStats?
    @Published var selectedTab: Int = 0
    /// A shortcut's request for the map (design review S19). It waits here while the map is not
    /// there yet (the first-run onboarding); `MapScreen` clears it as it starts it.
    @Published var pendingShortcutRequest: ShortcutRequest?
    // Not @Published: MapScreen writes it at the end of every pan, which re-rendered
    // every DataStore observer (all four tabs). The only reader, the Add tab, is rebuilt
    // by the tab switch itself and reads it in `onAppear`.
    var lastMapCenter: CLLocationCoordinate2D?

    // Filters
    @Published var filterIsFreeOnly = false
    @Published var filterOpenNowOnly = false {
        didSet {
            if oldValue != filterOpenNowOnly, autoRefreshTask != nil {
                pauseAutoRefresh()
                startAutoRefresh()
            }
        }
    }
    @Published var filterMinimumRating: Int = 1
    @Published var filterSelectedTypes: Set<ToiletType> = Set(ToiletType.allCases)
    @Published var filterToiletStyle: ToiletStyle? = nil
    /// Empty = every place; otherwise only toilets at one of these venues.
    @Published var filterVenueTypes: Set<VenueType> = []
    @Published var filterWheelchairOnly = false
    @Published var filterEurokeyOnly = false
    @Published var filterBabyChangingOnly = false
    @Published var filterBidetOnly = false
    @Published var filterSinkOnly = false
    @Published var filterChangingPlacesOnly = false
    @Published var filterOstomyFriendlyOnly = false
    @Published var filterSympatheticOnly = false
    /// An enabled My Needs profile has set its filters, and nothing has reset them since.
    private var myNeedsFiltersApplied = false

    // Layer. Deliberately not part of the filter state: `MapScreen.mapFilterSignature`
    // leaves it out, so switching layers never triggers the toilet filter refresh.
    /// The one layer the map shows (single choice: picking a layer replaces the previous
    /// one). Persisted (only when the store restores state) so the choice survives a
    /// relaunch. Written through `selectLayer`.
    @Published private(set) var activeLayer: PlaceCategory = PlaceCategory.defaultLayer {
        didSet {
            guard activeLayer != oldValue else { return }
            if persistsState {
                layerDefaults.set(activeLayer.rawValue, forKey: Self.activeLayersKey)
            }
            activeLayerDidChange(from: oldValue)
        }
    }

    private var lastGlobalFetchTime: Date? = nil
    private let autoRefreshInterval: TimeInterval // 10 minutes outside tests
    // Map data is loaded per visible area. lastViewportBbox lets a manual/periodic
    // refresh re-load whatever the user is currently looking at; the working set is
    // capped so panning across many regions can't grow it without bound.
    private var lastViewportBbox: [String: Double]? = nil
    private var lastViewportZoom: Double = 13
    private var loadedMapBounds: MapViewportBounds?
    private var loadedMapClockMinute: Int?
    private var loadedMapZoomBucket: Double?
    private var mapRequestGeneration = 0
    private var pendingMapRequest: (bounds: MapViewportBounds, zoomBucket: Double)?
    private var mapFetchTask: Task<Bool?, Never>?
    private let maxRenderedMapFeatures = 320
    /// The map payload is cached at the edge and by URLCache for several minutes, so
    /// the user's own fresh submissions are overlaid onto it for this long.
    private let ownPinOverlayWindow: TimeInterval = 15 * 60
    /// Counts the sign-ins that have finished, after the follow-up requests (stats, RevenueCat, the
    /// customer), when the sheet is about to close. The success haptic is keyed on it rather than on
    /// `currentUser`, which is set first and while the sheet still shows its spinner (design review P4).
    @Published private(set) var signInCompleted = 0

    /// The last viewport request failed and is waiting for its retry. The map says so in a notice
    /// (`LayerStatus.failed(.toilet)`), never in an alert: it keeps its pins and retries by itself,
    /// and fetches run on every pan. A success clears it (design review V29, S39).
    private var toiletLoadFailed = false {
        didSet { if toiletLoadFailed != oldValue { refreshLayerStatus() } }
    }
    private var mapRetryTask: Task<Void, Never>?
    private var mapRetryAttempt = 0
    private static let mapRetryDelays: [TimeInterval] = [2, 5, 15, 30, 60]

    private let api: CloudflareService
    private let persistsState: Bool
    /// Only the layer selection lives here; the other persisted keys use `.standard`.
    private let layerDefaults: UserDefaults
    private var autoRefreshTask: Task<Void, Never>?
    private static let authorPreferenceKey = "profileShowAuthor"
    /// Where "Show my name" is kept: Settings reads and writes the same key (`@AppStorage`).
    private let authorDefaults: UserDefaults
    /// UserDefaults key of the persisted layer: one `PlaceCategory` raw value. (Builds that
    /// allowed several layers stored a comma-separated list under the same key;
    /// `PlaceCategory.layer(fromStorage:)` still reads it.)
    static let activeLayersKey = "map.activeLayers"
    private static let sessionKey = "userSession"
    /// A DEBUG build pointed at another backend keeps that backend's session under its own key
    /// (`BackendEnvironment.sessionScope`); Release is always "userSession".
    nonisolated static var keychainSessionKey: String {
        #if DEBUG
        releaseKeychainSessionKey + BackendEnvironment.sessionScope
        #else
        releaseKeychainSessionKey
        #endif
    }
    /// The entry shipped builds write, and so the only home of a production session, whichever
    /// backend a DEBUG launch talks to. Older builds kept the session in UserDefaults under
    /// `sessionKey` and `LegacyInstall` asks about this one, so both belong to production.
    nonisolated static let releaseKeychainSessionKey = "userSession"
    private static let sessionMigratedKey = "sessionMigratedToKeychain"
    /// UserDefaults key of the `SignInMethod` raw value. Set with the session, removed with it.
    private static var signInMethodKey: String {
        #if DEBUG
        "signInMethod" + BackendEnvironment.sessionScope
        #else
        "signInMethod"
        #endif
    }

    /// The pins and users this device hides. Published so Settings follows a change, and
    /// saved on every one. Filtering reads `blockedToiletIds` and `blockedUserIds`.
    @Published private(set) var blocklist = Blocklist() {
        didSet {
            if blocklist != oldValue { blocklist.save(to: blockDefaults) }
        }
    }
    private let blockDefaults: UserDefaults
    private var blockedToiletIds: Set<String> { blocklist.toiletIds }
    private var blockedUserIds: Set<String> { blocklist.userIds }

    init(
        api: CloudflareService? = nil,
        restorePersistedState: Bool = true,
        autoRefreshInterval: TimeInterval = 600,
        layerDefaults: UserDefaults = .standard,
        blockDefaults: UserDefaults = .standard,
        authorDefaults: UserDefaults = .standard
    ) {
        let resolvedAPI = api ?? CloudflareService()
        self.api = resolvedAPI
        self.placeTiles = PlaceTileLoader(api: resolvedAPI)
        self.autoRefreshInterval = autoRefreshInterval
        self.persistsState = restorePersistedState
        self.layerDefaults = layerDefaults
        self.blockDefaults = blockDefaults
        self.authorDefaults = authorDefaults
        // Before anything is fetched, so the first map request is filtered by the cleaned list.
        Blocklist.purgeSystemUsers(in: blockDefaults)
        self.blocklist = Blocklist(defaults: blockDefaults)

        // Apply My Needs profile before Combine subscription starts. The app (not a
        // test store) first wipes a profile left behind by a deleted install and moves
        // an old one to device-only storage.
        if restorePersistedState { MyNeedsProfile.prepareStorage() }
        applyMyNeeds(MyNeedsProfile.load())

        if restorePersistedState {
            loadPersistedSession()
            // Assigned in init, so `didSet` neither rewrites the value nor starts a fetch.
            activeLayer = PlaceCategory.layer(
                fromStorage: layerDefaults.string(forKey: Self.activeLayersKey))
        }
        placeTiles.onTileLanded = { [weak self] _ in self?.placeTileDidLand() }
        NotificationCenter.default.addObserver(forName: .myNeedsDidChange, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor [self] in
                self.applyMyNeedsIfEnabled()
            }
        }
    }

    deinit {
        autoRefreshTask?.cancel()
        mapFetchTask?.cancel()
        mapRetryTask?.cancel()
        placeLoadTask?.cancel()
        placeRetryTask?.cancel()
        recomposeTask?.cancel()
        // Tiles still queued for a viewport nobody is looking at any more are dropped.
        let loader = placeTiles
        Task { @MainActor in loader.setWanted([]) }
    }

    /// Puts the saved My Needs profile on the map (or takes it off again): see `applyMyNeeds`.
    func applyMyNeedsIfEnabled() {
        applyMyNeeds(MyNeedsProfile.load())
    }

    /// An active profile (enabled, with consent) sets its six filters. A profile switched
    /// off, or without consent, clears the ones its
    /// needs had set, once: afterwards a filter chosen by hand in the filter sheet is not
    /// touched by edits to a profile that is off, and a filter without a need behind it
    /// never is. The map's filter indicator and refresh follow the published filters.
    func applyMyNeeds(_ needs: MyNeedsProfile) {
        guard needs.isActive else {
            guard myNeedsFiltersApplied else { return }
            myNeedsFiltersApplied = false
            if needs.needsChangingPlaces { filterChangingPlacesOnly = false }
            if needs.needsOstomyFriendly { filterOstomyFriendlyOnly = false }
            if needs.needsSympathetic { filterSympatheticOnly = false }
            if needs.needsBabyChanging { filterBabyChangingOnly = false }
            if needs.needsWheelchair { filterWheelchairOnly = false }
            if needs.needsFreeOnly { filterIsFreeOnly = false }
            return
        }
        myNeedsFiltersApplied = true
        filterChangingPlacesOnly = needs.needsChangingPlaces
        filterOstomyFriendlyOnly = needs.needsOstomyFriendly
        filterSympatheticOnly = needs.needsSympathetic
        filterBabyChangingOnly = needs.needsBabyChanging
        filterWheelchairOnly = needs.needsWheelchair
        filterIsFreeOnly = needs.needsFreeOnly
    }

    func resetFilters() {
        // Nothing of My Needs is left on the map to take away.
        myNeedsFiltersApplied = false
        filterIsFreeOnly = false
        filterOpenNowOnly = false
        filterMinimumRating = 1
        filterSelectedTypes = Set(ToiletType.allCases)
        filterToiletStyle = nil
        filterVenueTypes = []
        filterWheelchairOnly = false
        filterEurokeyOnly = false
        filterBabyChangingOnly = false
        filterBidetOnly = false
        filterSinkOnly = false
        filterChangingPlacesOnly = false
        filterOstomyFriendlyOnly = false
        filterSympatheticOnly = false
    }

    func load() async {
        // Show the app straight away. The map requests its own viewport as soon as it
        // appears; keeping the whole UI behind the splash until the "my toilets" and
        // stats round-trips finished only delayed the first pins — by seconds on a
        // slow connection.
        isInitialLoading = false
        startAutoRefresh()
        async let own = mergeOwnFullToilets()
        async let stats: Void = refreshStats()
        _ = await (own, stats)
    }

    /// True when the map and the own list now hold what the Worker has; false when a request failed.
    /// Settings' Refresh Map plays its haptic from this (design review P8); the other callers
    /// refresh in the background and do not look at it.
    @discardableResult
    func refreshToilets(force: Bool = false) async -> Bool {
        // `toilets` deliberately holds only the current viewport plus the user's own
        // submissions — never the whole dataset. Search goes through the server
        // (see CloudflareService.searchToilets); keeping ~9k rows here to filter
        // locally is what made every camera move re-encode the array on the main actor.
        // What this request itself did: only an answer of its own counts. Without a viewport, with
        // another layer active, or when a newer pan took over (nil), no request of this refresh
        // failed, and the stale `toiletLoadFailed` of an earlier one must not speak for it.
        var viewportLoaded = true
        if let bbox = lastViewportBbox {
            viewportLoaded = await fetchVisibleToilets(bbox: bbox, zoom: lastViewportZoom, force: true) ?? true
        }
        let ownLoaded = await mergeOwnFullToilets()
        return viewportLoaded && ownLoaded
    }

    /// Loads the viewport. The answer is for `refreshToilets`: true when this request landed, false
    /// when it failed, nil when none was made or a newer one took over.
    @discardableResult
    func fetchVisibleToilets(
        bbox: [String: Double],
        zoom: Double = 13,
        force: Bool = false
    ) async -> Bool? {
        guard let visibleBounds = MapViewportBounds(bbox: bbox) else { return nil }
        let zoomBucket = (zoom * 2).rounded(.down) / 2
        lastViewportBbox = visibleBounds.dictionary
        lastViewportZoom = zoom

        // Water and baby changing follow the same viewport (and the same debounce: the map
        // calls this after its own). A no-op while the Toilets layer is the active one.
        refreshPlaceLayers()

        // Another layer active: the viewport is remembered above (switching back to Toilets
        // reuses the loaded rectangle or fetches for it), but nothing is requested.
        guard activeLayer == .toilet else { return nil }

        if !force,
            let loadedMapBounds,
            loadedMapBounds.contains(visibleBounds),
            loadedMapZoomBucket == zoomBucket,
            !filterOpenNowOnly || loadedMapClockMinute == Int(Date().timeIntervalSince1970 / 60)
        {
            return nil
        }

        // A request that already covers this viewport is on its way — let it land.
        // Starting another would make the generation check discard the first one, so on
        // a slow connection a user panning in small steps saw no pins until they stopped.
        if !force,
            let pendingMapRequest,
            pendingMapRequest.bounds.contains(visibleBounds),
            pendingMapRequest.zoomBucket == zoomBucket
        {
            return nil
        }

        // Fetch a 1.5×-wide/high envelope. Small pans inside it need no network
        // request and, unlike the old merge-until-8,000 approach, never grow the
        // active renderer set.
        let requestBounds = visibleBounds.expanded(by: 0.25)
        mapRequestGeneration += 1
        let requestGeneration = mapRequestGeneration
        // Anything still downloading is for a viewport, zoom or filter set that is no
        // longer shown; cancel it rather than decode a response that gets discarded.
        mapFetchTask?.cancel()
        // This request supersedes any scheduled retry; it schedules its own if it fails.
        mapRetryTask?.cancel()
        mapRetryTask = nil
        pendingMapRequest = (requestBounds, zoomBucket)

        // Only show loading if we have no toilets yet
        if toiletFeatures.isEmpty { isLoading = true }

        // The request runs in a task owned by the store, not by the caller. Both map
        // coordinators cancel their debounce task on every pan; when that cancellation
        // reached URLSession it failed the in-flight request, and the error path then
        // replaced the visible pins with the local fallback.
        let filters = currentMapFilterRequest()
        let task = Task { [weak self] () -> Bool? in
            guard let self else { return nil }
            return await self.loadMapFeatures(
                in: requestBounds,
                zoomBucket: zoomBucket,
                filters: filters,
                generation: requestGeneration
            )
        }
        mapFetchTask = task
        return await task.value
    }

    private func loadMapFeatures(
        in requestBounds: MapViewportBounds,
        zoomBucket: Double,
        filters: MapFeatureFilterRequest,
        generation requestGeneration: Int
    ) async -> Bool? {
        defer {
            if requestGeneration == mapRequestGeneration {
                isLoading = false
                pendingMapRequest = nil
                mapFetchTask = nil
            }
        }

        do {
            let response = try await api.fetchMapFeatures(
                bbox: requestBounds.dictionary,
                zoom: zoomBucket,
                filters: filters
            )
            guard requestGeneration == mapRequestGeneration else { return nil }
            let fetched = response.features
            // Prefer the rectangle the server actually served: it is grid-aligned, so
            // neighbouring pans resolve to the same request and hit the HTTP cache
            // instead of the network. Falls back to our own envelope on older Workers.
            let servedBounds = response.snappedBounds.flatMap {
                MapViewportBounds(bbox: [
                    "minLat": $0.minLat, "maxLat": $0.maxLat,
                    "minLng": $0.minLng, "maxLng": $0.maxLng,
                ])
            } ?? requestBounds

            let blocked = blockedToiletIds
            let blockedUsers = blockedUserIds
            let filtered = fetched.filter { feature in
                guard case .pin(let toilet) = feature else { return true }
                return toilet.resolvedCategory == .toilet
                    && !blocked.contains(toilet.id)
                    && !blockedUsers.contains(toilet.createdBy)
                    && matchesActiveMapFilters(toilet)
            }
            let bounded = capMapFeatures(
                filtered,
                around: requestBounds.center,
                limit: maxRenderedMapFeatures
            )

            // Before the features: their `didSet` recomposes. Left alone on a failure, since
            // the features kept then are still the ones of this bucket.
            toiletFeaturesZoomBucket = zoomBucket
            toiletFeatures = overlayRecentOwnPins(on: bounded, in: requestBounds)
            loadedMapBounds = servedBounds
            loadedMapZoomBucket = zoomBucket
            // The phone's minute, which the loaded-viewport check above compares with. The
            // Worker's own may be one off, and keeping that refetched on every pan.
            loadedMapClockMinute = response.clockMinute == nil ? nil : Int(Date().timeIntervalSince1970 / 60)

            // Replace, rather than append to, the working set. The previous
            // implementation only *looked* viewport based: every pan retained its
            // points in `toilets`, so a long map session quietly grew back to
            // thousands of values and all active filters were recomputed for them.
            replaceMapWorkingSet(with: bounded)
            mapRetryAttempt = 0
            toiletLoadFailed = false
            return true
        } catch {
            guard requestGeneration == mapRequestGeneration else { return nil }
            // Deliberately do NOT record this envelope as loaded: a failed request must
            // stay retryable, otherwise the `loadedMapBounds.contains` guard above blocks
            // every later pan inside it and the map never recovers from a transient
            // network error.
            loadedMapBounds = nil
            loadedMapZoomBucket = nil
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return nil }

            // Keep what is already on screen, pruned to what the active filters still
            // allow: replacing it with a local fallback turned a Worker error (e.g. D1
            // over quota) into a map with every cluster gone.
            toiletFeatures.removeAll { feature in
                guard case .pin(let toilet) = feature else { return filterOpenNowOnly }
                return !matchesActiveMapFilters(toilet)
            }
            // Offline, a 429 or a 5xx alike: the notice under the buttons says the map is trying
            // again, and the retry below does it.
            toiletLoadFailed = true
            scheduleMapRetry()
            return false
        }
    }

    func refreshVisibleMapForFilters() async {
        guard let bbox = lastViewportBbox else { return }
        loadedMapBounds = nil
        loadedMapZoomBucket = nil
        if activeLayer != .toilet {
            // No request while the layer is off, and what was cached no longer matches the
            // filters: drop it, so switching the layer on cannot flash stale pins.
            toiletFeatures = []
        }
        await fetchVisibleToilets(bbox: bbox, zoom: lastViewportZoom, force: true)
    }

    // MARK: - Layers

    /// A chip tap: makes `layer` the only layer on the map. Picking the layer that is already
    /// active changes nothing.
    func selectLayer(_ layer: PlaceCategory) {
        // `@Published` republishes an equal value (in its willSet, before the didSet guard),
        // which re-rendered every observer of the store.
        guard layer != activeLayer else { return }
        activeLayer = layer
    }

    /// The previous layer's features leave the map at once (the recompose below, not the next
    /// throttle tick), and its queued tiles are dropped; every cache stays, so going back to
    /// a layer shows it again without a request.
    ///
    /// Toilets: the loaded rectangle is reused while the viewport is still inside it
    /// (`fetchVisibleToilets` without `force` returns early then); otherwise it fetches as
    /// it always has. Features loaded a whole zoom level or more away from the current one
    /// are dropped first: drawn at their old density, they turned into clusters only when
    /// the refetch landed, a second transition after the switch.
    ///
    /// Water and baby changing: whatever their cache holds for the viewport is shown at once;
    /// only the tiles it lacks (or holds stale) are requested.
    private func activeLayerDidChange(from old: PlaceCategory) {
        // Re-targets the tile queue: only the new layer's tiles stay wanted (none for Toilets).
        refreshPlaceLayers()
        if activeLayer == .toilet, lastViewportBbox != nil {
            let bucket = (lastViewportZoom * 2).rounded(.down) / 2
            if let loaded = toiletFeaturesZoomBucket, abs(loaded - bucket) >= 1 {
                toiletFeatures = []
            }
            Task { [weak self] in
                // The viewport as it is when the task runs: one captured at the switch would
                // overwrite a pan that reached `fetchVisibleToilets` in between.
                guard let self, let bbox = self.lastViewportBbox else { return }
                await self.fetchVisibleToilets(bbox: bbox, zoom: self.lastViewportZoom)
            }
        }
        recomposeMapFeatures()
    }

    // MARK: - Place tiles (water, baby changing)

    /// Brings the active water or baby-changing layer in line with the viewport: works out the
    /// tiles it needs, shows what is already cached and loads the rest. Cheap when
    /// everything is cached; with Toilets active it only clears the tile queue.
    private func refreshPlaceLayers() {
        defer { refreshLayerStatus() }
        placeRetryTask?.cancel()
        placeRetryTask = nil
        let layer = activeLayer
        guard layer != .toilet, let bbox = lastViewportBbox, let bounds = MapViewportBounds(bbox: bbox) else {
            placeRequiredTiles = [:]
            placeTiles.setWanted([])
            setZoomHint(nil)
            return
        }
        // Zoomed out below the tile range: request nothing, hide the layer's features and say why.
        guard let z = PlaceTiling.z(forTileZoom: lastViewportZoom) else {
            placeRequiredTiles = [:]
            placeTiles.setWanted([])
            setZoomHint(layer)
            placeShownTiles[layer] = []
            if !(placeLayerFeatures[layer] ?? []).isEmpty {
                placeLayerFeatures[layer] = []
                // At once, with the hint: the throttle is for tiles landing one by one.
                recomposeMapFeatures()
            }
            return
        }
        setZoomHint(nil)

        // Padded like the toilet request, so a small pan stays inside tiles already loaded.
        let padded = bounds.expanded(by: 0.25)
        placeViewport = padded
        let keys = PlaceTiling.tiles(
            minLat: padded.minLat, maxLat: padded.maxLat, minLng: padded.minLng, maxLng: padded.maxLng, z: z
        ).map { TileKey(category: layer, z: z, x: $0.x, y: $0.y) }
        placeRequiredTiles = [layer: keys]
        placeTiles.setWanted(Set(keys))

        if updateShownTiles(for: layer) { scheduleRecompose() }

        guard !placeTiles.isUnsupported, !placeTiles.missing(keys).isEmpty else { return }
        placeLoadTask = Task { [weak self] in
            await self?.runPlaceLoad(keys)
        }
    }

    private func runPlaceLoad(_ keys: [TileKey]) async {
        let retryAfter = await placeTiles.load(keys)
        // Catches the layers going empty when the Worker turned out to have no places API.
        placeTileDidLand()
        guard let retryAfter else { return }
        // The queue is stopped (429, 503, network): try again when it may run, with whatever
        // the viewport is by then. Never sooner than a second.
        placeRetryTask?.cancel()
        placeRetryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(1, retryAfter) * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.placeRetryTask = nil
            self.refreshPlaceLayers()
        }
    }

    /// A tile landed (or the loader's state changed): redraw the active layers.
    private func placeTileDidLand() {
        guard activeLayer != .toilet else { return }
        if updateShownTiles(for: activeLayer) { scheduleRecompose() }
        // Also when nothing changed on the map: an empty tile can end the loading.
        refreshLayerStatus()
    }

    /// Rebuilds `placeLayerFeatures[layer]` from the layer's cache. Shows the tiles the
    /// viewport needs; while some of them are still on their way, tiles of the previous zoom
    /// stay where the new ones do not cover yet, so a zoom does not blank the layer. Stale
    /// tiles (past their TTL) are still drawn until their refresh lands. Returns whether the
    /// layer's features changed.
    @discardableResult
    private func updateShownTiles(for layer: PlaceCategory) -> Bool {
        let required = placeRequiredTiles[layer] ?? []
        let cache = placeTiles.cache(for: layer)
        var shown = Set<TileKey>()
        // A Worker without the places API shows the layer empty.
        if !placeTiles.isUnsupported {
            let ready = required.filter(cache.contains)
            shown = Set(ready)
            if ready.count < required.count, let currentZ = required.first?.z {
                for old in placeShownTiles[layer] ?? [] where old.z != currentZ && cache.contains(old) {
                    if !ready.contains(where: { $0.overlaps(old) }), tileIsInViewport(old) {
                        shown.insert(old)
                    }
                }
            }
        }
        placeShownTiles[layer] = shown

        var seen = Set<String>()
        var features: [MapFeature] = []
        for key in shown.sorted(by: { ($0.z, $0.y, $0.x) < ($1.z, $1.y, $1.x) }) {
            for feature in cache.entry(for: key)?.features ?? [] where seen.insert(feature.id).inserted {
                features.append(feature)
            }
        }
        guard features != (placeLayerFeatures[layer] ?? []) else { return false }
        placeLayerFeatures[layer] = features
        return true
    }

    private func tileIsInViewport(_ key: TileKey) -> Bool {
        guard let viewport = placeViewport else { return false }
        let tile = PlaceTiling.bounds(z: key.z, x: key.x, y: key.y)
        return tile.minLat < viewport.maxLat && tile.maxLat > viewport.minLat
            && tile.minLng < viewport.maxLng && tile.maxLng > viewport.minLng
    }

    private func setZoomHint(_ layer: PlaceCategory?) {
        if zoomHintLayer != layer { zoomHintLayer = layer }
    }

    /// Water and baby changing: loading while the layer has nothing to draw and some tile the
    /// viewport needs is still missing; failed when one of those has failed (or the queue is
    /// stopped after a failure) and is waiting for its retry, until it lands; empty once every
    /// tile is in and none had anything. A Worker without the places API has nothing to load,
    /// so the layer is empty there (deliberately: `docs/map-layers-plan.md`). Toilets: failed from
    /// a failed viewport request until a retry lands (`toiletLoadFailed`), loading while the first
    /// request for an empty map is out; an empty toilet map says nothing, as before.
    private func refreshLayerStatus() {
        let status: LayerStatus
        switch activeLayer {
        case .toilet:
            if toiletLoadFailed {
                status = .failed(.toilet)
            } else {
                status = isLoading && toiletFeatures.isEmpty ? .loading(.toilet) : .idle
            }
        case .water, .changing:
            let layer = activeLayer
            let required = placeRequiredTiles[layer] ?? []
            if zoomHintLayer != nil || required.isEmpty || !(placeLayerFeatures[layer] ?? []).isEmpty {
                status = .idle
            } else if placeTiles.isUnsupported {
                status = .empty(layer)
            } else {
                let cache = placeTiles.cache(for: layer)
                if required.allSatisfy(cache.contains) {
                    status = .empty(layer)
                } else if placeTiles.isRetrying(required) {
                    status = .failed(layer)
                } else {
                    status = .loading(layer)
                }
            }
        }
        if layerStatus != status { layerStatus = status }
    }

    // MARK: Composing the map

    /// The one writer of `mapFeatures`: the active layer's features only. Toilets are the
    /// toilet layer as loaded (its own 320 cap); drinking water and baby changing are capped
    /// at 300 with the features in view first. The baby-changing tiles also carry toilets
    /// with a changing table, which that layer draws as baby-changing pins.
    private func recomposeMapFeatures() {
        recomposeTask?.cancel()
        recomposeTask = nil
        lastRecompose = Date()

        switch activeLayer {
        case .toilet:
            mapFeatures = toiletFeatures
        case .water, .changing:
            var features = placeLayerFeatures[activeLayer] ?? []
            if activeLayer == .changing { features = Self.composingChangingTiles(features) }
            let visible = lastViewportBbox.flatMap { MapViewportBounds(bbox: $0) }
            mapFeatures = Self.capped(features, to: maxRenderedLayerFeatures, visible: visible)
        }
        refreshLayerStatus()
    }

    /// At most one recompose per `recomposeInterval` while tiles land: the first goes out at
    /// once, later ones coalesce into one trailing recompose.
    private func scheduleRecompose() {
        let elapsed = Date().timeIntervalSince(lastRecompose)
        if elapsed >= Self.recomposeInterval {
            recomposeMapFeatures()
            return
        }
        guard recomposeTask == nil else { return }
        let wait = Self.recomposeInterval - elapsed
        recomposeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.recomposeMapFeatures()
        }
    }

    /// The Baby changing layer's tiles (`cat=changing` carries `category: toilet` rows too:
    /// toilets with a changing table). Those toilets are baby-changing places here. A pin
    /// keeps its row (a tap still opens the full toilet sheet) and is drawn as a changing pin.
    /// A cluster is split per row category on the wire, so the toilet and changing clusters
    /// of one grid cell are merged into the one badge a baby-changing map should show.
    private static func composingChangingTiles(_ features: [MapFeature]) -> [MapFeature] {
        var result: [MapFeature] = []
        var cells: [String: (sources: [MapCluster], position: Int)] = [:]
        for feature in features {
            switch feature {
            case .pin(var toilet):
                if toilet.resolvedCategory == .toilet {
                    toilet.presentation = PinPresentation(layer: .changing)
                }
                result.append(.pin(toilet))
            case .cluster(let cluster):
                guard let cell = clusterCellKey(of: cluster.id) else {
                    var relabelled = cluster
                    relabelled.category = .changing
                    result.append(.cluster(relabelled))
                    continue
                }
                if var existing = cells[cell] {
                    existing.sources.append(cluster)
                    cells[cell] = existing
                } else {
                    cells[cell] = ([cluster], result.count)
                    result.append(.cluster(cluster)) // placeholder, replaced below
                }
            }
        }
        for (key, cell) in cells {
            var merged: MapCluster
            if cell.sources.count == 1 {
                merged = cell.sources[0]
            } else {
                let count = cell.sources.reduce(0) { $0 + $1.count }
                let weight = Double(max(1, count))
                merged = MapCluster(
                    id: "cluster:changing:merged:\(key)",
                    latitude: cell.sources.reduce(0) { $0 + $1.latitude * Double($1.count) } / weight,
                    longitude: cell.sources.reduce(0) { $0 + $1.longitude * Double($1.count) } / weight,
                    count: count
                )
            }
            merged.category = .changing
            result[cell.position] = .cluster(merged)
        }
        return result
    }

    /// `cluster:<requested cat>:<row category>:<z>:<x>:<y>:<cellX>:<cellY>` without the row
    /// category: the grid cell a cluster belongs to. Nil for an id of another shape.
    private static func clusterCellKey(of id: String) -> String? {
        let parts = id.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 8, parts[0] == "cluster" else { return nil }
        return (parts[1...1] + parts[3...]).joined(separator: ":")
    }

    /// At most `limit` features, those inside the visible rectangle first.
    private static func capped(_ features: [MapFeature], to limit: Int, visible: MapViewportBounds?) -> [MapFeature] {
        guard features.count > limit else { return features }
        guard let visible else { return Array(features.prefix(limit)) }
        var inside: [MapFeature] = []
        var outside: [MapFeature] = []
        for feature in features {
            if visible.contains(feature.coordinate) { inside.append(feature) } else { outside.append(feature) }
        }
        if inside.count >= limit { return Array(inside.prefix(limit)) }
        let centre = visible.center
        outside.sort {
            let a = abs($0.coordinate.latitude - centre.latitude) + abs($0.coordinate.longitude - centre.longitude)
            let b = abs($1.coordinate.latitude - centre.latitude) + abs($1.coordinate.longitude - centre.longitude)
            return a < b
        }
        return inside + outside.prefix(limit - inside.count)
    }

    /// Searches on the server. `toilets` only ever holds the current viewport, so the
    /// Search tab must not filter it locally — it would miss every city the user has
    /// not panned to. Throws when there is no answer, so the caller can tell "nothing
    /// found" from "could not ask" and offer a retry for the second.
    ///
    /// `extraFilters` are the Search tab's own chips. They narrow the map's filters
    /// further, never replace them: the tab names the map's filters above its results, so
    /// a chip that widened one of them would contradict that line.
    func searchToilets(
        query: String,
        near location: CLLocation?,
        extraFilters: (freeOnly: Bool, accessibleOnly: Bool, babyOnly: Bool, type: ToiletType?, venue: VenueType?)? = nil
    ) async throws -> [Toilet] {
        var filters = currentMapFilterRequest()
        if let extraFilters {
            var types = filters.types
            if let type = extraFilters.type {
                // A type the map's filter excludes leaves nothing to find.
                guard types.contains(type) else { return [] }
                types = [type]
            }
            var venueTypes = filters.venueTypes
            if let venue = extraFilters.venue {
                // Empty is "no venue filter", so only a non-empty set can exclude the chip's place.
                guard venueTypes.isEmpty || venueTypes.contains(venue) else { return [] }
                venueTypes = [venue]
            }
            filters = MapFeatureFilterRequest(
                freeOnly: filters.freeOnly || extraFilters.freeOnly,
                openNowOnly: filters.openNowOnly,
                minRating: filters.minRating,
                types: types,
                venueTypes: venueTypes,
                toiletStyle: filters.toiletStyle,
                wheelchairOnly: filters.wheelchairOnly || extraFilters.accessibleOnly,
                eurokeyOnly: filters.eurokeyOnly,
                babyChangingOnly: filters.babyChangingOnly || extraFilters.babyOnly,
                bidetOnly: filters.bidetOnly,
                sinkOnly: filters.sinkOnly,
                changingPlacesOnly: filters.changingPlacesOnly,
                ostomyFriendlyOnly: filters.ostomyFriendlyOnly,
                sympatheticOnly: filters.sympatheticOnly,
                clockMinute: filters.clockMinute
            )
        }
        let blocked = blockedToiletIds
        let blockedUsers = blockedUserIds
        return try await api.searchToilets(
            query: query,
            near: location?.coordinate,
            filters: filters
        )
        .map { $0.toDomain() }
        .filter { !blocked.contains($0.id) && !blockedUsers.contains($0.createdBy) && (!filters.openNowOnly || $0.passesOpenNowFilter) }
    }

    func nearestToilet(to location: CLLocation) async -> Toilet? {
        let blocked = blockedToiletIds
        let blockedUsers = blockedUserIds
        do {
            let nearest = try await api.fetchNearestToilet(
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude,
                filters: currentMapFilterRequest()
            )
            // The Worker knows nothing of this iPhone's hidden pins and blocked users, and the
            // result is opened as a card and drawn even when the map would not show it. Take
            // the local answer instead, which skips them.
            if blocked.contains(nearest.id) || blockedUsers.contains(nearest.createdBy) {
                return nearestLoadedToilet(to: location, blocked: blocked, blockedUsers: blockedUsers)
            }
            upsertWorkingToilet(nearest)
            return nearest
        } catch {
            // Compatibility fallback: old Workers do not expose /map/nearest.
            return nearestLoadedToilet(to: location, blocked: blocked, blockedUsers: blockedUsers)
        }
    }

    /// The nearest toilet among those already loaded that this device and the active filters
    /// still show.
    private func nearestLoadedToilet(
        to location: CLLocation, blocked: Set<String>, blockedUsers: Set<String>
    ) -> Toilet? {
        toilets
            .filter {
                $0.resolvedCategory == .toilet
                    && !blocked.contains($0.id)
                    && !blockedUsers.contains($0.createdBy)
                    && matchesActiveMapFilters($0)
            }
            .min {
                $0.distance(to: location) < $1.distance(to: location)
            }
    }

    /// Saves a new toilet and says what came of it (design review V28). A failure is not put in
    /// `errorAlert`: the form shows it where the person is looking and keeps the draft.
    func addToilet(from input: NewToiletInput) async -> AddOutcome {
        guard !isAddingToilet else { return .failed(addFailureMessage(for: nil)) }
        isAddingToilet = true
        defer { isAddingToilet = false }
        guard let coordinate = input.coordinate else {
            return .failed(String(localized: "error_pick_location_first", defaultValue: "Please pick a location first."))
        }
        let venueGeocoder = CLGeocoder()
        let lookupTimeout = Task {
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            venueGeocoder.cancelGeocode()
        }
        let placemarks = try? await venueGeocoder.reverseGeocodeLocation(CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude))
        lookupTimeout.cancel()
        let timezone = placemarks?.first?.timeZone?.identifier
        let toilet = Toilet(
            id: UUID().uuidString,
            // The form does not save without a title; an empty one would show as the fallback name.
            // Trimmed: a keyboard suggestion leaves a space after the word, and Suggest an Edit
            // then saw a changed title on an untouched form.
            name: input.title.trimmingCharacters(in: .whitespacesAndNewlines),
            type: input.type,
            rating: input.rating,
            note: input.note.trimmingCharacters(in: .whitespacesAndNewlines),
            price: input.price <= 0 ? nil : input.priceLabel,
            priceValue: input.price,
            currencyCode: input.selectedCurrency,
            latitude: coordinate.latitude,
            longitude: coordinate.longitude,
            createdAt: Date(),
            createdBy: currentUser?.id ?? "anonymous-ios",
            authorName: authorDisplayName(),
            avgRating: Double(input.rating),
            reviewCount: 0,
            openFrom: input.openFromString,
            openTo: input.openToString,
            toiletStyle: input.toiletStyle,
            hasBidet: input.hasBidet,
            hasSink: input.hasSink,
            wheelchair: input.wheelchair,
            eurokey: input.eurokey,
            babyChanging: input.babyChanging,
            changingPlaces: input.changingPlaces,
            ostomyFriendly: input.ostomyFriendly,
            sympathetic: input.sympathetic,
            openFromWeekend: input.openFromWeekendString,
            openToWeekend: input.openToWeekendString,
            venueType: input.venueType, timezone: timezone
        )
        do {
            let dto = try await api.insertToilet(ToiletDTO(model: toilet))
            if dto.pendingReview == true {
                // Stored hidden: the Worker had no moderation verdict. A pin drawn here would
                // vanish with the next refresh and leave the person wondering where it went.
                // The Worker stored the account's name on the row, and it goes public as "by name"
                // when an admin approves it: someone who switched the name off takes it off now.
                await keepAuthorAnonymousIfAsked()
                refreshAfterContribution(map: false)
                return .pendingReview
            }
            var domain = dto.toDomain()
            if await keepAuthorAnonymousIfAsked() { domain.authorName = nil }
            toilets.insert(domain, at: 0)
            upsertMapPin(domain)
            rebuildOwnToilets()
            lastGlobalFetchTime = nil // 🚩 Invalidate cache for map
            refreshAfterContribution(map: false)
            return .published(domain)
        } catch {
            return .failed(addFailureMessage(for: error))
        }
    }

    /// What the Add form says when nothing was saved. The offline sentence adds that the draft is
    /// kept, which the form's own banner would otherwise leave to the reader.
    private func addFailureMessage(for error: Error?) -> String {
        let fallback = String(
            localized: "add_failed_generic",
            defaultValue: "Couldn't save the toilet. Your draft is kept, so you can try again.")
        guard let error else { return fallback }
        return failureMessage(
            for: error,
            offline: String(
                localized: "add_failed_offline",
                defaultValue: "No internet connection. The toilet wasn't saved, your draft is kept."),
            fallback: fallback,
            alertsWhenSignedOut: true)
    }

    @discardableResult
    func delete(_ toilet: Toilet) async -> ActionResult {
        // A second tap while the first is out: its answer is the one that counts.
        guard deletingToiletIds.insert(toilet.id).inserted else { return .done }
        defer { deletingToiletIds.remove(toilet.id) }
        do {
            try await api.deleteToilet(id: toilet.id)
            // A cached map or an older profile request must not resurrect this row.
            deletedToiletIds.insert(toilet.id)
            toilets.removeAll { $0.id == toilet.id }
            ownToilets.removeAll { $0.id == toilet.id }
            removeMapPin(id: toilet.id)
            rebuildOwnToilets()
            await refreshStats()
            return .done
        } catch {
            return .failed(failureMessage(
                for: error,
                fallback: String(localized: "delete_toilet_error", defaultValue: "Could not delete this toilet. Please try again.")))
        }
    }

    func report(toiletId: String, reason: String) async -> ActionResult {
        do {
            try await api.reportToilet(id: toiletId, reason: reason)
            // Block locally immediately
            blocklist.hidePin(toiletId, label: knownName(ofToilet: toiletId))

            // Remove from local list
            toilets.removeAll { $0.id == toiletId }
            removeMapPin(id: toiletId)
            rebuildOwnToilets()
            hiddenPinNotice = HiddenPinNotice(toiletId: toiletId)
            return .done
        } catch {
            return .failed(failureMessage(for: error, fallback: Self.reportFailedText))
        }
    }

    func proposeEdit(toiletId: String, changes: ToiletEditChanges) async -> ActionResult {
        do {
            _ = try await api.submitEditProposal(toiletId: toiletId, changes: changes)
            return .done
        } catch {
            return .failed(failureMessage(
                for: error,
                fallback: String(localized: "edit_error_generic", defaultValue: "Couldn't send your edit. Please try again.")))
        }
    }

    /// Whether "Block this user" belongs on a record by this author: a person other than the
    /// signed-in one (blocking yourself would hide your own places), not an importer's account
    /// (see `isSystemAccount`), and not blocked already.
    func canBlockUser(userId: String) -> Bool {
        canBlockAccount(userId) && userId != currentUser?.id && !blockedUserIds.contains(userId)
    }

    /// Hides the user's places and reviews on this device. `name` is kept for the Settings
    /// list; the ids are what filter the map. Does nothing where `canBlockUser` says no.
    func blockUser(userId: String, name: String? = nil) {
        guard canBlockUser(userId: userId) else { return }
        blocklist.blockUser(userId, label: name)

        // Refresh local list immediately
        toilets.removeAll { $0.createdBy == userId }
        toiletFeatures.removeAll { feature in
            guard case .pin(let toilet) = feature else { return false }
            return toilet.createdBy == userId
        }
        rebuildOwnToilets()

        // Let the moderators know too. Reports need an account; the block itself is
        // local and already done, so a failed report is not surfaced.
        if currentUser != nil {
            Task { try? await api.reportUser(id: userId, reason: "Blocked by a user") }
        }
    }

    func isUserBlocked(userId: String) -> Bool {
        blockedUserIds.contains(userId)
    }

    /// The way back from `hide` (and from a report, which also hides the pin here).
    func unhidePin(id: String) {
        blocklist.unhidePin(id)
        reloadMapAfterBlocklistChange()
    }

    /// Undo of a report's local half: the toilet is shown again here. The report itself is sent,
    /// and the Worker counts it once per person.
    func undoHiddenPin(_ notice: HiddenPinNotice) {
        guard hiddenPinNotice == notice else { return }
        hiddenPinNotice = nil
        unhidePin(id: notice.toiletId)
    }

    func unhideAllPins() {
        blocklist.unhideAllPins()
        reloadMapAfterBlocklistChange()
    }

    func unblockUser(id: String) {
        blocklist.unblockUser(id)
        reloadMapAfterBlocklistChange()
    }

    func unblockAllUsers() {
        blocklist.unblockAllUsers()
        reloadMapAfterBlocklistChange()
    }

    /// The map keeps only what it was allowed to show, so a pin or a user's places come back
    /// with the next load of the viewport. Search reads the lists on every query.
    private func reloadMapAfterBlocklistChange() {
        Task { [weak self] in await self?.refreshToilets(force: true) }
    }

    /// A toilet's name from what the store holds, for the Settings list. Slim map pins have none.
    private func knownName(ofToilet id: String) -> String? {
        let known = (toilets + ownToilets).first { $0.id == id }
        guard let name = known?.name, !name.isEmpty else { return nil }
        return name
    }

    func hide(_ toilet: Toilet) async {
        blocklist.hidePin(toilet.id, label: toilet.name)

        if let index = toilets.firstIndex(of: toilet) {
            toilets.remove(at: index)
        }
        removeMapPin(id: toilet.id)
        rebuildOwnToilets()
    }

    private func startAutoRefresh() {
        guard autoRefreshTask == nil else { return }
        autoRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let defaultInterval = self?.autoRefreshInterval else { return }
                let interval = self?.filterOpenNowOnly == true ? min(defaultInterval, 60 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 60)) : defaultInterval
                // A cancelled sleep must end the loop. `try?` used to swallow it, so every
                // trip to the background fired a forced map refresh on the way out — the
                // map request runs in a store-owned task this cancellation never reaches.
                do {
                    try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                } catch {
                    return
                }
                guard !Task.isCancelled, let self else { return }
                await self.refreshToilets()
            }
        }
    }

    func pauseAutoRefresh() {
        autoRefreshTask?.cancel()
        autoRefreshTask = nil
    }

    func resumeAutoRefresh() {
        startAutoRefresh()
    }

    // MARK: - Auth

    /// The auth calls answer with an `ActionResult`, not the root alert: that alert lies under the
    /// sign-in sheet, and presenting from the root closes the sheet and the card that opened it,
    /// with the failure never seen. The sheet shows the sentence under its fields and stays.
    @discardableResult
    func signIn(email: String, password: String) async -> ActionResult {
        isAuthenticating = true
        defer { isAuthenticating = false }
        do {
            let session = try await api.signIn(email: email, password: password)
            currentSession = session
            currentUser = session.user
            api.updateSession(session)
            saveSession(session)
            startedSession(via: .email)
            rebuildOwnToilets()
            await refreshStats()
            _ = try? await Purchases.shared.logIn(session.user.id)
            await SupporterManager.shared.refresh()
            signInCompleted += 1
            errorAlert = nil
            return .done
        } catch {
            return .failed(authFailureMessage(for: error))
        }
    }

    @discardableResult
    func signInWithApple(identityToken: String, fullName: String?) async -> ActionResult {
        isAuthenticating = true
        defer { isAuthenticating = false }
        do {
            let session = try await api.signInWithApple(
                identityToken: identityToken, fullName: fullName)
            currentSession = session
            currentUser = session.user
            api.updateSession(session)
            var namedUser: AppUser?

            // Enhancement: If user has no name yet but Apple provided one, update it on backend
            if let appleName = fullName, !appleName.isEmpty {
                let currentName = session.user.userMetadata?.name ?? ""
                if currentName.isEmpty {
                    if let updatedUser = try? await api.updateProfile(name: appleName) {
                        namedUser = updatedUser
                    }
                }
            }

            saveSession(session)
            if let namedUser { applyUpdatedUser(namedUser) }
            startedSession(via: .apple)
            rebuildOwnToilets()
            await refreshStats()
            _ = try? await Purchases.shared.logIn(session.user.id)
            await SupporterManager.shared.refresh()
            signInCompleted += 1
            errorAlert = nil
            return .done
        } catch {
            return .failed(authFailureMessage(for: error))
        }
    }

    @discardableResult
    func signInWithGoogle(identityToken: String, fullName: String?) async -> ActionResult {
        isAuthenticating = true
        defer { isAuthenticating = false }
        do {
            let session = try await api.signInWithGoogle(
                identityToken: identityToken, fullName: fullName)
            currentSession = session
            currentUser = session.user
            api.updateSession(session)
            var namedUser: AppUser?

            if let googleName = fullName, !googleName.isEmpty {
                let currentName = session.user.userMetadata?.name ?? ""
                if currentName.isEmpty {
                    if let updatedUser = try? await api.updateProfile(name: googleName) {
                        namedUser = updatedUser
                    }
                }
            }

            saveSession(session)
            if let namedUser { applyUpdatedUser(namedUser) }
            startedSession(via: .google)
            rebuildOwnToilets()
            await refreshStats()
            _ = try? await Purchases.shared.logIn(session.user.id)
            await SupporterManager.shared.refresh()
            signInCompleted += 1
            errorAlert = nil
            return .done
        } catch {
            return .failed(authFailureMessage(for: error))
        }
    }

    /// The root alert for a failed provider sign-in on the guest Profile, which has no sheet that
    /// could show it (the sheet takes the sentence from the result instead).
    func showSignInFailure(_ message: String) {
        errorAlert = AlertText(title: Self.signInFailedTitle, message: message)
    }

    @discardableResult
    func signUp(name: String?, email: String, password: String) async -> ActionResult {
        isAuthenticating = true
        defer { isAuthenticating = false }
        do {
            let session = try await api.signUp(
                email: email, password: password, metadata: ["name": name ?? ""])
            if let session {
                currentSession = session
                currentUser = session.user
                api.updateSession(session)
                saveSession(session)
                startedSession(via: .email)
                rebuildOwnToilets()
                await refreshStats()
                _ = try? await Purchases.shared.logIn(session.user.id)
                await SupporterManager.shared.refresh()
                signInCompleted += 1
                errorAlert = nil
            } else {
                // Not a failure, so not the error alert (design review S39).
                infoAlert = AlertText(
                    title: String(localized: "auth_account_created_title", defaultValue: "Account Created"),
                    message: String(localized: "auth_account_created_message", defaultValue: "You can now sign in."))
            }
            return .done
        } catch {
            return .failed(authFailureMessage(for: error))
        }
    }

    func signOut() async {
        isAuthenticating = true
        defer { isAuthenticating = false }
        // Best effort: the session is dropped here whatever the Worker answers, so a failed request
        // has nothing to report. (It used to alert about it after the person was already signed out.)
        try? await api.signOut()
        currentSession = nil
        currentUser = nil
        userStats = nil
        highlightedToilet = nil
        api.updateSession(nil)
        clearSession()
        toilets.removeAll()
        toiletFeatures.removeAll()
        ownToilets.removeAll()
        _ = try? await Purchases.shared.logOut()
        SupporterManager.shared.supporterTier = nil
        endGoogleSession(revokingAccess: false)

        // Refresh for guest view
        await refreshToilets()
    }

    /// Deletes the account on the Worker, then leaves the app as a guest's. A failure comes back
    /// as the sentence to show and changes nothing, so the person can try again (design review V33).
    func deleteAccount() async -> ActionResult {
        isAuthenticating = true
        defer { isAuthenticating = false }
        do {
            try await api.deleteAccount()
        } catch {
            return .failed(accountFailureMessage(
                for: error,
                fallback: String(
                    localized: "settings_delete_account_failed",
                    defaultValue: "Couldn't delete your account. Check your connection and try again.")))
        }
        // Before the account goes, so the guest screen is built with the line already in it.
        accountDeletedNotice = true
        currentSession = nil
        currentUser = nil
        userStats = nil
        highlightedToilet = nil
        api.updateSession(nil)
        clearSession()
        toilets.removeAll()
        toiletFeatures.removeAll()
        ownToilets.removeAll()
        errorAlert = nil
        _ = try? await Purchases.shared.logOut()
        SupporterManager.shared.supporterTier = nil
        endGoogleSession(revokingAccess: true)

        // Deleting the account also removes the health profile kept on this device.
        MyNeedsProfile.delete()
        NotificationCenter.default.post(name: .myNeedsDidChange, object: nil)
        resetFilters()

        // Refresh for guest view
        await refreshToilets()
        return .done
    }

    /// The guest screen's line about a deleted account has been read.
    func dismissAccountDeletedNotice() {
        accountDeletedNotice = false
    }

    func updateDisplayName(_ name: String) async -> ActionResult {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failed(String(localized: "Name cannot be empty."))
        }
        isAuthenticating = true
        defer { isAuthenticating = false }
        do {
            let updated = try await api.updateProfile(name: trimmed)
            // Signed out or deleted while the request ran: the answer must not sign back in.
            guard currentUser?.id == updated.id else { return .done }
            applyUpdatedUser(updated)
            errorAlert = nil
            if shouldShowAuthorName {
                // The name itself is saved; only the copy on the person's own places is behind.
                if case .failed(let message) = await applyAuthorPreference(showName: true, userOverride: updated) {
                    errorAlert = AlertText(
                        title: String(localized: "settings_author_failed_title", defaultValue: "Couldn't Change Setting"),
                        message: message)
                }
            }
            return .done
        } catch {
            return .failed(accountFailureMessage(
                for: error,
                fallback: String(
                    localized: "settings_name_failed",
                    defaultValue: "Couldn't save your name. Try again.")))
        }
    }

    /// "Show my name": tells the Worker to put the name on, or take it off, the person's places.
    /// The switch in Settings is already in its new position when this runs; a failure comes back
    /// as the sentence to show, and the screen puts the switch back (design review V33).
    @discardableResult
    func applyAuthorPreference(showName: Bool, userOverride: AppUser? = nil) async -> ActionResult {
        let targetUser = userOverride ?? currentUser
        guard let userId = targetUser?.id else {
            authorDefaults.set(showName, forKey: Self.authorPreferenceKey)
            return .done
        }
        do {
            let display = showName ? resolvedDisplayName(for: targetUser) : nil
            try await api.updateAuthorDisplayName(userId: userId, name: display)
            authorDefaults.set(showName, forKey: Self.authorPreferenceKey)
            for index in toilets.indices where toilets[index].createdBy == userId {
                toilets[index].authorName = display
            }
        } catch {
            return .failed(accountFailureMessage(
                for: error,
                fallback: String(
                    localized: "settings_author_failed",
                    defaultValue: "Couldn't change this setting. It stays as it was.")))
        }

        await refreshToilets()
        return .done
    }

    /// What an account screen says when a request failed.
    private func accountFailureMessage(for error: Error, fallback: String) -> String {
        failureMessage(for: error, fallback: fallback, alertsWhenSignedOut: true)
    }

    private func isNetworkError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            let offlineCodes: Set<Int> = [
                NSURLErrorNotConnectedToInternet,
                NSURLErrorNetworkConnectionLost,
                NSURLErrorTimedOut,
                NSURLErrorCannotFindHost,
                NSURLErrorCannotConnectToHost,
                NSURLErrorDNSLookupFailed,
                NSURLErrorDataNotAllowed
            ]
            return offlineCodes.contains(nsError.code)
        }
        return false
    }

    /// Clears an invalid / expired session so the UI falls back to the login screen.
    private func clearStaleSession() {
        currentSession = nil
        currentUser = nil
        userStats = nil
        api.updateSession(nil)
        clearSession()
    }

    // MARK: Failure messages (design review V29, V38)

    /// The sentence for a failed action the person started, in their language, or nil to say
    /// nothing. It always answers: that the phone is offline, why the Worker refused it (its
    /// `code`, never its English sentence), or `fallback`, a sentence about what that action failed
    /// to do. Only a cancelled request is silent, since nothing failed. A load nobody asked for (the
    /// map, the reviews of a card, the stats) does not come here: it stays quiet whatever went wrong.
    func explain(_ error: Error, fallback: String? = nil) -> String? {
        if error is CancellationError || (error as? URLError)?.code == .cancelled { return nil }
        let code = (error as? ApiError)?.serverCode
        if isNetworkError(error) {
            return String(
                localized: "error_offline",
                defaultValue: "No internet connection. Check your signal and try again.")
        }
        // The Worker answered with something this build cannot read.
        if error is DecodingError {
            #if DEBUG
            print("[DataStore] DecodingError:", error)
            #endif
            return String(
                localized: "error_data_sync",
                defaultValue: "Could not load data. Please update the app or try again later.")
        }
        switch code {
        case .userExists:
            return String(localized: "auth_error_account_exists", defaultValue: "This account already exists. Sign in instead.")
        case .invalidCredentials:
            return String(localized: "auth_error_invalid_credentials", defaultValue: "Invalid email or password.")
        case .rateLimited:
            return String(localized: "auth_error_too_many_attempts", defaultValue: "Too many attempts. Wait a moment and try again.")
        case .moderationRejected:
            return String(
                localized: "error_moderation_failed",
                defaultValue: "Your text contains inappropriate content and could not be published.")
        case .validation:
            return String(localized: "error_validation", defaultValue: "Check the details and try again.")
        case .notFound:
            return String(localized: "error_not_found", defaultValue: "This no longer exists. Someone may have removed it.")
        case .forbidden:
            return String(localized: "error_forbidden", defaultValue: "You don't have permission to do that.")
        case .unauthorized:
            clearStaleSession()
            return Self.sessionExpiredText
        case .oauthFailed:
            return String(localized: "error_oauth_failed", defaultValue: "Couldn't confirm your sign-in. Please try again.")
        case .accountConflict:
            return String(
                localized: "error_account_conflict",
                defaultValue: "An account with this email already exists. Sign in the way you did first.")
        case .emailNotVerified:
            return String(
                localized: "error_email_not_verified",
                defaultValue: "Your sign-in provider hasn't verified this email address. Verify it there and try again.")
        case .unavailable:
            return String(localized: "error_unavailable", defaultValue: "This isn't available right now. Try again in a moment.")
        case .internal:
            return String(localized: "error_server", defaultValue: "Something went wrong on our side. Try again in a moment.")
        case nil:
            // No code (a Worker from before them, or one newer than this build) and nothing the
            // app recognises. The sentence the Worker sent is English and for logs.
            return fallback ?? String(localized: "error_generic", defaultValue: "Something went wrong. Please try again.")
        }
    }

    /// What a failed action says where the person is looking: always a sentence, so a stopped spinner
    /// is never left without a word. `offline` replaces the general offline sentence where the
    /// action has more to say (the Add form keeps the draft). An expired session also goes to the
    /// root alert when the screen that asked goes away with it (`alertsWhenSignedOut`), since the
    /// message would go with that screen.
    private func failureMessage(
        for error: Error, offline: String? = nil, fallback: String, alertsWhenSignedOut: Bool = false
    ) -> String {
        if let offline, isNetworkError(error) { return offline }
        let message = explain(error, fallback: fallback) ?? fallback
        if alertsWhenSignedOut, currentUser == nil, (error as? ApiError)?.serverCode == .unauthorized {
            errorAlert = AlertText(title: Self.sessionEndedTitle, message: message)
        }
        return message
    }

    /// The sentence for a failed sign-in, sign-up or password reset, for the sheet that asked. A
    /// cancelled request still gets one: the sheet is left with a stopped spinner otherwise.
    private func authFailureMessage(for error: Error) -> String {
        failureMessage(
            for: error,
            fallback: String(localized: "error_generic", defaultValue: "Something went wrong. Please try again."))
    }

    private static var sessionExpiredText: String {
        String(localized: "error_session_expired", defaultValue: "Your session has expired. Please sign in again.")
    }

    private static var sessionEndedTitle: String {
        String(localized: "error_session_expired_title", defaultValue: "Session Expired")
    }

    private static var signInFailedTitle: String {
        String(localized: "auth_sign_in_error_title", defaultValue: "Couldn't Sign In")
    }

    /// Reporting a toilet or a review that did not go through.
    private static var reportFailedText: String {
        String(localized: "report_review_error", defaultValue: "Could not send the report. Please try again.")
    }

    /// The author name for a new place or review, or nil to publish none: the person chose
    /// to stay anonymous, or the account has no name. There is no fallback to the e-mail
    /// address (it can be a private relay address) or the account id.
    private func authorDisplayName() -> String? {
        guard shouldShowAuthorName else { return nil }
        return resolvedDisplayName(for: currentUser)
    }

    private func resolvedDisplayName(for user: AppUser?) -> String? {
        user?.publicDisplayName
    }

    /// With "Show my name" off, clears the author name the Worker has just stored on a new
    /// place or review. `POST /toilets` and `POST /reviews` take the name from the account and
    /// ignore the one in the body, so the choice would otherwise cover only what was posted
    /// before the switch was turned off. It is the same PATCH the switch uses. Best effort: if
    /// it fails, the name stays on that contribution until the switch is used again. True when
    /// the author is now anonymous.
    @discardableResult
    private func keepAuthorAnonymousIfAsked() async -> Bool {
        guard !shouldShowAuthorName, let userId = currentUser?.id else { return false }
        do {
            try await api.updateAuthorDisplayName(userId: userId, name: nil)
        } catch {
            return false
        }
        for index in toilets.indices where toilets[index].createdBy == userId {
            toilets[index].authorName = nil
        }
        return true
    }

    private var shouldShowAuthorName: Bool {
        guard authorDefaults.object(forKey: Self.authorPreferenceKey) != nil else {
            return true
        }
        return authorDefaults.bool(forKey: Self.authorPreferenceKey)
    }

    private func rebuildOwnToilets() {
        guard let userId = currentUser?.id else {
            ownToilets = []
            return
        }
        // Keep full records already fetched from the profile endpoint when the map
        // receives a slim version of the same pin.
        let existing = ownToilets.filter { $0.createdBy == userId && !deletedToiletIds.contains($0.id) }
        let visible = toilets.filter { $0.createdBy == userId && !deletedToiletIds.contains($0.id) }
        ownToilets = deduplicatedToilets(visible + existing)
    }

    /// Overlay full detail (name/note) for the signed-in user's own toilets onto the
    /// slim map working set, then rebuild the "My toilets" list. The map payload is
    /// slim, so without this the user's own toilets would show placeholder names.
    /// False when the profile endpoint could not be reached; signed out, there is nothing to fetch.
    @discardableResult
    private func mergeOwnFullToilets() async -> Bool {
        guard let userId = currentUser?.id else {
            rebuildOwnToilets()
            return true
        }
        var fetched = true
        do {
            let blocked = blockedToiletIds
            let own = try await api.fetchToilets(createdBy: userId)
                .map { $0.toDomain() }
                .filter { !blocked.contains($0.id) }
            guard currentUser?.id == userId else { return true }
            ownToilets = own.filter { !deletedToiletIds.contains($0.id) }
            replaceMapWorkingSet(with: toiletFeatures)
        } catch {
            // Non-fatal: fall back to slim-derived own list.
            fetched = false
        }
        rebuildOwnToilets()
        return fetched
    }

    /// POSIX locale: without it a device set to 12-hour time can turn "HH:mm" into
    /// "8:05 PM", which the Worker rejects — silently disabling "open now".
    private func currentMapFilterRequest() -> MapFeatureFilterRequest {
        let now = Date()
        return MapFeatureFilterRequest(
            freeOnly: filterIsFreeOnly,
            openNowOnly: filterOpenNowOnly,
            minRating: filterMinimumRating,
            types: filterSelectedTypes,
            venueTypes: filterVenueTypes,
            toiletStyle: filterToiletStyle,
            wheelchairOnly: filterWheelchairOnly,
            eurokeyOnly: filterEurokeyOnly,
            babyChangingOnly: filterBabyChangingOnly,
            bidetOnly: filterBidetOnly,
            sinkOnly: filterSinkOnly,
            changingPlacesOnly: filterChangingPlacesOnly,
            ostomyFriendlyOnly: filterOstomyFriendlyOnly,
            sympatheticOnly: filterSympatheticOnly,
            clockMinute: Int(now.timeIntervalSince1970 / 60)
        )
    }

    /// Client-side mirror of the Worker's SQL filters (`appendMapFilters`). Keep the two
    /// in step — in particular `minRating` compares the submitter's `rating`, not the
    /// review average, because that is the only rating the map payload carries.
    func matchesActiveMapFilters(_ toilet: Toilet) -> Bool {
        if deletedToiletIds.contains(toilet.id) { return false }
        if filterIsFreeOnly {
            if let priceValue = toilet.priceValue {
                if priceValue > 0 { return false }
            } else {
                let price = toilet.rawPrice?.lowercased() ?? ""
                let isFree =
                    price.isEmpty || price == "free" || price == "0" || price == "0.0"
                    || price == "0 czk" || price.contains("zdarma")
                if !isFree { return false }
            }
        }
        if filterOpenNowOnly && !toilet.passesOpenNowFilter { return false }
        if filterMinimumRating > 1, toilet.rating < filterMinimumRating { return false }
        if !filterSelectedTypes.contains(toilet.type) { return false }
        if let filterToiletStyle, !toilet.toiletStyle.matchesFilter(filterToiletStyle) { return false }
        if !filterVenueTypes.isEmpty {
            guard let venue = toilet.venueType, filterVenueTypes.contains(venue) else { return false }
        }
        if filterWheelchairOnly && !toilet.isHandicapped { return false }
        if filterEurokeyOnly && !toilet.eurokey { return false }
        if filterBabyChangingOnly && !toilet.babyChanging { return false }
        if filterBidetOnly && !toilet.hasBidet { return false }
        if filterSinkOnly && !toilet.hasSink { return false }
        if filterChangingPlacesOnly && !toilet.changingPlaces { return false }
        if filterOstomyFriendlyOnly && !toilet.ostomyFriendly { return false }
        if filterSympatheticOnly && !toilet.sympathetic { return false }
        return true
    }

    /// Retries a failed viewport load on its own, with backoff capped at a minute.
    /// Without this the map stayed empty until the user happened to pan — and during a
    /// partial outage (D1 over quota still lets the odd query through) a retry a few
    /// seconds later often succeeds.
    private func scheduleMapRetry() {
        mapRetryTask?.cancel()
        let delay = Self.mapRetryDelays[min(mapRetryAttempt, Self.mapRetryDelays.count - 1)]
        mapRetryAttempt += 1
        mapRetryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.mapRetryTask = nil
            // The user panned meanwhile and a request is on its way; it retries itself.
            guard self.pendingMapRequest == nil, let bbox = self.lastViewportBbox else { return }
            await self.fetchVisibleToilets(bbox: bbox, zoom: self.lastViewportZoom, force: true)
        }
    }

    /// A toilet the user has just added is missing from the next map response while
    /// the cached payload is still fresh, so the new pin vanished on the first pan after
    /// saving. Overlay the user's own recent submissions until the cache catches up.
    private func overlayRecentOwnPins(
        on features: [MapFeature],
        in bounds: MapViewportBounds
    ) -> [MapFeature] {
        let cutoff = Date().addingTimeInterval(-ownPinOverlayWindow)
        let blocked = blockedToiletIds
        let recent = ownToilets.filter {
            $0.createdAt > cutoff
                && bounds.contains($0.coordinate)
                && !blocked.contains($0.id)
                && matchesActiveMapFilters($0)
        }
        guard !recent.isEmpty else { return features }

        var result = features
        var indexByID: [String: Int] = [:]
        for (index, feature) in result.enumerated() {
            if case .pin(let toilet) = feature { indexByID[toilet.id] = index }
        }
        for toilet in recent {
            if let index = indexByID[toilet.id] {
                result[index] = .pin(toilet)
            } else {
                result.append(.pin(toilet))
            }
        }
        return result
    }

    private func capMapFeatures(
        _ features: [MapFeature],
        around center: CLLocationCoordinate2D,
        limit: Int
    ) -> [MapFeature] {
        guard features.count > limit else { return features }
        return features
            .sorted {
                let lhsDistance =
                    abs($0.coordinate.latitude - center.latitude)
                    + abs($0.coordinate.longitude - center.longitude)
                let rhsDistance =
                    abs($1.coordinate.latitude - center.latitude)
                    + abs($1.coordinate.longitude - center.longitude)
                return lhsDistance < rhsDistance
            }
            .prefix(limit)
            .map { $0 }
    }

    /// The published collection backs filter state and detail views. It is always
    /// just the active map payload plus the signed-in user's own full records — not
    /// an ever-growing history of every viewport visited in this app session.
    private func replaceMapWorkingSet(with features: [MapFeature]) {
        // Toilets only: a water or baby-changing pin in here would be offered as the
        // nearest toilet when the Worker is unreachable (default filters accept any type).
        let pins = features.compactMap { feature -> Toilet? in
            guard case .pin(let toilet) = feature, toilet.resolvedCategory == .toilet else { return nil }
            return toilet
        }
        // Append own records last so their full detail replaces a slim map DTO with
        // the same id. `deduplicatedToilets` retains the last value for each id.
        toilets = deduplicatedToilets(pins + ownToilets.filter { $0.resolvedCategory == .toilet })
    }

    private func deduplicatedToilets(_ values: [Toilet]) -> [Toilet] {
        var indexByID: [String: Int] = [:]
        var result: [Toilet] = []
        result.reserveCapacity(values.count)
        for value in values {
            if let index = indexByID[value.id] {
                result[index] = value
            } else {
                indexByID[value.id] = result.count
                result.append(value)
            }
        }
        return result
    }

    private func upsertWorkingToilet(_ toilet: Toilet) {
        guard toilet.resolvedCategory == .toilet else { return }
        if let index = toilets.firstIndex(where: { $0.id == toilet.id }) {
            toilets[index] = toilet
        } else {
            // A user can ask for “nearest” repeatedly while moving. Keep that helper
            // path bounded as well, rather than allowing it to sidestep the viewport
            // renderer limit one item at a time.
            let ownIDs = Set(ownToilets.map(\.id))
            if toilets.filter({ !ownIDs.contains($0.id) }).count >= maxRenderedMapFeatures,
                let index = toilets.firstIndex(where: { !ownIDs.contains($0.id) })
            {
                toilets.remove(at: index)
            }
            toilets.append(toilet)
        }
        rebuildOwnToilets()
    }

    private func removeMapPin(id: String) {
        toiletFeatures.removeAll { feature in
            guard case .pin(let toilet) = feature else { return false }
            return toilet.id == id
        }
    }

    private func upsertMapPin(_ toilet: Toilet) {
        guard matchesActiveMapFilters(toilet) else {
            removeMapPin(id: toilet.id)
            return
        }
        if let index = toiletFeatures.firstIndex(where: { feature in
            guard case .pin(let existing) = feature else { return false }
            return existing.id == toilet.id
        }) {
            toiletFeatures[index] = .pin(toilet)
        } else if toiletFeatures.count < maxRenderedMapFeatures {
            toiletFeatures.append(.pin(toilet))
        }
    }

    /// Fetch full detail for one toilet (used on pin tap). Caches the result into the
    /// working set so the name is available immediately on subsequent reads.
    func fullToilet(id: String) async -> Toilet? {
        do {
            let full = try await api.fetchToilet(id: id).toDomain()
            guard !deletedToiletIds.contains(id) else { return nil }
            if let i = toilets.firstIndex(where: { $0.id == id }) {
                toilets[i] = full
            }
            return full
        } catch {
            return nil
        }
    }



    /// The reloads a contribution makes stale: the map (a review changes a pin's figures) and the
    /// profile's counts. After the answer, never before it, so the person waits only for their own
    /// write (design review P6).
    private func refreshAfterContribution(map: Bool) {
        Task { [weak self] in
            if map { await self?.refreshToilets(force: true) }
            await self?.refreshStats()
        }
    }

    func refreshStats() async {
        guard let userId = currentUser?.id else { return }
        do {
            let stats = try await api.fetchStats(userId: userId)
            self.userStats = stats
        } catch {
            #if DEBUG
            print("Stats fetch error: \(error)")
            #endif
        }
    }

    func hide(_ toiletId: String) async {
        blocklist.hidePin(toiletId, label: knownName(ofToilet: toiletId))

        if let index = toilets.firstIndex(where: { $0.id == toiletId }) {
            toilets.remove(at: index)
        }
        removeMapPin(id: toiletId)
        rebuildOwnToilets()
    }

    // MARK: - Reviews

    /// The reviews of a card, or nil when they could not be loaded. A load nobody asked for makes
    /// no alert: the card says so under its Reviews heading (design review V29).
    func fetchReviews(toiletId: String) async -> [ReviewDTO]? {
        try? await api.fetchReviews(toiletId: toiletId)
    }

    private func reportedReviewsKey(userId: String) -> String { "reportedReviewIds.\(userId)" }

    func isReviewReported(_ reviewId: String) -> Bool {
        guard let userId = currentUser?.id else { return false }
        return (UserDefaults.standard.stringArray(forKey: reportedReviewsKey(userId: userId)) ?? []).contains(reviewId)
    }

    func reportReview(reviewId: String, reason: String) async -> ActionResult {
        guard let userId = currentUser?.id else { return .failed(Self.sessionExpiredText) }
        do {
            try await api.reportReview(id: reviewId, reason: reason)
            setReviewReported(reviewId, true, userId: userId)
            return .done
        } catch {
            return .failed(failureMessage(for: error, fallback: Self.reportFailedText))
        }
    }

    /// Undo of a review report's local half: the review is listed again on this iPhone. The report
    /// itself is sent, and the Worker counts it once per person.
    func undoReviewReport(_ reviewId: String) {
        guard let userId = currentUser?.id else { return }
        setReviewReported(reviewId, false, userId: userId)
    }

    private func setReviewReported(_ reviewId: String, _ isReported: Bool, userId: String) {
        let key = reportedReviewsKey(userId: userId)
        var ids = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        if isReported { ids.insert(reviewId) } else { ids.remove(reviewId) }
        UserDefaults.standard.set(Array(ids), forKey: key)
    }

    /// Answers as soon as the Worker has the review (design review P6): the sheet closed only after
    /// the map and the profile's counts had reloaded too, three requests in a row that nobody was
    /// waiting for. The card lists the review it gets back.
    func submitReview(toiletId: String, rating: Int, comment: String?) async -> ReviewOutcome {
        do {
            let userName = authorDisplayName()
            let receipt = try await api.submitReview(
                toiletId: toiletId, rating: rating, comment: comment, userName: userName)
            // Awaited, unlike the refreshes: with "Show My Name" off the name the Worker just stored
            // has to go before anyone can read it, and before the refresh would bring it here.
            await keepAuthorAnonymousIfAsked()
            refreshAfterContribution(map: true)
            if receipt.pendingReview { return .pendingReview }
            // What the Worker stored: the name from the account (cleared above when hidden) and
            // the comment trimmed, with an empty one as none.
            return .published(ReviewDTO(
                id: receipt.id, toiletId: toiletId, userId: currentUser?.id ?? "",
                userName: userName, rating: rating, comment: comment?.isEmpty == true ? nil : comment,
                createdAt: Date()))
        } catch {
            return .failed(failureMessage(
                for: error,
                fallback: String(localized: "review_error_generic", defaultValue: "Couldn't send your review. Please try again.")))
        }
    }

    // MARK: - Verifications

    func verifyToilet(toiletId: String) async -> ActionResult {
        await verify(
            id: toiletId,
            fallback: String(localized: "verify_error_generic", defaultValue: "Couldn't verify this toilet. Please try again."))
    }

    private func verify(id: String, fallback: String) async -> ActionResult {
        do {
            try await api.verifyToilet(toiletId: id)
            refreshAfterContribution(map: false)
            return .done
        } catch {
            return .failed(failureMessage(for: error, fallback: fallback))
        }
    }

    // MARK: - Place feedback (water, baby changing)

    /// Feedback on a drinking-water or baby-changing place. They go through the existing
    /// id-based calls, so no new endpoint: "works" is a verification (`POST /verifications`,
    /// signed in and within 100 m, as for a toilet), "closed" and "broken" are reports
    /// (`POST /reports` with that reason, signed in).
    enum PlaceFeedback: String {
        case works
        case closed
        case broken
    }

    func sendPlaceFeedback(_ feedback: PlaceFeedback, placeID: String) async -> ActionResult {
        let fallback = String(
            localized: "place_feedback_error_generic", defaultValue: "Couldn't send your feedback. Please try again.")
        switch feedback {
        case .works:
            return await verify(id: placeID, fallback: fallback)
        case .closed, .broken:
            return await reportPlace(id: placeID, reason: feedback.rawValue, fallback: fallback)
        }
    }

    /// A report of a place that is not abuse: unlike `report(toiletId:reason:)` it does not
    /// block the place on this device. The Worker hides a place once three people report it.
    private func reportPlace(id: String, reason: String, fallback: String) async -> ActionResult {
        do {
            try await api.reportToilet(id: id, reason: reason)
            return .done
        } catch {
            return .failed(failureMessage(for: error, fallback: fallback))
        }
    }

    func fetchVerificationStatus(toiletId: String) async -> VerificationStatusDTO? {
        do {
            return try await api.fetchVerificationStatus(toiletId: toiletId)
        } catch {
            return nil
        }
    }

    func updateToilet(_ toilet: Toilet) async -> ActionResult {
        do {
            let dto = ToiletDTO(model: toilet)
            let updated = try await api.updateToilet(id: toilet.id, dto: dto)
            let domain = updated.toDomain()
            if let idx = toilets.firstIndex(where: { $0.id == toilet.id }) {
                toilets[idx] = domain
            }
            upsertMapPin(domain)
            rebuildOwnToilets()
            // Invalidate cache to be safe
            lastGlobalFetchTime = nil
            return .done
        } catch {
            return .failed(failureMessage(
                for: error,
                fallback: String(localized: "edit_error_generic", defaultValue: "Couldn't send your edit. Please try again.")))
        }
    }

    // MARK: - Persistence Helpers

    private func saveSession(_ session: AppSession) {
        _ = KeychainService.save(session, forKey: Self.keychainSessionKey)
    }

    /// The signed-in person's record changed (a new name): the stored session gets it too, or the
    /// next launch restores the old one.
    private func applyUpdatedUser(_ user: AppUser) {
        // A sign-out or another account since the request began: nothing to bring back.
        guard var session = currentSession, session.user.id == user.id else { return }
        currentUser = user
        session.user = user
        currentSession = session
        saveSession(session)
    }

    /// Google's own sign-in, kept by its SDK in the Keychain apart from the WayLoo session.
    /// Signing out forgets it on this phone; deleting the account also withdraws the grant.
    private func endGoogleSession(revokingAccess: Bool) {
        if revokingAccess {
            GIDSignIn.sharedInstance.disconnect { _ in }
        } else {
            GIDSignIn.sharedInstance.signOut()
        }
    }

    private func clearSession() {
        KeychainService.delete(key: Self.keychainSessionKey)
        // Also clean up legacy UserDefaults entry if still present. It can only be a production
        // session, so a DEBUG launch on another backend leaves it for the production one.
        #if DEBUG
        if BackendEnvironment.sessionScope.isEmpty {
            UserDefaults.standard.removeObject(forKey: Self.sessionKey)
        }
        #else
        UserDefaults.standard.removeObject(forKey: Self.sessionKey)
        #endif
        signInMethod = nil
        UserDefaults.standard.removeObject(forKey: Self.signInMethodKey)
    }

    /// A session now exists: remembers how it was made, and drops the "account deleted" line a
    /// guest screen of an earlier visit may still hold.
    private func startedSession(via method: SignInMethod) {
        signInMethod = method
        UserDefaults.standard.set(method.rawValue, forKey: Self.signInMethodKey)
        accountDeletedNotice = false
    }

    private func loadPersistedSession() {
        // One-time migration: move session from UserDefaults → Keychain
        migrateSessionToKeychainIfNeeded()

        guard let session = KeychainService.load(AppSession.self, forKey: Self.keychainSessionKey)
        else {
            return
        }
        self.currentSession = session
        self.currentUser = session.user
        self.signInMethod = UserDefaults.standard.string(forKey: Self.signInMethodKey)
            .flatMap(SignInMethod.init(rawValue:))
        self.api.updateSession(session)
    }

    /// Migrates the persisted session from UserDefaults to Keychain exactly once.
    /// After migration the old UserDefaults entry is removed.
    private func migrateSessionToKeychainIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: Self.sessionMigratedKey) else { return }
        // Mark as migrated immediately to avoid repeated attempts
        UserDefaults.standard.set(true, forKey: Self.sessionMigratedKey)

        guard let data = UserDefaults.standard.data(forKey: Self.sessionKey),
              let session = try? JSONDecoder().decode(AppSession.self, from: data)
        else {
            return
        }
        // To the production entry, not the scoped one: the legacy session predates the switch, so
        // on a DEBUG launch against staging this must not hand a production JWT to the staging
        // Worker. The launch that runs against production picks it up from there.
        _ = KeychainService.save(session, forKey: Self.releaseKeychainSessionKey)
        UserDefaults.standard.removeObject(forKey: Self.sessionKey)
    }
}
