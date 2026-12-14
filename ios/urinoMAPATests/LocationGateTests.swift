import Testing
import Combine
import CoreLocation
import Foundation
@testable import LooCation

// The shared "location is not available" handler of Nearest, My location and Navigate
// (design review V23): which state asks, which waits, which explains, and that a waiting
// action runs once, with the first fix, or not at all.

/// A location manager that answers as the real one does: each change is published before it
/// is stored (`@Published` publishes in `willSet`), so the gate must not read the changed half
/// of the pair back from it.
@MainActor
private final class FakeLocation: LocationSource {
    private let statusSubject = PassthroughSubject<CLAuthorizationStatus, Never>()
    private let fixSubject = PassthroughSubject<CLLocation, Never>()
    private(set) var authorizationStatus: CLAuthorizationStatus
    var accuracyAuthorization: CLAccuracyAuthorization = .fullAccuracy
    private(set) var lastLocation: CLLocation?
    private(set) var permissionRequests = 0
    private(set) var locationRequests = 0

    var authorizationUpdates: AnyPublisher<CLAuthorizationStatus, Never> {
        statusSubject.prepend(authorizationStatus).eraseToAnyPublisher()
    }
    var locationUpdates: AnyPublisher<CLLocation, Never> { fixSubject.eraseToAnyPublisher() }

    init(status: CLAuthorizationStatus, fix: CLLocation? = nil) {
        authorizationStatus = status
        lastLocation = fix
    }

    func requestPermission() { permissionRequests += 1 }
    func requestFreshLocation() { locationRequests += 1 }

    func answerPrompt(_ status: CLAuthorizationStatus) {
        statusSubject.send(status)
        authorizationStatus = status
    }

    func deliver(_ fix: CLLocation) {
        fixSubject.send(fix)
        lastLocation = fix
    }
}

/// A fix taken `age` seconds ago, `accuracy` metres wide. Each test makes its own: the gate ages
/// fixes by the real clock, so one shared fixture would go stale on a long or repeated run.
private func fix(age: TimeInterval, accuracy: CLLocationAccuracy = 20, latitude: Double = 50.088) -> CLLocation {
    CLLocation(
        coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: 14.42), altitude: 0,
        horizontalAccuracy: accuracy, verticalAccuracy: -1, timestamp: Date(timeIntervalSinceNow: -age))
}

private func sleep(_ milliseconds: Int) async throws {
    try await Task.sleep(for: .milliseconds(milliseconds))
}

@Suite struct LocationReadinessTests {
    @Test func theAuthorizationStatusDecidesWhatToDo() {
        #expect(LocationReadiness(status: .authorizedWhenInUse, hasFix: true) == .ready)
        #expect(LocationReadiness(status: .authorizedAlways, hasFix: true) == .ready)
        #expect(LocationReadiness(status: .authorizedWhenInUse, hasFix: false) == .waitingForFix)
        #expect(LocationReadiness(status: .notDetermined, hasFix: false) == .needsPermission)
        #expect(LocationReadiness(status: .denied, hasFix: false) == .blocked)
        #expect(LocationReadiness(status: .restricted, hasFix: false) == .blocked)
        // An old fix does not make a denied app allowed.
        #expect(LocationReadiness(status: .denied, hasFix: true) == .blocked)
    }
}

@Suite struct FixQualityTests {
    private let now = Date()

    private func quality(age: TimeInterval, accuracy: CLLocationAccuracy, precise: Bool = true) -> FixQuality {
        let fix = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 50, longitude: 14), altitude: 0,
            horizontalAccuracy: accuracy, verticalAccuracy: -1, timestamp: now.addingTimeInterval(-age))
        return FixQuality(fix, precise: precise, now: now)
    }

    @Test func aRecentNarrowFixIsCurrent() {
        #expect(quality(age: 0, accuracy: 5) == .current)
        #expect(quality(age: 59, accuracy: 200) == .current)
    }

    @Test func anOlderOrWiderFixIsOnlyAFallback() {
        #expect(quality(age: 61, accuracy: 10) == .fallback)
        #expect(quality(age: 5, accuracy: 201) == .fallback)
        #expect(quality(age: 9 * 60, accuracy: 3000) == .fallback)
    }

    @Test func aFixFromHoursAgoOrWithoutAPositionIsNeverUsed() {
        #expect(quality(age: 10 * 60 + 1, accuracy: 10) == .unusable)
        #expect(quality(age: 3 * 3600, accuracy: 10) == .unusable)
        #expect(quality(age: 0, accuracy: -1) == .unusable)
    }

    /// With Precise Location off every fix is kilometres wide, and arrives seldom.
    @Test func approximateLocationIsJudgedByAgeAlone() {
        #expect(quality(age: 20 * 60, accuracy: 3000, precise: false) == .current)
        #expect(quality(age: 31 * 60, accuracy: 3000, precise: false) == .unusable)
    }
}

@Suite(.serialized) @MainActor
struct LocationGateTests {
    @Test func withAFixTheActionRunsAtOnceAndNothingIsAsked() {
        let somewhere = fix(age: 0)
        let source = FakeLocation(status: .authorizedWhenInUse, fix: somewhere)
        let gate = LocationGate(source: source)
        var received: [CLLocation] = []
        gate.perform(.navigate) { received.append($0) }
        #expect(received == [somewhere])
        #expect(gate.waiting == nil && !gate.isShowingNotice)
        #expect(source.permissionRequests == 0 && source.locationRequests == 0)
    }

    @Test func deniedOrRestrictedRunsNothingAndExplainsWithTheSettingsNotice() {
        for status in [CLAuthorizationStatus.denied, .restricted] {
            let source = FakeLocation(status: status)
            let gate = LocationGate(source: source)
            var ran = false
            gate.perform(.nearest) { _ in ran = true }
            #expect(!ran)
            #expect(gate.isShowingNotice)
            #expect(gate.notice == .settings(.nearest))
            #expect(gate.waiting == nil)
            #expect(source.permissionRequests == 0, "the system prompt cannot be shown again")
        }
    }

    @Test func theNoticeNamesWhatWasAskedFor() {
        let gate = LocationGate(source: FakeLocation(status: .denied))
        gate.perform(.navigate) { _ in }
        #expect(gate.notice == .settings(.navigate))
        gate.isShowingNotice = false
        gate.perform(.myLocation) { _ in }
        #expect(gate.notice == .settings(.myLocation))
        #expect(gate.isShowingNotice)
    }

    @Test func notAskedYetShowsThePromptAndRunsTheActionOnceWithTheFirstFix() {
        let somewhere = fix(age: 0)
        let source = FakeLocation(status: .notDetermined)
        let gate = LocationGate(source: source)
        var received: [CLLocation] = []
        gate.perform(.nearest) { received.append($0) }
        #expect(source.permissionRequests == 1)
        #expect(gate.waiting == .nearest)
        #expect(received.isEmpty)

        source.answerPrompt(.authorizedWhenInUse)
        #expect(received.isEmpty && gate.waiting == .nearest, "allowed, but there is no fix yet")

        source.deliver(somewhere)
        #expect(received == [somewhere])
        #expect(gate.waiting == nil)

        // A later fix is not the action's business any more.
        source.deliver(CLLocation(latitude: 50.1, longitude: 14.5))
        #expect(received.count == 1)
    }

    @Test func sayingNoToThePromptDropsTheActionWithoutNaggingOnTop() {
        let somewhere = fix(age: 0)
        let source = FakeLocation(status: .notDetermined)
        let gate = LocationGate(source: source)
        var ran = false
        gate.perform(.navigate) { _ in ran = true }
        source.answerPrompt(.denied)
        #expect(gate.waiting == nil)
        #expect(!gate.isShowingNotice, "they just said no; the next tap explains")
        source.answerPrompt(.authorizedWhenInUse)
        source.deliver(somewhere)
        #expect(!ran, "a dropped action never runs later")

        // The next tap, now denied, explains.
        let denied = LocationGate(source: FakeLocation(status: .denied))
        denied.perform(.navigate) { _ in }
        #expect(denied.isShowingNotice)
    }

    @Test func allowedWithoutAFixWaitsForTheFirstOne() {
        let somewhere = fix(age: 0)
        let source = FakeLocation(status: .authorizedWhenInUse)
        let gate = LocationGate(source: source)
        var received: [CLLocation] = []
        gate.perform(.navigate) { received.append($0) }
        #expect(source.locationRequests == 1 && source.permissionRequests == 0)
        #expect(gate.waiting == .navigate)
        source.deliver(somewhere)
        #expect(received == [somewhere] && gate.waiting == nil)
    }

    @Test func noFixInTimeGivesUpWithTheNoFixNotice() async throws {
        let somewhere = fix(age: 0)
        let source = FakeLocation(status: .authorizedWhenInUse)
        let gate = LocationGate(source: source, fixTimeout: .milliseconds(40))
        var ran = false
        gate.perform(.nearest) { _ in ran = true }
        try await sleep(200)
        #expect(gate.waiting == nil)
        #expect(gate.isShowingNotice && gate.notice == .noFix)
        source.deliver(somewhere)
        #expect(!ran)
    }

    @Test func theTimeoutStartsOnlyOnceThePromptIsAnswered() async throws {
        let somewhere = fix(age: 0)
        let source = FakeLocation(status: .notDetermined)
        let gate = LocationGate(source: source, fixTimeout: .milliseconds(80))
        var received: [CLLocation] = []
        gate.perform(.nearest) { received.append($0) }
        // A person takes their time over the prompt.
        try await sleep(250)
        #expect(gate.waiting == .nearest && !gate.isShowingNotice)
        source.answerPrompt(.authorizedWhenInUse)
        source.deliver(somewhere)
        #expect(received == [somewhere])
        try await sleep(200)
        #expect(!gate.isShowingNotice, "a fix that arrived cancelled the timeout")
    }

    // The system prompt can end without an answer (the app is sent to the background over it).
    // The gate cannot see that; it sees the app become active again with nothing decided.

    @Test func aPromptThatEndedWithoutAnAnswerDropsTheActionOnceTheAppIsActiveAgain() async throws {
        let somewhere = fix(age: 0)
        let source = FakeLocation(status: .notDetermined)
        let activations = PassthroughSubject<Void, Never>()
        let gate = LocationGate(source: source, permissionGrace: .milliseconds(40), activations: activations.eraseToAnyPublisher())
        var ran = false
        gate.perform(.nearest) { _ in ran = true }
        #expect(gate.waiting == .nearest)

        activations.send()
        try await sleep(200)
        #expect(gate.waiting == nil, "the button must not stay on Searching…")
        #expect(!gate.isShowingNotice, "nobody said no, so nothing is explained")

        // The answer that comes later finds nothing to run.
        source.answerPrompt(.authorizedWhenInUse)
        source.deliver(somewhere)
        #expect(!ran)
    }

    @Test func anAnswerThatArrivesJustAfterTheAppIsActiveIsNotMistakenForNoAnswer() async throws {
        let somewhere = fix(age: 0)
        let source = FakeLocation(status: .notDetermined)
        let activations = PassthroughSubject<Void, Never>()
        let gate = LocationGate(source: source, permissionGrace: .milliseconds(80), activations: activations.eraseToAnyPublisher())
        var received: [CLLocation] = []
        gate.perform(.nearest) { received.append($0) }

        // Active again first, then the manager reports the answer a moment later.
        activations.send()
        source.answerPrompt(.authorizedWhenInUse)
        try await sleep(250)
        #expect(gate.waiting == .nearest, "allowed: still waiting for the first fix")
        source.deliver(somewhere)
        #expect(received == [somewhere])
    }

    @Test func becomingActiveWithNothingWaitingChangesNothing() async throws {
        let source = FakeLocation(status: .notDetermined)
        let activations = PassthroughSubject<Void, Never>()
        let gate = LocationGate(source: source, permissionGrace: .milliseconds(20), activations: activations.eraseToAnyPublisher())
        activations.send()
        try await sleep(100)
        #expect(gate.waiting == nil && !gate.isShowingNotice)
    }

    @Test func theNewestTapReplacesTheWaitingAction() {
        let somewhere = fix(age: 0)
        let source = FakeLocation(status: .authorizedWhenInUse)
        let gate = LocationGate(source: source)
        var log: [String] = []
        gate.perform(.nearest) { _ in log.append("nearest") }
        gate.perform(.myLocation) { _ in log.append("my location") }
        #expect(gate.waiting == .myLocation)
        source.deliver(somewhere)
        #expect(log == ["my location"])
    }

    // H1 of the 2026-10-28 UI review: the last fix can be hours old or kilometres wide.

    @Test func anOldFixIsNotActedOnAtOnceButAFreshOneIsAskedFor() {
        let morning = fix(age: 3 * 3600)
        let source = FakeLocation(status: .authorizedWhenInUse, fix: morning)
        let gate = LocationGate(source: source)
        var received: [CLLocation] = []
        gate.perform(.nearest) { received.append($0) }
        #expect(received.isEmpty)
        #expect(gate.waiting == .nearest && source.locationRequests == 1)

        let now = fix(age: 0, latitude: 50.1)
        source.deliver(now)
        #expect(received == [now] && gate.waiting == nil)
    }

    @Test func aWideFixWaitsForANarrowerOne() {
        let source = FakeLocation(status: .authorizedWhenInUse, fix: fix(age: 0, accuracy: 1500))
        let gate = LocationGate(source: source)
        var received: [CLLocation] = []
        gate.perform(.navigate) { received.append($0) }
        source.deliver(fix(age: 0, accuracy: 900))
        #expect(received.isEmpty, "still too wide")
        let narrow = fix(age: 0, accuracy: 30)
        source.deliver(narrow)
        #expect(received == [narrow])
    }

    @Test func anOldCachedFirstEventDoesNotEndTheWait() {
        let source = FakeLocation(status: .notDetermined)
        let gate = LocationGate(source: source)
        var received: [CLLocation] = []
        gate.perform(.nearest) { received.append($0) }
        source.answerPrompt(.authorizedWhenInUse)
        #expect(source.locationRequests == 1, "allowed: a fix taken now is asked for")
        source.deliver(fix(age: 3600))
        #expect(received.isEmpty)
        let now = fix(age: 0)
        source.deliver(now)
        #expect(received == [now])
    }

    @Test func withPreciseLocationOffAWideRecentFixIsUsedAtOnce() {
        let approximate = fix(age: 5 * 60, accuracy: 3000)
        let source = FakeLocation(status: .authorizedWhenInUse, fix: approximate)
        source.accuracyAuthorization = .reducedAccuracy
        let gate = LocationGate(source: source)
        var received: [CLLocation] = []
        gate.perform(.nearest) { received.append($0) }
        #expect(received == [approximate] && source.locationRequests == 0)
    }

    @Test func aRecentFixIsUsedWhenNoCurrentOneComesInTime() async throws {
        let recent = fix(age: 3 * 60)
        let source = FakeLocation(status: .authorizedWhenInUse, fix: recent)
        let gate = LocationGate(source: source, fixTimeout: .seconds(30), fallbackWait: .milliseconds(40))
        var received: [CLLocation] = []
        gate.perform(.nearest) { received.append($0) }
        #expect(received.isEmpty)
        try await sleep(200)
        #expect(received == [recent], "after the short wait, not the long one")
        #expect(gate.waiting == nil && !gate.isShowingNotice)
    }

    @Test func anHoursOldFixIsNeverUsedEvenAfterTheWait() async throws {
        let source = FakeLocation(status: .authorizedWhenInUse, fix: fix(age: 3 * 3600))
        let gate = LocationGate(source: source, fixTimeout: .milliseconds(40), fallbackWait: .milliseconds(10))
        var ran = false
        gate.perform(.navigate) { _ in ran = true }
        try await sleep(200)
        #expect(!ran)
        #expect(gate.isShowingNotice && gate.notice == .noFix)
    }

    @Test func anActionThatDoesNotUseThePositionTakesAnyFix() {
        let morning = fix(age: 3 * 3600)
        let source = FakeLocation(status: .authorizedWhenInUse, fix: morning)
        let gate = LocationGate(source: source)
        var received: [CLLocation] = []
        gate.perform(.myLocation, needsCurrentFix: false) { received.append($0) }
        #expect(received == [morning] && source.locationRequests == 0)
    }

    /// The manager stops in the background, so the wait does not run out there; back in the app
    /// a fix is asked for again and the wait starts over.
    @Test func theWaitDoesNotRunOutInTheBackground() async throws {
        let recent = fix(age: 3 * 60)
        let source = FakeLocation(status: .authorizedWhenInUse, fix: recent)
        let activations = PassthroughSubject<Void, Never>()
        let backgroundings = PassthroughSubject<Void, Never>()
        let gate = LocationGate(
            source: source, fallbackWait: .milliseconds(40),
            activations: activations.eraseToAnyPublisher(), backgroundings: backgroundings.eraseToAnyPublisher())
        var received: [CLLocation] = []
        gate.perform(.nearest) { received.append($0) }
        backgroundings.send()
        try await sleep(200)
        #expect(received.isEmpty && gate.waiting == .nearest)

        activations.send()
        #expect(source.locationRequests == 2)
        let now = fix(age: 0)
        source.deliver(now)
        #expect(received == [now])
    }

    @Test func cancellingDropsTheActionAndItsTimeout() async throws {
        let somewhere = fix(age: 0)
        let source = FakeLocation(status: .authorizedWhenInUse)
        let gate = LocationGate(source: source, fixTimeout: .milliseconds(40))
        var ran = false
        gate.perform(.navigate) { _ in ran = true }
        gate.cancel()
        #expect(gate.waiting == nil)
        try await sleep(150)
        #expect(!gate.isShowingNotice)
        source.deliver(somewhere)
        #expect(!ran)
    }
}
