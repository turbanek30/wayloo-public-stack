import Testing
import Foundation
@testable import LooCation

// The one "Place" picker of the Add and Edit forms and the "Kind of Place" filter list
// (design review S45), and which name a toilet is shown under (S46).

@Suite
struct PlaceChoiceTests {
    @Test func aVenueShowsInPlaceOfTheType() {
        #expect(PlaceChoice.current(type: .cafe, venue: nil) == .type(.cafe))
        #expect(PlaceChoice.current(type: .cafe, venue: .library) == .venue(.library))
    }

    @Test func pickingATypeClearsTheVenue() {
        let applied = PlaceChoice.applying(.type(.hotel), type: .public, venue: .park)
        #expect(applied.type == .hotel)
        #expect(applied.venue == nil)
    }

    @Test func pickingAVenueOnAPlainTypeBecomesPublic() {
        // A park is not a café: a type that was only picked for lack of a better one goes.
        let applied = PlaceChoice.applying(.venue(.park), type: .cafe, venue: nil)
        #expect(applied.type == .public)
        #expect(applied.venue == .park)
    }

    @Test func switchingBetweenVenuesKeepsTheType() {
        let applied = PlaceChoice.applying(.venue(.library), type: .restaurant, venue: .park)
        #expect(applied.type == .restaurant)
        #expect(applied.venue == .library)
    }

    @Test func everyTypeAndVenueIsOfferedOnceWithOtherLast() {
        let all = PlaceChoice.all
        #expect(Set(all.map(\.id)).count == all.count)
        #expect(all.count == ToiletType.allCases.count + VenueType.allCases.count)
        #expect(all.last == .type(.other))
        for type in ToiletType.allCases { #expect(all.contains(.type(type))) }
        for venue in VenueType.allCases { #expect(all.contains(.venue(venue))) }
    }
}

@Suite
struct PlaceKindSelectionTests {
    private let all = Set(ToiletType.allCases)

    @Test func everyTypeSelectedDrawsAsNothingChecked() {
        for type in ToiletType.allCases {
            #expect(!PlaceKindSelection.isChecked(type, in: all))
        }
    }

    @Test func theFirstTapNarrowsToThatType() {
        #expect(PlaceKindSelection.toggled(.cafe, in: all) == [.cafe])
        #expect(PlaceKindSelection.isChecked(.cafe, in: [.cafe]))
        #expect(!PlaceKindSelection.isChecked(.hotel, in: [.cafe]))
    }

    @Test func furtherTapsAddAndRemove() {
        var selected = PlaceKindSelection.toggled(.cafe, in: all)
        selected = PlaceKindSelection.toggled(.hotel, in: selected)
        #expect(selected == [.cafe, .hotel])
        selected = PlaceKindSelection.toggled(.cafe, in: selected)
        #expect(selected == [.hotel])
    }

    @Test func uncheckingTheLastOneIsNoFilterAgain() {
        #expect(PlaceKindSelection.toggled(.cafe, in: [.cafe]) == all)
        #expect(PlaceKindSelection.toggled(.cafe, in: []) == [.cafe])
    }
}

@Suite
struct ToiletDisplayNameTests {
    private func toilet(_ name: String) -> Toilet {
        Toilet(id: "t", name: name, type: .public, rating: 0, note: "", latitude: 50, longitude: 14,
               createdAt: Date(), createdBy: "", avgRating: 0, reviewCount: 0)
    }

    private var fallback: String { String(localized: "toilet_fallback_name", defaultValue: "Public Toilet") }

    @Test func aNamelessToiletAndAnImportersPlaceholderGetTheFallback() {
        #expect(toilet("").displayName == fallback)
        #expect(toilet("Point 1234").displayName == fallback)
    }

    /// The old rule was `hasPrefix("Point ")`, which renamed real places.
    @Test func aRealNameStartingWithPointIsKept() {
        #expect(toilet("Point Walter Changerooms").displayName == "Point Walter Changerooms")
        #expect(toilet("Point 12 Cafe").displayName == "Point 12 Cafe")
        #expect(toilet("Point ").displayName == "Point ")
        #expect(toilet("Point 50.0, 14.0").displayName == "Point 50.0, 14.0")
    }
}
