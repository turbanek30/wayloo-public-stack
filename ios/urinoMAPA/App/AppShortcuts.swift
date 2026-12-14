import AppIntents
import Combine

/// "Navigate to the nearest toilet" for Siri, Spotlight, the Shortcuts app and the Action button
/// (design review S19). Before it, a walk and its Live Activity could only start from a pin's card.
///
/// The intent only brings the app forward and leaves a request (`AppShortcutInbox`). The map runs
/// it through the same Nearest path and `LocationGate` as its button, so a missing permission, no
/// fix or no toilet nearby is answered exactly as a tap would be, and then starts walking
/// directions to the toilet it found. Nothing is decided here, in a process that may have just
/// launched and has no location yet.
nonisolated struct NavigateToNearestToiletIntent: AppIntent {
    static let title = LocalizedStringResource(
        "shortcut_nearest_title", defaultValue: "Navigate to the Nearest Toilet")

    static let description = IntentDescription(LocalizedStringResource(
        "shortcut_nearest_description",
        defaultValue: "Opens WayLoo, finds the nearest toilet and starts walking directions."))

    /// The answer is the map, so the app comes forward at once (iOS 26's `openAppWhenRun`). Plain
    /// `.foreground`, which is `.foreground(.immediate)`: the metadata extractor reads that spelling
    /// as a background intent, and the system decides from the metadata.
    static let supportedModes: IntentModes = .foreground

    @MainActor
    func perform() async throws -> some IntentResult {
        AppShortcutInbox.shared.post(.navigateToNearest)
        return .result()
    }
}

/// The App Shortcuts the system offers without any setup. Every phrase names the app (Siri needs
/// it to know whose shortcut it is); the translations are in `AppShortcuts.xcstrings`, keyed by the
/// English phrase with `${applicationName}` in place of the name.
nonisolated struct WayLooShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: NavigateToNearestToiletIntent(),
            phrases: [
                "Navigate to the nearest toilet with \(.applicationName)",
                "Take me to the nearest toilet with \(.applicationName)",
                "Nearest toilet in \(.applicationName)",
            ],
            // The map's Nearest button says the same.
            shortTitle: LocalizedStringResource("a11y_find_nearest", defaultValue: "Nearest Toilet"),
            systemImageName: "toilet.fill")
    }

    /// Closest to the brand's turquoise among the tile colors the Shortcuts app offers.
    static let shortcutTileColor: ShortcutTileColor = .teal
}

/// What a shortcut asked the app to do on the map.
nonisolated enum ShortcutRequest: Equatable {
    /// Find the nearest toilet as the Nearest button does, then walk there.
    case navigateToNearest
}

/// Hands a shortcut's request from `perform` to the app. A run can launch the app, and `perform`
/// may come before any view exists, so the request waits here until the app takes it
/// (`LooCationApp`, which switches to the map and passes it on to `DataStore.pendingShortcutRequest`).
/// A current value reaches a subscriber that arrives late, which a notification would not. Not
/// `@Published`: that publishes before it stores, so the subscriber taking the request it was just
/// told about found nothing, and its clearing was then overwritten by the request.
final class AppShortcutInbox {
    static let shared = AppShortcutInbox()

    /// The waiting request, emitted after it is stored. Nil once taken.
    let requests = CurrentValueSubject<ShortcutRequest?, Never>(nil)

    var request: ShortcutRequest? { requests.value }

    /// The newest run wins, as a second tap on Nearest replaces the first.
    func post(_ request: ShortcutRequest) {
        requests.send(request)
    }

    /// The request, once: whoever takes it runs it.
    func take() -> ShortcutRequest? {
        defer { requests.send(nil) }
        return requests.value
    }
}
