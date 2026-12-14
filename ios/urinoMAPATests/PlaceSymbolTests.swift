import Testing
import UIKit
@testable import LooCation

// One SF Symbol per place type and venue (design review S20). The map pin, the search rows and
// chips, the filter and the detail all draw `symbolName`, so a typo here is a blank icon in all
// of them at once, and two kinds sharing a glyph would be told apart by nothing.

@Suite @MainActor
struct PlaceSymbolTests {
    private var allSymbols: [String] {
        ToiletType.allCases.map(\.symbolName) + VenueType.allCases.map(\.symbolName)
    }

    @Test func everySymbolNameIsARealSymbol() {
        for name in allSymbols {
            #expect(UIImage(systemName: name) != nil, "\(name) is not an SF Symbol")
        }
    }

    /// The amenity glyphs of the search rows, the detail badges and the add and edit chips. They sit
    /// next to the place's own glyph (a hotel with Changing Places), so none may repeat one.
    private let amenitySymbols = [
        "figure.roll", "stroller.fill", "key.fill", "bed.double.fill", "cross.case.fill",
        "hand.raised.fill", "shower.fill", "drop.fill",
    ]

    @Test func noTwoTypesOrVenuesShareAGlyph() {
        #expect(Set(allSymbols).count == allSymbols.count)
    }

    @Test func noPlaceGlyphIsAlsoAnAmenityGlyph() {
        #expect(Set(allSymbols).isDisjoint(with: amenitySymbols))
        #expect(Set(amenitySymbols).count == amenitySymbols.count)
        for name in amenitySymbols {
            #expect(UIImage(systemName: name) != nil, "\(name) is not an SF Symbol")
        }
    }

    @Test func aVenueWinsOverTheTypeForTheSamePlace() {
        var toilet = Toilet(
            id: "symbol-fixture", name: "Fixture", type: .cafe, rating: 4, note: "", priceValue: 0,
            latitude: 50, longitude: 14, createdAt: Date(), createdBy: "test-user", avgRating: 4,
            reviewCount: 0)
        #expect(toilet.symbolName == ToiletType.cafe.symbolName)
        #expect(toilet.emoji == ToiletType.cafe.emoji)

        toilet.venueType = .park
        #expect(toilet.symbolName == VenueType.park.symbolName)
        #expect(toilet.emoji == VenueType.park.emoji)
    }

    @Test func aPinDrawsFromTheSameName() {
        // The pin takes the symbol name itself; a name that is no symbol draws no pin.
        for name in allSymbols {
            #expect(MakiIconProvider.icon(named: name, traits: .current) != nil, "no pin for \(name)")
        }
        #expect(MakiIconProvider.icon(named: "not.a.symbol.name", traits: .current) == nil)
    }
}
