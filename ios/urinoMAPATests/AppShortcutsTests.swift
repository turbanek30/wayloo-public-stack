import AppIntents
import Combine
import Foundation
import Testing
@testable import LooCation

// "Navigate to the nearest toilet" from Siri, Spotlight or the Action button (design review S19),
// and what the walk's Live Activity says on the Lock Screen (N10).
//
// The intent itself is not run here: the test host is the app, whose root view takes a posted
// request at once and would start a real Nearest search. The inbox is tested on its own instance.

private final class BundleToken {}

private func fixture(_ name: String, _ ext: String) throws -> String {
    let url = try #require(Bundle(for: BundleToken.self).url(forResource: name, withExtension: ext))
    return try String(contentsOf: url, encoding: .utf8)
}

@MainActor
struct AppShortcutsTests {
    @Test func theShortcutBringsTheAppForward() {
        // The answer is the map; a shortcut that ran in the background would find nothing to show.
        #expect(NavigateToNearestToiletIntent.supportedModes == .foreground)
    }

    @Test func aRequestIsTakenOnceAndTheNewestWins() {
        let inbox = AppShortcutInbox()
        #expect(inbox.take() == nil)
        inbox.post(.navigateToNearest)
        inbox.post(.navigateToNearest)
        #expect(inbox.request == .navigateToNearest)
        #expect(inbox.take() == .navigateToNearest)
        #expect(inbox.take() == nil)
        #expect(inbox.request == nil)
    }

    /// The app takes the request in the sink that tells it about one. With `@Published` the value
    /// was not stored yet there: the take found nothing and the shortcut opened the map and stopped.
    @Test func aSubscriberCanTakeTheRequestItIsToldAbout() {
        let inbox = AppShortcutInbox()
        var taken: [ShortcutRequest] = []
        let subscription = inbox.requests.compactMap { $0 }.sink { _ in
            if let request = inbox.take() { taken.append(request) }
        }
        inbox.post(.navigateToNearest)
        #expect(taken == [.navigateToNearest])
        #expect(inbox.request == nil)
        subscription.cancel()
    }

    /// The system learns about the shortcut from the metadata Xcode extracts at build time. Without
    /// it the intent compiles but Siri, Spotlight and the Action button never offer it. The
    /// extractor reads the source, not the running value: it took `.foreground(.immediate)` for a
    /// background intent, so the metadata itself has to say the app opens.
    @Test func theBuiltAppCarriesTheIntentMetadata() throws {
        let metadata = try #require(Bundle.main.url(forResource: "Metadata", withExtension: "appintents"))
        let data = try Data(contentsOf: metadata.appending(path: "extract.actionsdata"))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let actions = try #require(json["actions"] as? [String: [String: Any]])
        let intent = try #require(actions["NavigateToNearestToiletIntent"])
        #expect(intent["openAppWhenRun"] as? Bool == true)
        #expect(intent["supportedModes"] as? Int == IntentModes.foreground.rawValue)
    }

    /// Every phrase in the code has its translations, and every translation still names the app:
    /// Siri ignores a phrase without it.
    @Test func everyPhraseIsTranslatedAndNamesTheApp() throws {
        let source = try fixture("AppShortcutsSource", "txt")
        let phrases = Set(source.matches(of: /"([^"\n]*\\\(\.applicationName\)[^"\n]*)"/).map {
            String($0.1).replacing("\\(.applicationName)", with: "${applicationName}")
        })
        #expect(phrases.count >= 2)

        let data = Data(try fixture("AppShortcutsStrings", "json").utf8)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let strings = try #require(json["strings"] as? [String: [String: Any]])
        #expect(Set(strings.keys) == phrases)

        for (key, entry) in strings {
            let localizations = entry["localizations"] as? [String: [String: Any]] ?? [:]
            for language in ["en", "cs", "pt-BR"] {
                let unit = localizations[language]?["stringUnit"] as? [String: Any]
                let value = unit?["value"] as? String ?? ""
                #expect(unit?["state"] as? String == "translated", "\(key) [\(language)]")
                #expect(value.contains("${applicationName}"), "\(key) [\(language)]: \(value)")
            }
        }
    }
}

@MainActor
struct LockScreenPrivacyTests {
    private func toilet() throws -> Toilet {
        let json: [String: Any] = [
            "id": "lock-screen-fixture", "name": "Stoma Care Centre", "type": "public", "rating": 4,
            "note": "Ask at the reception", "lat": 50.0, "lng": 14.0,
            "created_at": "2026-10-08T00:00:00Z", "created_by": "system",
        ]
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ToiletDTO.self, from: JSONSerialization.data(withJSONObject: json)).toDomain()
    }

    @Test func theNameIsShownUntilTurnedOff() throws {
        let suite = "LockScreenPrivacyTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(NavigationLiveActivityManager.showsDestinationName(in: defaults))
        defaults.set(false, forKey: NavigationLiveActivityManager.showsDestinationNameKey)
        #expect(!NavigationLiveActivityManager.showsDestinationName(in: defaults))
        defaults.set(true, forKey: NavigationLiveActivityManager.showsDestinationNameKey)
        #expect(NavigationLiveActivityManager.showsDestinationName(in: defaults))
    }

    @Test func withTheNameOnTheCardSaysWhereTheWalkGoes() throws {
        let toilet = try toilet()
        let shown = NavigationLiveActivityManager.attributes(for: toilet, initialDistance: 420, showsName: true)
        #expect(shown.destinationName == toilet.displayName)
        #expect(shown.destinationAddress == "Ask at the reception")
        #expect(shown.destinationEmoji == toilet.emoji)
        #expect(shown.initialDistanceMeters == 420)
    }

    @Test func withTheNameOffNothingOfThePlaceIsOnTheLockScreen() throws {
        let toilet = try toilet()
        let hidden = NavigationLiveActivityManager.attributes(for: toilet, initialDistance: 420, showsName: false)
        #expect(hidden.destinationName == String(localized: "live_activity_private_destination", defaultValue: "Destination"))
        #expect(hidden.destinationAddress.isEmpty)
        #expect(hidden.destinationEmoji == "📍")
        // The progress bar still measures the walk.
        #expect(hidden.initialDistanceMeters == 420)
        for text in [hidden.destinationName, hidden.destinationAddress] {
            #expect(!text.contains(toilet.displayName))
            #expect(!text.contains(toilet.note))
        }
    }
}
