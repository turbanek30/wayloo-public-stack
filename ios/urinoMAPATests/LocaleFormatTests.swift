import Foundation
import Testing
@testable import LooCation

// The shared formatter for distances, durations and ratings (design review S41, V2). The words
// and units are the system's and depend on the language, so the tests look at the figures and
// the separators, in locales whose conventions differ: Czech (metric, decimal comma), the US
// (miles and feet) and the UK (point, miles).

@Suite
struct LocaleFormatTests {
    private let czech = Locale(identifier: "cs_CZ")
    private let us = Locale(identifier: "en_US")
    private let portugal = Locale(identifier: "pt_BR")

    @Test func distanceUnderAKilometreIsRoundedToTenMeters() {
        #expect(LocaleFormat.distance(349.6, locale: czech) == LocaleFormat.distance(350, locale: czech))
        #expect(LocaleFormat.distance(352, locale: czech) == LocaleFormat.distance(350, locale: czech))
        #expect(LocaleFormat.distance(347, locale: czech) == LocaleFormat.distance(350, locale: czech))
        #expect(LocaleFormat.distance(350, locale: czech).contains("350"))
    }

    @Test func distanceUsesTheReadersDecimalSeparator() {
        // Czech and Portuguese write a comma; the app and the Live Activity must agree on it.
        #expect(LocaleFormat.distance(1234, locale: czech).contains("1,2"))
        #expect(LocaleFormat.distance(1234, locale: portugal).contains("1,2"))
        #expect(!LocaleFormat.distance(1234, locale: czech).contains("1.2"))
    }

    @Test func distanceFollowsTheRegionsUnits() {
        // The US reads miles and feet, not metres.
        let american = LocaleFormat.distance(350, locale: us)
        #expect(!american.contains("350"))
        #expect(american.contains("ft") || american.contains("mi"))
    }

    @Test func distanceIsNeverNegative() {
        #expect(LocaleFormat.distance(-12, locale: czech).contains("0"))
        #expect(!LocaleFormat.distance(-12, locale: czech).contains("-"))
    }

    @Test func spokenDistanceKeepsTheFigureOfTheDrawnOne() {
        #expect(LocaleFormat.spokenDistance(349.6, locale: czech).contains("350"))
        #expect(LocaleFormat.spokenDistance(1234, locale: czech).contains("1,2"))
        // Spelled out: more than the abbreviation.
        #expect(LocaleFormat.spokenDistance(350, locale: czech).count > LocaleFormat.distance(350, locale: czech).count)
    }

    @Test func durationIsNeverZeroWhileTimeIsLeft() {
        #expect(LocaleFormat.duration(30, locale: czech).contains("1"))
        #expect(LocaleFormat.spokenDuration(30, locale: czech).contains("1"))
        // Nothing left is a plain zero, not an empty string.
        #expect(LocaleFormat.duration(0, locale: czech).contains("0"))
        #expect(LocaleFormat.spokenDuration(0, locale: czech).contains("0"))
        #expect(LocaleFormat.spokenDuration(-5, locale: czech).contains("0"))
    }

    @Test func durationSaysHoursAndMinutes() {
        let fiveMinutes = LocaleFormat.spokenDuration(5 * 60 + 20, locale: us)
        #expect(fiveMinutes.contains("5") && !fiveMinutes.contains("20"))

        let ninety = LocaleFormat.spokenDuration(90 * 60, locale: us)
        #expect(ninety.contains("1") && ninety.contains("30"))
        let short = LocaleFormat.duration(65 * 60, locale: czech)
        #expect(short.contains("1") && short.contains("5"))

        // A whole hour has no minutes part to say.
        let hour = LocaleFormat.spokenDuration(60 * 60, locale: us)
        #expect(hour.contains("1") && !hour.contains("0"))
    }

    @Test func ratingHasOneDecimalInTheReadersSeparator() {
        #expect(LocaleFormat.rating(4.6, locale: czech) == "4,6")
        #expect(LocaleFormat.rating(4.6, locale: us) == "4.6")
        #expect(LocaleFormat.rating(4, locale: czech) == "4,0")
    }

    /// The widget target carries its own copy (it cannot reach the app's code); a drift between
    /// the two would bring back "1.2 km" against "1,2 km". Both reach the test bundle through
    /// symbolic links in `Fixtures/`, as the string catalogs do (see LocalizationCatalogTests).
    @Test func theWidgetCopyIsByteIdentical() throws {
        let app = try #require(Bundle(for: BundleToken.self).url(forResource: "LocaleFormatApp", withExtension: "txt"))
        let widget = try #require(Bundle(for: BundleToken.self).url(forResource: "LocaleFormatWidget", withExtension: "txt"))
        #expect(try Data(contentsOf: app) == Data(contentsOf: widget))
    }
}

private final class BundleToken {}
