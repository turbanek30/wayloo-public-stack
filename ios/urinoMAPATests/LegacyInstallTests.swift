import Testing
import Foundation
import SwiftUI
@testable import LooCation

// An update from LooCation 2.x skips the first-launch onboarding and shows the rename notice
// once (design review V17). The check reads marks 2.x left in UserDefaults and the Keychain; the
// keychain side is a plain flag here, and every test gets its own UserDefaults suite.
// The Sign in with Apple button follows the colour scheme (design review V16).

private func isolatedDefaults() -> (UserDefaults, cleanup: () -> Void) {
    let name = "LegacyInstallTests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: name)!
    return (defaults, { defaults.removePersistentDomain(forName: name) })
}

private let sessionMigrated = "sessionMigratedToKeychain"

// MARK: - The marks

struct LegacyInstallTraceTests {
    @Test func aPhoneWithNoMarksIsNew() {
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }
        #expect(!LegacyInstall.hasTwoPointXTraces(defaults: defaults, hasKeychainSession: false))
    }

    @Test(arguments: LegacyInstall.traceKeys)
    func anyOneUserDefaultsMarkIsEnough(key: String) {
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }
        defaults.set(true, forKey: key)
        #expect(LegacyInstall.hasTwoPointXTraces(defaults: defaults, hasKeychainSession: false))
    }

    @Test func aKeychainSessionAloneIsEnough() {
        // Deleting the app keeps the Keychain, so a reinstall before the update still counts.
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }
        #expect(LegacyInstall.hasTwoPointXTraces(defaults: defaults, hasKeychainSession: true))
    }

    @Test func aMarkSetToFalseStillCounts() {
        // `profileShowAuthor` is false for someone who switched their name off.
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }
        defaults.set(false, forKey: "profileShowAuthor")
        #expect(LegacyInstall.hasTwoPointXTraces(defaults: defaults, hasKeychainSession: false))
    }

    @Test func theKeysAreTheOnesReleasedBuildsWrite() {
        // Persisted by shipped builds: renaming any of these silently changes what 3.0 reads.
        #expect(NeedsOnboardingView.seenKey == "didSeeNeedsOnboarding")
        #expect(RebrandIntroView.seenKey == "didSeeWayLooRebrand")
        #expect(DataStore.keychainSessionKey == "userSession")
        #expect(LegacyInstall.traceKeys.contains(sessionMigrated))
        #expect(LegacyInstall.traceKeys.contains("seenToiletIds"))
        #expect(LegacyInstall.traceKeys.contains(RebrandIntroView.seenKey))
    }
}

// MARK: - The first launch

struct LegacyInstallFirstLaunchTests {
    @Test func anUpdateFrom2xSkipsOnboardingAndKeepsTheRenameNoticePending() {
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }
        defaults.set(true, forKey: sessionMigrated)

        let recognised = LegacyInstall.recordFirstLaunch(defaults: defaults, hasKeychainSession: false)

        #expect(recognised)
        #expect(defaults.bool(forKey: NeedsOnboardingView.seenKey))
        // `ContentView` shows the notice while this is unset.
        #expect(defaults.object(forKey: RebrandIntroView.seenKey) == nil)
    }

    @Test func aSignedInReinstallWithNoDefaultsIsRecognisedByTheKeychain() {
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }

        let recognised = LegacyInstall.recordFirstLaunch(defaults: defaults, hasKeychainSession: true)

        #expect(recognised)
        #expect(defaults.bool(forKey: NeedsOnboardingView.seenKey))
        #expect(defaults.object(forKey: RebrandIntroView.seenKey) == nil)
    }

    @Test func aFreshInstallKeepsTheOnboarding() {
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }

        let recognised = LegacyInstall.recordFirstLaunch(defaults: defaults, hasKeychainSession: false)

        #expect(!recognised)
        #expect(defaults.object(forKey: NeedsOnboardingView.seenKey) == nil)
        #expect(defaults.object(forKey: RebrandIntroView.seenKey) == nil)
    }

    @Test func aFreshInstallStaysNewAfterDataStoreLeavesItsOwnMarks() {
        // `DataStore.init` writes `sessionMigratedToKeychain` on every launch of every build.
        // Without the remembered verdict the second launch would look like an update.
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }
        LegacyInstall.recordFirstLaunch(defaults: defaults, hasKeychainSession: false)
        defaults.set(true, forKey: sessionMigrated)

        let recognised = LegacyInstall.recordFirstLaunch(defaults: defaults, hasKeychainSession: false)

        #expect(!recognised)
        #expect(defaults.object(forKey: NeedsOnboardingView.seenKey) == nil)
    }

    @Test func theCheckRunsOnlyOnce() {
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }
        defaults.set(true, forKey: sessionMigrated)
        #expect(LegacyInstall.recordFirstLaunch(defaults: defaults, hasKeychainSession: false))
        #expect(defaults.bool(forKey: LegacyInstall.checkedKey))

        // Whatever happens to the onboarding key later is not overruled.
        defaults.removeObject(forKey: NeedsOnboardingView.seenKey)
        #expect(!LegacyInstall.recordFirstLaunch(defaults: defaults, hasKeychainSession: true))
        #expect(defaults.object(forKey: NeedsOnboardingView.seenKey) == nil)
    }

    @Test func aNoticeAlreadySeenOn242IsNotShownAgain() {
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }
        defaults.set(true, forKey: sessionMigrated)
        defaults.set(true, forKey: RebrandIntroView.seenKey)

        #expect(LegacyInstall.recordFirstLaunch(defaults: defaults, hasKeychainSession: false))

        #expect(defaults.bool(forKey: NeedsOnboardingView.seenKey))
        #expect(defaults.bool(forKey: RebrandIntroView.seenKey))
    }

    @Test(arguments: [true, false])
    func anOnboardingDecisionAlreadyMadeIsNotOverridden(seen: Bool) {
        // A finished onboarding, or a UI test forcing it to start over.
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }
        defaults.set(true, forKey: sessionMigrated)
        defaults.set(seen, forKey: NeedsOnboardingView.seenKey)

        #expect(!LegacyInstall.recordFirstLaunch(defaults: defaults, hasKeychainSession: true))

        #expect(defaults.bool(forKey: NeedsOnboardingView.seenKey) == seen)
        #expect(defaults.bool(forKey: LegacyInstall.checkedKey))
    }

    @Test func theUITestOverrideLeavesAPhoneThatTheRealCheckRecognises() {
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }
        // A simulator that has run the app before: onboarding done, notice seen, verdict kept.
        defaults.set(true, forKey: NeedsOnboardingView.seenKey)
        defaults.set(true, forKey: RebrandIntroView.seenKey)
        defaults.set(true, forKey: LegacyInstall.checkedKey)

        LegacyInstall.simulateTwoPointXInstall(in: defaults)
        let recognised = LegacyInstall.recordFirstLaunch(defaults: defaults, hasKeychainSession: false)

        #expect(recognised)
        #expect(defaults.bool(forKey: NeedsOnboardingView.seenKey))
        #expect(defaults.object(forKey: RebrandIntroView.seenKey) == nil)
    }
}

// MARK: - The Keychain flag

struct KeychainExistsTests {
    @Test func existsFollowsTheItem() {
        let key = "LegacyInstallTests.\(UUID().uuidString)"
        defer { KeychainService.delete(key: key) }
        #expect(!KeychainService.exists(key: key))

        #expect(KeychainService.save("value", forKey: key))
        #expect(KeychainService.exists(key: key))

        KeychainService.delete(key: key)
        #expect(!KeychainService.exists(key: key))
    }
}

// MARK: - Sign in with Apple (V16)

struct AuthProviderButtonsTests {
    @Test func theButtonIsWhiteOnDarkAndBlackOnLight() {
        #expect(AuthProviderButtons.usesWhiteAppleButton(in: .dark))
        #expect(!AuthProviderButtons.usesWhiteAppleButton(in: .light))
    }
}
