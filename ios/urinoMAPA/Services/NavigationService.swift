import Combine
import CoreLocation
import Foundation
import MapKit
import TelemetryDeck

// MARK: - Navigation Models

struct NavigationRoute {
    let id = UUID()
    let coordinates: [CLLocationCoordinate2D]
    let totalDistance: CLLocationDistance // meters
    let totalDuration: TimeInterval // seconds
    let steps: [NavigationStep]
    /// Found after the walker left the previous route. It replaces that one in place, and the
    /// camera stays where the person put it instead of zooming out to the whole walk again.
    var isReroute = false
}

struct NavigationStep {
    let instruction: String
    let distance: CLLocationDistance // meters, the length of this step's own polyline
    /// Where this step starts, which is where the previous step's turn is made.
    let coordinate: CLLocationCoordinate2D
    /// The turn the instruction asks for, made at the end of this step.
    let maneuver: Maneuver

    var location: CLLocation {
        CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
}

/// The turn a step's instruction asks for, read from the route's shape. MapKit gives walking steps
/// a written instruction and no maneuver type, so every step used to show the walking figure.
enum Maneuver: Equatable {
    case depart
    case straight
    case slightLeft, slightRight
    case left, right
    case uTurnLeft, uTurnRight
    case arrive

    /// A change of heading in degrees, negative to the left: under 20° the walk goes on straight,
    /// up to 60° it bends, up to 135° it turns and beyond that it doubles back.
    init(turnAngle degrees: Double) {
        let isLeft = degrees < 0
        switch abs(degrees) {
        case ..<20: self = .straight
        case ..<60: self = isLeft ? .slightLeft : .slightRight
        case ..<135: self = isLeft ? .left : .right
        default: self = isLeft ? .uTurnLeft : .uTurnRight
        }
    }

    /// The one symbol table: the panel draws it and the Live Activity gets its name.
    var symbolName: String {
        switch self {
        case .depart: "figure.walk"
        case .straight: "arrow.up"
        case .slightLeft: "arrow.up.left"
        case .slightRight: "arrow.up.right"
        case .left: "arrow.turn.up.left"
        case .right: "arrow.turn.up.right"
        // Left and right, not backward and forward: the side is on the street, whatever the
        // reading direction of the language.
        case .uTurnLeft: "arrow.uturn.left"
        case .uTurnRight: "arrow.uturn.right"
        case .arrive: "mappin.circle.fill"
        }
    }

    /// How far before and after a step's end the heading is measured. Walking polylines kink for
    /// a metre or two at kerbs and crossings, so a single segment read a right turn in Manhattan
    /// as straight on. On walking routes in Prague, London, Paris, Rome, Lisbon, Porto and San
    /// Francisco, 10 m matched MapKit's own wording best; longer reaches ran into the next turn.
    static let headingReach: CLLocationDistance = 10

    /// One maneuver per step, from the steps' polylines in route order. MapKit places a step's
    /// instruction at the end of its polyline (the step "Turn left onto Vodičkova" walks up to
    /// Vodičkova), so a step's turn is the angle between its own last metres and the next step's
    /// first. The headings stay inside those two steps, so a short step is not bent by the turn
    /// after it. The first step has nothing behind it and the last nothing ahead of it.
    static func maneuvers(forStepPolylines polylines: [[CLLocationCoordinate2D]]) -> [Maneuver] {
        polylines.indices.map { index in
            // A step without length (MapKit's opening "Start on …" is a single point) falls back
            // on the route before it, or after it.
            let incoming = Array(polylines[index].reversed())
            let behind = length(of: incoming) > 0 ? incoming : Array(polylines[...index].joined().reversed())
            guard let vertex = behind.first, let back = point(along: behind, at: headingReach) else {
                return .depart
            }
            guard index + 1 < polylines.count else { return .arrive }
            let outgoing = polylines[index + 1]
            let ahead = length(of: outgoing) > 0 ? outgoing : Array(polylines[(index + 1)...].joined())
            guard let start = ahead.first, let forward = point(along: ahead, at: headingReach) else {
                return .arrive
            }
            return Maneuver(turnAngle: turnAngle(from: bearing(from: back, to: vertex), to: bearing(from: start, to: forward)))
        }
    }

    /// Degrees clockwise from north, on the map's projection, which keeps angles true.
    static func bearing(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) -> Double {
        let start = MKMapPoint(a), end = MKMapPoint(b)
        // Map y grows southwards.
        return atan2(end.x - start.x, start.y - end.y) * 180 / .pi
    }

    /// The turn from one heading to the other, in (-180, 180], negative to the left.
    static func turnAngle(from incoming: Double, to outgoing: Double) -> Double {
        let turn = (outgoing - incoming).truncatingRemainder(dividingBy: 360)
        if turn > 180 { return turn - 360 }
        if turn <= -180 { return turn + 360 }
        return turn
    }

    private static func length(of path: [CLLocationCoordinate2D]) -> CLLocationDistance {
        zip(path, path.dropFirst()).reduce(0) { $0 + MKMapPoint($1.0).distance(to: MKMapPoint($1.1)) }
    }

    /// The point `reach` metres along the path from its first point, or its last point when the
    /// path is shorter. Nil when the path has no length.
    private static func point(along path: [CLLocationCoordinate2D], at reach: CLLocationDistance) -> CLLocationCoordinate2D? {
        var travelled: CLLocationDistance = 0
        for (a, b) in zip(path, path.dropFirst()) {
            travelled += MKMapPoint(a).distance(to: MKMapPoint(b))
            if travelled >= reach { return b }
        }
        return travelled > 0 ? path.last : nil
    }
}

enum NavigationError: LocalizedError {
    case noRoute
    case networkError(Error)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .noRoute:
            return String(localized: "nav_error_no_route", defaultValue: "No route found.")
        case .networkError(let error):
            return error.localizedDescription
        case .invalidResponse:
            return String(localized: "nav_error_invalid", defaultValue: "Couldn't read the route.")
        }
    }
}

enum NavigationProfile: String {
    case walking = "foot"
    case driving = "car"

    /// Average speed in meters per second
    var averageSpeed: Double {
        switch self {
        case .walking: return 1.4  // ~5 km/h
        case .driving: return 11.0 // ~40 km/h
        }
    }
}

// MARK: - Navigation State

enum NavigationState: Equatable {
    case idle
    case loading
    case navigating
    case arrived
    case error(String)

    static func == (lhs: NavigationState, rhs: NavigationState) -> Bool {
        switch (lhs, rhs) {
        case (.idle, .idle), (.loading, .loading), (.navigating, .navigating), (.arrived, .arrived):
            return true
        case (.error(let a), .error(let b)):
            return a == b
        default:
            return false
        }
    }
}

@MainActor
protocol RouteProviding {
    func route(from origin: CLLocationCoordinate2D, to destination: CLLocationCoordinate2D,
               profile: NavigationProfile) async throws -> NavigationRoute
    func cancel()
}

@MainActor
final class AppleRouteProvider: RouteProviding {
    private var activeDirections: MKDirections?

    static func request(from origin: CLLocationCoordinate2D, to destination: CLLocationCoordinate2D,
                        profile: NavigationProfile) -> MKDirections.Request {
        let request = MKDirections.Request()
        request.source = MKMapItem(location: CLLocation(latitude: origin.latitude, longitude: origin.longitude), address: nil)
        request.destination = MKMapItem(location: CLLocation(latitude: destination.latitude, longitude: destination.longitude), address: nil)
        request.transportType = profile == .walking ? .walking : .automobile
        request.requestsAlternateRoutes = false
        return request
    }

    func route(from origin: CLLocationCoordinate2D, to destination: CLLocationCoordinate2D,
               profile: NavigationProfile) async throws -> NavigationRoute {
        let directions = MKDirections(request: Self.request(from: origin, to: destination, profile: profile))
        activeDirections = directions
        defer { if activeDirections === directions { activeDirections = nil } }
        let response = try await directions.calculate()
        try Task.checkCancellation()
        guard let route = response.routes.first, route.polyline.pointCount >= 2 else {
            throw NavigationError.noRoute
        }
        let coordinates = route.polyline.coordinates
        // From every step, before the ones without instructions are dropped: their polylines
        // are still part of the walk the turns are measured on.
        let maneuvers = Maneuver.maneuvers(forStepPolylines: route.steps.map(\.polyline.coordinates))
        var steps = zip(route.steps, maneuvers)
            .filter { step, _ in !step.instructions.isEmpty && step.polyline.pointCount > 0 }
            .map { step, maneuver in
                NavigationStep(instruction: step.instructions, distance: step.distance,
                               coordinate: step.polyline.coordinateAtStart, maneuver: maneuver)
            }
        steps.append(NavigationStep(instruction: String(localized: "nav_arrive", defaultValue: "You have arrived"),
                                    distance: 0, coordinate: destination, maneuver: .arrive))
        return NavigationRoute(coordinates: coordinates, totalDistance: route.distance,
                               totalDuration: route.expectedTravelTime, steps: steps)
    }

    func cancel() {
        activeDirections?.cancel()
        activeDirections = nil
    }
}

private extension MKPolyline {
    var coordinateAtStart: CLLocationCoordinate2D {
        var coordinate = CLLocationCoordinate2D()
        getCoordinates(&coordinate, range: NSRange(location: 0, length: 1))
        return coordinate
    }

    var coordinates: [CLLocationCoordinate2D] {
        var coordinates = Array(repeating: CLLocationCoordinate2D(), count: pointCount)
        getCoordinates(&coordinates, range: NSRange(location: 0, length: pointCount))
        return coordinates
    }
}

// MARK: - Navigation Service

@MainActor
final class NavigationService: ObservableObject {
    @Published var state: NavigationState = .idle
    @Published var currentRoute: NavigationRoute?
    @Published var currentStepIndex: Int = 0
    @Published var distanceToNextStep: CLLocationDistance = 0
    /// What is left of the walk, along the route (`remainingDistance(along:from:toNextStep:)`). The
    /// panel, the Live Activity and its progress bar all show this one figure. It used to be the
    /// straight line to the toilet after the first fix and the route's length before it, so the
    /// figure dropped at the first update (600 m around a block became 400 m).
    @Published var remainingDistance: CLLocationDistance = 0
    /// A new route is being looked for after the walker left this one. Until it arrives the old
    /// route stays in use and on screen.
    @Published private(set) var isRerouting = false
    /// Goes up whenever the instruction the walker follows changes: a step passed, or a new route
    /// that starts with a different one. The panel's haptic and cross-fade and the VoiceOver
    /// announcement follow it, so a reroute that keeps the same instruction stays quiet.
    @Published private(set) var instructionChange = 0

    private let provider: any RouteProviding
    private var routeTask: Task<NavigationRoute, Error>?
    private var requestGeneration = 0
    private let profile: NavigationProfile
    private let rerouteThreshold: CLLocationDistance = 30 // meters off-route triggers reroute
    private var lastRerouteTime: Date = .distantPast

    private var destination: CLLocationCoordinate2D?

    init(profile: NavigationProfile = .walking, provider: (any RouteProviding)? = nil) {
        self.profile = profile
        self.provider = provider ?? AppleRouteProvider()
    }

    var currentStep: NavigationStep? {
        guard let route = currentRoute,
              currentStepIndex < route.steps.count else { return nil }
        return route.steps[currentStepIndex]
    }

    var nextStep: NavigationStep? {
        guard let route = currentRoute,
              currentStepIndex + 1 < route.steps.count else { return nil }
        return route.steps[currentStepIndex + 1]
    }

    /// The walking time left: `remainingDistance` at the route's own pace. Summing whole steps
    /// held the figure still along a step and then dropped it at the turn.
    var remainingDuration: TimeInterval {
        guard let route = currentRoute else { return 0 }
        guard route.totalDistance > 0 else { return route.totalDuration }
        return route.totalDuration * remainingDistance / route.totalDistance
    }

    // MARK: - Public API

    func startNavigation(from origin: CLLocationCoordinate2D, to destination: CLLocationCoordinate2D) async {
        invalidateRequest()
        let generation = requestGeneration
        self.destination = destination
        currentRoute = nil
        currentStepIndex = 0
        distanceToNextStep = 0
        remainingDistance = 0
        isRerouting = false
        state = .loading
        let task = Task { try await provider.route(from: origin, to: destination, profile: profile) }
        routeTask = task
        defer { if generation == requestGeneration { routeTask = nil } }
        do {
            let route = try await task.value
            guard generation == requestGeneration, !task.isCancelled else { return }
            guard route.coordinates.count >= 2 else { throw NavigationError.noRoute }
            follow(route)
            state = .navigating
        } catch {
            guard generation == requestGeneration, !task.isCancelled else { return }
            if error is CancellationError || (error as? URLError)?.code == .cancelled {
                stopNavigation()
                return
            }
            state = .error(error.localizedDescription)
        }
    }

    private func invalidateRequest() {
        requestGeneration += 1
        routeTask?.cancel()
        routeTask = nil
        provider.cancel()
    }

    func stopNavigation() {
        invalidateRequest()
        state = .idle
        currentRoute = nil
        currentStepIndex = 0
        distanceToNextStep = 0
        remainingDistance = 0
        isRerouting = false
        destination = nil
    }

    /// Starts following `route` from its first step. Before the first fix on it, the whole walk
    /// is left.
    private func follow(_ route: NavigationRoute) {
        currentRoute = route
        currentStepIndex = 0
        distanceToNextStep = 0
        remainingDistance = route.steps.isEmpty
            ? route.totalDistance
            : Self.remainingDistance(along: route.steps, from: 0, toNextStep: nil)
    }

    /// Call this on every location update to advance steps and detect off-route
    func updateLocation(_ location: CLLocation) async {
        guard state == .navigating, let route = currentRoute, let dest = destination else { return }

        // Check if arrived (within 20m of destination)
        let destLocation = CLLocation(latitude: dest.latitude, longitude: dest.longitude)
        let distToDest = location.distance(from: destLocation)

        if distToDest < 20 {
            if state != .arrived {
                TelemetryDeck.signal(Analytics.navigationCompleted)
            }
            state = .arrived
            return
        }

        // Advance step if close enough to next step's coordinate
        if currentStepIndex < route.steps.count - 1,
           location.distance(from: route.steps[currentStepIndex + 1].location) < 15 {
            currentStepIndex += 1
            instructionChange += 1
        }

        // Measured after the advance, so a turn just passed does not leave its last metres on
        // screen until the next fix. The last step leads to the toilet itself.
        let toNextStep = currentStepIndex < route.steps.count - 1
            ? location.distance(from: route.steps[currentStepIndex + 1].location)
            : distToDest
        distanceToNextStep = toNextStep
        remainingDistance = Self.remainingDistance(along: route.steps, from: currentStepIndex, toNextStep: toNextStep)

        // Check if off-route → reroute (with 10s cooldown to prevent API spam)
        let minDistToRoute = Self.minimumDistance(from: location, to: route.coordinates)
        if minDistToRoute > rerouteThreshold, !isRerouting,
           Date().timeIntervalSince(lastRerouteTime) > 10 {
            lastRerouteTime = Date()
            await reroute(from: location.coordinate, to: dest)
        }
    }

    /// Looks for a new route from where the walker is while the old one stays in use: the panel,
    /// the line and the camera stay put, and the panel says it is rerouting. GPS in a city alone
    /// drifts 30 m off the route, and the full restart this used to be dropped the panel for a
    /// search pill, erased the line, zoomed the camera out and ended the navigation (and its Live
    /// Activity) when the request failed. A failure now keeps the old route; the next fix off it
    /// after the cooldown tries again.
    private func reroute(from origin: CLLocationCoordinate2D, to destination: CLLocationCoordinate2D) async {
        let generation = requestGeneration
        isRerouting = true
        let task = Task { try await provider.route(from: origin, to: destination, profile: profile) }
        routeTask = task
        // A stop or a new destination meanwhile has reset all of this already.
        defer {
            if generation == requestGeneration {
                routeTask = nil
                isRerouting = false
            }
        }
        guard var route = try? await task.value,
              generation == requestGeneration, !task.isCancelled,
              state == .navigating, route.coordinates.count >= 2 else { return }
        let previousInstruction = currentStep?.instruction
        route.isReroute = true
        follow(route)
        if currentStep?.instruction != previousInstruction {
            instructionChange += 1
        }
    }

    /// What is left of the walk along the route: from here to the start of the next step, where
    /// the current step's turn is made, then every step after it. Before the first fix
    /// (`toNextStep` nil) the current step counts whole.
    static func remainingDistance(along steps: [NavigationStep], from index: Int,
                                  toNextStep: CLLocationDistance?) -> CLLocationDistance {
        guard let toNextStep else {
            return steps.dropFirst(index).reduce(0) { $0 + $1.distance }
        }
        return toNextStep + steps.dropFirst(index + 1).reduce(0) { $0 + $1.distance }
    }

    // Distance to the continuous route, not just its vertices: long straight
    // segments must not trigger rerouting when the user is between endpoints.
    static func minimumDistance(from location: CLLocation, to coordinates: [CLLocationCoordinate2D]) -> CLLocationDistance {
        guard let first = coordinates.first else { return .greatestFiniteMagnitude }
        guard coordinates.count > 1 else {
            return location.distance(from: CLLocation(latitude: first.latitude, longitude: first.longitude))
        }
        let point = MKMapPoint(location.coordinate)
        var minimum = CLLocationDistance.greatestFiniteMagnitude
        for (a, b) in zip(coordinates, coordinates.dropFirst()) {
            let start = MKMapPoint(a), end = MKMapPoint(b)
            let dx = end.x - start.x, dy = end.y - start.y
            let lengthSquared = dx * dx + dy * dy
            let fraction = lengthSquared > 0
                ? max(0, min(1, ((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared)) : 0
            let nearest = MKMapPoint(x: start.x + fraction * dx, y: start.y + fraction * dy).coordinate
            minimum = min(minimum, location.distance(from: CLLocation(latitude: nearest.latitude, longitude: nearest.longitude)))
        }
        return minimum
    }

}
