import Testing
import Foundation
@testable import LooCation

// What a failure says, and where (design review V29, S39, V38): the Worker's `code` is what the app
// words itself from, a failed action answers the sheet that asked, a failed map load is a notice and
// never an alert, and a load nobody asked for stays quiet.

/// Its own protocol class and handler, like the other suites' mocks.
private final class ErrorMock: URLProtocol, @unchecked Sendable {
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

private let emptyMap = #"{"features":[],"feature_count":0,"source_count":0,"max_features":320}"#
private let area = ["minLat": 49.9, "maxLat": 50.1, "minLng": 13.9, "maxLng": 14.1]

@MainActor
private func makeStore(signedIn: Bool = true) -> DataStore {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [ErrorMock.self]
    let api = CloudflareService(session: URLSession(configuration: configuration))
    let user = AppUser(id: "test-user", aud: nil, email: nil, phone: nil, appMetadata: nil, userMetadata: nil)
    let session = AppSession(accessToken: "token", refreshToken: "token", tokenType: "bearer", expiresIn: 3600, user: user)
    if signedIn { api.updateSession(session) }
    let store = DataStore(api: api, restorePersistedState: false)
    store.pauseAutoRefresh()
    if signedIn {
        store.currentUser = user
        store.currentSession = session
    }
    return store
}

// MARK: - The code

@Suite
struct ServerErrorCodeTests {
    /// The raw values are the Worker's strings (`backend/src/types.ts`), and shipped builds depend on them.
    @Test func theRawValuesAreTheWorkersCodes() {
        let codes = [
            "USER_EXISTS", "INVALID_CREDENTIALS", "RATE_LIMITED", "MODERATION_REJECTED", "VALIDATION", "NOT_FOUND",
            "FORBIDDEN", "UNAUTHORIZED", "OAUTH_FAILED", "ACCOUNT_CONFLICT", "EMAIL_NOT_VERIFIED", "UNAVAILABLE", "INTERNAL",
        ]
        for code in codes {
            #expect(ServerErrorCode(rawValue: code)?.rawValue == code, "\(code)")
        }
    }

    @Test func aKnownCodeWinsOverTheSentence() {
        #expect(ApiError.message("Whatever it says", code: "NOT_FOUND").serverCode == .notFound)
        // The sentence of another code does not count once there is one.
        #expect(ApiError.message("Unauthorized, missing token", code: "VALIDATION").serverCode == .validation)
    }

    @Test func aCodeFromANewerWorkerIsNilNotAGuess() {
        #expect(ApiError.message("Too many requests. Please try again later.", code: "SOMETHING_NEW").serverCode == nil)
    }

    /// A Worker from before the field: the sentences the app has always told apart, spelled as the
    /// Worker spells them.
    @Test func anOlderWorkerIsRecognisedBySentence() {
        let sentences: [(String, ServerErrorCode)] = [
            ("User already exists", .userExists),
            ("Invalid login credentials", .invalidCredentials),
            ("Too many requests. Please try again later.", .rateLimited),
            ("Review rejected by moderation", .moderationRejected),
            ("Name rejected by moderation", .moderationRejected),
            ("Your submission was flagged as inappropriate and could not be published. (MODERATION_FAILED)", .moderationRejected),
            ("Unauthorized, missing token", .unauthorized),
            ("Token revoked", .unauthorized),
        ]
        for (sentence, expected) in sentences {
            #expect(ApiError.message(sentence).serverCode == expected, "\(sentence)")
        }
        #expect(ApiError.message("Database is busy").serverCode == nil)
        #expect(ApiError.invalidResponse.serverCode == nil)
        #expect(ApiError.missingConfiguration.serverCode == nil)
    }
}

/// Every suite below shares `ErrorMock.reply`, and Swift Testing runs suites side by side, so they sit
/// in one serialized parent: a reply set by one test must not answer another's request.
@Suite(.serialized) @MainActor
struct ErrorMessageTests {
    // MARK: - Reading the Worker's answer

    @Suite @MainActor
    struct ErrorResponseTests {
        private func api() -> CloudflareService {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [ErrorMock.self]
            return CloudflareService(session: URLSession(configuration: configuration))
        }

        private func signUpError(_ body: String, status: Int = 400) async -> ApiError? {
            ErrorMock.reply = { _ in .status(status, body) }
            defer { ErrorMock.reply = { _ in .status(200, "[]") } }
            do {
                _ = try await api().signUp(email: "a@example.com", password: "secret1")
                return nil
            } catch {
                return error as? ApiError
            }
        }

        @Test func theCodeIsReadNextToTheSentence() async {
            let error = await signUpError(#"{"error":"User already exists","code":"USER_EXISTS"}"#)
            #expect(error?.serverCode == .userExists)
            #expect(error?.errorDescription == "User already exists")
        }

        @Test func aBodyWithoutACodeStillWorks() async {
            let error = await signUpError(#"{"error":"User already exists"}"#)
            #expect(error?.serverCode == .userExists, "an older Worker, told by its sentence")
            let unknown = await signUpError(#"{"error":"Database is busy"}"#, status: 500)
            #expect(unknown?.serverCode == nil)
        }

        /// The validator's own failure has an object where the sentence is. Its code is still read.
        @Test func aValidationFailureCarriesItsCodeWithoutASentence() async {
            let error = await signUpError(#"{"success":false,"error":{"issues":[],"name":"ZodError"},"code":"VALIDATION"}"#)
            #expect(error?.serverCode == .validation)
        }

        @Test func aPageThatIsNotJSONHasNoCode() async {
            let error = await signUpError("<html><body>Bad gateway</body></html>", status: 502)
            #expect(error != nil)
            #expect(error?.serverCode == nil)
        }
    }

    // MARK: - explain

    @Suite @MainActor
    struct ExplainTests {
        private func text(_ key: String.LocalizationValue) -> String { String(localized: key) }

        private func code(_ code: String) -> ApiError { .message("An English sentence", code: code) }

        @Test func anOfflinePhoneIsToldWhatItCannotDo() {
            let store = makeStore()
            let offline = URLError(.notConnectedToInternet)
            #expect(store.explain(offline) == text("error_offline"))
            #expect(store.explain(URLError(.timedOut)) == text("error_offline"))
        }

        @Test func aCancelledRequestFailedAtNothing() {
            let store = makeStore()
            #expect(store.explain(CancellationError()) == nil)
            #expect(store.explain(URLError(.cancelled)) == nil)
        }

        @Test func everyCodeHasItsOwnWordsAndNeverTheServers() {
            let store = makeStore()
            var seen = Set<String>()
            for raw in [
                "USER_EXISTS", "INVALID_CREDENTIALS", "RATE_LIMITED", "MODERATION_REJECTED", "VALIDATION", "NOT_FOUND",
                "FORBIDDEN", "OAUTH_FAILED", "ACCOUNT_CONFLICT", "EMAIL_NOT_VERIFIED", "UNAVAILABLE", "INTERNAL",
            ] {
                let message = store.explain(code(raw))
                #expect(message != nil && !(message ?? "").isEmpty, "\(raw)")
                #expect(message != "An English sentence", "\(raw)")
                #expect(seen.insert(message ?? "").inserted, "\(raw) says what another code says")
            }
        }

        @Test func theOldCatalogKeysAreWhatTheCodesSay() {
            let store = makeStore()
            #expect(store.explain(code("USER_EXISTS")) == text("auth_error_account_exists"))
            #expect(store.explain(code("INVALID_CREDENTIALS")) == text("auth_error_invalid_credentials"))
            #expect(store.explain(code("RATE_LIMITED")) == text("auth_error_too_many_attempts"))
            #expect(store.explain(code("MODERATION_REJECTED")) == text("error_moderation_failed"))
            // The sentences Worker prints today reach the same words without a code.
            #expect(store.explain(ApiError.message("User already exists")) == text("auth_error_account_exists"))
            #expect(store.explain(ApiError.message("Too many requests. Please try again later."))
                    == text("auth_error_too_many_attempts"))
        }

        @Test func noCodeFallsBackToTheActionsSentenceOrAGeneralOne() {
            let store = makeStore()
            let fallback = "Couldn't send your review. Please try again."
            #expect(store.explain(ApiError.message("Database is busy"), fallback: fallback) == fallback)
            #expect(store.explain(ApiError.invalidResponse, fallback: fallback) == fallback)
            #expect(store.explain(code("A_CODE_FROM_THE_FUTURE"), fallback: fallback) == fallback)
            #expect(store.explain(ApiError.message("Database is busy")) == text("error_generic"))
            // Not the system's English either.
            #expect(store.explain(URLError(.badServerResponse), fallback: fallback) == fallback)
        }

        @Test func anExpiredSessionSignsOutWhoeverAsked() {
            let store = makeStore()
            #expect(store.explain(ApiError.message("Token revoked")) == text("error_session_expired"))
            #expect(store.currentUser == nil)
            #expect(store.currentSession == nil)
        }
    }

    // MARK: - Where a failure is shown

    @Suite @MainActor
    struct FailureWhereTests {
        @Test func aReviewThatDidNotGoThroughAnswersTheSheetInTheAppsWords() async {
            let store = makeStore()
            ErrorMock.reply = { _ in .status(422, #"{"error":"Review rejected by moderation","code":"MODERATION_REJECTED"}"#) }
            defer { ErrorMock.reply = { _ in .status(200, "[]") } }

            let result = await store.submitReview(toiletId: "t1", rating: 4, comment: "rude")

            #expect(result == .failed(String(localized: "error_moderation_failed")))
            #expect(store.errorAlert == nil, "the root alert lies under the sheet")
        }

        @Test func aReviewOfflineSaysSoInsteadOfNothing() async {
            let store = makeStore()
            ErrorMock.reply = { _ in .offline }
            defer { ErrorMock.reply = { _ in .status(200, "[]") } }

            let result = await store.submitReview(toiletId: "t1", rating: 4, comment: nil)

            #expect(result == .failed(String(localized: "error_offline")))
            #expect(store.errorAlert == nil)
        }

        @Test func aReportAVerifyAndAnEditAnswerTheSameWay() async {
            let store = makeStore()
            ErrorMock.reply = { _ in .offline }
            defer { ErrorMock.reply = { _ in .status(200, "[]") } }
            let offline = ActionResult.failed(String(localized: "error_offline"))

            #expect(await store.report(toiletId: "t1", reason: "Spam") == offline)
            #expect(await store.reportReview(reviewId: "r1", reason: "Spam") == offline)
            #expect(await store.verifyToilet(toiletId: "t1") == offline)
            #expect(await store.proposeEdit(toiletId: "t1", changes: ToiletEditChanges()) == offline)
            #expect(await store.sendPlaceFeedback(.works, placeID: "p1") == offline)
            #expect(store.errorAlert == nil)
        }

        @Test func aFailedVerifyWithNoReasonSaysWhatItFailedToDo() async {
            let store = makeStore()
            ErrorMock.reply = { _ in .status(503, "") }
            defer { ErrorMock.reply = { _ in .status(200, "[]") } }

            let result = await store.verifyToilet(toiletId: "t1")

            #expect(result == .failed(String(localized: "verify_error_generic")))
        }

        @Test func aReviewListThatCannotLoadIsNilNotAnAlert() async {
            let store = makeStore()
            ErrorMock.reply = { _ in .status(500, #"{"error":"Failed to fetch reviews","code":"INTERNAL"}"#) }
            defer { ErrorMock.reply = { _ in .status(200, "[]") } }

            #expect(await store.fetchReviews(toiletId: "t1") == nil)
            #expect(store.errorAlert == nil)

            ErrorMock.reply = { _ in .status(200, "[]") }
            #expect(await store.fetchReviews(toiletId: "t1") == [])
        }

        /// The root alert lies under the sign-in sheet, and presenting from it closed the sheet and the
        /// card behind it before anyone could read the failure. The sheet gets the sentence instead.
        @Test func aSignInThatFailedAnswersTheSheetAndLeavesTheRootAlertAlone() async {
            let store = makeStore(signedIn: false)
            ErrorMock.reply = { _ in .status(400, #"{"error":"Invalid login credentials","code":"INVALID_CREDENTIALS"}"#) }
            defer { ErrorMock.reply = { _ in .status(200, "[]") } }

            let result = await store.signIn(email: "a@example.com", password: "secret1")

            #expect(result == .failed(String(localized: "auth_error_invalid_credentials")))
            #expect(store.errorAlert == nil)
            #expect(store.currentUser == nil)
            #expect(!store.isAuthenticating)
        }

        @Test func aFailedSignUpAnswersTheSheetToo() async {
            let store = makeStore(signedIn: false)
            ErrorMock.reply = { _ in .status(400, #"{"error":"User already exists","code":"USER_EXISTS"}"#) }
            defer { ErrorMock.reply = { _ in .status(200, "[]") } }

            let signUp = await store.signUp(name: "A", email: "a@example.com", password: "secret1")
            #expect(signUp == .failed(String(localized: "auth_error_account_exists")))
            #expect(store.errorAlert == nil)
        }

        @Test func aProviderSignInThatFailedAnswersTheCaller() async {
            let store = makeStore(signedIn: false)
            ErrorMock.reply = { _ in .status(401, #"{"error":"Invalid token","code":"OAUTH_FAILED"}"#) }
            defer { ErrorMock.reply = { _ in .status(200, "[]") } }

            let apple = await store.signInWithApple(identityToken: "token", fullName: nil)
            let google = await store.signInWithGoogle(identityToken: "token", fullName: nil)

            #expect(apple == .failed(String(localized: "error_oauth_failed")))
            #expect(google == .failed(String(localized: "error_oauth_failed")))
            #expect(store.errorAlert == nil)
        }

        /// The guest Profile has no sheet to show a failed Apple or Google sign-in, so it takes the
        /// root alert, with a title that names what failed.
        @Test func theGuestProfileShowsAProviderFailureInTheRootAlertWithATitle() {
            let store = makeStore(signedIn: false)

            store.showSignInFailure(String(localized: "error_oauth_failed"))

            #expect(store.errorAlert?.message == String(localized: "error_oauth_failed"))
            #expect(store.errorAlert?.title == String(localized: "auth_sign_in_error_title"))
            #expect(store.errorAlert?.title != "Error")
        }

        @Test func signingOutOfflineIsNotAnError() async {
            let store = makeStore()
            ErrorMock.reply = { _ in .offline }
            defer { ErrorMock.reply = { _ in .status(200, "[]") } }

            await store.signOut()

            // The session is dropped here whatever the Worker answers.
            #expect(store.currentUser == nil)
            #expect(store.errorAlert == nil)
        }
    }

    // MARK: - The map

    @Suite @MainActor
    struct MapLoadFailureTests {
        private func wait(_ condition: () -> Bool) async throws {
            for _ in 0..<500 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("timed out")
        }

        @Test func aFailedLoadIsANoticeNotAnAlert() async throws {
            let store = makeStore()
            ErrorMock.reply = { _ in .status(503, #"{"error":"Service temporarily unavailable","code":"UNAVAILABLE"}"#) }
            defer { ErrorMock.reply = { _ in .status(200, "[]") }; store.pauseAutoRefresh() }

            await store.fetchVisibleToilets(bbox: area, zoom: 14)

            #expect(store.layerStatus == .failed(.toilet))
            #expect(store.errorAlert == nil, "the map keeps its pins and retries by itself")
        }

        @Test func offlineIsTheSameNotice() async throws {
            let store = makeStore()
            ErrorMock.reply = { _ in .offline }
            defer { ErrorMock.reply = { _ in .status(200, "[]") }; store.pauseAutoRefresh() }

            await store.fetchVisibleToilets(bbox: area, zoom: 14)

            #expect(store.layerStatus == .failed(.toilet))
            #expect(store.errorAlert == nil)
        }

        @Test func theNoticeGoesWhenALoadLands() async throws {
            let store = makeStore()
            ErrorMock.reply = { _ in .status(500, "{}") }
            defer { ErrorMock.reply = { _ in .status(200, "[]") }; store.pauseAutoRefresh() }
            await store.fetchVisibleToilets(bbox: area, zoom: 14)
            #expect(store.layerStatus == .failed(.toilet))

            ErrorMock.reply = { _ in .status(200, emptyMap) }
            await store.fetchVisibleToilets(bbox: area, zoom: 14, force: true)

            #expect(store.layerStatus == .idle)
        }

        @Test func theNoticeIsAboutTheToiletLayerOnly() async throws {
            let store = makeStore()
            ErrorMock.reply = { _ in .status(500, "{}") }
            defer { ErrorMock.reply = { _ in .status(200, "[]") }; store.pauseAutoRefresh() }
            await store.fetchVisibleToilets(bbox: area, zoom: 14)
            #expect(store.layerStatus == .failed(.toilet))

            // Another layer has its own status; the toilets' failure does not follow it there.
            store.selectLayer(.water)
            #expect(store.layerStatus != .failed(.toilet))
        }
    }
}
