#if DEBUG
import Foundation
import SwiftUI

/// DEBUG only. Which Worker a development build talks to: production (the URL in
/// `ApiConfig.plist`, what every shipped build uses) or staging, whose D1 holds a copy of the
/// production toilets plus the water and baby-changing places.
///
/// The choice is read once, at launch, and then fixed for the life of the process: the base
/// URL lives in `ApiConfig.shared` and in the several `CloudflareService` instances, and a
/// store that had loaded one backend's toilets would otherwise keep showing them after the
/// switch. Settings > Developer therefore stores the choice and asks for a relaunch.
///
/// The whole file sits inside `#if DEBUG`, so nothing of it exists in a Release build; every
/// caller is behind `#if DEBUG` too. `ApiConfig` is what a Release build reads, and it only
/// knows the plist.
nonisolated enum BackendEnvironment: String, CaseIterable, Identifiable {
    case production
    case staging

    var id: String { rawValue }

    static let stagingURL = URL(string: "https://urinomapa-backend-staging.t-urbajzz.workers.dev")!

    /// UserDefaults key of the choice made in Settings > Developer.
    static let storageKey = "debug.backendEnvironment"
    /// Launch arguments, for UI tests and Xcode schemes. They win over the stored choice and
    /// are never written to it, so the next plain launch is back where it was.
    static let stagingArgument = "-useStaging"
    static let productionArgument = "-useProduction"

    /// Where the answer came from, so Settings can say why its picker is off.
    enum Source: Equatable {
        case launchArgument
        case stored
        /// Nothing asked for either: production.
        case fallback
    }

    /// The pure rule. `-useProduction` beats `-useStaging` when both are given, because the
    /// mistake to avoid is staging data taken for production. A hosted unit test, and an app
    /// launched with one of the `WAYLOO_UI_TEST_*` variables, ignore the stored choice (a
    /// developer's own pick must not decide what a test run talks to), but still obey the
    /// arguments. The UI tests cannot be told apart otherwise (the app process has no
    /// `XCTestConfigurationFilePath`), so every launch passes `-useProduction` (`WayLooApp.swift`).
    static func resolve(
        arguments: [String], stored: String?, ignoresStored: Bool
    ) -> (environment: BackendEnvironment, source: Source) {
        if arguments.contains(productionArgument) { return (.production, .launchArgument) }
        if arguments.contains(stagingArgument) { return (.staging, .launchArgument) }
        if !ignoresStored, let stored, let environment = BackendEnvironment(rawValue: stored) {
            return (environment, .stored)
        }
        return (.production, .fallback)
    }

    private static let launchResolution: (environment: BackendEnvironment, source: Source) = {
        let process = ProcessInfo.processInfo
        // The same two variables `NeedsOnboardingView.isUITest` and
        // `LegacyInstall.isUITestReturningUser` read; those are main-actor, this must not be.
        let isTestRun = process.environment["XCTestConfigurationFilePath"] != nil
            || process.environment["WAYLOO_UI_TEST_ONBOARDING"] == "1"
            || process.environment["WAYLOO_UI_TEST_RETURNING_USER"] == "1"
        return resolve(
            arguments: process.arguments,
            stored: UserDefaults.standard.string(forKey: storageKey),
            ignoresStored: isTestRun)
    }()

    /// The backend this process talks to. Fixed at first access, which is launch: `ApiConfig`
    /// reads it when the first `CloudflareService` is made.
    static var current: BackendEnvironment { launchResolution.environment }
    static var currentSource: Source { launchResolution.source }

    /// `API_URL` in the scheme's environment, the older developer knob for a local Worker.
    /// It still decides the URL, ahead of the choice made here.
    static var hasURLOverride: Bool {
        guard let raw = ProcessInfo.processInfo.environment["API_URL"] else { return false }
        return URL(string: raw) != nil
    }

    /// The stored choice, for the picker. It may differ from `current` until the next launch.
    static var storedChoice: BackendEnvironment {
        UserDefaults.standard.string(forKey: storageKey).flatMap(BackendEnvironment.init(rawValue:))
            ?? .production
    }

    static func store(_ environment: BackendEnvironment) {
        UserDefaults.standard.set(environment.rawValue, forKey: storageKey)
    }

    /// The base URL of the Worker this environment names. Production is the plist's, which
    /// `ApiConfig` reads; this says only whether staging replaces it.
    var overridingURL: URL? {
        switch self {
        case .production: nil
        case .staging: Self.stagingURL
        }
    }

    var displayName: String {
        switch self {
        case .production: "Production"
        case .staging: "Staging"
        }
    }

    // MARK: - Sessions

    /// Appended to the Keychain and UserDefaults keys that hold the session. A session is a
    /// JWT signed by one Worker's secret and names a user of one database: sent to the other
    /// Worker it would be refused as invalid (staging and production have different
    /// `JWT_SECRET`s) and leave the app signed in to nothing, or, worse, put a production
    /// token in a staging log. So each backend keeps its own entry: signing in on staging
    /// never touches the production session, and the two never meet. Empty for production, so
    /// the production entry is the very one a Release build uses. A scheme that sets `API_URL`
    /// gets a scope of its own as well.
    static var sessionScope: String {
        scope(for: current, hasURLOverride: hasURLOverride)
    }

    static func scope(for environment: BackendEnvironment, hasURLOverride: Bool) -> String {
        if hasURLOverride { return ".custom" }
        switch environment {
        case .production: return ""
        case .staging: return ".staging"
        }
    }

    // MARK: - Badge

    /// The text of the map badge: nil on production, where the map looks as it does in a
    /// Release build.
    static var badgeLabel: String? {
        if hasURLOverride { return "CUSTOM API" }
        return current == .staging ? "STAGING" : nil
    }
}

/// A small capsule on the map that says the build is not talking to production, so a
/// screenshot is never taken for production data. It lets every touch through.
struct BackendBadge: View {
    var body: some View {
        if let label = BackendEnvironment.badgeLabel {
            Text(verbatim: label)
                .font(.caption2.weight(.heavy))
                .tracking(0.6)
                // Black on orange, not white: white on this orange is 2.3:1.
                .foregroundStyle(.black)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.orange, in: Capsule())
                .allowsHitTesting(false)
                .accessibilityLabel(Text(verbatim: label == "STAGING" ? "Staging backend" : "Custom API backend"))
                .accessibilityIdentifier("debug.backend.badge")
        }
    }
}

/// Settings > Developer. A DEBUG build only.
struct BackendDeveloperSection: View {
    @State private var choice = BackendEnvironment.storedChoice

    private var isFixedByArgument: Bool { BackendEnvironment.currentSource == .launchArgument }

    var body: some View {
        // Verbatim throughout: this section never ships, so it is not worth a translation.
        Section {
            Picker(selection: $choice) {
                ForEach(BackendEnvironment.allCases) { environment in
                    Text(verbatim: environment.displayName).tag(environment)
                }
            } label: {
                Text(verbatim: "Backend")
            }
            .disabled(isFixedByArgument)
            .accessibilityIdentifier("debug.backend.picker")

            LabeledContent {
                Text(verbatim: BackendEnvironment.current.displayName)
            } label: {
                Text(verbatim: "In Use This Launch")
            }
        } header: {
            Text(verbatim: "Developer")
        } footer: {
            Text(verbatim: footer)
        }
        .onChange(of: choice) { _, newValue in
            BackendEnvironment.store(newValue)
        }
    }

    private var footer: String {
        if BackendEnvironment.hasURLOverride {
            return "This launch uses the API_URL set in the scheme. The choice above is ignored until it is removed. Each backend keeps its own sign-in."
        }
        if isFixedByArgument {
            return "This launch was started with -useStaging or -useProduction, which decides the backend. Each backend keeps its own sign-in."
        }
        if choice != BackendEnvironment.current {
            return "Takes effect after you quit and reopen the app. Each backend keeps its own sign-in."
        }
        return "Applies at launch: change it, then quit and reopen the app. Each backend keeps its own sign-in."
    }
}
#endif
