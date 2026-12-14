import Foundation

// Distances, durations and ratings the way the reader's own locale writes them (design review S41).
//
// This file exists twice, byte-identical: here and as LooCationLiveActivity/LocaleFormat.swift.
// The Live Activity cannot reach the app target's code, and the two must never show the same
// distance in different spellings ("1.2 km" in the app, "1,2 km" on the Lock Screen). Change
// both together.
//
// The system does the scaling: kilometres and metres for most of the world, miles and feet or
// yards for the US and the UK, with the decimal separator, spacing and unit names of the language.

enum LocaleFormat {
    /// "350 m", "1,2 km" (cs), "0.2 mi" (en-US). Rounded to 10 m under a kilometre and to 100 m
    /// above, so the figure holds still between GPS fixes instead of changing every few seconds.
    static func distance(_ meters: Double, locale: Locale = .current) -> String {
        length(meters, spoken: false, locale: locale)
    }

    /// The same figure spelled out ("350 meters") for VoiceOver, which would read "m" as a letter.
    static func spokenDistance(_ meters: Double, locale: Locale = .current) -> String {
        length(meters, spoken: true, locale: locale)
    }

    /// "5 min", "1 hr, 5 min": whole minutes, and never "0 min" for time that is still left.
    static func duration(_ seconds: TimeInterval, locale: Locale = .current) -> String {
        time(seconds, spoken: false, locale: locale)
    }

    /// The same figure spelled out ("5 minutes", "1 hour, 5 minutes") for VoiceOver.
    static func spokenDuration(_ seconds: TimeInterval, locale: Locale = .current) -> String {
        time(seconds, spoken: true, locale: locale)
    }

    /// One decimal in the reader's own separator: "4,6" in Czech and Portuguese.
    static func rating(_ value: Double, locale: Locale = .current) -> String {
        value.formatted(.number.precision(.fractionLength(1)).locale(locale))
    }

    // MARK: - Private

    private static func length(_ meters: Double, spoken: Bool, locale: Locale) -> String {
        let meters = max(0, meters)
        let step = meters < 1000 ? 10.0 : 100.0
        return Measurement(value: (meters / step).rounded() * step, unit: UnitLength.meters).formatted(
            .measurement(
                width: spoken ? .wide : .abbreviated, usage: .road,
                numberFormatStyle: .number.precision(.fractionLength(0...1))
            ).locale(locale))
    }

    private static func time(_ seconds: TimeInterval, spoken: Bool, locale: Locale) -> String {
        // Whole minutes, and at least one while any time is left: "0 min" would read as arrived.
        let minutes = seconds > 0 ? max(1, Int(seconds) / 60) : 0
        guard minutes >= 60 else {
            return Measurement(value: Double(minutes), unit: UnitDuration.minutes).formatted(
                .measurement(width: spoken ? .wide : .abbreviated, usage: .asProvided).locale(locale))
        }
        return Duration.seconds(minutes * 60).formatted(
            .units(allowed: [.hours, .minutes], width: spoken ? .wide : .abbreviated).locale(locale))
    }
}
