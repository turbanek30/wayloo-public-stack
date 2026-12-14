import Testing
import Foundation
@testable import LooCation

// The account actions of Settings answer the screen that asked, not the root alert (design review
// V33), and the sign-in form no longer asks for a switch before its button works (S36). An
// offline phone used to get nothing at all: `explain` is silent about it.

private final class AccountMock: URLProtocol, @unchecked Sendable {
    enum Reply {
        case status(Int, String)
        case offline
    }

    @MainActor static var reply: (URLRequest) -> Reply = { _ in .status(200, "[]") }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Task { @MainActor in
            switch Self.reply(request) {
            case .offline:
                client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            case .status(let status, let body):
                let response = HTTPURLResponse(
                    url: request.url!, statusCode: status, httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"])!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(body.utf8))
                client?.urlProtocolDidFinishLoading(self)
            }
        }
    }
    override func stopLoading() {}
}

@Suite(.serialized) @MainActor
struct AccountActionTests {
    private func signedInStore(authorDefaults: UserDefaults = .standard) -> DataStore {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AccountMock.self]
        let api = CloudflareService(session: URLSession(configuration: configuration))
        let user = AppUser(
            id: "test-user", aud: nil, email: "me@example.com", phone: nil, appMetadata: nil,
            userMetadata: AppUserMetadata(email: nil, emailVerified: nil, name: "Old", phoneVerified: nil, sub: nil))
        let session = AppSession(accessToken: "token", refreshToken: "token", tokenType: "bearer", expiresIn: 3600, user: user)
        api.updateSession(session)
        let store = DataStore(api: api, restorePersistedState: false, authorDefaults: authorDefaults)
        store.currentSession = session
        store.currentUser = user
        store.pauseAutoRefresh()
        return store
    }

    private func isolatedDefaults() -> (UserDefaults, cleanup: () -> Void) {
        let name = "AccountActionTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        return (defaults, { defaults.removePersistentDomain(forName: name) })
    }

    // MARK: Delete account

    @Test func deletingOfflineSaysSoAndKeepsTheAccount() async {
        let store = signedInStore()
        AccountMock.reply = { _ in .offline }
        defer { AccountMock.reply = { _ in .status(200, "[]") } }

        let result = await store.deleteAccount()

        guard case .failed(let message) = result else {
            Issue.record("expected a failure, got \(result)")
            return
        }
        #expect(!message.isEmpty)
        #expect(store.currentUser != nil)
        // Not the root alert: the screen that asked shows it.
        #expect(store.errorAlert == nil)
        #expect(!store.accountDeletedNotice)
        #expect(!store.isAuthenticating)
    }

    /// The Worker's English sentence is for logs: what the person reads is the app's own wording,
    /// chosen by the code (design review V38).
    @Test func aRefusalComesBackAsTheAppsWordsNotTheServers() async {
        let store = signedInStore()
        AccountMock.reply = { _ in .status(500, #"{"error":"Database is busy","code":"INTERNAL"}"#) }
        defer { AccountMock.reply = { _ in .status(200, "[]") } }

        let result = await store.deleteAccount()

        let expected = String(localized: "error_server", defaultValue: "Something went wrong on our side. Try again in a moment.")
        #expect(result == .failed(expected))
        #expect(store.currentUser != nil)
        #expect(store.errorAlert == nil)
    }

    /// A Worker from before the codes says only the sentence: nothing the app recognises, so the
    /// action's own fallback speaks, never the English.
    @Test func aRefusalWithNoCodeFallsBackToTheActionsSentence() async {
        let store = signedInStore()
        AccountMock.reply = { _ in .status(500, #"{"error":"Database is busy"}"#) }
        defer { AccountMock.reply = { _ in .status(200, "[]") } }

        let result = await store.deleteAccount()

        let expected = String(
            localized: "settings_delete_account_failed",
            defaultValue: "Couldn't delete your account. Check your connection and try again.")
        #expect(result == .failed(expected))
    }

    @Test func aDeletedAccountLeavesTheGuestScreenAConfirmation() async {
        let store = signedInStore()
        AccountMock.reply = { _ in .status(200, "{}") }
        defer { AccountMock.reply = { _ in .status(200, "[]") } }

        let result = await store.deleteAccount()

        #expect(result == .done)
        #expect(store.currentUser == nil)
        #expect(store.accountDeletedNotice)

        store.dismissAccountDeletedNotice()
        #expect(!store.accountDeletedNotice)
    }

    // MARK: Display name

    @Test func aFailedNameSaveKeepsTheOldName() async {
        let store = signedInStore()
        AccountMock.reply = { _ in .offline }
        defer { AccountMock.reply = { _ in .status(200, "[]") } }

        let result = await store.updateDisplayName("New")

        guard case .failed = result else {
            Issue.record("expected a failure, got \(result)")
            return
        }
        #expect(store.currentUser?.publicDisplayName == "Old")
        #expect(store.errorAlert == nil)
    }

    @Test func anEmptyNameIsRefusedBeforeAnyRequest() async {
        let store = signedInStore()
        AccountMock.reply = { _ in
            Issue.record("no request expected")
            return .status(200, "{}")
        }
        defer { AccountMock.reply = { _ in .status(200, "[]") } }

        guard case .failed = await store.updateDisplayName("   ") else {
            Issue.record("expected a failure")
            return
        }
    }

    @Test func aSavedNameReplacesTheOldOne() async {
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }
        // Name off the public places, so only the profile request goes out.
        defaults.set(false, forKey: "profileShowAuthor")
        let store = signedInStore(authorDefaults: defaults)
        AccountMock.reply = { _ in
            .status(200, #"{"id":"test-user","email":"me@example.com","user_metadata":{"name":"New"}}"#)
        }
        defer { AccountMock.reply = { _ in .status(200, "[]") } }

        let result = await store.updateDisplayName("  New ")

        #expect(result == .done)
        #expect(store.currentUser?.publicDisplayName == "New")
    }

    // MARK: Show my name

    @Test func aFailedAuthorPreferenceIsNotRemembered() async {
        let (defaults, cleanup) = isolatedDefaults()
        defer { cleanup() }
        defaults.set(true, forKey: "profileShowAuthor")
        let store = signedInStore(authorDefaults: defaults)
        AccountMock.reply = { _ in .offline }
        defer { AccountMock.reply = { _ in .status(200, "[]") } }

        let result = await store.applyAuthorPreference(showName: false)

        guard case .failed = result else {
            Issue.record("expected a failure, got \(result)")
            return
        }
        // What the store keeps is still what the server has: the switch is put back to it.
        #expect(defaults.bool(forKey: "profileShowAuthor"))
        #expect(store.errorAlert == nil)
    }
}

// MARK: - Sign-in form

@Suite @MainActor
struct SignInFormTests {
    @Test func theTermsAreNotARequirementOfTheEmailForm() {
        // Continuing, by any method, accepts them (design review S36).
        let isValid = AuthFormRules.isValid(isSignUp: true, email: "a@b.cz", password: "123456")
        #expect(isValid)
        let requirements = AuthFormRules.signUpRequirements(email: "", password: "")
        #expect(requirements.count == 2)
        #expect(requirements.filter(\.isMet).isEmpty)
    }

    @Test func signInMethodsAreNamed() {
        #expect(SignInMethod.apple.label == "Apple")
        #expect(SignInMethod.google.label == "Google")
        #expect(!SignInMethod.email.label.isEmpty)
        #expect(SignInMethod(rawValue: "apple") == .apple)
        #expect(SignInMethod(rawValue: "unknown") == nil)
    }

    @Test func anAccountWithoutANameHasNoPublicName() {
        let unnamed = AppUser(
            id: "1", aud: nil, email: "relay@privaterelay.appleid.com", phone: nil, appMetadata: nil,
            userMetadata: AppUserMetadata(email: nil, emailVerified: nil, name: "", phoneVerified: nil, sub: nil))
        #expect(unnamed.publicDisplayName == nil)
    }
}
