import Testing
import Foundation
@testable import LooCation

// The DEBUG-only backend switch (Settings > Developer, `-useStaging`). A Release build has no
// switch at all, so what matters there is that nothing but production can be reached; the
// tests below that run in every configuration pin what a Release build reads, and the rest
// pin the rule of the DEBUG switch.

private struct PlistShape: Decodable { let projectURLString: String }

struct ReleaseBackendTests {
    @Test func theProductionURLIsTheShippedWorker() {
        #expect(ApiConfig.productionURL.absoluteString == "https://urinomapa-backend.t-urbajzz.workers.dev")
    }

    /// A Release build reads `ApiConfig.plist` and, failing that, `ApiConfig.productionURL`.
    /// Both must name production, and neither may name staging.
    @Test func theBundledPlistPointsAtProduction() throws {
        let url = try #require(Bundle.main.url(forResource: "ApiConfig", withExtension: "plist"))
        let raw = try PropertyListDecoder().decode(PlistShape.self, from: Data(contentsOf: url))
        #expect(URL(string: raw.projectURLString) == ApiConfig.productionURL)
        #expect(!raw.projectURLString.contains("staging"))
    }

    @Test func theSessionIsStoredUnderTheBareKeyOnProduction() {
        // The key shipped builds write: Release always uses it, DEBUG too unless pointed elsewhere.
        #if DEBUG
        let scope = BackendEnvironment.scope(
            for: BackendEnvironment.current, hasURLOverride: BackendEnvironment.hasURLOverride)
        #expect(DataStore.keychainSessionKey == "userSession" + scope)
        if BackendEnvironment.current == .production && !BackendEnvironment.hasURLOverride {
            #expect(DataStore.keychainSessionKey == "userSession")
        }
        #else
        #expect(DataStore.keychainSessionKey == "userSession")
        #endif
        #expect(DataStore.releaseKeychainSessionKey == "userSession")
    }

    @Test func aDefaultConfigurationTalksToProduction() {
        // No launch argument, nothing stored, no API_URL: what a plain Xcode run does.
        #if DEBUG
        let resolved = BackendEnvironment.resolve(arguments: [], stored: nil, ignoresStored: false)
        #expect(resolved.environment == .production)
        #expect(resolved.environment.overridingURL == nil)
        #endif
        let config = ApiConfig.shared
        #if DEBUG
        if BackendEnvironment.current == .production && !BackendEnvironment.hasURLOverride {
            #expect(config.projectURL == ApiConfig.productionURL)
        }
        #else
        #expect(config.projectURL == ApiConfig.productionURL)
        #endif
    }
}

#if DEBUG
struct BackendSwitchTests {
    @Test func stagingIsItsOwnWorker() {
        #expect(BackendEnvironment.staging.overridingURL?.host == "urinomapa-backend-staging.t-urbajzz.workers.dev")
        #expect(BackendEnvironment.staging.overridingURL != ApiConfig.productionURL)
    }

    @Test func nothingAskedForMeansProduction() {
        let resolved = BackendEnvironment.resolve(arguments: ["app"], stored: nil, ignoresStored: false)
        #expect(resolved.environment == .production)
        #expect(resolved.source == .fallback)
    }

    @Test func theStoredChoiceIsUsed() {
        let staging = BackendEnvironment.resolve(arguments: [], stored: "staging", ignoresStored: false)
        #expect(staging.environment == .staging)
        #expect(staging.source == .stored)
        let production = BackendEnvironment.resolve(arguments: [], stored: "production", ignoresStored: false)
        #expect(production.environment == .production)
    }

    @Test func anUnknownStoredValueFallsBackToProduction() {
        let resolved = BackendEnvironment.resolve(arguments: [], stored: "prod-eu", ignoresStored: false)
        #expect(resolved.environment == .production)
        #expect(resolved.source == .fallback)
    }

    @Test func aLaunchArgumentBeatsTheStoredChoice() {
        let staging = BackendEnvironment.resolve(
            arguments: ["-useStaging"], stored: "production", ignoresStored: false)
        #expect(staging.environment == .staging)
        #expect(staging.source == .launchArgument)
        let production = BackendEnvironment.resolve(
            arguments: ["-useProduction"], stored: "staging", ignoresStored: false)
        #expect(production.environment == .production)
        #expect(production.source == .launchArgument)
    }

    @Test func bothArgumentsMeanProduction() {
        let resolved = BackendEnvironment.resolve(
            arguments: ["-useStaging", "-useProduction"], stored: nil, ignoresStored: false)
        #expect(resolved.environment == .production)
    }

    @Test func aTestRunIgnoresTheStoredChoiceButNotTheArguments() {
        #expect(BackendEnvironment.resolve(arguments: [], stored: "staging", ignoresStored: true).environment == .production)
        #expect(BackendEnvironment.resolve(arguments: ["-useStaging"], stored: nil, ignoresStored: true).environment == .staging)
    }

    @Test func eachBackendKeepsItsOwnSession() {
        let production = BackendEnvironment.scope(for: .production, hasURLOverride: false)
        let staging = BackendEnvironment.scope(for: .staging, hasURLOverride: false)
        let custom = BackendEnvironment.scope(for: .production, hasURLOverride: true)
        #expect(production == "")
        #expect(staging != production)
        #expect(custom != production && custom != staging)
        #expect(BackendEnvironment.scope(for: .staging, hasURLOverride: true) == custom)
    }

    @Test func theChoiceRoundTripsThroughTheRawValue() {
        for environment in BackendEnvironment.allCases {
            #expect(BackendEnvironment(rawValue: environment.rawValue) == environment)
        }
    }
}
#endif
