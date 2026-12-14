import Combine
import CoreLocation
import Foundation
import UIKit

/// What an action that needs the user's position can do right now.
nonisolated enum LocationReadiness: Equatable {
    /// Allowed, and a fix is in hand.
    case ready
    /// Allowed, but no fix has arrived yet (tracking just started, or no signal).
    case waitingForFix
    /// Never asked: the system prompt can still be shown.
    case needsPermission
    /// Denied, or restricted by Screen Time or a profile. Only Settings can change that.
    case blocked

    init(status: CLAuthorizationStatus, hasFix: Bool) {
        switch status {
        case .authorizedAlways, .authorizedWhenInUse:
            self = hasFix ? .ready : .waitingForFix
        case .notDetermined:
            self = .needsPermission
        default:
            self = .blocked
        }
    }
}

/// Whether a fix still says where the person is. The manager keeps its last fix for as long as
/// no new one comes: one from home in the morning on a phone that has hardly moved since (the
/// distance filter and the automatic pause deliver nothing new), or one kilometres wide.
/// Nearest, the shortcut and Navigate acting on it send the person to the wrong toilet.
nonisolated enum FixQuality: Equatable {
    /// Recent and precise enough to act on at once.
    case current
    /// Not good enough to act on at once, but better than nothing when no current fix comes in
    /// time.
    case fallback
    /// Too old, or without a valid position: never acted on.
    case unusable

    /// A minute: about 80 m on foot.
    static let currentAge: TimeInterval = 60
    /// Wider than this, Nearest can pick a toilet on the wrong side of a block.
    static let currentAccuracy: CLLocationAccuracy = 200
    /// Approximate location is kilometres wide anyway, and the system updates it far less often.
    static let approximateCurrentAge: TimeInterval = 30 * 60
    /// What the fallback may be at most.
    static let fallbackAge: TimeInterval = 10 * 60

    /// `precise` is false when the person turned Precise Location off for the app: every fix is
    /// then kilometres wide, and the width says nothing.
    init(_ fix: CLLocation, precise: Bool, now: Date) {
        guard fix.horizontalAccuracy >= 0 else {
            self = .unusable
            return
        }
        let age = now.timeIntervalSince(fix.timestamp)
        let currentAge = precise ? Self.currentAge : Self.approximateCurrentAge
        if age <= currentAge, !precise || fix.horizontalAccuracy <= Self.currentAccuracy {
            self = .current
        } else if age <= max(currentAge, Self.fallbackAge) {
            self = .fallback
        } else {
            self = .unusable
        }
    }
}

/// What `LocationGate` needs from the location manager. Tests stand in for it.
protocol LocationSource: AnyObject {
    var authorizationStatus: CLAuthorizationStatus { get }
    var accuracyAuthorization: CLAccuracyAuthorization { get }
    var lastLocation: CLLocation? { get }
    /// Emits the new value of each change (and the current one on subscribing).
    var authorizationUpdates: AnyPublisher<CLAuthorizationStatus, Never> { get }
    var locationUpdates: AnyPublisher<CLLocation, Never> { get }
    func requestPermission()
    /// A fix taken now, also for a person who stands still.
    func requestFreshLocation()
}

/// The one answer to "this needs your location and we don't have it": Nearest, My location
/// and Navigate all go through `perform`. With a current fix (`FixQuality`) it runs the action
/// at once. Otherwise:
///
/// - not asked yet: shows the system prompt and keeps the action until it is answered, then
///   runs it with the first current fix (or drops it when the answer is no: the person just
///   said so). A prompt that ends without an answer (the app was sent to the background over
///   it) drops the action once the app is active again, so the button does not stay on
///   "Searching…";
/// - denied or restricted: runs nothing and raises the Settings explanation (`notice`), so a
///   button never goes dead;
/// - allowed but no current fix: asks for one and keeps the action for it. When none comes in
///   time it runs with the old fix if that is a fallback (after `fallbackWait`), and otherwise
///   gives up with a notice (after `fixTimeout`), so waiting never lasts for ever.
///
/// One gate per screen holds at most one waiting action: the newest tap replaces the older.
final class LocationGate: ObservableObject {
    /// What was asked for. Picks the wording of the notice and which button shows progress.
    enum Purpose: Equatable {
        case nearest
        case myLocation
        case navigate
    }

    enum Notice: Equatable {
        /// Location is off for the app: explain, offer Settings.
        case settings(Purpose)
        /// Allowed, but no fix arrived in time.
        case noFix
    }

    /// Set while an action waits for the permission answer or the first fix.
    @Published private(set) var waiting: Purpose?
    /// The notice last raised; read it while `isShowingNotice`. Kept after dismissal so the
    /// alert's text does not change while it animates away.
    private(set) var notice: Notice = .noFix
    @Published var isShowingNotice = false

    /// An action waiting for a fix, and whether any fix will do.
    private struct Pending {
        let action: (CLLocation) -> Void
        let needsCurrentFix: Bool
    }

    private let source: LocationSource
    private let fixTimeout: Duration
    private let fallbackWait: Duration
    private let permissionGrace: Duration
    private let now: () -> Date
    private var pending: Pending?
    private var timeout: Task<Void, Never>?
    private var permissionCheck: Task<Void, Never>?
    private var subscriptions = Set<AnyCancellable>()
    /// The manager stops in the background, so a wait must not run out there.
    private var isInBackground = false

    /// `activations` emits each time the app becomes active, `backgroundings` each time it goes to
    /// the background, and `now` is the clock fixes are aged by; tests stand in for all three.
    init(
        source: LocationSource = LocationManager.shared,
        fixTimeout: Duration = .seconds(12),
        fallbackWait: Duration = .seconds(5),
        permissionGrace: Duration = .seconds(1),
        activations: AnyPublisher<Void, Never> = NotificationCenter.default
            .publisher(for: UIApplication.didBecomeActiveNotification)
            .map { _ in }
            .eraseToAnyPublisher(),
        backgroundings: AnyPublisher<Void, Never> = NotificationCenter.default
            .publisher(for: UIApplication.didEnterBackgroundNotification)
            .map { _ in }
            .eraseToAnyPublisher(),
        now: @escaping () -> Date = Date.init
    ) {
        self.source = source
        self.fixTimeout = fixTimeout
        self.fallbackWait = fallbackWait
        self.permissionGrace = permissionGrace
        self.now = now
        // `@Published` publishes before it stores, so the new value comes from the event and
        // only the other half of the pair is read from the source.
        source.authorizationUpdates
            .sink { [weak self] status in
                guard let self else { return }
                resume(status: status, fix: self.source.lastLocation)
            }
            .store(in: &subscriptions)
        source.locationUpdates
            .sink { [weak self] fix in
                guard let self else { return }
                resume(status: self.source.authorizationStatus, fix: fix)
            }
            .store(in: &subscriptions)
        activations
            .sink { [weak self] in
                guard let self else { return }
                let wasInBackground = isInBackground
                isInBackground = false
                recheckPermission()
                if wasInBackground { restartWait() }
            }
            .store(in: &subscriptions)
        backgroundings
            .sink { [weak self] in self?.isInBackground = true }
            .store(in: &subscriptions)
    }

    deinit {
        timeout?.cancel()
        permissionCheck?.cancel()
    }

    /// `needsCurrentFix: false` takes any fix at once, for an action that does not use where it
    /// is (the map's My Location button follows MapKit's own dot).
    func perform(_ purpose: Purpose, needsCurrentFix: Bool = true, action: @escaping (CLLocation) -> Void) {
        cancel()
        let request = Pending(action: action, needsCurrentFix: needsCurrentFix)
        let fix = source.lastLocation
        switch readiness(status: source.authorizationStatus, fix: fix, for: request) {
        case .ready:
            if let fix { action(fix) }
        case .waitingForFix:
            wait(purpose, request)
            armTimeout(fixWait(after: fix))
            source.requestFreshLocation()
        case .needsPermission:
            wait(purpose, request)
            source.requestPermission()
        case .blocked:
            show(.settings(purpose))
        }
    }

    /// Drops the waiting action, if any (the sheet closed, or the manager reported an error).
    func cancel() {
        pending = nil
        waiting = nil
        timeout?.cancel()
        timeout = nil
        permissionCheck?.cancel()
        permissionCheck = nil
    }

    private func wait(_ purpose: Purpose, _ request: Pending) {
        pending = request
        waiting = purpose
    }

    private func quality(of fix: CLLocation) -> FixQuality {
        FixQuality(fix, precise: source.accuracyAuthorization == .fullAccuracy, now: now())
    }

    /// `.ready` only with a fix the request can act on: a current one, or any for an action that
    /// does not need one.
    private func readiness(status: CLAuthorizationStatus, fix: CLLocation?, for request: Pending) -> LocationReadiness {
        let isUsable = fix.map { !request.needsCurrentFix || quality(of: $0) == .current } ?? false
        return LocationReadiness(status: status, hasFix: isUsable)
    }

    /// With an old fix to fall back on, the wait for a new one is short.
    private func fixWait(after fix: CLLocation?) -> Duration {
        fix.map { quality(of: $0) } == .fallback ? fallbackWait : fixTimeout
    }

    private func resume(status: CLAuthorizationStatus, fix: CLLocation?) {
        guard let request = pending else { return }
        switch readiness(status: status, fix: fix, for: request) {
        case .ready:
            cancel()
            if let fix { request.action(fix) }
        case .waitingForFix:
            // Allowed just now: a fix is on its way. A fix that is not current yet changes
            // nothing: the timeout already runs.
            if timeout == nil {
                armTimeout(fixTimeout)
                source.requestFreshLocation()
            }
        case .needsPermission:
            break
        case .blocked:
            // Said no to the prompt (or switched it off meanwhile): no nagging on top.
            cancel()
        }
    }

    /// The app is active again while an action still waits for an answer to the prompt. An
    /// answer reaches the source a moment after the app is active, so look again after a short
    /// grace; if it is still unanswered the prompt is gone, and so is the reason to wait.
    private func recheckPermission() {
        guard pending != nil, source.authorizationStatus == .notDetermined else { return }
        permissionCheck?.cancel()
        permissionCheck = Task { [weak self, permissionGrace] in
            try? await Task.sleep(for: permissionGrace)
            guard !Task.isCancelled, let self, pending != nil,
                  source.authorizationStatus == .notDetermined else { return }
            cancel()
        }
    }

    /// Back from the background while an action waits for a fix: none came meanwhile (the manager
    /// stops there), so one is asked for again and the wait counts from now.
    private func restartWait() {
        guard pending != nil, timeout != nil else { return }
        armTimeout(fixWait(after: source.lastLocation))
        source.requestFreshLocation()
    }

    /// After `wait`, the action runs with the last fix if that is still a fallback, and gives up
    /// with the notice otherwise.
    private func armTimeout(_ wait: Duration) {
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(for: wait)
            // In the background the action stays, for `restartWait` on the way back.
            guard !Task.isCancelled, let self, let request = pending, !isInBackground else { return }
            cancel()
            if let fix = source.lastLocation, quality(of: fix) != .unusable {
                request.action(fix)
            } else {
                show(.noFix)
            }
        }
    }

    private func show(_ notice: Notice) {
        self.notice = notice
        isShowingNotice = true
    }
}

extension LocationManager: LocationSource {
    var authorizationUpdates: AnyPublisher<CLAuthorizationStatus, Never> {
        $authorizationStatus.eraseToAnyPublisher()
    }

    var locationUpdates: AnyPublisher<CLLocation, Never> {
        $lastLocation.compactMap { $0 }.eraseToAnyPublisher()
    }

    /// For a button that should look off when only Settings can turn location on.
    var isBlocked: Bool {
        LocationReadiness(status: authorizationStatus, hasFix: false) == .blocked
    }
}
