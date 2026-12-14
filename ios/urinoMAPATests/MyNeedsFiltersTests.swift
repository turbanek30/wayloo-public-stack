import Testing
import Foundation
@testable import LooCation

// Switching "Auto-filter map" off in My Needs takes the filters it set off the map again
// (design review V32), and only those.

@Suite @MainActor
struct MyNeedsFiltersTests {
    private func makeStore() -> DataStore {
        let store = DataStore(
            api: CloudflareService(session: URLSession(configuration: .ephemeral)),
            restorePersistedState: false)
        store.resetFilters()
        return store
    }

    private func profile(
        enabled: Bool, wheelchair: Bool = false, free: Bool = false, baby: Bool = false,
        changingPlaces: Bool = false, ostomy: Bool = false, sympathetic: Bool = false
    ) -> MyNeedsProfile {
        var needs = MyNeedsProfile()
        needs.isEnabled = enabled
        needs.consentGiven = true
        needs.needsWheelchair = wheelchair
        needs.needsFreeOnly = free
        needs.needsBabyChanging = baby
        needs.needsChangingPlaces = changingPlaces
        needs.needsOstomyFriendly = ostomy
        needs.needsSympathetic = sympathetic
        return needs
    }

    @Test func switchingItOffClearsTheFiltersItSet() {
        let store = makeStore()
        store.applyMyNeeds(profile(
            enabled: true, wheelchair: true, free: true, baby: true,
            changingPlaces: true, ostomy: true, sympathetic: true))
        #expect(store.filterWheelchairOnly && store.filterIsFreeOnly && store.filterBabyChangingOnly)
        #expect(store.filterChangingPlacesOnly && store.filterOstomyFriendlyOnly && store.filterSympatheticOnly)

        store.applyMyNeeds(profile(
            enabled: false, wheelchair: true, free: true, baby: true,
            changingPlaces: true, ostomy: true, sympathetic: true))
        #expect(!store.filterWheelchairOnly && !store.filterIsFreeOnly && !store.filterBabyChangingOnly)
        #expect(!store.filterChangingPlacesOnly && !store.filterOstomyFriendlyOnly && !store.filterSympatheticOnly)
    }

    @Test func aFilterThatNoNeedSetIsLeftAlone() {
        let store = makeStore()
        store.applyMyNeeds(profile(enabled: true, wheelchair: true))
        // Chosen by hand in the filter sheet while My Needs was on.
        store.filterBidetOnly = true
        store.filterEurokeyOnly = true
        store.filterMinimumRating = 4

        store.applyMyNeeds(profile(enabled: false, wheelchair: true))
        #expect(!store.filterWheelchairOnly)
        #expect(store.filterBidetOnly && store.filterEurokeyOnly && store.filterMinimumRating == 4)
    }

    @Test func aNeedSwitchedOffWhileEnabledIsAlreadyOffTheMap() {
        let store = makeStore()
        store.applyMyNeeds(profile(enabled: true, wheelchair: true, free: true))
        store.applyMyNeeds(profile(enabled: true, wheelchair: true))
        #expect(store.filterWheelchairOnly && !store.filterIsFreeOnly)
        store.applyMyNeeds(profile(enabled: false, wheelchair: true))
        #expect(!store.filterWheelchairOnly)
    }

    @Test func aProfileThatIsOffAndNeverAppliedTouchesNothing() {
        let store = makeStore()
        // Editing needs while the toggle is off posts the same notification.
        store.filterWheelchairOnly = true
        store.applyMyNeeds(profile(enabled: false, wheelchair: true))
        #expect(store.filterWheelchairOnly, "the person's own filter stays")
    }

    @Test func itClearsOnceAndALaterFilterByHandSurvivesFurtherEdits() {
        let store = makeStore()
        store.applyMyNeeds(profile(enabled: true, wheelchair: true))
        store.applyMyNeeds(profile(enabled: false, wheelchair: true))
        #expect(!store.filterWheelchairOnly)

        store.filterWheelchairOnly = true
        store.applyMyNeeds(profile(enabled: false, wheelchair: true))
        #expect(store.filterWheelchairOnly)
    }

    @Test func afterAResetTheFiltersAreTheirOwnAgain() {
        let store = makeStore()
        store.applyMyNeeds(profile(enabled: true, free: true))
        store.resetFilters()
        store.filterIsFreeOnly = true
        store.applyMyNeeds(profile(enabled: false, free: true))
        #expect(store.filterIsFreeOnly)
    }

    @Test func switchingItBackOnPutsThemBack() {
        let store = makeStore()
        store.applyMyNeeds(profile(enabled: true, baby: true))
        store.applyMyNeeds(profile(enabled: false, baby: true))
        #expect(!store.filterBabyChangingOnly)
        store.applyMyNeeds(profile(enabled: true, baby: true))
        #expect(store.filterBabyChangingOnly)
    }
}
