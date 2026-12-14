import MapKit
import SwiftUI
import UIKit

/// A server feature on the map. Its coordinate is writable so transitions can
/// move it between a cluster and its own position.
protocol FeatureAnnotation: MKAnnotation, AnyObject {
    var renderKey: String { get }
    /// The layer whose style draws this annotation. Transitions pair a pin with a cluster
    /// only within one layer.
    var layer: PlaceCategory { get }
    var coordinate: CLLocationCoordinate2D { get set }
}

final class ToiletAnnotation: NSObject, FeatureAnnotation {
    let toiletID: String
    let title: String?
    let toilet: Toilet
    /// `MapFeature.renderSignature` this annotation was built from — the diff key.
    let renderKey: String
    /// The layer that draws it (`Toilet.drawnCategory`): on the Baby changing layer a toilet
    /// with a changing table is drawn as a changing pin.
    let layer: PlaceCategory
    @objc dynamic var coordinate: CLLocationCoordinate2D

    init(toilet: Toilet, renderKey: String? = nil) {
        self.toiletID = toilet.id
        self.title = toilet.displayName
        self.toilet = toilet
        self.layer = toilet.drawnCategory
        self.renderKey = renderKey ?? MapFeature.pin(toilet).renderSignature
        self.coordinate = toilet.coordinate
        super.init()
    }
}

final class ServerClusterAnnotation: NSObject, FeatureAnnotation {
    let clusterID: String
    let count: Int
    let layer: PlaceCategory
    /// `MapFeature.renderSignature` this annotation was built from — the diff key.
    let renderKey: String
    @objc dynamic var coordinate: CLLocationCoordinate2D

    init(cluster: MapCluster, renderKey: String? = nil) {
        self.clusterID = cluster.id
        self.count = cluster.count
        self.layer = cluster.category
        self.renderKey = renderKey ?? MapFeature.cluster(cluster).renderSignature
        self.coordinate = cluster.coordinate
        super.init()
    }
}

/// A pin or badge whose touch area is at least 44 x 44 pt (HIG) while the picture keeps its size:
/// the 30-pt pins were hard to hit one-handed. MapKit hit-tests the view, so growing the test
/// here is enough.
final class TapTargetAnnotationView: MKAnnotationView {
    private static let minimumSide: CGFloat = 44

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let dx = max(0, (Self.minimumSide - bounds.width) / 2)
        let dy = max(0, (Self.minimumSide - bounds.height) / 2)
        return bounds.insetBy(dx: -dx, dy: -dy).contains(point)
    }
}

struct AppleMapViewRepresentable: UIViewRepresentable {
    @EnvironmentObject var store: DataStore
    /// The latest programmatic move. Applied once, by identity, never by comparing regions.
    var cameraRequest: CameraRequest?
    /// The toilet whose card is open: its pin is drawn selected.
    var selectedToiletID: String?
    /// A pin was tapped.
    var onSelectToilet: (Toilet) -> Void
    var features: [MapFeature]
    var routeID: UUID?
    var routeCoordinates: [CLLocationCoordinate2D]
    /// Whether a newly drawn route also frames the camera. Read only when `routeID` changes.
    var fitsCameraToRoute = true
    var colorScheme: ColorScheme
    var showUserLocation: Bool
    /// Where the controls drawn over the top of the map end, in the map's coordinates.
    /// Read only when a route is fitted or a camera request framed; a change alone moves nothing.
    var topObstruction: CGFloat = 0
    /// Off under Reduce Motion: the moves the map makes on its own (a cluster's zoom, framing a new
    /// route) cut instead of flying. A `CameraRequest` says for itself.
    var animatesCamera = true
    /// Whether the map follows the person, and with their heading (design review N7). What the
    /// screen asks for: applied when it changes, never forced back after MapKit ended it.
    var trackingMode: MKUserTrackingMode = .none
    /// MapKit changed the tracking mode itself: a pan or a camera move ended it, or the compass was
    /// tapped while following with the heading.
    var onTrackingModeChange: (MKUserTrackingMode) -> Void = { _ in }
    /// A finger started moving the map.
    var onUserMovedMap: () -> Void = {}

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView(frame: .zero)
        mapView.delegate = context.coordinator
        mapView.showsUserLocation = showUserLocation
        mapView.isPitchEnabled = false
        mapView.pointOfInterestFilter = .excludingAll
        // The tab bar is already included in the map's safe area.
        // Keep the Maps / Legal attribution beside the Nearest button.
        mapView.layoutMargins = UIEdgeInsets(top: 0, left: 0, bottom: 16, right: 0)
        // MapKit's own compass sits in the top-right corner, under the layer chips and the
        // location button. Ours hangs below those controls instead, centred under the location
        // button, and shows only while the map is rotated (a tap turns it back to north).
        mapView.showsCompass = false
        let compass = MKCompassButton(mapView: mapView)
        compass.compassVisibility = .adaptive
        compass.translatesAutoresizingMaskIntoConstraints = false
        mapView.addSubview(compass)
        let compassTop = compass.topAnchor.constraint(
            equalTo: mapView.topAnchor, constant: Self.compassTop(below: topObstruction))
        NSLayoutConstraint.activate([
            compassTop,
            compass.centerXAnchor.constraint(equalTo: mapView.trailingAnchor, constant: -Self.compassCenterInset),
        ])
        context.coordinator.compassTop = compassTop
        context.coordinator.mapView = mapView
        context.coordinator.pinTapFeedback = UIImpactFeedbackGenerator(style: .light, view: mapView)
        context.coordinator.pinTapFeedback?.prepare()
        // Pins and badges are bitmaps drawn for the settings of the moment (`MakiIconProvider`),
        // and a view keeps the image it was given: draw them again when one of those changes.
        mapView.registerForTraitChanges([
            UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self,
            UITraitPreferredContentSizeCategory.self,
        ]) { [weak coordinator = context.coordinator] (mapView: MKMapView, _) in
            coordinator?.redrawImages(on: mapView)
        }
        return mapView
    }

    func updateUIView(_ uiView: MKMapView, context: Context) {
        context.coordinator.parent = self
        uiView.showsUserLocation = showUserLocation && UIApplication.shared.applicationState == .active

        // Before the annotations: a pin added below (Nearest's toilet) is styled from it.
        if context.coordinator.selectedToiletID != selectedToiletID {
            context.coordinator.updateSelection(to: selectedToiletID, on: uiView)
        }

        // `updateUIView` runs on every DataStore change; comparing the arrays is free when
        // they share storage, whereas building a signature string per feature was not.
        if context.coordinator.lastFeatures != features {
            context.coordinator.lastFeatures = features
            context.coordinator.syncAnnotations(on: uiView, features: features)
        }

        if context.coordinator.lastRouteID != routeID {
            context.coordinator.lastRouteID = routeID
            context.coordinator.syncRoute(on: uiView, coordinates: routeCoordinates, fitsCamera: fitsCameraToRoute)
        }

        context.coordinator.submit(cameraRequest, on: uiView)

        // Only a change of what the screen asks for: a pan ends following before the screen has
        // heard of it, and an update in between must not start it again.
        if context.coordinator.requestedTrackingMode != trackingMode {
            context.coordinator.requestedTrackingMode = trackingMode
            context.coordinator.applyTrackingMode(trackingMode, on: uiView)
        }

        let compassTop = Self.compassTop(below: topObstruction)
        if let constraint = context.coordinator.compassTop, constraint.constant != compassTop {
            constraint.constant = compassTop
        }
    }

    /// The location button's centre from the map's trailing edge: 10-pt padding plus half of
    /// the 50-pt button in `MapScreen`.
    static let compassCenterInset: CGFloat = 35

    /// Under the top controls with the 12-pt gap the right-hand button column uses. The map
    /// ignores the safe area, so `topObstruction` (a global y) is already a y on the map.
    static func compassTop(below topObstruction: CGFloat) -> CGFloat {
        topObstruction + 12
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: AppleMapViewRepresentable
        var lastFeatures: [MapFeature] = []
        var lastRouteID: UUID?
        private(set) var selectedToiletID: String?
        private var cameraQueue = CameraRequestQueue()
        weak var mapView: MKMapView?
        /// Follows the bottom of the top controls (`topObstruction`), which grows with the text size.
        var compassTop: NSLayoutConstraint?
        /// The tap on a pin, the one haptic the map plays itself (design review P4). One generator,
        /// tied to the map and prepared again after each use, instead of a new one per tap that was
        /// never prepared and so could lag behind the finger.
        var pinTapFeedback: UIImpactFeedbackGenerator?
        /// The tracking mode `updateUIView` last applied, to tell a new request from the same one.
        var requestedTrackingMode: MKUserTrackingMode = .none
        /// Following when the app went inactive: the blue dot is switched off then, and the mode with it.
        private var trackingModeBeforeInactive: MKUserTrackingMode = .none

        private var routeCasing: MKPolyline?
        private var routeLine: MKPolyline?
        private var fetchTask: Task<Void, Never>?

        /// Annotations fading or moving out; they stay on the map until the
        /// animation ends, but a diff must treat them as already gone.
        private var retiring = Set<ObjectIdentifier>()
        /// Annotations added at a cluster's position, with the place they move to.
        private var pendingMoves: [ObjectIdentifier: CLLocationCoordinate2D] = [:]

        private static let transitionDuration: TimeInterval = 0.32
        /// Past this many changes (a big jump across the map) pins are not paired with
        /// clusters: matching them would cost more than it adds. They still fade.
        private static let maxAnimatedChanges = 400
        /// How far, on screen, a pin may be from a cluster to count as its member.
        private static let memberRadius: CGFloat = 160

        init(_ parent: AppleMapViewRepresentable) {
            self.parent = parent
            super.init()
            NotificationCenter.default.addObserver(
                self, selector: #selector(appWillResignActive),
                name: UIApplication.willResignActiveNotification, object: nil)
            NotificationCenter.default.addObserver(
                self, selector: #selector(appDidBecomeActive),
                name: UIApplication.didBecomeActiveNotification, object: nil)
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
            fetchTask?.cancel()
        }

        @objc private func appWillResignActive() {
            // A glance at a notification must not end following.
            trackingModeBeforeInactive = mapView?.userTrackingMode ?? .none
            mapView?.showsUserLocation = false
        }

        @objc private func appDidBecomeActive() {
            guard let mapView else { return }
            mapView.showsUserLocation = parent.showUserLocation
            let resumed = trackingModeBeforeInactive
            trackingModeBeforeInactive = .none
            if resumed != .none, mapView.showsUserLocation, mapView.userTrackingMode == .none {
                mapView.setUserTrackingMode(resumed, animated: false)
            }
        }

        // MARK: - Following

        /// Starts or ends following (design review N7). It animates like any camera move, so under
        /// Reduce Motion it cross-fades instead of gliding.
        func applyTrackingMode(_ mode: MKUserTrackingMode, on mapView: MKMapView) {
            guard mapView.userTrackingMode != mode else { return }
            // Following needs the blue dot; without it (location is off) there is nothing to follow.
            guard mode == .none || mapView.showsUserLocation else {
                reportTrackingMode(.none)
                return
            }
            Self.move(mapView, animated: parent.animatesCamera, crossFades: !parent.animatesCamera) {
                mapView.setUserTrackingMode(mode, animated: $0)
            }
        }

        /// A camera move of ours ends following: the map would otherwise be pulled back to the
        /// person right after it. MapKit also does so itself for a pan; this makes it certain for
        /// the moves that are ours (a request, a cluster's zoom, a route's framing).
        private func stopFollowing(on mapView: MKMapView) {
            guard mapView.userTrackingMode != .none else { return }
            mapView.setUserTrackingMode(.none, animated: false)
        }

        /// Tells the screen, after the update pass: this is called from inside MapKit's own
        /// callbacks, and from `updateUIView`.
        private func reportTrackingMode(_ mode: MKUserTrackingMode) {
            DispatchQueue.main.async { [weak self] in
                self?.parent.onTrackingModeChange(mode)
            }
        }

        func mapView(_ mapView: MKMapView, didChange mode: MKUserTrackingMode, animated: Bool) {
            reportTrackingMode(mode)
        }

        func syncRoute(on mapView: MKMapView, coordinates: [CLLocationCoordinate2D], fitsCamera: Bool) {
            if let casing = routeCasing {
                mapView.removeOverlay(casing)
                routeCasing = nil
            }
            if let line = routeLine {
                mapView.removeOverlay(line)
                routeLine = nil
            }

            guard !coordinates.isEmpty else { return }

            var coords = coordinates
            let casing = MKPolyline(coordinates: &coords, count: coords.count)
            let line = MKPolyline(coordinates: &coords, count: coords.count)
            routeCasing = casing
            routeLine = line
            mapView.addOverlay(casing, level: .aboveRoads)
            mapView.addOverlay(line, level: .aboveRoads)

            // A reroute replaces the line under the camera the walker set (design review P1).
            guard fitsCamera else { return }
            stopFollowing(on: mapView)
            // Below the layer chips and the buttons, which a fixed 80 pt left the route's
            // north end under.
            let edgePadding = UIEdgeInsets(top: max(80, parent.topObstruction + 16), left: 40, bottom: 200, right: 40)
            Self.move(mapView, animated: parent.animatesCamera, crossFades: !parent.animatesCamera) {
                mapView.setVisibleMapRect(line.boundingMapRect, edgePadding: edgePadding, animated: $0)
            }
        }

        // MARK: - Annotations

        func syncAnnotations(on mapView: MKMapView, features: [MapFeature]) {
            // Diff by render signature, not by id. A server cluster keeps its grid-cell id
            // when a filter change or new data alters its count or centroid, so an id diff
            // left the stale badge on screen. (It also built a Dictionary with
            // `uniqueKeysWithValues`, which traps if two annotations ever share a key.)
            let keyed = features.map { ($0.renderSignature, $0) }
            let wantedKeys = Set(keyed.map(\.0))

            var presentKeys = Set<String>()
            var toRemove: [FeatureAnnotation] = []
            for annotation in mapView.annotations {
                guard let feature = annotation as? FeatureAnnotation,
                    !retiring.contains(ObjectIdentifier(feature))
                else { continue }
                if wantedKeys.contains(feature.renderKey), presentKeys.insert(feature.renderKey).inserted {
                    continue
                }
                toRemove.append(feature)
            }

            var toAdd: [FeatureAnnotation] = []
            for (key, feature) in keyed where presentKeys.insert(key).inserted {
                switch feature {
                case .pin(let toilet):
                    toAdd.append(ToiletAnnotation(toilet: toilet, renderKey: key))
                case .cluster(let cluster):
                    toAdd.append(ServerClusterAnnotation(cluster: cluster, renderKey: key))
                }
            }

            // Two separate things. The fade (`retire` out, `didAdd` in) always runs once the
            // map is on screen: `retire` animates only what has a view and drops the rest at
            // once, so it stays cheap. Removing instantly while `didAdd` still faded the new
            // pins in from nothing blanked the map for a few frames (a layer switch in a dense
            // area, and every change under Reduce Motion). The pairing below moves pins
            // between clusters: it compares every pin with every cluster, so a big jump
            // across the map skips it, and so does Reduce Motion, since it is movement.
            let canAnimate = !mapView.bounds.isEmpty
            let pairs = canAnimate
                && !UIAccessibility.isReduceMotionEnabled
                && toAdd.count + toRemove.count <= Self.maxAnimatedChanges
            var enteringByLayer: [PlaceCategory: [CLLocationCoordinate2D]] = [:]
            var burstSources = Set<ObjectIdentifier>()
            if pairs {
                // Zoom-in: pins start at the cluster they came out of and move out.
                // Zoom-out: pins that left move into the cluster they joined.
                // Pairs form only within one layer: a water pin never bursts out of a toilet
                // cluster, and a baby-changing cluster never swallows a toilet pin.
                let leavingByLayer = Dictionary(
                    grouping: toRemove.filter { $0 is ServerClusterAnnotation }, by: \.layer)
                enteringByLayer = Dictionary(
                    grouping: toAdd.filter { $0 is ServerClusterAnnotation }, by: \.layer
                ).mapValues { $0.map(\.coordinate) }
                for annotation in toAdd {
                    let leavingClusters = leavingByLayer[annotation.layer] ?? []
                    guard let index = Self.nearest(
                        to: annotation.coordinate, in: leavingClusters.map(\.coordinate), on: mapView)
                    else { continue }
                    let source = leavingClusters[index]
                    burstSources.insert(ObjectIdentifier(source))
                    pendingMoves[ObjectIdentifier(annotation)] = annotation.coordinate
                    annotation.coordinate = source.coordinate
                }
            }
            if canAnimate {
                retire(toRemove, into: enteringByLayer, burstSources: burstSources, on: mapView)
            } else if !toRemove.isEmpty {
                mapView.removeAnnotations(toRemove)
            }

            if !toAdd.isEmpty {
                mapView.addAnnotations(toAdd)
            }
        }

        private func retire(
            _ annotations: [FeatureAnnotation],
            into clustersByLayer: [PlaceCategory: [CLLocationCoordinate2D]],
            burstSources: Set<ObjectIdentifier>,
            on mapView: MKMapView
        ) {
            var immediate: [MKAnnotation] = []
            for annotation in annotations {
                let id = ObjectIdentifier(annotation)
                // Off-screen annotations have no view and nothing to animate.
                guard let view = mapView.view(for: annotation) else {
                    immediate.append(annotation)
                    continue
                }
                retiring.insert(id)
                let shrinks = burstSources.contains(id)
                let clusters = clustersByLayer[annotation.layer] ?? []
                let target = shrinks
                    ? nil
                    : Self.nearest(to: annotation.coordinate, in: clusters, on: mapView).map { clusters[$0] }
                UIView.animate(
                    withDuration: Self.transitionDuration, delay: 0,
                    options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]
                ) {
                    view.alpha = 0
                    if let target {
                        annotation.coordinate = target
                    } else if shrinks {
                        view.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
                    }
                } completion: { [weak self, weak mapView] _ in
                    self?.retiring.remove(id)
                    mapView?.removeAnnotation(annotation)
                }
            }
            if !immediate.isEmpty {
                mapView.removeAnnotations(immediate)
            }
        }

        func mapView(_ mapView: MKMapView, didAdd views: [MKAnnotationView]) {
            let reduceMotion = UIAccessibility.isReduceMotionEnabled
            for view in views {
                if view.annotation is MKUserLocation {
                    // Drawn on top, but a tap goes through to the pin or cluster under the dot.
                    view.isEnabled = false
                    view.canShowCallout = false
                    placeUserLocationView(view, on: mapView)
                    continue
                }
                guard let annotation = view.annotation as? FeatureAnnotation else { continue }
                let target = pendingMoves.removeValue(forKey: ObjectIdentifier(annotation))
                view.alpha = 0
                if !reduceMotion {
                    view.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
                }
                UIView.animate(
                    withDuration: Self.transitionDuration, delay: 0,
                    usingSpringWithDamping: 0.85, initialSpringVelocity: 0,
                    options: [.allowUserInteraction]
                ) {
                    view.alpha = 1
                    view.transform = .identity
                    if let target {
                        annotation.coordinate = target
                    }
                }
            }
        }

        private static func nearest(
            to coordinate: CLLocationCoordinate2D,
            in candidates: [CLLocationCoordinate2D],
            on mapView: MKMapView
        ) -> Int? {
            guard !candidates.isEmpty else { return nil }
            let point = mapView.convert(coordinate, toPointTo: mapView)
            var best: (index: Int, distance: CGFloat)?
            for (index, candidate) in candidates.enumerated() {
                let other = mapView.convert(candidate, toPointTo: mapView)
                let distance = hypot(other.x - point.x, other.y - point.y)
                if distance <= memberRadius, distance < (best?.distance ?? .infinity) {
                    best = (index, distance)
                }
            }
            return best?.index
        }

        // MARK: - Selected pin

        /// Restyles the pins of the old and the new selection. The look follows the toilet id,
        /// not MapKit's selection, which a tap clears at once (so the next tap on the same pin
        /// selects it again) and which an annotation replaced by a refresh would lose.
        func updateSelection(to id: String?, on mapView: MKMapView) {
            let changed = Set([selectedToiletID, id].compactMap { $0 })
            selectedToiletID = id
            for annotation in mapView.annotations {
                guard let pin = annotation as? ToiletAnnotation, changed.contains(pin.toiletID),
                    !retiring.contains(ObjectIdentifier(pin)),
                    let view = mapView.view(for: pin)
                else { continue }
                if pin.toiletID == id {
                    style(view, for: pin, traits: mapView.traitCollection)
                    Self.grow(view)
                } else {
                    shrink(view, for: pin, on: mapView)
                }
            }
        }

        /// What a pin's look depends on: its icon, and whether its card is open.
        private func style(_ view: MKAnnotationView, for annotation: ToiletAnnotation, traits: UITraitCollection) {
            let isSelected = annotation.toiletID == selectedToiletID
            Self.setImage(Self.pinImage(for: annotation, selected: isSelected, traits: traits), on: view)
            // Toilets on top of the other layers, and the selected pin on top of everything,
            // including the server cluster it is also counted in.
            view.zPriority = isSelected ? .max : Self.zPriority(for: annotation.layer, isCluster: false)
            // Here, not only when the view is made: a pin that stays on the map for hours must
            // not keep saying "open" after closing time.
            view.accessibilityValue = Self.accessibilityValue(for: annotation)
            if isSelected {
                view.accessibilityTraits.insert(.selected)
            } else {
                view.accessibilityTraits.remove(.selected)
            }
        }

        /// Sets an annotation view's image at once. MapKit draws it in a sublayer of its own and
        /// adds a 0.25-s animation of that sublayer's size, position and content to every change,
        /// which neither `performWithoutAnimation` nor disabled actions stop: a pin leaving its
        /// selected look jumped back to the selected size and shrank from there, and a recycled
        /// view resized from the image it showed before.
        private static func setImage(_ image: UIImage?, on view: MKAnnotationView) {
            view.image = image
            for sublayer in view.layer.sublayers ?? [] {
                for key in ["position", "bounds", "contents"] {
                    sublayer.removeAnimation(forKey: key)
                }
            }
        }

        /// Draws every pin and badge on the map again, for the map's current settings.
        func redrawImages(on mapView: MKMapView) {
            let traits = mapView.traitCollection
            for annotation in mapView.annotations {
                guard let view = mapView.view(for: annotation) else { continue }
                switch annotation {
                case let pin as ToiletAnnotation:
                    style(view, for: pin, traits: traits)
                case let cluster as ServerClusterAnnotation:
                    Self.setImage(MakiIconProvider.clusterBadge(
                        count: cluster.count, category: cluster.layer, traits: traits), on: view)
                case let cluster as MKClusterAnnotation:
                    Self.setImage(MakiIconProvider.clusterBadge(
                        count: cluster.memberAnnotations.count, traits: traits), on: view)
                default:
                    break
                }
            }
        }

        private static let pinSize: CGFloat = 30

        /// The selected image at the scale where its coloured disc is exactly the plain pin, so
        /// the two looks hand over without the disc or its glyph jumping in size.
        private static let plainPinTransform = CGAffineTransform(
            scaleX: 1 / MakiIconProvider.selectedPinScale, y: 1 / MakiIconProvider.selectedPinScale)

        private static func pinImage(for annotation: ToiletAnnotation, selected: Bool, traits: UITraitCollection) -> UIImage? {
            let size: CGFloat = selected ? pinSize * MakiIconProvider.selectedPinScale : pinSize
            let key: String
            let pin: UIImage?
            switch annotation.layer {
            case .toilet:
                let iconName = annotation.toilet.symbolName
                key = "pin:\(iconName):\(size)"
                pin = MakiIconProvider.icon(named: iconName, pointSize: size, traits: traits)
            case .water, .changing:
                key = "layer:\(annotation.layer.rawValue):\(size)"
                pin = MakiIconProvider.layerIcon(annotation.layer, pointSize: size, traits: traits)
            }
            guard selected, let pin else { return pin }
            return MakiIconProvider.selectedPin(pin, cacheKey: key, traits: traits)
        }

        /// The pin grows into its selected look on a spring that settles with a little overshoot,
        /// so a tap visibly lands on the pin it opened.
        private static func grow(_ view: MKAnnotationView) {
            guard !UIAccessibility.isReduceMotionEnabled else { return }
            view.layer.removeAllAnimations()
            view.alpha = 1
            view.transform = plainPinTransform
            UIView.animate(
                withDuration: 0.4, delay: 0,
                usingSpringWithDamping: 0.6, initialSpringVelocity: 0,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                view.transform = .identity
            }
        }

        /// The pin keeps its selected image while it shrinks and takes the plain one only at the
        /// plain pin's size. Swapping first blew the plain pin up to the ring's size, so it
        /// seemed to grow before it shrank.
        private func shrink(_ view: MKAnnotationView, for pin: ToiletAnnotation, on mapView: MKMapView) {
            style(view, for: pin, traits: mapView.traitCollection)
            guard !UIAccessibility.isReduceMotionEnabled else { return }
            Self.setImage(Self.pinImage(for: pin, selected: true, traits: mapView.traitCollection), on: view)
            view.layer.removeAllAnimations()
            view.alpha = 1
            // A curve, not a spring: the completion swaps the image, so it must come the moment
            // the pin stops moving, where a spring's long tail left the ring on for a beat.
            UIView.animate(
                withDuration: 0.2, delay: 0,
                options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]
            ) {
                view.transform = Self.plainPinTransform
            } completion: { [weak self, weak view, weak mapView] _ in
                // Not if the pin was selected again meanwhile, or its view now shows another one.
                guard let self, let view, let mapView, view.annotation === pin,
                    pin.toiletID != self.selectedToiletID
                else { return }
                self.style(view, for: pin, traits: mapView.traitCollection)
                view.transform = .identity
            }
        }

        // MARK: - Camera

        func submit(_ request: CameraRequest?, on mapView: MKMapView) {
            cameraQueue.submit(request)
            guard cameraQueue.pending != nil else { return }
            if mapView.bounds.isEmpty {
                // Before the first layout: at once, so the first frame already shows it.
                applyPendingCamera(on: mapView)
            } else {
                // After SwiftUI's update pass: a move started inside it sometimes jumped
                // instead of animating.
                DispatchQueue.main.async { [weak self, weak mapView] in
                    guard let self, let mapView else { return }
                    self.applyPendingCamera(on: mapView)
                }
            }
        }

        private func applyPendingCamera(on mapView: MKMapView) {
            guard cameraQueue.pending != nil,
                let request = cameraQueue.next(
                userIsGesturing: Self.isUserGesturing(on: mapView),
                hasLayout: !mapView.bounds.isEmpty)
            else { return }
            apply(request, on: mapView)
        }

        private func apply(_ request: CameraRequest, on mapView: MKMapView) {
            // Before the first layout only a region gets here, and an animation from nowhere
            // would only be a flash.
            let animated = request.animated && !mapView.bounds.isEmpty
            Self.move(mapView, animated: animated, crossFades: request.crossFades && !mapView.bounds.isEmpty) {
                self.frame(request, on: mapView, animated: $0)
            }
        }

        /// Runs a camera move. Not animated and `crossFades`, the map dissolves from the old view to
        /// the new one in a quarter second instead of cutting: what Reduce Motion asks for in place
        /// of a flight, and the gentler way to arrive somewhere far away.
        private static func move(
            _ mapView: MKMapView, animated: Bool, crossFades: Bool, _ apply: @escaping (Bool) -> Void
        ) {
            guard !animated, crossFades else {
                apply(animated)
                return
            }
            UIView.transition(
                with: mapView, duration: 0.25, options: [.transitionCrossDissolve, .allowUserInteraction]
            ) {
                apply(false)
            }
        }

        private func frame(_ request: CameraRequest, on mapView: MKMapView, animated: Bool) {
            let size = mapView.bounds.size
            // The map's safe area is the screen's (it fills the screen), and it keeps its last
            // value while a tab switch has the map out of the window.
            let cardHeight = CameraFraming.cardHeight(
                detent: request.cardDetent, mapHeight: size.height, topSafeArea: mapView.safeAreaInsets.top)
            let insets = CameraFraming.clearInsets(
                mapSize: size, topObstruction: parent.topObstruction, cardHeight: cardHeight)
            // MapKit adds its layout margins to whatever is framed (`CameraFraming.padding`).
            let margins = mapView.layoutMargins

            switch request.target {
            case .region(let region):
                stopFollowing(on: mapView)
                mapView.setRegion(region, animated: animated)

            case .fit(let coordinates, let minimumMeters):
                let rect = CameraFraming.boundingRect(of: coordinates, minimumMeters: minimumMeters)
                guard !rect.isNull else { return }
                stopFollowing(on: mapView)
                mapView.setVisibleMapRect(
                    rect, edgePadding: CameraFraming.padding(insets, lessMargins: margins), animated: animated)

            case .focus(let coordinate, let span):
                // `setRegion` would centre it on the whole map, under the card.
                let scale = CameraFraming.scale(for: span, around: coordinate, mapSize: size)
                guard scale > 0 else { return }
                stopFollowing(on: mapView)
                let visible = CameraFraming.visibleRect(
                    placing: MKMapPoint(coordinate),
                    at: CameraFraming.clearCenter(mapSize: size, insets: insets),
                    mapSize: size, scale: scale)
                mapView.setVisibleMapRect(
                    CameraFraming.marginRect(of: visible, mapSize: size, margins: margins), animated: animated)

            case .reveal(let coordinate):
                // Narrow side room: a pin near the edge but in view stays where it is.
                let revealInsets = CameraFraming.clearInsets(
                    mapSize: size, topObstruction: parent.topObstruction, cardHeight: cardHeight,
                    side: CameraFraming.margin)
                let point = mapView.convert(coordinate, toPointTo: mapView)
                guard let target = CameraFraming.revealTarget(for: point, mapSize: size, insets: revealInsets)
                else { return }
                stopFollowing(on: mapView)
                // The current scale, so the camera pans without zooming.
                let scale = mapView.visibleMapRect.width / Double(size.width)
                let visible = CameraFraming.visibleRect(
                    placing: MKMapPoint(coordinate), at: target, mapSize: size, scale: scale)
                mapView.setVisibleMapRect(
                    CameraFraming.marginRect(of: visible, mapSize: size, margins: margins), animated: animated)
            }
        }

        /// Whether a finger is moving the map: one of MapKit's own pan, pinch or rotate
        /// recognizers has begun. They sit on the map view or a view or two inside it. Only
        /// those count: a hover recognizer stays "changed" while an iPad or Mac pointer rests
        /// on the map and would hold every request back.
        private static func isUserGesturing(on mapView: MKMapView) -> Bool {
            func isMoving(_ recognizer: UIGestureRecognizer) -> Bool {
                (recognizer is UIPanGestureRecognizer || recognizer is UIPinchGestureRecognizer
                    || recognizer is UIRotationGestureRecognizer)
                    && (recognizer.state == .began || recognizer.state == .changed)
            }
            func isGesturing(_ view: UIView, depth: Int) -> Bool {
                if view.gestureRecognizers?.contains(where: isMoving) == true {
                    return true
                }
                guard depth > 0 else { return false }
                return view.subviews.contains { isGesturing($0, depth: depth - 1) }
            }
            return isGesturing(mapView, depth: 2)
        }

        // MARK: - Region

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            if Self.isUserGesturing(on: mapView) { parent.onUserMovedMap() }
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            let newRegion = mapView.region
            // The Add tab opens its picker here. Not observed by any view, so it re-renders nothing.
            parent.store.lastMapCenter = newRegion.center
            // And the next launch opens here (design review P7). Only once laid out: before that the
            // map reports a region that is nowhere.
            if !mapView.bounds.isEmpty { MapLaunchRegion.save(newRegion) }
            // A request that arrived during a pan or pinch runs now that the finger is up.
            applyPendingCamera(on: mapView)

            let bbox: [String: Double] = [
                "minLat": newRegion.center.latitude - newRegion.span.latitudeDelta / 2,
                "maxLat": newRegion.center.latitude + newRegion.span.latitudeDelta / 2,
                "minLng": newRegion.center.longitude - newRegion.span.longitudeDelta / 2,
                "maxLng": newRegion.center.longitude + newRegion.span.longitudeDelta / 2,
            ]

            fetchTask?.cancel()
            let zoom = Self.zoomLevel(for: mapView)
            fetchTask = Task { [store = parent.store] in
                // The region has already settled (this is `regionDidChange`), so this only absorbs a
                // second change a moment later. Longer, it held the pins back after every zoom and
                // pulled a cluster's pins apart from the zoom that opened it (design review P10).
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled else { return }
                await store.fetchVisibleToilets(bbox: bbox, zoom: zoom)
            }
        }

        // MARK: - Annotation views

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is MKUserLocation { return nil }

            if let cluster = annotation as? MKClusterAnnotation {
                let identifier = "toilet-cluster"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                    ?? TapTargetAnnotationView(annotation: cluster, reuseIdentifier: identifier)
                view.annotation = cluster
                view.collisionMode = .circle
                view.displayPriority = .required
                Self.setImage(MakiIconProvider.clusterBadge(
                    count: cluster.memberAnnotations.count, traits: mapView.traitCollection), on: view)
                Self.describeCluster(view, count: cluster.memberAnnotations.count, layer: .toilet)
                view.centerOffset = .zero
                // A reused view may still carry a finished transition's state.
                view.alpha = 1
                view.transform = .identity
                return view
            }

            if let cluster = annotation as? ServerClusterAnnotation {
                // One reuse identifier per layer ("server-toilet-cluster" is the existing one),
                // so a view is never recycled across layers with the wrong tint.
                let identifier = "server-\(cluster.layer.rawValue)-cluster"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                    ?? TapTargetAnnotationView(annotation: cluster, reuseIdentifier: identifier)
                view.annotation = cluster
                view.clusteringIdentifier = nil
                view.collisionMode = .circle
                view.displayPriority = .required
                view.zPriority = Self.zPriority(for: cluster.layer, isCluster: true)
                Self.setImage(MakiIconProvider.clusterBadge(
                    count: cluster.count, category: cluster.layer, traits: mapView.traitCollection), on: view)
                Self.describeCluster(view, count: cluster.count, layer: cluster.layer)
                view.centerOffset = .zero
                // A reused view may still carry a finished transition's state.
                view.alpha = 1
                view.transform = .identity
                return view
            }

            if let toilet = annotation as? ToiletAnnotation {
                // "toilet-pin" is the existing identifier; water and changing get their own.
                let identifier = "\(toilet.layer.rawValue)-pin"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                    ?? TapTargetAnnotationView(annotation: toilet, reuseIdentifier: identifier)
                view.annotation = toilet
                // The backend has already clustered the source data. Asking
                // MapKit to cluster the remaining pins a second time makes it
                // rebuild its annotation tree while panning, which is visible as
                // hitching on dense city views.
                view.clusteringIdentifier = nil
                // Without clustering, any priority below `.required` lets MapKit silently
                // hide a pin whose icon touches a neighbour or a cluster badge — which pins
                // in adjacent server grid cells regularly do. Every server pin is drawn.
                view.collisionMode = .circle
                view.displayPriority = .required
                // Icon, z order and the selected look.
                style(view, for: toilet, traits: mapView.traitCollection)
                view.isAccessibilityElement = true
                view.accessibilityLabel = Self.accessibilityLabel(for: toilet)
                view.centerOffset = .zero
                // A reused view may still carry a finished transition's state.
                view.alpha = 1
                view.transform = .identity
                return view
            }

            return nil
        }

        // MARK: - Selection

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let annotation = view.annotation else { return }

            if let cluster = annotation as? MKClusterAnnotation {
                mapView.deselectAnnotation(cluster, animated: false)
                stopFollowing(on: mapView)
                let span = mapView.region.span
                let zoomed = MKCoordinateSpan(
                    latitudeDelta: span.latitudeDelta / 4,
                    longitudeDelta: span.longitudeDelta / 4
                )
                Self.move(mapView, animated: parent.animatesCamera, crossFades: !parent.animatesCamera) {
                    mapView.setRegion(MKCoordinateRegion(center: cluster.coordinate, span: zoomed), animated: $0)
                }
                return
            }

            if let cluster = annotation as? ServerClusterAnnotation {
                mapView.deselectAnnotation(cluster, animated: false)
                stopFollowing(on: mapView)
                let span = mapView.region.span
                let zoomed = MKCoordinateSpan(
                    latitudeDelta: span.latitudeDelta / 4,
                    longitudeDelta: span.longitudeDelta / 4
                )
                Self.move(mapView, animated: parent.animatesCamera, crossFades: !parent.animatesCamera) {
                    mapView.setRegion(MKCoordinateRegion(center: cluster.coordinate, span: zoomed), animated: $0)
                }
                return
            }

            if let toilet = annotation as? ToiletAnnotation {
                // MapKit's selection is cleared at once, so a later tap on the same pin selects
                // it again; the selected look follows `selectedToiletID` instead.
                mapView.deselectAnnotation(toilet, animated: false)
                pinTapFeedback?.impactOccurred()
                pinTapFeedback?.prepare()
                parent.onSelectToilet(toilet.toilet)
            }
        }

        // MARK: - Overlays

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let polyline = overlay as? MKPolyline else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let renderer = MKPolylineRenderer(polyline: polyline)
            renderer.lineCap = .round
            renderer.lineJoin = .round
            if polyline === routeCasing {
                renderer.strokeColor = UIColor.systemBlue.withAlphaComponent(0.4)
                renderer.lineWidth = 8
            } else {
                renderer.strokeColor = .systemBlue
                renderer.lineWidth = 5
            }
            return renderer
        }

        /// Toilets above baby changing above drinking water; a cluster sits below the pins of
        /// its own layer.
        private static func zPriority(for layer: PlaceCategory, isCluster: Bool) -> MKAnnotationViewZPriority {
            let base: Float
            switch layer {
            case .toilet: base = 900
            case .changing: base = 700
            case .water: base = 600
            }
            return MKAnnotationViewZPriority(rawValue: isCluster ? base - 100 : base)
        }

        /// The person's own dot above every pin and cluster, which MapKit's default put it under,
        /// so a city centre hid it; only the selected pin (`.max`) covers it.
        private static let userLocationZPriority = MKAnnotationViewZPriority(rawValue: 950)
        /// Wider than this, the accuracy halo (or the approximate-location circle) is no longer a
        /// dot: on top it would tint every pin inside it.
        private static let userLocationDotAccuracy: CLLocationAccuracy = 100

        /// MapKit's own zPriority for the dot, to put back while the fix is wide.
        private var defaultUserLocationZPriority: MKAnnotationViewZPriority?

        func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
            guard let view = mapView.view(for: userLocation) else { return }
            placeUserLocationView(view, on: mapView)
        }

        private func placeUserLocationView(_ view: MKAnnotationView, on mapView: MKMapView) {
            if defaultUserLocationZPriority == nil { defaultUserLocationZPriority = view.zPriority }
            let accuracy = mapView.userLocation.location?.horizontalAccuracy ?? -1
            let isDot = accuracy >= 0 && accuracy <= Self.userLocationDotAccuracy
            view.zPriority = isDot ? Self.userLocationZPriority : (defaultUserLocationZPriority ?? view.zPriority)
        }

        /// What VoiceOver says for a pin. Nil keeps MapKit's default (the title): toilets as
        /// they always were.
        private static func accessibilityLabel(for annotation: ToiletAnnotation) -> String? {
            let title = annotation.title ?? ""
            switch annotation.layer {
            case .toilet:
                return nil
            case .water, .changing:
                // An unnamed place is already titled with its layer ("Drinking water").
                return annotation.toilet.name.isEmpty
                    ? title
                    : [title, annotation.layer.label].joined(separator: ", ")
            }
        }

        /// What VoiceOver adds after the name: the kind of place and whether it is open now, so
        /// neighbouring pins with the same (often fallback) name no longer sound alike. A water
        /// point or a changing room has no toilet type, only hours; hours that are not known
        /// say nothing rather than guess.
        private static func accessibilityValue(for annotation: ToiletAnnotation) -> String? {
            let toilet = annotation.toilet
            var parts: [String] = []
            if toilet.resolvedCategory == .toilet {
                parts.append(toilet.venueType?.label ?? toilet.type.label)
            }
            if let isOpen = toilet.isOpenNow {
                parts.append(isOpen ? String(localized: "status_open") : String(localized: "status_closed"))
            }
            return parts.isEmpty ? nil : parts.joined(separator: ", ")
        }

        /// A cluster is a button that zooms in, and says how many places it stands for. Plural
        /// keys: Czech has "1 záchod", "2 záchody" and "5 záchodů".
        private static func describeCluster(_ view: MKAnnotationView, count: Int, layer: PlaceCategory) {
            view.isAccessibilityElement = true
            view.accessibilityTraits = .button
            view.accessibilityLabel = switch layer {
            case .toilet: String(localized: "a11y_cluster_toilet", defaultValue: "\(count) toilets")
            case .water: String(localized: "a11y_cluster_water", defaultValue: "\(count) drinking water spots")
            case .changing: String(localized: "a11y_cluster_changing", defaultValue: "\(count) baby changing spots")
            }
            view.accessibilityHint = String(localized: "a11y_cluster_hint", defaultValue: "Zooms the map in.")
        }

        private static func zoomLevel(for mapView: MKMapView) -> Double {
            let width = max(Double(mapView.bounds.width), 1)
            let longitudeDelta = max(mapView.region.span.longitudeDelta, 0.000_001)
            return min(22, max(0, log2((360 * width / 256) / longitudeDelta)))
        }
    }
}
