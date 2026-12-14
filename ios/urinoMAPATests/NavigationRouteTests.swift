import Testing
import CoreLocation
import Foundation
@testable import LooCation

// Turn arrows read from the route's shape (design review V21), the remaining distance along the
// route (S49), rerouting without dropping the route (P1) and the Live Activity's stale dates (V30).

/// A point `east` and `north` metres from 50° N, 14° E: synthetic walks laid out in metres.
private func point(east: Double, north: Double) -> CLLocationCoordinate2D {
    let latitude = 50.0 + north / 111_320
    let longitude = 14.0 + east / (111_320 * cos(latitude * .pi / 180))
    return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
}

private func location(east: Double, north: Double) -> CLLocation {
    let coordinate = point(east: east, north: north)
    return CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
}

@MainActor
struct ManeuverTests {
    @Test func turnAngleThresholds() {
        #expect(Maneuver(turnAngle: 0) == .straight)
        #expect(Maneuver(turnAngle: -19) == .straight)
        #expect(Maneuver(turnAngle: 20) == .slightRight)
        #expect(Maneuver(turnAngle: -59) == .slightLeft)
        #expect(Maneuver(turnAngle: 60) == .right)
        #expect(Maneuver(turnAngle: -90) == .left)
        #expect(Maneuver(turnAngle: 134) == .right)
        #expect(Maneuver(turnAngle: -135) == .uTurnLeft)
        #expect(Maneuver(turnAngle: 170) == .uTurnRight)
    }

    @Test func turnAngleWrapsAroundNorth() {
        // Heading 350° then 10° is a 20° bend to the right, not 340° to the left.
        #expect(Maneuver.turnAngle(from: 350, to: 10) == 20)
        #expect(Maneuver.turnAngle(from: 10, to: 350) == -20)
        #expect(Maneuver.turnAngle(from: -90, to: 0) == 90)
        #expect(Maneuver.bearing(from: point(east: 0, north: 0), to: point(east: 0, north: 50)).magnitude < 0.5)
        #expect(abs(Maneuver.bearing(from: point(east: 0, north: 0), to: point(east: 50, north: 0)) - 90) < 0.5)
    }

    /// MapKit's shape of a walk: a single-point "Start on …" step, then steps whose instruction is
    /// the turn at their end.
    @Test func eachStepGetsTheTurnAtItsEnd() {
        let polylines: [[CLLocationCoordinate2D]] = [
            [point(east: 0, north: 0)],                                   // Start on …
            [point(east: 0, north: 0), point(east: 0, north: 100)],       // north, then right
            [point(east: 0, north: 100), point(east: 80, north: 100)],    // east, then left
            [point(east: 80, north: 100), point(east: 80, north: 200)],   // north, then bear right
            [point(east: 80, north: 200), point(east: 105, north: 243)],  // 30° right of north, then back
            [point(east: 105, north: 243), point(east: 79, north: 212)],  // 170° to the left: the end
        ]
        #expect(Maneuver.maneuvers(forStepPolylines: polylines)
            == [.depart, .right, .left, .slightRight, .uTurnLeft, .arrive])
    }

    @Test func aKerbKinkIsNotATurn() {
        // The last segment before the step's end jogs a metre to the east; the street goes on north.
        let polylines: [[CLLocationCoordinate2D]] = [
            [point(east: 0, north: 0), point(east: 0, north: 100), point(east: 1, north: 101)],
            [point(east: 1, north: 101), point(east: 1, north: 200)],
        ]
        #expect(Maneuver.maneuvers(forStepPolylines: polylines).first == .straight)
    }

    @Test func aShortStepIsNotBentByTheTurnAfterIt() {
        // 6 m east, then north: the right turn into the short step stays a right turn, though
        // 10 m ahead of it lies the next street.
        let polylines: [[CLLocationCoordinate2D]] = [
            [point(east: 0, north: 0), point(east: 0, north: 100)],
            [point(east: 0, north: 100), point(east: 6, north: 100)],
            [point(east: 6, north: 100), point(east: 6, north: 200)],
        ]
        #expect(Maneuver.maneuvers(forStepPolylines: polylines) == [.right, .left, .arrive])
    }

    @Test func oneSymbolTableForThePanelAndTheLiveActivity() {
        let step = NavigationStep(instruction: "Turn left", distance: 80, coordinate: point(east: 0, north: 0), maneuver: .left)
        #expect(NavigationLiveActivityManager.symbolName(for: step) == "arrow.turn.up.left")
        #expect(NavigationLiveActivityManager.symbolName(for: nil) == Maneuver.straight.symbolName)
        #expect(Maneuver.uTurnLeft.symbolName == "arrow.uturn.left")
        #expect(Maneuver.depart.symbolName == "figure.walk")
    }
}

@MainActor
private final class QueuedRoutes: RouteProviding {
    var requests: [CheckedContinuation<NavigationRoute, Error>] = []
    func route(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D, profile: NavigationProfile) async throws -> NavigationRoute {
        try await withCheckedThrowingContinuation { requests.append($0) }
    }
    func cancel() {}
    func waitFor(_ count: Int) async throws {
        for _ in 0..<500 {
            if requests.count >= count { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw NavigationError.invalidResponse
    }
}

@Suite(.serialized) @MainActor
struct NavigationProgressTests {
    let destination = point(east: 80, north: 200)

    /// North 100 m, east 80 m, north 100 m to the toilet.
    func route(firstInstruction: String = "Turn right onto Vodičkova") -> NavigationRoute {
        let a = point(east: 0, north: 0), b = point(east: 0, north: 100), c = point(east: 80, north: 100)
        return NavigationRoute(
            coordinates: [a, b, c, destination], totalDistance: 280, totalDuration: 200,
            steps: [
                NavigationStep(instruction: firstInstruction, distance: 100, coordinate: a, maneuver: .right),
                NavigationStep(instruction: "Turn left onto Jungmannova", distance: 80, coordinate: b, maneuver: .left),
                NavigationStep(instruction: "The destination is on your left", distance: 100, coordinate: c, maneuver: .arrive),
                NavigationStep(instruction: "You have arrived", distance: 0, coordinate: destination, maneuver: .arrive),
            ])
    }

    private func navigating(on route: NavigationRoute) async throws -> (NavigationService, QueuedRoutes) {
        let provider = QueuedRoutes()
        let service = NavigationService(provider: provider)
        let start = Task { await service.startNavigation(from: point(east: 0, north: 0), to: destination) }
        try await provider.waitFor(1)
        provider.requests[0].resume(returning: route)
        await start.value
        #expect(service.state == .navigating)
        return (service, provider)
    }

    @Test func remainingDistanceFollowsTheRoute() {
        let steps = route().steps
        #expect(NavigationService.remainingDistance(along: steps, from: 0, toNextStep: nil) == 280)
        #expect(NavigationService.remainingDistance(along: steps, from: 0, toNextStep: 40) == 220)
        #expect(NavigationService.remainingDistance(along: steps, from: 2, toNextStep: 30) == 30)
    }

    @Test func aFixMeasuresAlongTheRouteNotStraightToTheToilet() async throws {
        let (service, _) = try await navigating(on: route())
        #expect(service.remainingDistance == 280)

        // Halfway up the first street: 50 m to the corner, then 80 m and 100 m. The straight line
        // to the toilet would be about 170 m.
        await service.updateLocation(location(east: 0, north: 50))
        #expect(abs(service.remainingDistance - 230) < 1)
        #expect(abs(service.distanceToNextStep - 50) < 1)
        #expect(service.remainingDuration > 0 && service.remainingDuration < 200)

        // At the corner the step passes, and the distance is to the next corner at once.
        let before = service.instructionChange
        await service.updateLocation(location(east: 0, north: 95))
        #expect(service.currentStepIndex == 1)
        #expect(service.instructionChange == before + 1)
        #expect(abs(service.distanceToNextStep - 80) < 1)
        #expect(abs(service.remainingDistance - 180) < 1)
    }

    @Test func rerouteKeepsTheOldRouteUntilTheNewOneArrives() async throws {
        let first = route()
        let (service, provider) = try await navigating(on: first)
        let before = service.instructionChange

        // 100 m west of the route.
        let update = Task { await service.updateLocation(location(east: -100, north: 50)) }
        try await provider.waitFor(2)
        #expect(service.state == .navigating)
        #expect(service.isRerouting)
        #expect(service.currentRoute?.id == first.id)

        let second = route(firstInstruction: "Turn right onto Na Příkopě")
        provider.requests[1].resume(returning: second)
        await update.value
        #expect(service.state == .navigating)
        #expect(!service.isRerouting)
        #expect(service.currentRoute?.id == second.id)
        #expect(service.currentRoute?.isReroute == true)
        #expect(service.currentStepIndex == 0)
        #expect(service.remainingDistance == 280)
        // A new instruction: felt and announced.
        #expect(service.instructionChange == before + 1)
    }

    @Test func aRerouteWithTheSameInstructionStaysQuiet() async throws {
        let (service, provider) = try await navigating(on: route())
        let before = service.instructionChange
        let update = Task { await service.updateLocation(location(east: -100, north: 50)) }
        try await provider.waitFor(2)
        provider.requests[1].resume(returning: route())
        await update.value
        #expect(service.currentRoute?.isReroute == true)
        #expect(service.instructionChange == before)
    }

    @Test func aFailedRerouteKeepsNavigating() async throws {
        let first = route()
        let (service, provider) = try await navigating(on: first)
        let update = Task { await service.updateLocation(location(east: -100, north: 50)) }
        try await provider.waitFor(2)
        provider.requests[1].resume(throwing: NavigationError.noRoute)
        await update.value
        #expect(service.state == .navigating)
        #expect(!service.isRerouting)
        #expect(service.currentRoute?.id == first.id)
    }

    @Test func stoppingDuringARerouteDropsIt() async throws {
        let (service, provider) = try await navigating(on: route())
        let update = Task { await service.updateLocation(location(east: -100, north: 50)) }
        try await provider.waitFor(2)
        service.stopNavigation()
        #expect(!service.isRerouting)
        provider.requests[1].resume(returning: route())
        await update.value
        #expect(service.state == .idle)
        #expect(service.currentRoute == nil)
    }
}

@MainActor
struct LiveActivityStaleTests {
    @Test func aFrozenCardTurnsStaleSoonerThanALiveOne() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(NavigationLiveActivityManager.frozenStaleDate(from: now) == now.addingTimeInterval(60))
        #expect(NavigationLiveActivityManager.frozenStaleInterval < NavigationLiveActivityManager.staleInterval)
    }
}
