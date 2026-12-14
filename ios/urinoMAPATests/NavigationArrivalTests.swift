import Foundation
import Testing
@testable import LooCation

// The Live Activity after the walk ends (design review S18): an arrival card. What it does on the
// Lock Screen (it lingers as `.ended` until Done, goes with the next walk) is tested against real
// activities in `NavigationLiveActivityTests`, which owns the shared manager: suites run in
// parallel, and two of them starting activities would see each other's.

@MainActor
struct NavigationArrivalTests {
    @Test func theArrivalCardSaysArrivedWithNoDistance() {
        let state = NavigationLiveActivityManager.arrivedState()
        #expect(state.hasArrived)
        #expect(state.distanceMeters == 0)
        #expect(state.maneuverSymbolName == "checkmark.circle.fill")
        #expect(!state.currentInstruction.isEmpty)
    }
}
