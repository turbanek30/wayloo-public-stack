import Combine
import SwiftUI
import GoogleSignIn
import RevenueCat
import TelemetryDeck

@main
struct LooCationApp: App {
    @StateObject private var store = DataStore()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        if NeedsOnboardingView.isUITest {
            UserDefaults.standard.set(false, forKey: NeedsOnboardingView.seenKey)
            UserDefaults.standard.set(true, forKey: RebrandIntroView.seenKey)
        } else if LegacyInstall.isUITestReturningUser {
            LegacyInstall.simulateTwoPointXInstall(in: .standard)
        }
        #endif
        // First, before anything below writes to UserDefaults or the Keychain. `store` is
        // created lazily, after this `init`, and its `init` leaves marks of its own.
        LegacyInstall.recordFirstLaunch(
            defaults: .standard,
            // The production entry, whichever backend a DEBUG launch uses: it is the one a 2.x
            // install wrote.
            hasKeychainSession: KeychainService.exists(key: DataStore.releaseKeychainSessionKey))

        #if DEBUG
        Purchases.logLevel = .debug
        #else
        Purchases.logLevel = .error
        #endif
        Purchases.configure(withAPIKey: Secrets.revenueCatApiKey)

        let config = TelemetryDeck.Config(appID: Secrets.telemetryDeckAppID)
        TelemetryDeck.initialize(config: config)
        TelemetryDeck.signal(Analytics.appLaunched)
    }

    nonisolated private static let legacyPurgeKey = "legacyProDataPurged.v1"

    /// WayLoo 3.0 dropped Pro, offline maps and the offline toilet cache. Removes what the
    /// Pro-era builds left in the app's own storage, once: the offline toilet cache file
    /// (`toilets_cache.json`) and the UserDefaults keys behind the old paywall trigger
    /// (`seenToiletIds`) and the pre-file cache (`cachedToilets`). MapLibre's tile database
    /// is not touched, as its on-disk location is not verified.
    nonisolated private static func purgeLegacyProData() async {
        await Task.detached(priority: .utility) {
            let defaults = UserDefaults.standard
            guard !defaults.bool(forKey: legacyPurgeKey) else { return }
            if let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
                try? FileManager.default.removeItem(at: documents.appendingPathComponent("toilets_cache.json"))
            }
            defaults.removeObject(forKey: "cachedToilets")
            defaults.removeObject(forKey: "seenToiletIds")
            defaults.set(true, forKey: legacyPurgeKey)
        }.value
    }

    /// A link from outside the app, such as a tap on the navigation Live Activity.
    private func open(_ link: AppLink) {
        switch link {
        case .navigation:
            // The navigation panel is on the map: from another tab it is one switch away, and
            // `MapScreen` closes any card or sheet that would cover it.
            store.selectedTab = 0
            NotificationCenter.default.post(name: .showRunningNavigation, object: nil)
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .onOpenURL { url in
                    // Our own links first; any other URL is Google sign-in's callback.
                    if let link = AppLink(url: url) {
                        open(link)
                    } else {
                        GIDSignIn.sharedInstance.handle(url)
                    }
                }
                // A shortcut's request (`NavigateToNearestToiletIntent`), also one made before this
                // view existed: the map comes forward and runs it when it is there.
                .onReceive(AppShortcutInbox.shared.requests.compactMap { $0 }) { _ in
                    guard let request = AppShortcutInbox.shared.take() else { return }
                    store.selectedTab = 0
                    store.pendingShortcutRequest = request
                }
                .task {
                    // Navigation state does not survive a relaunch, so any Live Activity left
                    // from a terminated run would stay on the Lock Screen with no app behind it.
                    await NavigationLiveActivityManager.shared.endOrphanedActivities()
                    await Self.purgeLegacyProData()
                    // The Keychain restores the session without logging RevenueCat in; do it
                    // first so tips and the supporter tier belong to the signed-in user.
                    try? await SupporterManager.shared.syncIdentity(userID: store.currentUser?.id)
                    await SupporterManager.shared.refresh()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    switch newPhase {
                    case .background:
                        store.pauseAutoRefresh()
                        LocationManager.shared.pauseForBackground()
                    case .inactive:
                        // Not a place to stop location: the permission alert itself makes
                        // the app inactive.
                        store.pauseAutoRefresh()
                    case .active:
                        LocationManager.shared.resumeForForeground()
                        store.resumeAutoRefresh()
                    @unknown default:
                        break
                    }
                }
        }
    }
}
