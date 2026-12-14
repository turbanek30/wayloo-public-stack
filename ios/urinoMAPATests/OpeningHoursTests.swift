import Foundation
import Testing
@testable import LooCation

@Suite(.serialized)
struct OpeningHoursTests {
    func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    func schedule(_ from: String? = "09:00", _ to: String? = "17:00", weekend: (String, String)? = nil, zone: String? = "America/New_York", raw: String? = nil, week: [OpeningHoursDay]? = nil) -> OpeningHoursSchedule {
        OpeningHoursSchedule(timezone: zone, week: week, raw: raw, from: from, to: to,
                             weekendFrom: weekend?.0, weekendTo: weekend?.1)
    }
    func week(from: String? = "08:00", to: String? = "16:00", seasonal: Bool = false, closed: Set<Int> = []) -> [OpeningHoursDay] {
        (1...7).map { day in
            OpeningHoursDay(weekday: day, isClosed: closed.contains(day) ? 1 : 0,
                            openFrom: closed.contains(day) ? nil : from, openTo: closed.contains(day) ? nil : to,
                            timezone: "America/New_York", scope: "restroom",
                            qualifier: seasonal ? "Standard hours; closing may be later seasonally." : nil)
        }
    }
    @Test func phoneZoneDoesNotChangeTheVenueClockOrWeekday() {
        let original = NSTimeZone.default
        defer { NSTimeZone.default = original }
        for phoneZone in ["Europe/Prague", "America/Los_Angeles", "Asia/Tokyo"] {
            NSTimeZone.default = TimeZone(identifier: phoneZone)!
            #expect(schedule().isOpen(at: date("2026-10-12T14:00:00Z")) == true)
            // Prague is already Saturday, NYC is still Friday 20:30.
            #expect(schedule("08:00", "21:00", weekend: ("12:00", "18:00")).isOpen(at: date("2026-10-10T00:30:00Z")) == true)
        }
    }
    @Test func openingIsInclusiveAndClosingIsExclusive() {
        #expect(schedule().isOpen(at: date("2026-10-12T13:00:00Z")) == true)
        #expect(schedule().isOpen(at: date("2026-10-12T20:59:59Z")) == true)
        #expect(schedule().isOpen(at: date("2026-10-12T21:00:00Z")) == false)
        #expect(schedule().isOpen(at: date("2026-10-12T21:00:30Z")) == false)
    }
    @Test func overnightUsesPreviousDaysScheduleAtWeekendBoundaries() {
        let s = schedule("22:00", "06:00", weekend: ("10:00", "18:00"))
        #expect(s.isOpen(at: date("2026-10-10T05:00:00Z")) == true) // Saturday 01:00, Friday carry
        #expect(s.isOpen(at: date("2026-10-10T10:00:00Z")) == false) // Saturday 06:00, carry ended
        #expect(s.isOpen(at: date("2026-10-10T18:00:00Z")) == true) // Saturday 14:00
        #expect(s.isOpen(at: date("2026-10-12T05:00:00Z")) == false) // Monday 01:00, Sunday has no carry
    }
    @Test func closedDaysOverrideLegacyProjection() {
        let s = schedule("00:00", "23:59", week: week(closed: [1, 7]))
        #expect(s.isOpen(at: date("2026-10-11T16:00:00Z")) == false)
        #expect(s.isOpen(at: date("2026-10-12T16:00:00Z")) == false)
        #expect(s.isOpen(at: date("2026-10-13T16:00:00Z")) == true)
    }
    @Test func explicitClosedDayRemainsClosedWhenPreviousDayTimesAreUnknown() {
        let s = schedule(week: week(from: nil, to: nil, closed: [1,7]))
        #expect(s.isOpen(at: date("2026-10-11T16:00:00Z")) == false)
        #expect(s.isOpen(at: date("2026-10-12T16:00:00Z")) == false)
        #expect(s.isOpen(at: date("2026-10-13T16:00:00Z")) == nil)
    }
    @Test func weeklyOvernightAndClosedFollowingDay() {
        var rows = week(closed: [6, 7])
        rows[4] = OpeningHoursDay(weekday: 5, isClosed: 0, openFrom: "22:00", openTo: "06:00", timezone: "America/New_York", scope: "restroom", qualifier: nil)
        #expect(schedule(week: rows).isOpen(at: date("2026-10-10T05:00:00Z")) == true)
        #expect(schedule(week: rows).isOpen(at: date("2026-10-10T10:00:00Z")) == false)
    }
    @Test func seasonalExtensionIsUncertainAfterStandardClosing() {
        let s = schedule(week: week(seasonal: true))
        #expect(s.isOpen(at: date("2026-10-12T15:00:00Z")) == true)
        #expect(s.isOpen(at: date("2026-10-12T20:00:00Z")) == nil)
        #expect(s.isOpen(at: date("2026-10-12T21:00:00Z")) == nil)
    }
    @Test func missingOrMalformedDataIsUnknown() {
        let instant = date("2026-10-12T14:00:00Z")
        #expect(schedule(zone: nil).isOpen(at: instant) == nil)
        #expect(schedule(zone: "Invalid/Zone").isOpen(at: instant) == nil)
        #expect(schedule("25:00", "26:00").isOpen(at: instant) == nil)
        #expect(schedule("09:00", "09:00").isOpen(at: instant) == nil)
        #expect(schedule(raw: "Mo-Fr 09:00-17:00; PH off").isOpen(at: instant) == nil)
        #expect(schedule(week: Array(week().prefix(1))).isOpen(at: date("2026-10-13T14:00:00Z")) == nil)
        #expect(schedule(week: week(from: nil, to: nil)).isOpen(at: instant) == nil)
    }
    @Test func documented24HourAndAlwaysClosedSchedulesNeedNoZone() {
        #expect(schedule(zone: nil, raw: "24/7").isOpen(at: date("2026-10-12T23:59:59Z")) == true)
        #expect(schedule(zone: nil, raw: "Mo-Su off").isOpen(at: date("2026-10-12T14:00:00Z")) == false)
        #expect(schedule("00:00", "24:00").isOpen(at: date("2026-10-12T23:59:59Z")) == true)
    }
    @Test func springForwardAndFallBackFollowNewYorkWallClock() {
        let s = schedule("00:00", "04:00")
        #expect(s.isOpen(at: date("2026-03-08T06:30:00Z")) == true)
        #expect(s.isOpen(at: date("2026-03-08T07:30:00Z")) == true)
        #expect(s.isOpen(at: date("2026-03-08T08:00:00Z")) == false)
        let repeated = schedule("01:00", "02:00")
        #expect(repeated.isOpen(at: date("2026-11-01T05:30:00Z")) == true)
        #expect(repeated.isOpen(at: date("2026-11-01T06:30:00Z")) == true)
        #expect(repeated.isOpen(at: date("2026-11-01T07:00:00Z")) == false)
    }
    /// Owner decision 2026-10-11: "Open now" keeps unknown hours and unknown zones
    /// (as WayLoo 2.4.2 and the Worker do); only a known-closed schedule is dropped.
    @Test func openNowFilterKeepsUnknownAndDropsOnlyKnownClosed() {
        let evening = date("2026-10-12T23:00:00Z") // Monday 19:00 in New York
        let noon = date("2026-10-12T16:00:00Z") // Monday 12:00 in New York
        // Unknown schedule: no hours at all, an open day without times, a missing day.
        #expect(schedule(nil, nil).passesOpenNowFilter(at: evening))
        #expect(schedule(nil, nil, zone: nil).passesOpenNowFilter(at: evening))
        #expect(schedule(week: week(from: nil, to: nil)).passesOpenNowFilter(at: evening))
        #expect(schedule(week: Array(week().dropFirst())).passesOpenNowFilter(at: evening))
        #expect(schedule(raw: "Mo-Fr 09:00-17:00; PH off").passesOpenNowFilter(at: evening))
        // Unknown zone, even though 09:00-17:00 would be closed at 19:00 New York time.
        #expect(schedule(zone: nil).passesOpenNowFilter(at: evening))
        #expect(schedule(zone: "Invalid/Zone").passesOpenNowFilter(at: evening))
        // The uncertain seasonal extension after the standard close.
        #expect(schedule(week: week(seasonal: true)).passesOpenNowFilter(at: evening))
        // Known open.
        #expect(schedule().passesOpenNowFilter(at: noon))
        #expect(schedule(zone: nil, raw: "24/7").passesOpenNowFilter(at: evening))
        // Known closed.
        #expect(!schedule().passesOpenNowFilter(at: evening))
        #expect(!schedule(week: week(closed: [1])).passesOpenNowFilter(at: noon))
        #expect(!schedule(week: week()).passesOpenNowFilter(at: evening))
        #expect(!schedule(zone: nil, raw: "Mo-Su off").passesOpenNowFilter(at: noon))
    }
    /// Owner decision 2026-10-12: without listed hours the app shows no opening hours,
    /// so a schedule that lists nothing must never have a known state that gets hidden.
    @Test func hoursAreListedOnlyWhenSomethingIsKnown() {
        let unlisted = [
            schedule(nil, nil),
            schedule(nil, nil, zone: nil),
            schedule("09:00", nil),
            OpeningHoursSchedule(timezone: "America/New_York", week: nil, raw: nil, from: nil, to: nil,
                                 weekendFrom: "10:00", weekendTo: nil),
            schedule(nil, nil, raw: "  "),
            schedule(nil, nil, week: week(from: nil, to: nil)),
        ]
        for s in unlisted {
            #expect(!s.hasListedHours)
            for day in 10...16 { // Saturday to Friday, morning and evening in New York
                #expect(s.isOpen(at: date("2026-10-\(day)T14:00:00Z")) == nil)
                #expect(s.isOpen(at: date("2026-10-\(day)T23:00:00Z")) == nil)
            }
        }
        #expect(schedule().hasListedHours)
        #expect(schedule(zone: nil).hasListedHours) // listed, though the state is unknown
        #expect(schedule(nil, nil, weekend: ("10:00", "18:00")).hasListedHours)
        #expect(schedule(nil, nil, raw: "Mo-Fr 09:00-17:00; PH off").hasListedHours)
        #expect(schedule(nil, nil, week: week(from: nil, to: nil, closed: [7])).hasListedHours)
    }
    @Test func southernHemisphereSummerTime() {
        #expect(schedule("08:00", "17:00", zone: "Australia/Sydney").isOpen(at: date("2026-10-04T21:30:00Z")) == true)
        #expect(schedule("08:00", "17:00", zone: "Australia/Sydney").isOpen(at: date("2026-10-05T06:00:00Z")) == false)
    }
}
