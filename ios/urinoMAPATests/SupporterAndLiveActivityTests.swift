import Testing
import ActivityKit
import Foundation
import RevenueCat
@testable import LooCation

@MainActor
struct SupporterManagerTests {
    @Test func tierIsTheHighestOwnedProduct() {
        let coffee = SupporterTier.coffee.productIdentifier
        let lunch = SupporterTier.lunch.productIdentifier
        let champion = SupporterTier.champion.productIdentifier
        #expect(SupporterManager.tier(forPurchased: []) == nil)
        #expect(SupporterManager.tier(forPurchased: ["com.example.other"]) == nil)
        #expect(SupporterManager.tier(forPurchased: [coffee]) == .coffee)
        #expect(SupporterManager.tier(forPurchased: [coffee, lunch]) == .lunch)
        #expect(SupporterManager.tier(forPurchased: [champion, coffee, "com.example.other"]) == .champion)
    }

    @Test func logsInOnlyWhenASignedInUserDiffersFromTheRevenueCatUser() {
        let anonymous = "$RCAnonymousID:0123456789abcdef"
        // Restored session after a reinstall: signed in, RevenueCat still anonymous.
        #expect(SupporterManager.needsLogIn(as: "user-1", currentAppUserID: anonymous))
        #expect(SupporterManager.needsLogIn(as: "user-2", currentAppUserID: "user-1"))
        // Already the same customer: no network call.
        #expect(!SupporterManager.needsLogIn(as: "user-1", currentAppUserID: "user-1"))
        // Guests keep the anonymous customer.
        #expect(!SupporterManager.needsLogIn(as: nil, currentAppUserID: anonymous))
        #expect(!SupporterManager.needsLogIn(as: "", currentAppUserID: anonymous))
    }

    @Test func onlyAUserCancelIsTreatedAsACancellation() {
        #expect(SupporterManager.isCancellation(ErrorCode.purchaseCancelledError))
        let bridged = NSError(domain: ErrorCode.errorDomain,
                              code: ErrorCode.purchaseCancelledError.rawValue)
        #expect(SupporterManager.isCancellation(bridged))
        #expect(!SupporterManager.isCancellation(ErrorCode.networkError))
        #expect(!SupporterManager.isCancellation(NSError(domain: ErrorCode.errorDomain,
                                                         code: ErrorCode.networkError.rawValue)))
        // Same numeric code in another domain is not RevenueCat's cancel.
        #expect(!SupporterManager.isCancellation(NSError(domain: NSURLErrorDomain,
                                                         code: ErrorCode.purchaseCancelledError.rawValue)))
        #expect(!SupporterManager.isCancellation(URLError(.cancelled)))
    }

    @Test func failuresAreToldApartByRevenueCatCode() {
        #expect(SupporterManager.failure(for: ErrorCode.paymentPendingError) == .pending)
        #expect(SupporterManager.failure(for: ErrorCode.purchaseCancelledError) == .cancelled)
        #expect(SupporterManager.failure(for: ErrorCode.purchaseNotAllowedError) == .notAllowed)
        #expect(SupporterManager.failure(for: ErrorCode.networkError) == .offline)
        #expect(SupporterManager.failure(for: ErrorCode.offlineConnectionError) == .offline)
        #expect(SupporterManager.failure(for: URLError(.notConnectedToInternet)) == .offline)
        #expect(SupporterManager.failure(for: ErrorCode.storeProblemError) == .failed)
        #expect(SupporterManager.failure(for: ErrorCode.unknownError) == .failed)
        // Bridged to NSError, as RevenueCat's own completion handlers deliver them.
        #expect(SupporterManager.failure(for: NSError(domain: ErrorCode.errorDomain,
                                                      code: ErrorCode.paymentPendingError.rawValue)) == .pending)
        // The same number in another domain is not RevenueCat's.
        #expect(SupporterManager.failure(for: NSError(domain: NSURLErrorDomain,
                                                      code: ErrorCode.paymentPendingError.rawValue)) == .failed)
        #expect(SupporterManager.isAlreadyPurchased(ErrorCode.productAlreadyPurchasedError))
        #expect(!SupporterManager.isAlreadyPurchased(ErrorCode.networkError))
    }

    @Test func pendingAndCancelledAreNotErrorsAndEveryOtherFailureHasASentence() {
        let all: [TipFailure] = [.pending, .offline, .notAllowed, .cancelled, .accountUnverified, .unavailable, .failed]
        #expect(!TipFailure.pending.isError)
        #expect(!TipFailure.cancelled.isError)
        #expect(TipFailure.offline.isError)
        #expect(TipFailure.failed.isError)
        for failure in all {
            // Only a dismissed payment sheet is silent.
            #expect((failure.message() == nil) == (failure == .cancelled))
            #expect((TipNotice(failure: failure) == nil) == (failure == .cancelled))
        }
        // Ask to Buy is a neutral wait, not a failure (design review V39).
        #expect(TipNotice(failure: .pending)?.kind == .pending)
        #expect(TipNotice(failure: .failed)?.kind == .failure)
        // A restore that fails does not talk about a tip.
        #expect(TipFailure.failed.message(restoring: true) != TipFailure.failed.message())
    }
}

@Suite(.serialized) @MainActor
struct NavigationLiveActivityTests {
    private typealias Navigation = Activity<NavigationActivityAttributes>

    @Test func staleDateIsTwoMinutesAheadAndHeartbeatBeatsIt() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(NavigationLiveActivityManager.staleDate(from: now) == now.addingTimeInterval(120))
        // The heartbeat has to re-send before the activity would turn stale.
        #expect(NavigationLiveActivityManager.heartbeatInterval < NavigationLiveActivityManager.staleInterval)
        let live = NavigationLiveActivityManager.staleDate()
        #expect(abs(live.timeIntervalSinceNow - NavigationLiveActivityManager.staleInterval) < 5)
    }

    private func toilet(named name: String = "Fixture") throws -> Toilet {
        let json: [String: Any] = [
            "id": "live-activity-fixture", "name": name, "type": "public", "rating": 4,
            "lat": 50.0, "lng": 14.0, "created_at": "2026-10-08T00:00:00Z", "created_by": "system",
        ]
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ToiletDTO.self, from: JSONSerialization.data(withJSONObject: json)).toDomain()
    }

    private func requestActivity(name: String) throws -> Navigation {
        let attributes = NavigationActivityAttributes(
            destinationName: name, destinationAddress: "", destinationEmoji: "🚻", initialDistanceMeters: 100)
        let state = NavigationActivityAttributes.ContentState(
            distanceMeters: 100, currentInstruction: "Test", maneuverSymbolName: "arrow.up", hasArrived: false)
        return try Activity.request(
            attributes: attributes,
            content: ActivityContent(state: state, staleDate: nil),
            pushType: nil
        )
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<100 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Needs a simulator that allows Live Activities; skipped where the system refuses them.
    @Test(.enabled(if: ActivityAuthorizationInfo().areActivitiesEnabled))
    func launchCleanupEndsGhostsButSparesTheRunningNavigation() async throws {
        let manager = NavigationLiveActivityManager.shared
        // Leftovers from a terminated run: nothing in this process owns them.
        let ghost = try requestActivity(name: "ghost")
        defer { Task { await ghost.end(nil, dismissalPolicy: .immediate) } }

        await manager.endOrphanedActivities()
        await waitUntil { ghost.activityState != .active }
        #expect(ghost.activityState != .active)

        // A second scene starting up must not end the navigation this process is running.
        manager.startNavigation(to: try toilet(), initialDistance: 500, step: nil)
        try #require(manager.isActive)
        let secondGhost = try requestActivity(name: "second ghost")
        defer { Task { await secondGhost.end(nil, dismissalPolicy: .immediate) } }

        await manager.endOrphanedActivities()
        await waitUntil { secondGhost.activityState != .active }
        #expect(secondGhost.activityState != .active)
        #expect(Navigation.activities.filter { $0.activityState == .active }.count == 1)

        manager.stopNavigation()
        await waitUntil { Navigation.activities.allSatisfy { $0.activityState != .active } }
    }

    private func activity(named name: String) -> Navigation? {
        Navigation.activities.first { $0.attributes.destinationName == name }
    }

    /// Design review S18: the arrival card lingers, Done takes it down at once although the manager
    /// no longer holds a running activity, and so does the next walk.
    @Test(.enabled(if: ActivityAuthorizationInfo().areActivitiesEnabled))
    func theArrivalCardStaysUntilDoneAndDoneTakesItDownAtOnce() async throws {
        let manager = NavigationLiveActivityManager.shared
        manager.startNavigation(to: try toilet(named: "arrival-done"), initialDistance: 300, step: nil)
        try #require(manager.isActive)
        let card = try #require(activity(named: "arrival-done"))

        manager.finishNavigation()
        // Over, and no longer the running walk, but not gone: it lingers on the Lock Screen.
        #expect(!manager.isActive)
        await waitUntil { card.activityState == .ended }
        #expect(card.activityState == .ended)
        #expect(card.content.state.hasArrived)

        manager.stopNavigation()
        await waitUntil { card.activityState == .dismissed }
        #expect(card.activityState == .dismissed)
    }

    @Test(.enabled(if: ActivityAuthorizationInfo().areActivitiesEnabled))
    func theNextWalkTakesTheArrivalCardDown() async throws {
        let manager = NavigationLiveActivityManager.shared
        manager.startNavigation(to: try toilet(named: "arrival-first"), initialDistance: 300, step: nil)
        let first = try #require(activity(named: "arrival-first"))
        manager.finishNavigation()
        await waitUntil { first.activityState == .ended }
        #expect(first.activityState == .ended)

        manager.startNavigation(to: try toilet(named: "arrival-next"), initialDistance: 300, step: nil)
        defer { manager.stopNavigation() }
        await waitUntil { first.activityState == .dismissed }
        #expect(first.activityState == .dismissed)
        #expect(manager.isActive)
    }
}
