import Testing
import CoreLocation
import MapKit
import SwiftUI
import UIKit
@testable import LooCation

// The map camera and the selected pin (design review P2, V14 and V22): a camera request is
// applied once by identity and waits for a finger to lift, a framed pin lands between the
// controls and its card, and the pin whose card is open looks and reads as selected.

private let prague = MKCoordinateRegion(
    center: CLLocationCoordinate2D(latitude: 50.088, longitude: 14.42),
    span: MKCoordinateSpan(latitudeDelta: 0.2, longitudeDelta: 0.2))

/// iPhone 16 Pro sized map: it ignores the safe area, so it is the whole screen.
private let phone = CGSize(width: 393, height: 852)

// MARK: - Requests

@Suite struct CameraRequestQueueTests {
    @Test func theSameMoveAskedForTwiceIsTwoRequests() {
        let first = CameraRequest(target: .region(prague))
        let second = CameraRequest(target: .region(prague))
        #expect(first != second)
        #expect(first == first)
    }

    @Test func aRequestIsAppliedOnceHoweverOftenTheMapRenders() {
        var queue = CameraRequestQueue()
        let request = CameraRequest(target: .region(prague))
        queue.submit(request)
        #expect(queue.next(userIsGesturing: false, hasLayout: true)?.id == request.id)
        // `updateUIView` hands the same request over on every later render.
        queue.submit(request)
        queue.submit(request)
        #expect(queue.next(userIsGesturing: false, hasLayout: true) == nil)
    }

    /// The old bug: My location around a fix that had not moved compared equal to the region
    /// already shown and was dropped.
    @Test func aSecondRequestForTheSameRegionStillMoves() {
        var queue = CameraRequestQueue()
        queue.submit(CameraRequest(target: .region(prague)))
        _ = queue.next(userIsGesturing: false, hasLayout: true)
        let again = CameraRequest(target: .region(prague))
        queue.submit(again)
        #expect(queue.next(userIsGesturing: false, hasLayout: true)?.id == again.id)
    }

    @Test func aNewerRequestReplacesOneStillWaiting() {
        var queue = CameraRequestQueue()
        let older = CameraRequest(target: .region(prague))
        let newer = CameraRequest(target: .reveal(prague.center))
        queue.submit(older)
        queue.submit(newer)
        #expect(queue.next(userIsGesturing: false, hasLayout: true)?.id == newer.id)
        #expect(queue.next(userIsGesturing: false, hasLayout: true) == nil)
    }

    @Test func aRequestWaitsForTheFingerToLift() {
        var queue = CameraRequestQueue()
        let request = CameraRequest(target: .fit([prague.center], minimumMeters: 300))
        queue.submit(request)
        #expect(queue.next(userIsGesturing: true, hasLayout: true) == nil)
        #expect(queue.pending?.id == request.id)
        #expect(queue.next(userIsGesturing: false, hasLayout: true)?.id == request.id)
    }

    @Test func beforeTheFirstLayoutOnlyARegionGoesThrough() {
        var queue = CameraRequestQueue()
        let framed = CameraRequest(target: .focus(prague.center, span: prague.span))
        queue.submit(framed)
        #expect(queue.next(userIsGesturing: false, hasLayout: false) == nil)
        #expect(queue.next(userIsGesturing: false, hasLayout: true)?.id == framed.id)

        let region = CameraRequest(target: .region(prague), animated: false)
        queue.submit(region)
        #expect(queue.next(userIsGesturing: false, hasLayout: false)?.id == region.id)
    }

    @Test func noRequestLeavesTheWaitingOneAlone() {
        var queue = CameraRequestQueue()
        let request = CameraRequest(target: .region(prague))
        queue.submit(request)
        queue.submit(nil)
        #expect(queue.next(userIsGesturing: false, hasLayout: true)?.id == request.id)
    }
}

// MARK: - Launch region (design review P7)

@Suite struct MapLaunchRegionTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let brno = CLLocationCoordinate2D(latitude: 49.195, longitude: 16.608)
    private let saved = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 51.507, longitude: -0.128),
        span: MKCoordinateSpan(latitudeDelta: 0.03, longitudeDelta: 0.04))

    private func fix(ageMinutes: Double) -> CLLocation {
        CLLocation(
            coordinate: brno, altitude: 0, horizontalAccuracy: 10, verticalAccuracy: 10,
            timestamp: now.addingTimeInterval(-ageMinutes * 60))
    }

    @Test func aRecentFixWinsSoTheFirstFixIsASmallStep() {
        let region = MapLaunchRegion.resolve(lastFix: fix(ageMinutes: 5), saved: saved, now: now)
        #expect(region.center.latitude == brno.latitude)
        #expect(region.span.latitudeDelta == MapLaunchRegion.span.latitudeDelta)
    }

    @Test func anOldFixGivesWayToWhereTheMapWasLeft() {
        let region = MapLaunchRegion.resolve(lastFix: fix(ageMinutes: 600), saved: saved, now: now)
        #expect(region.center.latitude == saved.center.latitude)
        #expect(region.span.longitudeDelta == saved.span.longitudeDelta)
    }

    @Test func pragueOnlyWhenNothingIsKnown() {
        #expect(MapLaunchRegion.resolve(lastFix: nil, saved: nil, now: now).center.latitude == 50.088)
        #expect(MapLaunchRegion.resolve(lastFix: fix(ageMinutes: 600), saved: nil, now: now).center.latitude == brno.latitude)
    }

    @Test func theSavedRegionSurvivesARelaunchAndANowhereRegionIsNotKept() throws {
        let name = "MapLaunchRegionTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }

        #expect(MapLaunchRegion.load(from: defaults) == nil)
        MapLaunchRegion.save(saved, to: defaults)
        let loaded = try #require(MapLaunchRegion.load(from: defaults))
        #expect(loaded.center.longitude == saved.center.longitude)
        #expect(loaded.span.latitudeDelta == saved.span.latitudeDelta)

        // What a map reports before its first layout: the whole world, or nothing.
        MapLaunchRegion.save(
            MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 0, longitude: 0),
                               span: MKCoordinateSpan(latitudeDelta: 180, longitudeDelta: 360)),
            to: defaults)
        #expect(MapLaunchRegion.load(from: defaults)?.center.longitude == saved.center.longitude)
    }

    /// A first fix 1 km from where the map is: the camera glides. Beyond `glideDistance`, or when
    /// the map's place is not known, it cross-fades; under Reduce Motion it never glides.
    @Test func theFirstFixGlidesWhenNearAndCrossFadesWhenFarOrUnknownOrUnderReduceMotion() throws {
        let center = prague.center
        let near = CLLocation(latitude: center.latitude + 0.009, longitude: center.longitude)   // about 1 km
        let far = CLLocation(latitude: 49.195, longitude: 16.608)                                // Brno

        let glide = MapLaunchRegion.firstFixRequest(fix: near, mapCenter: center, reduceMotion: false)
        #expect(glide.animated)
        #expect(glide.crossFades)

        let fade = MapLaunchRegion.firstFixRequest(fix: far, mapCenter: center, reduceMotion: false)
        #expect(!fade.animated)
        #expect(fade.crossFades)

        let unknown = MapLaunchRegion.firstFixRequest(fix: near, mapCenter: nil, reduceMotion: false)
        #expect(!unknown.animated)

        let reduced = MapLaunchRegion.firstFixRequest(fix: near, mapCenter: center, reduceMotion: true)
        #expect(!reduced.animated)
        #expect(reduced.crossFades)

        guard case .region(let region) = glide.target else { Issue.record("not a region"); return }
        #expect(region.center.latitude == near.coordinate.latitude)
        #expect(region.span.latitudeDelta == MapLaunchRegion.span.latitudeDelta)
    }
}

// MARK: - Framing

@Suite struct CameraFramingTests {
    @Test func theCardIsItsDetentOfTheSheetBelowTheStatusBar() {
        #expect(CameraFraming.cardHeight(detent: 0.55, mapHeight: 852, topSafeArea: 59) == 0.55 * 793)
        #expect(CameraFraming.cardHeight(detent: 0, mapHeight: 852, topSafeArea: 59) == 0)
    }

    @Test func clearInsetsKeepPinsOffTheControlsAndTheCard() {
        let insets = CameraFraming.clearInsets(mapSize: phone, topObstruction: 170, cardHeight: 436)
        #expect(insets.top == 170 + CameraFraming.margin)
        #expect(insets.bottom == 436 + CameraFraming.margin)
        #expect(insets.left == CameraFraming.sideInset)
        #expect(insets.right == CameraFraming.sideInset)
    }

    @Test func hugeTextNeverClosesTheClearBand() {
        let small = CGSize(width: 320, height: 568)
        let insets = CameraFraming.clearInsets(mapSize: small, topObstruction: 300, cardHeight: 400)
        let band = small.height - insets.top - insets.bottom
        #expect(abs(band - CameraFraming.minimumClearHeight) < 0.001)
        // Both gave up room in proportion: the card still takes more than the controls.
        #expect(insets.top > 0)
        #expect(insets.bottom > insets.top)
    }

    @Test func nearestFramesBothEndsWithAMinimumSize() {
        let user = CLLocationCoordinate2D(latitude: 50.0870, longitude: 14.4208)
        let nextDoor = CLLocationCoordinate2D(latitude: 50.0871, longitude: 14.4209)
        let close = CameraFraming.boundingRect(of: [user, nextDoor], minimumMeters: 300)
        #expect(close.contains(MKMapPoint(user)))
        #expect(close.contains(MKMapPoint(nextDoor)))
        let metersPerPoint = 1 / MKMapPointsPerMeterAtLatitude(user.latitude)
        #expect(abs(close.width * metersPerPoint - 300) < 1)
        #expect(abs(close.height * metersPerPoint - 300) < 1)

        // Far apart, the rect is exactly the two points.
        let far = CLLocationCoordinate2D(latitude: 50.10, longitude: 14.45)
        let wide = CameraFraming.boundingRect(of: [user, far], minimumMeters: 300)
        #expect(abs(wide.width - abs(MKMapPoint(far).x - MKMapPoint(user).x)) < 0.001)
        #expect(abs(wide.height - abs(MKMapPoint(far).y - MKMapPoint(user).y)) < 0.001)

        #expect(CameraFraming.boundingRect(of: [], minimumMeters: 300).isNull)
    }

    @Test func visibleRectShowsThePointWhereAsked() {
        let point = MKMapPoint(CLLocationCoordinate2D(latitude: 50.087, longitude: 14.42))
        let rect = CameraFraming.visibleRect(
            placing: point, at: CGPoint(x: 196.5, y: 300), mapSize: phone, scale: 10)
        #expect(abs((point.x - rect.minX) / 10 - 196.5) < 1e-6)
        #expect(abs((point.y - rect.minY) / 10 - 300) < 1e-6)
        // The map's own aspect ratio, so MapKit has nothing to refit.
        #expect(abs(rect.width / rect.height - Double(phone.width / phone.height)) < 1e-9)
    }

    @Test func aSpanFitsTheWayARegionDoes() {
        let center = CLLocationCoordinate2D(latitude: 50, longitude: 14)
        // A square span on a tall screen is limited by its width.
        let square = MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
        let byWidth = MKMapSize.world.width * 0.02 / 360 / Double(phone.width)
        #expect(abs(CameraFraming.scale(for: square, around: center, mapSize: phone) - byWidth) < 1e-9)
        // A tall span is limited by its height.
        let tall = MKCoordinateSpan(latitudeDelta: 0.2, longitudeDelta: 0.001)
        #expect(CameraFraming.scale(for: tall, around: center, mapSize: phone) > byWidth * 5)
        #expect(CameraFraming.scale(for: square, around: center, mapSize: .zero) == 0)
    }

    /// V14 for a search result: the toilet lands in the middle of the band above its card,
    /// not in the middle of the screen, where the card would cover it.
    @Test func aSearchResultLandsAboveItsCard() {
        let toilet = CLLocationCoordinate2D(latitude: 50.087, longitude: 14.42)
        let card = CameraFraming.cardHeight(detent: 0.55, mapHeight: phone.height, topSafeArea: 59)
        let insets = CameraFraming.clearInsets(mapSize: phone, topObstruction: 170, cardHeight: card)
        let span = MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
        let scale = CameraFraming.scale(for: span, around: toilet, mapSize: phone)
        let rect = CameraFraming.visibleRect(
            placing: MKMapPoint(toilet), at: CameraFraming.clearCenter(mapSize: phone, insets: insets),
            mapSize: phone, scale: scale)
        let screenY = (MKMapPoint(toilet).y - rect.minY) / scale
        #expect(screenY > Double(insets.top))
        #expect(screenY < Double(phone.height - card) - Double(CameraFraming.margin))
    }

    /// MapKit frames inside the layout margins (status bar 62, tab bar 83 plus the 16 kept for
    /// the attribution) and adds edge padding on top of them. Measured in the simulator: without
    /// this, Nearest framed into 54 pt instead of 215 and came out four times too wide.
    @Test func paddingAndRectsAllowForMapKitsLayoutMargins() {
        let margins = UIEdgeInsets(top: 62, left: 0, bottom: 99, right: 0)
        let insets = UIEdgeInsets(top: 188, left: 48, bottom: 470.6, right: 48)
        let padding = CameraFraming.padding(insets, lessMargins: margins)
        #expect(padding.top == 126)
        #expect(abs(padding.bottom - 371.6) < 0.001)
        #expect(padding.left == 48)
        // Less inset than margin: MapKit's margin alone already keeps it clear.
        #expect(CameraFraming.padding(UIEdgeInsets(top: 24, left: 0, bottom: 24, right: 0), lessMargins: margins)
            == .zero)

        let size = CGSize(width: 402, height: 874)
        let visible = MKMapRect(x: 1000, y: 2000, width: 4020, height: 8740)
        let inner = CameraFraming.marginRect(of: visible, mapSize: size, margins: margins)
        // 10 map points per screen point: the margins come off in proportion.
        #expect(abs(inner.minY - (2000 + 620)) < 1e-6)
        #expect(abs(inner.height - (8740 - 1610)) < 1e-6)
        #expect(inner.minX == visible.minX)
        #expect(inner.width == visible.width)
    }

    @Test func revealMovesOnlyAPinThatIsCovered() {
        let insets = CameraFraming.clearInsets(
            mapSize: phone, topObstruction: 170, cardHeight: 436, side: CameraFraming.margin)
        let middle = CameraFraming.clearCenter(mapSize: phone, insets: insets).y
        // In the clear band, near the edge: the camera stays.
        #expect(CameraFraming.revealTarget(for: CGPoint(x: 30, y: 300), mapSize: phone, insets: insets) == nil)
        // Under the card: up to the middle of the band, same x.
        #expect(CameraFraming.revealTarget(for: CGPoint(x: 120, y: 700), mapSize: phone, insets: insets)
            == CGPoint(x: 120, y: middle))
        // Under the chips at the very edge: both axes.
        #expect(CameraFraming.revealTarget(for: CGPoint(x: 5, y: 40), mapSize: phone, insets: insets)
            == CGPoint(x: insets.left, y: middle))
    }
}

// MARK: - Selected pin

@Suite @MainActor
struct SelectedPinTests {
    func toilet(_ id: String) -> Toilet {
        Toilet(id: id, name: "Fixture \(id)", type: .public, rating: 4, note: "", priceValue: 0,
               latitude: 50, longitude: 14, createdAt: Date(timeIntervalSince1970: 1_700_000_000),
               createdBy: "test-user", avgRating: 4, reviewCount: 0)
    }

    @Test func theSelectedPinIsLargerOnTopAndSaysSo() throws {
        let map = AppleMapViewRepresentable(
            cameraRequest: nil, selectedToiletID: nil, onSelectToilet: { _ in }, features: [],
            routeID: nil, routeCoordinates: [], colorScheme: .light, showUserLocation: false)
        let coordinator = map.makeCoordinator()
        let mapView = MKMapView(frame: CGRect(origin: .zero, size: phone))
        coordinator.updateSelection(to: "a", on: mapView)

        let selected = try #require(coordinator.mapView(mapView, viewFor: ToiletAnnotation(toilet: toilet("a"))))
        let other = try #require(coordinator.mapView(mapView, viewFor: ToiletAnnotation(toilet: toilet("b"))))
        let selectedWidth = try #require(selected.image?.size.width)
        let otherWidth = try #require(other.image?.size.width)
        #expect(selectedWidth > otherWidth * MakiIconProvider.selectedPinScale)
        #expect(selected.zPriority == .max)
        #expect(other.zPriority != .max)
        #expect(selected.accessibilityTraits.contains(.selected))
        #expect(!other.accessibilityTraits.contains(.selected))

        // Closing the card: the same pin is drawn plain again.
        coordinator.updateSelection(to: nil, on: mapView)
        let plain = try #require(coordinator.mapView(mapView, viewFor: ToiletAnnotation(toilet: toilet("a"))))
        #expect(plain.image?.size.width == otherWidth)
        #expect(!plain.accessibilityTraits.contains(.selected))
    }
}
