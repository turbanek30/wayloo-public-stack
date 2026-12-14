import Foundation
import Testing
@testable import LooCation

/// Fixes from the 2026-11-09 release check (docs/ios-release-check-2026-11-09.md).
@MainActor
struct ReleaseCheckFixTests {
    // B2: the Worker's minute and the phone's differ around every minute boundary.
    @Test func openNowAnswerMayBeOneMinuteOff() {
        let now = Date(timeIntervalSince1970: 60 * 1_000_000 + 2)
        let minute = 1_000_000
        #expect(CloudflareService.isUsableOpenNowResponse(version: 2, serverMinute: minute, now: now))
        #expect(CloudflareService.isUsableOpenNowResponse(version: 2, serverMinute: minute - 1, now: now))
        #expect(CloudflareService.isUsableOpenNowResponse(version: 2, serverMinute: minute + 1, now: now))
        #expect(!CloudflareService.isUsableOpenNowResponse(version: 2, serverMinute: minute - 2, now: now))
        #expect(!CloudflareService.isUsableOpenNowResponse(version: 1, serverMinute: minute, now: now))
        #expect(!CloudflareService.isUsableOpenNowResponse(version: 2, serverMinute: nil, now: now))
    }

    // B6: a code outside the list gets its own picker row.
    @Test func currencyPickerOffersTheFormsOwnCode() {
        let listed = CurrencyDefinition.options(including: "BRL").map(\.code)
        #expect(listed == CurrencyDefinition.supported.map(\.code))
        #expect(listed.contains("PLN"))

        let unlisted = CurrencyDefinition.options(including: "MXN").map(\.code)
        #expect(unlisted.last == "MXN")
        #expect(unlisted.count == CurrencyDefinition.supported.count + 1)
        #expect(CurrencyDefinition.options(including: "").count == CurrencyDefinition.supported.count)
    }
}
