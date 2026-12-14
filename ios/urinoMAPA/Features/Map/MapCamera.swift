import CoreLocation
import MapKit
import UIKit

// The map camera's pure parts: the request MapScreen issues, the queue that decides when the
// map applies it, and the framing math. `AppleMapViewRepresentable` does the MapKit calls.

/// One programmatic camera move, applied once by `AppleMapViewRepresentable`.
///
/// The camera used to follow a bound region and moved only when the bound centre differed from
/// the map's by more than ~11 m. My location around an unchanged fix (the 50 m distance filter
/// keeps a standing user's fix exactly where it was), or a move issued while another was still
/// animating, was dropped without a trace. A request is applied by identity instead: a new one
/// always moves the camera, and nothing re-applies it later, so a pan is never pulled back.
nonisolated struct CameraRequest: Equatable {
    nonisolated enum Target {
        /// Show this region: the first fix, My location.
        case region(MKCoordinateRegion)
        /// Fit every coordinate between the map controls and the card, at least `minimumMeters`
        /// across: Nearest frames the user and the toilet.
        case fit([CLLocationCoordinate2D], minimumMeters: CLLocationDistance)
        /// Zoom to `span` with the coordinate in the middle of the uncovered map: a search result.
        case focus(CLLocationCoordinate2D, span: MKCoordinateSpan)
        /// Keep the zoom and pan only if the coordinate is under the controls or the card: a
        /// tapped pin.
        case reveal(CLLocationCoordinate2D)
    }

    let id = UUID()
    let target: Target
    /// The first detent of the card that opens with this move (`.fraction`), 0 for none. The
    /// camera keeps the target above it.
    var cardDetent: CGFloat = 0
    var animated = true
    /// When not animated: the map dissolves into the new place instead of cutting to it. For Reduce
    /// Motion, and for a launch whose first fix is far from where the map opened (design review P3, P7).
    var crossFades = false

    /// Identity, not content: the same move asked for twice is two moves.
    static func == (lhs: CameraRequest, rhs: CameraRequest) -> Bool { lhs.id == rhs.id }
}

extension CameraRequest {
    /// The move to a place the person chose in Search (design review S50). It follows the rule of the
    /// first fix (`MapLaunchRegion.firstFixRequest`): near where the map is, a glide; farther than
    /// `MapLaunchRegion.glideDistance`, a cross-fade, never a flight across the country; and under
    /// Reduce Motion always a cross-fade.
    nonisolated static func travel(
        to place: CLLocationCoordinate2D, span: MKCoordinateSpan, from mapCenter: CLLocationCoordinate2D?,
        cardDetent: CGFloat = 0, reduceMotion: Bool
    ) -> CameraRequest {
        let isNear = mapCenter.map {
            CLLocation(latitude: place.latitude, longitude: place.longitude)
                .distance(from: CLLocation(latitude: $0.latitude, longitude: $0.longitude))
                < MapLaunchRegion.glideDistance
        } ?? false
        return CameraRequest(
            target: .focus(place, span: span), cardDetent: cardDetent,
            animated: isNear && !reduceMotion, crossFades: true)
    }
}

/// What the My Location button does, and shows (design review N7). MapKit's own tracking modes: the
/// first tap follows the person, the next one turns the map with the direction they face, and from
/// there a tap goes back to following with north up (Apple Maps' order). A pan or a camera move
/// returns the map to `.none` by itself.
nonisolated enum LocationFollow {
    /// `headingAvailable` is false on a device without a compass (an iPad without one, the
    /// simulator): MapKit would drop the heading by itself, so the tap that would ask for it ends
    /// following instead of changing nothing.
    static func afterTap(
        _ mode: MKUserTrackingMode, headingAvailable: Bool = CLLocationManager.headingAvailable()
    ) -> MKUserTrackingMode {
        switch mode {
        case .follow: headingAvailable ? .followWithHeading : .none
        case .followWithHeading: .follow
        default: .follow
        }
    }

    /// The glyph says the mode (outline: not following, filled: following, with the arrow: the map
    /// turns with the person). Slashed when only Settings can turn location on.
    static func symbol(for mode: MKUserTrackingMode, isBlocked: Bool) -> String {
        if isBlocked { return "location.slash.fill" }
        switch mode {
        case .follow: return "location.fill"
        case .followWithHeading: return "location.north.line.fill"
        default: return "location"
        }
    }
}

/// Where the map opens (design review P7). It opened on Prague at every launch, and anywhere else
/// the first fix then flew the camera across the country while the app was still appearing. In
/// order: the fix Core Location already holds (reading it asks for nothing, and the first fix then
/// lands next to it), the region the map showed when the person last left it, Prague for the
/// very first launch.
enum MapLaunchRegion {
    /// The zoom of the first fix, a few streets around the person.
    nonisolated static let span = MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
    /// A first fix closer than this to where the map is glides there; a farther one cross-fades.
    nonisolated static let glideDistance: CLLocationDistance = 5_000
    nonisolated static let defaultsKey = "map.lastRegion"
    nonisolated static let prague = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 50.088, longitude: 14.42),
        span: MKCoordinateSpan(latitudeDelta: 0.2, longitudeDelta: 0.2))
    /// A cached fix older than this says little about where the person is now; the saved region wins.
    nonisolated static let freshFixAge: TimeInterval = 30 * 60

    /// Worked out once per launch: `MapScreen` is rebuilt on every store change.
    static let region: MKCoordinateRegion = {
        let manager = CLLocationManager()
        let isAuthorized = [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus)
        return resolve(lastFix: isAuthorized ? manager.location : nil, saved: load(from: .standard))
    }()

    nonisolated static func resolve(lastFix: CLLocation?, saved: MKCoordinateRegion?, now: Date = Date()) -> MKCoordinateRegion {
        let fixRegion = lastFix.map { MKCoordinateRegion(center: $0.coordinate, span: span) }
        if let lastFix, let fixRegion, now.timeIntervalSince(lastFix.timestamp) < freshFixAge { return fixRegion }
        return saved ?? fixRegion ?? prague
    }

    /// The move to the first fix of a launch: a glide when it is near where the map is, a
    /// cross-fade when it is farther (or when the map's place is not known), and under Reduce
    /// Motion always a cross-fade, never a glide.
    nonisolated static func firstFixRequest(
        fix: CLLocation, mapCenter: CLLocationCoordinate2D?, reduceMotion: Bool
    ) -> CameraRequest {
        let isNear = mapCenter.map {
            fix.distance(from: CLLocation(latitude: $0.latitude, longitude: $0.longitude)) < glideDistance
        } ?? false
        return CameraRequest(
            target: .region(MKCoordinateRegion(center: fix.coordinate, span: span)),
            animated: isNear && !reduceMotion, crossFades: true)
    }

    /// Kept at the end of every camera move, so the next launch opens there.
    nonisolated static func save(_ region: MKCoordinateRegion, to defaults: UserDefaults = .standard) {
        guard isUsable(region) else { return }
        defaults.set(
            [region.center.latitude, region.center.longitude, region.span.latitudeDelta, region.span.longitudeDelta],
            forKey: defaultsKey)
    }

    nonisolated static func load(from defaults: UserDefaults) -> MKCoordinateRegion? {
        guard let values = defaults.array(forKey: defaultsKey) as? [Double], values.count == 4 else { return nil }
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: values[0], longitude: values[1]),
            span: MKCoordinateSpan(latitudeDelta: values[2], longitudeDelta: values[3]))
        return isUsable(region) ? region : nil
    }

    /// A map that has not been laid out reports a world-sized or zero region; neither is a place.
    nonisolated private static func isUsable(_ region: MKCoordinateRegion) -> Bool {
        CLLocationCoordinate2DIsValid(region.center)
            && region.span.latitudeDelta > 0 && region.span.latitudeDelta < 90
            && region.span.longitudeDelta > 0 && region.span.longitudeDelta < 180
    }
}

/// Which request the map applies next. `updateUIView` hands over the current request on every
/// render, so only one not seen before is queued, and it replaces an older one still waiting.
nonisolated struct CameraRequestQueue {
    private(set) var pending: CameraRequest?
    private var lastSubmittedID: UUID?

    mutating func submit(_ request: CameraRequest?) {
        guard let request, request.id != lastSubmittedID else { return }
        lastSubmittedID = request.id
        pending = request
    }

    /// The request to apply now, if any. While a finger moves the map the request waits for it
    /// to lift, so a pan or a pinch is never fought. Before its first layout the map has no
    /// size to frame anything in, so only a plain region goes through then.
    mutating func next(userIsGesturing: Bool, hasLayout: Bool) -> CameraRequest? {
        guard let request = pending, !userIsGesturing else { return nil }
        if !hasLayout {
            guard case .region = request.target else { return nil }
        }
        pending = nil
        return request
    }
}

/// Where a framed pin goes, in the map view's points. The map is drawn under the status bar,
/// the layer chips and the buttons at the top, and under the card at the bottom; only the part
/// in between counts as visible.
nonisolated enum CameraFraming {
    /// Room between a framed pin and the controls or the card: half a selected pin and a gap.
    static let margin: CGFloat = 24
    /// Side room when fitting several points, so neither lands on the screen edge.
    static let sideInset: CGFloat = 48
    /// Never frame into less than this, whatever the text size or the screen.
    static let minimumClearHeight: CGFloat = 120

    /// The card's height: its detent is a fraction of the full sheet, which ends below the
    /// status bar.
    static func cardHeight(detent: CGFloat, mapHeight: CGFloat, topSafeArea: CGFloat) -> CGFloat {
        max(0, detent) * max(0, mapHeight - topSafeArea)
    }

    /// The insets of the uncovered map. With very large text the controls and the card can
    /// meet; both then give up room in proportion, so the clear band never disappears.
    static func clearInsets(
        mapSize: CGSize, topObstruction: CGFloat, cardHeight: CGFloat, side: CGFloat = sideInset
    ) -> UIEdgeInsets {
        var top = max(0, topObstruction) + margin
        var bottom = max(0, cardHeight) + margin
        let room = mapSize.height - minimumClearHeight
        if top + bottom > room {
            let scale = max(0, room) / (top + bottom)
            top *= scale
            bottom *= scale
        }
        let horizontal = min(side, mapSize.width / 4)
        return UIEdgeInsets(top: top, left: horizontal, bottom: bottom, right: horizontal)
    }

    /// The middle of the uncovered map.
    static func clearCenter(mapSize: CGSize, insets: UIEdgeInsets) -> CGPoint {
        CGPoint(
            x: insets.left + (mapSize.width - insets.left - insets.right) / 2,
            y: insets.top + (mapSize.height - insets.top - insets.bottom) / 2)
    }

    /// The map rect around the coordinates, at least `minimumMeters` wide and tall so two
    /// points a few metres apart do not zoom the map to street furniture.
    static func boundingRect(of coordinates: [CLLocationCoordinate2D], minimumMeters: CLLocationDistance) -> MKMapRect {
        let points = coordinates.map(MKMapPoint.init)
        guard let minX = points.map(\.x).min(), let maxX = points.map(\.x).max(),
            let minY = points.map(\.y).min(), let maxY = points.map(\.y).max()
        else { return .null }
        let rect = MKMapRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        let minimum = max(0, minimumMeters) * MKMapPointsPerMeterAtLatitude(rect.origin.coordinate.latitude)
        let dx = max(0, minimum - rect.width) / 2
        let dy = max(0, minimum - rect.height) / 2
        return rect.insetBy(dx: -dx, dy: -dy)
    }

    /// Map points per screen point at which `span` around `center` fits the map, the way
    /// `setRegion` fits it: whichever of its width or height needs more room wins.
    static func scale(for span: MKCoordinateSpan, around center: CLLocationCoordinate2D, mapSize: CGSize) -> Double {
        guard mapSize.width > 0, mapSize.height > 0 else { return 0 }
        let width = MKMapSize.world.width * span.longitudeDelta / 360
        let north = MKMapPoint(CLLocationCoordinate2D(
            latitude: min(85, center.latitude + span.latitudeDelta / 2), longitude: center.longitude))
        let south = MKMapPoint(CLLocationCoordinate2D(
            latitude: max(-85, center.latitude - span.latitudeDelta / 2), longitude: center.longitude))
        return max(width / Double(mapSize.width), (south.y - north.y) / Double(mapSize.height))
    }

    /// The visible map rect, `scale` map points per screen point, that shows `point` at
    /// `screenPoint`.
    static func visibleRect(placing point: MKMapPoint, at screenPoint: CGPoint, mapSize: CGSize, scale: Double) -> MKMapRect {
        MKMapRect(
            x: point.x - Double(screenPoint.x) * scale,
            y: point.y - Double(screenPoint.y) * scale,
            width: Double(mapSize.width) * scale,
            height: Double(mapSize.height) * scale)
    }

    /// MapKit frames `setVisibleMapRect` inside the map's layout margins (the safe area, plus
    /// the 16 pt kept for the attribution) and adds any edge padding on top of them. Insets
    /// measured on the whole map therefore go in less the margins.
    static func padding(_ insets: UIEdgeInsets, lessMargins margins: UIEdgeInsets) -> UIEdgeInsets {
        UIEdgeInsets(
            top: max(0, insets.top - margins.top),
            left: max(0, insets.left - margins.left),
            bottom: max(0, insets.bottom - margins.bottom),
            right: max(0, insets.right - margins.right))
    }

    /// The part of `visible`, a rect of the whole map, that lies inside the layout margins.
    /// MapKit fits that part to the margins, so handing it over shows exactly `visible`.
    static func marginRect(of visible: MKMapRect, mapSize: CGSize, margins: UIEdgeInsets) -> MKMapRect {
        guard mapSize.width > 0, mapSize.height > 0 else { return visible }
        let scaleX = visible.width / Double(mapSize.width)
        let scaleY = visible.height / Double(mapSize.height)
        return MKMapRect(
            x: visible.minX + Double(margins.left) * scaleX,
            y: visible.minY + Double(margins.top) * scaleY,
            width: visible.width - Double(margins.left + margins.right) * scaleX,
            height: visible.height - Double(margins.top + margins.bottom) * scaleY)
    }

    /// Where a tapped pin at `point` should go, or nil when it is already in the clear. Only the
    /// covered axis moves: a pin under the card goes up to the middle of the clear band and
    /// keeps its x.
    static func revealTarget(for point: CGPoint, mapSize: CGSize, insets: UIEdgeInsets) -> CGPoint? {
        let minX = insets.left, maxX = mapSize.width - insets.right
        let minY = insets.top, maxY = mapSize.height - insets.bottom
        guard minX < maxX, minY < maxY else { return nil }
        let xIsClear = (minX...maxX).contains(point.x)
        let yIsClear = (minY...maxY).contains(point.y)
        guard !(xIsClear && yIsClear) else { return nil }
        let center = clearCenter(mapSize: mapSize, insets: insets)
        return CGPoint(
            x: xIsClear ? point.x : min(max(point.x, minX), maxX),
            y: yIsClear ? point.y : center.y)
    }
}
