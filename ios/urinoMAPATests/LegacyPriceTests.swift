import Foundation
import Testing
@testable import LooCation

// The price texts that imported records carry as English words (design review V20, V25): they are
// shown through the catalog, like the legacy "Free", so a Czech card does not say "Paid".

@Suite @MainActor
struct LegacyPriceTests {
    private func toilet(price: String?, priceValue: Double? = nil) -> Toilet {
        Toilet(
            id: "t", name: "Cafe", type: .public, rating: 0, note: "", price: price, priceValue: priceValue,
            latitude: 50, longitude: 14, createdAt: Date(), createdBy: "u", avgRating: 0, reviewCount: 0)
    }

    @Test func paidIsShownThroughTheCatalog() {
        let expected = String(localized: "label_paid")
        for stored in ["Paid", "paid", " PAID "] {
            #expect(toilet(price: stored).price == expected)
        }
        #expect(!toilet(price: "Paid").isFree)
    }

    @Test func anUnconfirmedFeeIsShownThroughTheCatalogAndIsNeverFree() {
        let expected = String(localized: "label_fee_unconfirmed")
        #expect(toilet(price: "Fee unconfirmed").price == expected)
        #expect(toilet(price: "fee unconfirmed").price == expected)
        #expect(!toilet(price: "Fee unconfirmed").isFree)
    }

    @Test func theFreeAndOtherTextsAreUnchanged() {
        #expect(toilet(price: "Free").price == String(localized: "label_free"))
        #expect(toilet(price: nil).price == String(localized: "label_free"))
        // Anything else an old record says is shown as stored.
        #expect(toilet(price: "50 CZK").price == "50 CZK")
    }

    @Test func anAmountWinsOverTheText() {
        #expect(toilet(price: "Paid", priceValue: 0).isFree)
        #expect(!toilet(price: "Free", priceValue: 20).isFree)
    }
}
