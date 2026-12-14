import Foundation

/// Recognises a phone that already ran LooCation 2.x, so the 3.0 update can greet it with the
/// one-time rename notice instead of the first-launch onboarding (design review V17).
///
/// 2.x left marks in UserDefaults and the Keychain, and an app update keeps both. They are only
/// readable at the very first 3.0 launch: `DataStore.init` writes `sessionMigratedToKeychain`
/// itself and the Pro purge removes `seenToiletIds`, after which a fresh 3.0 install looks just
/// like an old one. So the check runs once, from `LooCationApp.init()` before the `DataStore`
/// exists, and only its verdict is kept (`checkedKey`), never the marks.
enum LegacyInstall {
    /// Set when the check has run, whatever it found. Without it a fresh 3.0 install would be
    /// taken for a 2.x one on its second launch, once `DataStore` had written its own marks.
    static let checkedKey = "legacyInstallChecked.v1"

    /// UserDefaults keys 2.x wrote. 3.0 writes some of them too, which is why the check has to
    /// run before 3.0 has had the chance. Any one is enough. The first is the reliable one;
    /// the rest cover a phone where it is missing.
    nonisolated static let traceKeys = [
        // DataStore: set on the first launch of every 2.x build, whether or not anyone signed in.
        "sessionMigratedToKeychain",
        // ToiletDetailView: the Pro paywall's list of toilets already opened.
        "seenToiletIds",
        // The offline toilet list before it moved to a file.
        "cachedToilets",
        // DataStore: toilets and people hidden on this phone.
        "blockedToiletIds",
        "blockedUserIds",
        // SettingsScreen: the "show my name" toggle.
        "profileShowAuthor",
        // A session saved before sessions moved to the Keychain.
        "userSession",
        // 2.4.2 already showed the rename notice; whoever saw it must not see it again.
        RebrandIntroView.seenKey,
    ]

    /// Whether the phone carries anything 2.x left behind.
    /// `hasKeychainSession` is the signed-in session in the Keychain; it survives deleting
    /// the app, so it also recognises someone who reinstalled before updating.
    static func hasTwoPointXTraces(defaults: UserDefaults, hasKeychainSession: Bool) -> Bool {
        hasKeychainSession || traceKeys.contains { defaults.object(forKey: $0) != nil }
    }

    /// The first-launch check. Returns true when it recognised a 2.x install and skipped the
    /// new-user onboarding. The rename notice is left to `ContentView`, which shows it while
    /// `RebrandIntroView.seenKey` is unset; a 2.4.2 user who saw it already keeps it dismissed.
    ///
    /// Does nothing after the first call, and nothing when the onboarding key is already
    /// decided (a finished onboarding, or a UI test's override).
    @discardableResult
    static func recordFirstLaunch(defaults: UserDefaults, hasKeychainSession: Bool) -> Bool {
        guard !defaults.bool(forKey: checkedKey) else { return false }
        defaults.set(true, forKey: checkedKey)
        guard defaults.object(forKey: NeedsOnboardingView.seenKey) == nil else { return false }
        guard hasTwoPointXTraces(defaults: defaults, hasKeychainSession: hasKeychainSession) else { return false }
        defaults.set(true, forKey: NeedsOnboardingView.seenKey)
        return true
    }

    // MARK: - UI tests

    /// UI tests launch with `WAYLOO_UI_TEST_RETURNING_USER=1` to walk the update path on a
    /// simulator that holds no real 2.x install.
    static var isUITestReturningUser: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["WAYLOO_UI_TEST_RETURNING_USER"] == "1"
        #else
        false
        #endif
    }

    /// Puts the phone back in the state a 2.x install is in when 3.0 first starts: the marks are
    /// there and neither the onboarding nor the rename notice has been seen. The real check
    /// then runs on top of it.
    static func simulateTwoPointXInstall(in defaults: UserDefaults) {
        for key in [checkedKey, NeedsOnboardingView.seenKey, RebrandIntroView.seenKey] {
            defaults.removeObject(forKey: key)
        }
        defaults.set(true, forKey: "sessionMigratedToKeychain")
    }
}
