import Testing
import Foundation

// The string catalogs, checked as they are in the source tree (design review V1, V35-V37, S42-S44).
//
// A key without a Czech value is shown in English to a Czech user, so the main navigation and
// the labels of the map's buttons went untranslated until a review found them. A value left in
// "needs_review" is a draft, and a key with no English value and no default in the code shows
// itself ("edit_pending_toast"). These tests fail on either, so the next string cannot slip
// through the way those did.
//
// The catalogs reach the test bundle through symbolic links in `Fixtures/` (Xcode copies
// what a link points to). Reading them by their path in the repository does not work: the
// simulator is not allowed into ~/Desktop and the test hangs on the permission prompt.
// Every key of a catalog counts as used, except a stale one (Xcode no longer finds it in the
// code): a dead key is deleted, not left half translated.

private final class BundleToken {}

private enum Catalog {
    struct Entry {
        let key: String
        let shouldTranslate: Bool
        let extractionState: String?
        /// language -> every string unit of that language (one, or one per plural form).
        let units: [String: [Unit]]
    }

    struct Unit {
        let state: String
        let value: String
    }

    static func load(_ fixture: String) throws -> [String: Entry] {
        let url = try #require(Bundle(for: BundleToken.self).url(forResource: fixture, withExtension: "json"))
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try #require(json["strings"] as? [String: [String: Any]])
        return strings.reduce(into: [:]) { result, pair in
            var units: [String: [Unit]] = [:]
            let localizations = pair.value["localizations"] as? [String: [String: Any]] ?? [:]
            for (language, localization) in localizations {
                units[language] = collectUnits(localization)
            }
            result[pair.key] = Entry(
                key: pair.key,
                shouldTranslate: pair.value["shouldTranslate"] as? Bool ?? true,
                extractionState: pair.value["extractionState"] as? String,
                units: units)
        }
    }

    /// The string unit of a localization, or those of all its plural forms.
    private static func collectUnits(_ node: Any) -> [Unit] {
        guard let dictionary = node as? [String: Any] else { return [] }
        if let unit = dictionary["stringUnit"] as? [String: Any] {
            return [Unit(state: unit["state"] as? String ?? "", value: unit["value"] as? String ?? "")]
        }
        guard let variations = dictionary["variations"] as? [String: Any] else { return [] }
        return variations.values.flatMap { variation -> [Unit] in
            (variation as? [String: Any] ?? [:]).values.flatMap(collectUnits)
        }
    }

    /// The keys that ship: not stale, not empty, and with something to translate.
    static func shipped(_ fixture: String) throws -> [Entry] {
        try load(fixture).values
            .filter { $0.extractionState != "stale" && needsTranslation($0) }
            .sorted { $0.key < $1.key }
    }

    /// A key that is only punctuation, a symbol or a format (a "·", "%@ %@", "+%lld", a brand
    /// name marked `shouldTranslate: false`) has nothing to translate.
    static func needsTranslation(_ entry: Entry) -> Bool {
        guard entry.shouldTranslate, !entry.key.isEmpty else { return false }
        let words = entry.key.replacing(try! specifier, with: "").filter(\.isLetter)
        return !words.isEmpty
    }

    /// A format specifier in a catalog value: `%@`, `%lld`, `%1$@`, `%.1f`.
    static var specifier: Regex<AnyRegexOutput> {
        get throws { try Regex(#"%(?:\d+\$)?(@|lld|ld|d|f|\.\d+f)"#) }
    }

    /// A key spelled like an identifier ("edit_pending_toast", "tipjar.retry"): not text anyone
    /// should read. A plain lower-case word is text.
    static func isIdentifier(_ key: String) -> Bool {
        key.range(of: #"^[a-z][a-z0-9]*([_.][a-z0-9]+)+$"#, options: .regularExpression) != nil
    }

    static func describe(_ entries: [Entry]) -> String {
        entries.map(\.key).joined(separator: ", ")
    }
}

@Suite
struct LocalizationCatalogTests {
    @Test func theCatalogIsFoundAndNotEmpty() throws {
        let shipped = try Catalog.shipped("AppStrings")
        // Guards the guard: a broken link would otherwise pass every test below.
        #expect(shipped.count > 300)
        #expect(shipped.contains { $0.key == "a11y_find_nearest" })
    }

    @Test func everyShippedKeyHasACzechValue() throws {
        let missing = try Catalog.shipped("AppStrings").filter { entry in
            let czech = entry.units["cs"] ?? []
            return czech.isEmpty || czech.contains { $0.value.isEmpty || $0.state == "new" }
        }
        #expect(missing.isEmpty, "No Czech value: \(Catalog.describe(missing))")
    }

    @Test func noShippedKeyIsStillAwaitingReview() throws {
        let drafts = try Catalog.shipped("AppStrings").filter { entry in
            entry.units.values.contains { units in units.contains { $0.state == "needs_review" } }
        }
        #expect(drafts.isEmpty, "needs_review: \(Catalog.describe(drafts))")
    }

    /// "edit_pending_toast" with no English value showed itself to every English user (V37).
    /// A key that is not text needs an English value, or the code must pass a default.
    @Test func everyIdentifierKeyHasAnEnglishValue() throws {
        let missing = try Catalog.shipped("AppStrings").filter {
            Catalog.isIdentifier($0.key) && ($0.units["en"] ?? []).isEmpty
        }
        #expect(missing.isEmpty, "No English value: \(Catalog.describe(missing))")
    }

    /// A translation with one `%@` too few crashes or garbles the string at run time.
    @Test func everyLanguageKeepsTheSameFormatSpecifiers() throws {
        func specifiers(_ text: String) -> [String] {
            text.matches(of: try! Catalog.specifier).compactMap { $0.output[1].substring.map(String.init) }.sorted()
        }
        let broken = try Catalog.shipped("AppStrings").filter { entry in
            guard let reference = (entry.units["en"] ?? []).first.map({ specifiers($0.value) }) else { return false }
            return entry.units.contains { language, units in
                language != "en" && units.contains { !$0.value.isEmpty && specifiers($0.value) != reference }
            }
        }
        #expect(broken.isEmpty, "Different specifiers: \(Catalog.describe(broken))")
    }

    /// Portuguese is Brazilian only (design review V36): a "pt" entry next to "pt-BR" is the split
    /// that left a phone set to Portugal's Portuguese with seven strings.
    @Test func everyShippedKeyHasABrazilianPortugueseValue() throws {
        let missing = try Catalog.shipped("AppStrings").filter { entry in
            let portuguese = entry.units["pt-BR"] ?? []
            return portuguese.isEmpty || portuguese.contains { $0.value.isEmpty || $0.state == "new" }
        }
        #expect(missing.isEmpty, "No pt-BR value: \(Catalog.describe(missing))")
    }

    @Test func thereIsNoPlainPortugueseEntry() throws {
        for fixture in ["AppStrings", "WidgetStrings", "InfoPlistStrings"] {
            let split = try Catalog.load(fixture).values.filter { $0.units["pt"] != nil }
            #expect(split.isEmpty, "\(fixture) has \"pt\" next to pt-BR: \(Catalog.describe(split))")
        }
    }

    /// The location prompt is the sentence that decides whether the main feature works, and it is
    /// the one string the system shows from the Info.plist, outside the app's own catalog (V35).
    @Test func theLocationPromptsAreTranslated() throws {
        let entries = try Catalog.shipped("InfoPlistStrings")
        #expect(entries.contains { $0.key == "NSLocationWhenInUseUsageDescription" })
        for entry in entries {
            for language in ["en", "cs", "pt-BR"] {
                let units = entry.units[language] ?? []
                #expect(!units.isEmpty && units.allSatisfy { $0.state == "translated" && !$0.value.isEmpty },
                        "\(entry.key) is not translated to \(language)")
                // "We" is unclear about who is meant (writing.md); the prompts speak to the reader.
                #expect(!units.contains { $0.value.hasPrefix("We ") }, "\(entry.key) speaks as \"we\" in \(language)")
            }
        }
    }

    @Test func theWidgetCatalogIsComplete() throws {
        let shipped = try Catalog.shipped("WidgetStrings")
        #expect(!shipped.isEmpty)
        for entry in shipped {
            for language in ["en", "cs", "pt-BR"] {
                let units = entry.units[language] ?? []
                #expect(!units.isEmpty && units.allSatisfy { $0.state == "translated" && !$0.value.isEmpty },
                        "\(entry.key) is not translated to \(language)")
            }
        }
    }

    @Test func formatOnlyKeysNeedNoTranslation() {
        func entry(_ key: String, shouldTranslate: Bool = true) -> Catalog.Entry {
            Catalog.Entry(key: key, shouldTranslate: shouldTranslate, extractionState: nil, units: [:])
        }
        #expect(!Catalog.needsTranslation(entry("%@ %@")))
        #expect(!Catalog.needsTranslation(entry("· %@")))
        #expect(!Catalog.needsTranslation(entry("+%lld")))
        #expect(!Catalog.needsTranslation(entry("WayLoo", shouldTranslate: false)))
        #expect(Catalog.needsTranslation(entry("Free")))
        #expect(Catalog.isIdentifier("edit_pending_toast"))
        #expect(!Catalog.isIdentifier("Free"))
    }
}
