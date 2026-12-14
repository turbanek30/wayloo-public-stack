import Testing
import CoreLocation
import MapKit
@testable import LooCation

// Places in Search and following on the map (design review S50, N7): what the suggestions list
// keeps, how far a chosen place zooms, how the map travels there, and what each tap of My Location
// does and shows.

@Suite struct PlaceSuggestionTests {
    @Test func aPlaceIsListedOnceAndNeverWithoutAName() {
        let listed = PlaceSuggestion.listed([
            PlaceSuggestion(title: "Brno", subtitle: "Czechia"),
            PlaceSuggestion(title: "Brno", subtitle: "Czechia"),
            PlaceSuggestion(title: "  ", subtitle: "Czechia"),
            PlaceSuggestion(title: "Brno", subtitle: "Slovakia"),
        ])
        #expect(listed.map(\.subtitle) == ["Czechia", "Slovakia"])
    }

    @Test func atMostFourPlacesLeadTheList() {
        let many = (0..<10).map { PlaceSuggestion(title: "Place \($0)", subtitle: "") }
        let listed = PlaceSuggestion.listed(many)
        #expect(listed.count == PlaceSuggestion.limit)
        // The order is MapKit's relevance order.
        #expect(listed.first?.title == "Place 0")
    }
}

@Suite struct PlaceFocusTests {
    @Test func aCountryIsShownAtTheSizeOfACity() {
        let span = PlaceFocus.span(for: MKCoordinateSpan(latitudeDelta: 8, longitudeDelta: 12))
        #expect(span.latitudeDelta == PlaceFocus.maximumSpan)
        #expect(span.longitudeDelta == PlaceFocus.maximumSpan)
    }

    @Test func aStreetAddressStillShowsItsSurroundings() {
        let span = PlaceFocus.span(for: MKCoordinateSpan(latitudeDelta: 0.0004, longitudeDelta: 0.0006))
        #expect(span.latitudeDelta == PlaceFocus.minimumSpan)
        #expect(span.longitudeDelta == PlaceFocus.minimumSpan)
    }

    @Test func aTownKeepsItsOwnExtent() {
        let span = PlaceFocus.span(for: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.04))
        #expect(span.latitudeDelta == 0.05)
        #expect(span.longitudeDelta == 0.04)
    }

    @Test func noUsableExtentFallsBackToTheDefault() {
        for bad in [0.0, -1.0, .nan, .infinity] {
            let span = PlaceFocus.span(for: MKCoordinateSpan(latitudeDelta: bad, longitudeDelta: bad))
            #expect(span.latitudeDelta == PlaceFocus.defaultSpan)
            #expect(span.longitudeDelta == PlaceFocus.defaultSpan)
        }
    }
}

@Suite struct PlaceTravelTests {
    private let prague = CLLocationCoordinate2D(latitude: 50.088, longitude: 14.42)
    private let brno = CLLocationCoordinate2D(latitude: 49.195, longitude: 16.608)
    private let span = MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)

    @Test func aPlaceFarAwayIsReachedByACrossFadeNotAFlight() {
        let request = CameraRequest.travel(to: brno, span: span, from: prague, reduceMotion: false)
        #expect(!request.animated)
        #expect(request.crossFades)
    }

    @Test func aPlaceNextDoorIsReachedByAGlide() {
        let next = CLLocationCoordinate2D(latitude: prague.latitude + 0.01, longitude: prague.longitude)
        let request = CameraRequest.travel(to: next, span: span, from: prague, reduceMotion: false)
        #expect(request.animated)
    }

    @Test func reduceMotionAndAnUnknownMapAlwaysFade() {
        let next = CLLocationCoordinate2D(latitude: prague.latitude + 0.01, longitude: prague.longitude)
        #expect(!CameraRequest.travel(to: next, span: span, from: prague, reduceMotion: true).animated)
        #expect(!CameraRequest.travel(to: next, span: span, from: nil, reduceMotion: false).animated)
    }

    @Test func theCameraFramesThePlaceWithTheSpanItWasGiven() {
        let request = CameraRequest.travel(to: brno, span: span, from: prague, reduceMotion: false)
        guard case .focus(let coordinate, let framed) = request.target else { Issue.record("not a focus"); return }
        #expect(coordinate.latitude == brno.latitude)
        #expect(framed.latitudeDelta == span.latitudeDelta)
    }
}

@Suite struct LocationFollowTests {
    @Test func tapsGoFromOffToFollowingToHeadingAndBackToFollowing() {
        #expect(LocationFollow.afterTap(.none, headingAvailable: true) == .follow)
        #expect(LocationFollow.afterTap(.follow, headingAvailable: true) == .followWithHeading)
        #expect(LocationFollow.afterTap(.followWithHeading, headingAvailable: true) == .follow)
    }

    @Test func withoutACompassTheSecondTapEndsFollowing() {
        #expect(LocationFollow.afterTap(.none, headingAvailable: false) == .follow)
        #expect(LocationFollow.afterTap(.follow, headingAvailable: false) == .none)
    }

    @Test func theGlyphSaysTheMode() {
        #expect(LocationFollow.symbol(for: .none, isBlocked: false) == "location")
        #expect(LocationFollow.symbol(for: .follow, isBlocked: false) == "location.fill")
        #expect(LocationFollow.symbol(for: .followWithHeading, isBlocked: false) == "location.north.line.fill")
    }

    @Test func locationThatIsOffIsSlashedWhateverTheMode() {
        for mode: MKUserTrackingMode in [.none, .follow, .followWithHeading] {
            #expect(LocationFollow.symbol(for: mode, isBlocked: true) == "location.slash.fill")
        }
    }
}
