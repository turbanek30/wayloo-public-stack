import Foundation
import Testing
@testable import LooCation

// Opening hours as text (design review S47): the importers' OSM syntax in the reader's language.
// The day names come from the system for the locale, so the tests use two whose names differ.

@Suite
struct OpeningHoursFormatTests {
    private let czech = Locale(identifier: "cs_CZ")
    private let us = Locale(identifier: "en_US")

    @Test func rulesNameTheDaysInTheReadersLanguage() {
        let raw = "Mo-Fr 08:00-18:00; Sa 09:00-12:00"
        #expect(OpeningHoursFormat.rules(raw, locale: us) == "Monday–Friday: 08:00–18:00\nSaturday: 09:00–12:00")
        // Czech weekdays are lower case in the dictionary; a line starts with a capital.
        #expect(OpeningHoursFormat.rules(raw, locale: czech) == "Pondělí–pátek: 08:00–18:00\nSobota: 09:00–12:00")
    }

    @Test func rulesReadListsOfDaysAndSplitIntervals() {
        #expect(OpeningHoursFormat.rules("Mo,We,Fr 09:00-17:00", locale: us) == "Monday, Wednesday, Friday: 09:00–17:00")
        #expect(OpeningHoursFormat.rules("Mo-We,Su 09:00-12:00,13:00-17:00", locale: us)
            == "Monday–Wednesday, Sunday: 09:00–12:00, 13:00–17:00")
    }

    @Test func aDayThatIsOffIsClosed() {
        let closed = String(localized: "Closed", locale: us)
        #expect(OpeningHoursFormat.rules("Su off", locale: us) == "Sunday: \(closed)")
    }

    @Test func aRoundTheClockPlaceIsAlwaysOpen() {
        #expect(OpeningHoursFormat.rules("24/7", locale: us) == String(localized: "hours_always_open", defaultValue: "Always open", locale: us))
    }

    @Test func aRuleItDoesNotUnderstandIsKeptAsWritten() {
        // Half a translation would be worse than none.
        #expect(OpeningHoursFormat.rules("PH off", locale: us) == "PH off")
        #expect(OpeningHoursFormat.rules("Mo-Fr sunrise-sunset", locale: us) == "Mo-Fr sunrise-sunset")
        #expect(OpeningHoursFormat.rules("Jan-Mar Mo-Fr 08:00-18:00", locale: us) == "Jan-Mar Mo-Fr 08:00-18:00")
        // The understood rules of the same text are still translated.
        #expect(OpeningHoursFormat.rules("Mo 08:00-18:00; PH off", locale: us) == "Monday: 08:00–18:00\nPH off")
    }

    @Test func aQuotedOsmCommentStaysAsWritten() {
        // The importer's own words after the times are not translated, but they are not lost either.
        #expect(OpeningHoursFormat.rules("Mo-Su 08:00-16:00 \"Closing may be later seasonally\"", locale: us)
            == "Monday–Sunday: 08:00–16:00 \"Closing may be later seasonally\"")
    }

    @Test func emptyRulesAreDropped() {
        #expect(OpeningHoursFormat.rules("Mo 08:00-18:00;", locale: us) == "Monday: 08:00–18:00")
        #expect(OpeningHoursFormat.rules("  ", locale: us) == "")
    }

    @Test func theWeekIsSortedFromMondayAndNamesEveryDay() {
        func day(_ weekday: Int, closed: Bool = false, from: String? = nil, to: String? = nil) -> OpeningHoursDay {
            OpeningHoursDay(
                weekday: weekday, isClosed: closed ? 1 : 0, openFrom: from, openTo: to,
                timezone: "Europe/Prague", scope: "toilet", qualifier: nil)
        }
        let text = OpeningHoursFormat.week(
            [day(7, closed: true), day(1, from: "08:00", to: "18:00"), day(0), day(2)], locale: us)
        let lines = text.components(separatedBy: "\n")
        // Weekday 0 is not a day; the rest start on Monday and end on Sunday.
        #expect(lines.count == 3)
        #expect(lines[0] == "Monday: 08:00 – 18:00")
        #expect(lines[1] == "Tuesday: \(String(localized: "status_hours_unknown", locale: us))")
        #expect(lines[2] == "Sunday: \(String(localized: "Closed", locale: us))")
    }

    @Test func theWeekStartsEveryLineWithACapital() {
        let monday = OpeningHoursDay(
            weekday: 1, isClosed: 0, openFrom: "08:00", openTo: "18:00", timezone: "Europe/Prague", scope: "toilet",
            qualifier: nil)
        #expect(OpeningHoursFormat.week([monday], locale: czech) == "Pondělí: 08:00 – 18:00")
    }
}
