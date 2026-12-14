import Foundation

// Opening hours as text in the reader's own language (design review S47). One home for what the
// toilet card and the compact card of a water or baby-changing place both show, so the two cannot
// spell the same week differently: "Monday–Friday: 08:00–18:00", not the importer's
// "Mo-Fr 08:00-18:00".

enum OpeningHoursFormat {
    private static let codes = ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"]

    /// The structured week, one line per day: "Monday: 08:00 – 18:00". `OpeningHoursDay.weekday`
    /// is ISO (Monday = 1, Sunday = 7); a day without times says so instead of leaving a gap.
    static func week(_ week: [OpeningHoursDay], locale: Locale = .current) -> String {
        let names = weekdayNames(locale)
        return week.filter { (1...7).contains($0.weekday) }.sorted { $0.weekday < $1.weekday }.map { day in
            let hours: String
            if day.isClosed == 1 {
                hours = closed(locale)
            } else if let from = day.openFrom, let to = day.openTo {
                hours = "\(from) – \(to)"
            } else {
                hours = String(localized: "status_hours_unknown", locale: locale)
            }
            return capitalizingFirst("\(names[day.weekday % 7]): \(hours)", locale)
        }.joined(separator: "\n")
    }

    /// OSM's `opening_hours` syntax, one line per rule: "Mo-Fr 08:00-18:00; Sa 09:00-12:00" becomes
    /// "Monday–Friday: 08:00–18:00" and "Saturday: 09:00–12:00". "24/7" is "Always open".
    /// A rule this does not understand ("PH off", "sunrise-sunset") is shown as it was written,
    /// never half translated.
    static func rules(_ raw: String, locale: Locale = .current) -> String {
        let names = weekdayNames(locale)
        return raw.components(separatedBy: ";").compactMap { piece in
            let rule = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rule.isEmpty else { return nil }
            if rule == "24/7" {
                return String(localized: "hours_always_open", defaultValue: "Always open", locale: locale)
            }
            let parts = rule.split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.count == 2, let days = dayLabel(parts[0], names: names),
                  let hours = hoursLabel(parts[1], locale: locale)
            else { return rule }
            return capitalizingFirst("\(days): \(hours)", locale)
        }.joined(separator: "\n")
    }

    // MARK: - Private

    private static func weekdayNames(_ locale: Locale) -> [String] {
        let formatter = DateFormatter()
        formatter.locale = locale
        // Sunday first, as `codes` is.
        return formatter.weekdaySymbols ?? ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    }

    /// "Mo-Fr", "Sa", "Mo,We,Fr" or "Mo-We,Su" as day names; nil for anything else (holidays,
    /// "Jan-Mar", a week number).
    private static func dayLabel(_ text: String, names: [String]) -> String? {
        let items = text.components(separatedBy: ",").map { item -> String? in
            let ends = item.components(separatedBy: "-")
            guard (1...2).contains(ends.count) else { return nil }
            let indexes = ends.map { codes.firstIndex(of: $0) }
            guard !indexes.contains(where: { $0 == nil }) else { return nil }
            return indexes.compactMap { $0.map { names[$0] } }.joined(separator: "–")
        }
        guard !items.isEmpty, !items.contains(where: { $0 == nil }) else { return nil }
        return items.compactMap { $0 }.joined(separator: ", ")
    }

    /// "off" or one or more "08:00-12:00" intervals, which may end in a quoted OSM comment
    /// (`08:00-16:00 "Closing may be later seasonally"`) that stays as written; nil for anything else.
    private static func hoursLabel(_ text: String, locale: Locale) -> String? {
        if text == "off" || text == "closed" { return closed(locale) }
        var times = text
        var comment = ""
        if let quote = text.firstIndex(of: "\"") {
            times = String(text[..<quote]).trimmingCharacters(in: .whitespaces)
            comment = " " + text[quote...]
        }
        let intervals = times.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let isInterval = { (item: String) in
            item.range(of: #"^\d{1,2}:\d{2}-\d{1,2}:\d{2}$"#, options: .regularExpression) != nil
        }
        guard intervals.allSatisfy(isInterval) else { return nil }
        return intervals.map { $0.replacingOccurrences(of: "-", with: "–") }.joined(separator: ", ") + comment
    }

    private static func closed(_ locale: Locale) -> String {
        String(localized: "Closed", locale: locale)
    }

    /// Czech writes its weekdays in lower case ("pondělí"), which at the start of a line reads as a
    /// slip.
    private static func capitalizingFirst(_ text: String, _ locale: Locale) -> String {
        text.prefix(1).uppercased(with: locale) + text.dropFirst()
    }
}
