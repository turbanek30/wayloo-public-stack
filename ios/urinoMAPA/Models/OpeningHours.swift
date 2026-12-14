import Foundation

nonisolated public struct OpeningHoursDay: Codable, Equatable, Sendable {
    public let weekday: Int // ISO: Monday = 1, Sunday = 7
    public let isClosed: Int
    public let openFrom: String?
    public let openTo: String?
    public let timezone: String
    public let scope: String
    public let qualifier: String?

    enum CodingKeys: String, CodingKey {
        case weekday, timezone, scope, qualifier
        case isClosed = "is_closed", openFrom = "open_from", openTo = "open_to"
    }

    /// Closed, or open with both times. A day that is open with unknown times lists nothing.
    public var isKnown: Bool { isClosed == 1 || (openFrom != nil && openTo != nil) }
}

/// nil means the source cannot determine availability. A missing zone never
/// falls back to the phone's zone. Intervals include their start, exclude their end.
nonisolated public struct OpeningHoursSchedule: Sendable {
    public var timezone: String?
    public var week: [OpeningHoursDay]?
    public var raw: String?
    public var from: String?
    public var to: String?
    public var weekendFrom: String?
    public var weekendTo: String?

    public func isOpen(at instant: Date) -> Bool? {
        let rows = week ?? []
        if rows.isEmpty {
            let rule = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
            if rule == "24/7" { return true }
            if rule == "Mo-Su off" || rule == "off" || rule == "closed" { return false }
        }
        guard let zoneName = timezone, let zone = TimeZone(identifier: zoneName) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.weekday, .hour, .minute, .second], from: instant)
        guard let weekday = parts.weekday, let hour = parts.hour, let minute = parts.minute, let second = parts.second else { return nil }
        let day = (weekday + 5) % 7 + 1
        let previous = (day + 5) % 7 + 1
        let now = Double(hour * 60 + minute) + Double(second) / 60
        let today: Day
        let yesterday: Day
        if !rows.isEmpty {
            guard Set(rows.map(\.weekday)).count == rows.count,
                  rows.allSatisfy({ (1...7).contains($0.weekday) && (0...1).contains($0.isClosed) && $0.timezone == zoneName }) else { return nil }
            today = dayRule(rows.first { $0.weekday == day })
            yesterday = dayRule(rows.first { $0.weekday == previous })
        } else {
            // Unparsed source rules may contain closed days, seasons or holidays.
            // Do not let a lossy weekday/weekend projection override them.
            guard raw?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false else { return nil }
            today = legacyRule(day: day)
            yesterday = legacyRule(day: previous)
        }
        let current = today.state(at: now, previous: false)
        let carry = yesterday.state(at: now, previous: true)
        if current == true || carry == true { return true }
        if case .closed = today { return false }
        if current == nil || carry == nil { return nil }
        return false
    }

    /// The "Open now" filter keeps every toilet that is not known to be closed:
    /// open ones and those whose hours or zone are unknown ("Hours unconfirmed"),
    /// as WayLoo 2.4.2 did (owner decision 2026-10-11). Same rule as the Worker's
    /// `openNowPredicate` and Android's `passesOpenNowFilter`.
    public func passesOpenNowFilter(at instant: Date) -> Bool {
        isOpen(at: instant) != false
    }

    /// Whether there are hours to show: a closed day or one with times, a source rule,
    /// or weekday or weekend times. Without them the app shows no opening hours at all
    /// rather than "Hours unconfirmed" (owner decision 2026-10-12). `isOpen` is always
    /// nil then, so hiding never hides a known open or closed state.
    public var hasListedHours: Bool {
        week?.contains(where: \.isKnown) == true
            || raw?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            || (from != nil && to != nil)
            || (weekendFrom != nil && weekendTo != nil)
    }

    private enum Day {
        case closed, unknown
        case interval(Double, Double, extended: Bool)

        func state(at minute: Double, previous: Bool) -> Bool? {
            switch self {
            case .closed: return false
            case .unknown: return nil
            case let .interval(start, end, extended):
                if previous { return start > end && minute < end }
                if minute >= start && (start > end || minute < end) { return true }
                if extended && start < end && minute >= end { return nil }
                return false
            }
        }
    }

    private func dayRule(_ row: OpeningHoursDay?) -> Day {
        guard let row else { return .unknown }
        if row.isClosed == 1 { return .closed }
        return interval(row.openFrom, row.openTo, extended: row.qualifier?.localizedCaseInsensitiveContains("seasonally") == true)
    }

    private func legacyRule(day: Int) -> Day {
        if day >= 6 {
            if (weekendFrom == nil) != (weekendTo == nil) { return .unknown }
            if weekendFrom != nil { return interval(weekendFrom, weekendTo) }
        }
        return interval(from, to)
    }

    private func interval(_ from: String?, _ to: String?, extended: Bool = false) -> Day {
        guard let start = Self.minutes(from, end: false), let end = Self.minutes(to, end: true), start != end else { return .unknown }
        return .interval(start, end, extended: extended)
    }

    private static func minutes(_ text: String?, end: Bool) -> Double? {
        guard let text else { return nil }
        if end && text == "24:00" { return 1440 }
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, (1...2).contains(parts[0].count), parts[1].count == 2,
              parts.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              let hour = Int(parts[0]), let minute = Int(parts[1]), (0...23).contains(hour), (0...59).contains(minute) else { return nil }
        return Double(hour * 60 + minute)
    }
}
