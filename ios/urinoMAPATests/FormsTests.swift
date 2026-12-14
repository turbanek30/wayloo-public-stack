import Testing
import CoreLocation
import Foundation
@testable import LooCation

// The forms that send something (design review V28, S9, S28, S29, S30, N20): what saving a toilet
// came to, what a report sends, what a draft is, and why Verify is off. HTTP is mocked; nothing here
// reaches the network.

// MARK: - Support

/// One protocol class for every store of this file. Each store sends its own id in a header, and
/// the handler and the log of requests are kept under it, so suites can run side by side.
private final class FormsMock: URLProtocol, @unchecked Sendable {
    static let header = "X-Forms-Test"
    @MainActor static var handlers: [String: (FormsMock) -> Void] = [:]
    @MainActor static var requests: [String: [URLRequest]] = [:]
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Task { @MainActor in
            let id = request.value(forHTTPHeaderField: Self.header) ?? ""
            Self.requests[id, default: []].append(request)
            if let handler = Self.handlers[id] { handler(self) } else { respond(200, Data("[]".utf8)) }
        }
    }
    override func stopLoading() {}
    func respond(_ status: Int, _ data: Data = Data()) {
        client?.urlProtocol(
            self,
            didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!,
            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    func fail(_ error: URLError) {
        client?.urlProtocol(self, didFailWithError: error)
    }
}

@MainActor
private final class Harness {
    let id = UUID().uuidString
    let store: DataStore

    /// `showsAuthorName` is the "Show My Name" switch of Settings, kept in a suite of its own.
    init(showsAuthorName: Bool = true) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FormsMock.self]
        configuration.httpAdditionalHeaders = [FormsMock.header: id]
        let authorDefaults = UserDefaults(suiteName: "FormsTests.author.\(UUID().uuidString)")!
        authorDefaults.set(showsAuthorName, forKey: "profileShowAuthor")
        store = DataStore(
            api: CloudflareService(session: URLSession(configuration: configuration)),
            restorePersistedState: false,
            blockDefaults: UserDefaults(suiteName: "FormsTests.\(UUID().uuidString)")!,
            authorDefaults: authorDefaults)
        // A My Needs profile saved on the simulator would otherwise filter the fixtures out.
        store.resetFilters()
        store.currentUser = AppUser(id: "test-user", aud: nil, email: nil, phone: nil, appMetadata: nil, userMetadata: nil)
    }

    /// Answers every request; anything the handler does not answer gets an empty list.
    func answer(_ handler: @escaping (FormsMock) -> Void) { FormsMock.handlers[id] = handler }

    var requests: [URLRequest] { FormsMock.requests[id] ?? [] }

    func finish() {
        store.pauseAutoRefresh()
        FormsMock.handlers[id] = nil
        FormsMock.requests[id] = nil
    }
}

private func isPost(_ request: FormsMock, to suffix: String) -> Bool {
    request.request.httpMethod == "POST" && request.request.url?.path.hasSuffix(suffix) == true
}

private func newToiletInput() -> NewToiletInput {
    var input = NewToiletInput()
    input.title = "Cafe Louvre"
    input.coordinate = CLLocationCoordinate2D(latitude: 50.08, longitude: 14.42)
    return input
}

/// The row the Worker answers `POST /toilets` with: a one-element array.
private func createdRow(pendingReview: Bool? = nil) -> Data {
    var row: [String: Any] = [
        "id": UUID().uuidString, "name": "Cafe Louvre", "type": "public", "rating": 0, "lat": 50.08, "lng": 14.42,
        "created_at": "2026-10-13T12:30:00Z", "created_by": "test-user",
    ]
    if let pendingReview { row["pending_review"] = pendingReview }
    return (try? JSONSerialization.data(withJSONObject: [row])) ?? Data()
}

extension AddOutcome {
    var isPublished: Bool {
        if case .published = self { return true }
        return false
    }
}

// MARK: - What saving a toilet came to (V28)

@Suite @MainActor
struct AddOutcomeTests {
    @Test func aStoredToiletIsPublishedAndOnTheMap() async {
        let h = Harness()
        defer { h.finish() }
        h.answer { request in
            isPost(request, to: "/toilets") ? request.respond(201, createdRow()) : request.respond(200, Data("[]".utf8))
        }

        let outcome = await h.store.addToilet(from: newToiletInput())

        guard case .published(let toilet) = outcome else {
            Issue.record("expected published, got \(outcome)")
            return
        }
        #expect(h.store.toilets.contains { $0.id == toilet.id })
    }

    /// The Worker stores it hidden. A pin drawn locally would vanish with the next refresh.
    @Test func aToiletWaitingForModerationIsNotPutOnTheMap() async {
        let h = Harness()
        defer { h.finish() }
        h.answer { request in
            isPost(request, to: "/toilets")
                ? request.respond(200, createdRow(pendingReview: true)) : request.respond(200, Data("[]".utf8))
        }

        let outcome = await h.store.addToilet(from: newToiletInput())

        guard case .pendingReview = outcome else {
            Issue.record("expected pendingReview, got \(outcome)")
            return
        }
        #expect(h.store.toilets.isEmpty)
        #expect(h.store.errorAlert == nil)
    }

    /// The Worker puts the account's name on every row it stores, hidden ones too, and the row goes
    /// public as "by name" when an admin approves it. Someone who switched the name off takes it off
    /// the held row at once, as for a published one.
    @Test func aToiletWaitingForModerationKeepsTheAuthorAnonymousWhenAsked() async throws {
        let h = Harness(showsAuthorName: false)
        defer { h.finish() }
        h.answer { request in
            if isPost(request, to: "/toilets") {
                request.respond(200, createdRow(pendingReview: true))
            } else if request.request.httpMethod == "PATCH" {
                request.respond(204)
            } else {
                request.respond(200, Data("[]".utf8))
            }
        }

        let outcome = await h.store.addToilet(from: newToiletInput())

        guard case .pendingReview = outcome else {
            Issue.record("expected pendingReview, got \(outcome)")
            return
        }
        let patch = try #require(h.requests.first { $0.httpMethod == "PATCH" })
        #expect(patch.url?.path.hasSuffix("/toilets") == true)
        #expect(patch.url?.query?.contains("created_by=eq.test-user") == true)
        let body = try #require(requestBody(patch))
        #expect(body["created_by_name"] is NSNull)
    }

    @Test func aToiletWaitingForModerationLeavesTheNameOnForSomeoneWhoShowsIt() async {
        let h = Harness()
        defer { h.finish() }
        h.answer { request in
            isPost(request, to: "/toilets")
                ? request.respond(200, createdRow(pendingReview: true)) : request.respond(200, Data("[]".utf8))
        }

        _ = await h.store.addToilet(from: newToiletInput())

        #expect(h.requests.allSatisfy { $0.httpMethod != "PATCH" })
    }

    @Test func pendingReviewFalseIsPublished() async {
        let h = Harness()
        defer { h.finish() }
        h.answer { request in
            isPost(request, to: "/toilets")
                ? request.respond(200, createdRow(pendingReview: false)) : request.respond(200, Data("[]".utf8))
        }
        #expect((await h.store.addToilet(from: newToiletInput())).isPublished)
    }

    /// `explain` answers nil for an offline phone, which used to leave no word at all.
    @Test func anOfflinePhoneGetsASentenceAndNoRootAlert() async {
        let h = Harness()
        defer { h.finish() }
        h.answer { request in
            isPost(request, to: "/toilets") ? request.fail(URLError(.notConnectedToInternet)) : request.respond(200, Data("[]".utf8))
        }

        let outcome = await h.store.addToilet(from: newToiletInput())

        guard case .failed(let message) = outcome else {
            Issue.record("expected failed, got \(outcome)")
            return
        }
        #expect(!message.isEmpty)
        #expect(message.localizedCaseInsensitiveContains("internet"))
        // The form shows it; the root alert would show it a second time, under the tab.
        #expect(h.store.errorAlert == nil)
        #expect(h.store.toilets.isEmpty)
    }

    /// The Worker's English sentence is for logs: the form says it in the app's words, by the code
    /// (design review V38).
    @Test func aServerErrorIsSaidInTheAppsWordsNotTheServers() async {
        let h = Harness()
        defer { h.finish() }
        h.answer { request in
            isPost(request, to: "/toilets")
                ? request.respond(400, Data("{\"error\":\"Name is too long\",\"code\":\"VALIDATION\"}".utf8))
                : request.respond(200, Data("[]".utf8))
        }

        let outcome = await h.store.addToilet(from: newToiletInput())

        guard case .failed(let message) = outcome else {
            Issue.record("expected failed, got \(outcome)")
            return
        }
        #expect(message == String(localized: "error_validation"))
        #expect(!message.contains("Name is too long"))
        #expect(h.store.errorAlert == nil)
    }

    /// A Worker from before the codes: the form's own sentence, which says the draft is kept.
    @Test func aServerErrorWithNoCodeSaysTheDraftIsKept() async {
        let h = Harness()
        defer { h.finish() }
        h.answer { request in
            isPost(request, to: "/toilets")
                ? request.respond(500, Data("{\"error\":\"Internal server error\"}".utf8)) : request.respond(200, Data("[]".utf8))
        }

        let outcome = await h.store.addToilet(from: newToiletInput())

        guard case .failed(let message) = outcome else {
            Issue.record("expected failed, got \(outcome)")
            return
        }
        #expect(message == String(localized: "add_failed_generic"))
        #expect(h.store.errorAlert == nil)
    }

    @Test func withoutAPinNothingIsSent() async {
        let h = Harness()
        defer { h.finish() }
        var input = NewToiletInput()
        input.title = "No pin"

        let outcome = await h.store.addToilet(from: input)

        guard case .failed = outcome else {
            Issue.record("expected failed, got \(outcome)")
            return
        }
        #expect(h.requests.allSatisfy { $0.httpMethod != "POST" })
    }

    @Test func theWireKeyIsDecodedAndNeverSent() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let row = try JSONSerialization.data(withJSONObject: [
            "id": "t1", "type": "public", "rating": 0, "lat": 50.0, "lng": 14.0,
            "created_at": "2026-10-13T12:30:00Z", "created_by": "u", "pending_review": true,
        ] as [String: Any])
        let dto = try decoder.decode(ToiletDTO.self, from: row)
        #expect(dto.pendingReview == true)

        let older = try JSONSerialization.data(withJSONObject: [
            "id": "t1", "type": "public", "rating": 0, "lat": 50.0, "lng": 14.0,
            "created_at": "2026-10-13T12:30:00Z", "created_by": "u",
        ] as [String: Any])
        #expect(try decoder.decode(ToiletDTO.self, from: older).pendingReview == nil)

        // A request never carries it: it is the server's word about a row.
        let sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ToiletDTO(model: dto.toDomain()))) as! [String: Any]
        #expect(sent["pending_review"] == nil)
    }
}

// MARK: - A draft (S9)

struct DraftTests {
    @Test func aFreshFormIsNotADraft() {
        #expect(!NewToiletInput().hasDraft)
    }

    @Test func blankTextIsNotADraft() {
        var input = NewToiletInput()
        input.title = "  \n"
        input.note = " "
        #expect(!input.hasDraft)
    }

    @Test func anythingEnteredIsADraft() {
        var withTitle = NewToiletInput()
        withTitle.title = "Cafe"
        #expect(withTitle.hasDraft)

        var withPin = NewToiletInput()
        withPin.coordinate = CLLocationCoordinate2D(latitude: 50, longitude: 14)
        #expect(withPin.hasDraft)

        var withAmenity = NewToiletInput()
        withAmenity.wheelchair = true
        #expect(withAmenity.hasDraft)

        var withRating = NewToiletInput()
        withRating.rating = 3
        #expect(withRating.hasDraft)

        var withHours = NewToiletInput()
        withHours.hasOpeningHours = true
        #expect(withHours.hasDraft)

        var withType = NewToiletInput()
        withType.type = .cafe
        #expect(withType.hasDraft)
    }

    /// The clock times start at 8:00 and 22:00 and only mean something once hours are switched on.
    @Test func hoursThatAreOffAreNotADraft() {
        var input = NewToiletInput()
        input.openFrom = Date(timeIntervalSince1970: 0)
        #expect(!input.hasDraft)
    }
}

// MARK: - What a report sends (S28)

@Suite @MainActor
struct ReportReasonTests {
    @Test func theToiletReasonsAreTheSixTheBriefNames() {
        #expect(ReportReason.toilet.map(\.apiLabel) == [
            "Permanently closed", "Locked / key needed", "Wrong location", "Does not exist",
            "Spam or offensive", "Other",
        ])
    }

    @Test func aReviewIsNotReportedForBeingClosed() {
        let labels = ReportReason.review.map(\.apiLabel)
        #expect(labels.contains("Spam or offensive"))
        #expect(labels.contains("Other"))
        #expect(!labels.contains("Permanently closed"))
        #expect(!labels.contains("Wrong location"))
    }

    @Test func withoutDetailsOnlyTheLabelIsSent() {
        #expect(ReportReason.locked.payload(details: "", limit: 500) == "Locked / key needed")
        #expect(ReportReason.locked.payload(details: "  \n ", limit: 500) == "Locked / key needed")
    }

    @Test func detailsFollowTheLabelTrimmed() {
        let text = ReportReason.wrongLocation.payload(details: "  It is across the street.\n", limit: 500)
        #expect(text == "Wrong location: It is across the street.")
    }

    /// The Worker cuts a toilet report at 500 UTF-16 units; the label must survive that cut.
    @Test func longDetailsAreCutToFitAndTheLabelIsKept() {
        for reason in ReportReason.toilet {
            let text = reason.payload(details: String(repeating: "a", count: 2000), limit: ReportReason.toiletPayloadLimit)
            #expect(text.utf16.count == ReportReason.toiletPayloadLimit)
            #expect(text.hasPrefix(reason.apiLabel + ": a"))
        }
    }

    /// Cut between characters, never through one: a split emoji would reach the dashboard as garbage.
    @Test func detailsAreNotCutThroughAnEmoji() {
        let text = ReportReason.other.payload(details: String(repeating: "🚽", count: 400), limit: 500)
        #expect(text.utf16.count <= 500)
        #expect(text.hasPrefix("Other: 🚽"))
        #expect(text.dropFirst("Other: ".count).allSatisfy { $0 == "🚽" })
    }

    @Test func theUILimitsLeaveRoomForTheLongestLabel() {
        let longest = ReportReason.allCases.map { $0.apiLabel.utf16.count }.max() ?? 0
        #expect(longest + 2 + ReportReason.toiletDetailsLimit <= ReportReason.toiletPayloadLimit)
        #expect(longest + 2 + ReportReason.reviewDetailsLimit <= ReportReason.reviewPayloadLimit)
    }

    @Test func everyReasonHasALocalizedTitle() {
        for reason in ReportReason.allCases {
            #expect(!reason.title.isEmpty)
            // A key shown raw would read "report_reason_closed".
            #expect(!reason.title.contains("report_reason"))
        }
    }

    @Test func theReasonIsPostedAsTheSameTextField() async throws {
        let h = Harness()
        defer { h.finish() }
        h.answer { request in
            isPost(request, to: "/reports") ? request.respond(204) : request.respond(200, Data("[]".utf8))
        }
        let text = ReportReason.doesNotExist.payload(details: "Torn down in 2024.", limit: ReportReason.toiletPayloadLimit)

        #expect(await h.store.report(toiletId: "t1", reason: text).isDone)

        let post = try #require(h.requests.first { $0.url?.path.hasSuffix("/reports") == true })
        let body = try #require(requestBody(post))
        #expect(Set(body.keys) == ["toilet_id", "reason"])
        #expect(body["toilet_id"] as? String == "t1")
        #expect(body["reason"] as? String == "Does not exist: Torn down in 2024.")
    }
}

private func requestBody(_ request: URLRequest) -> [String: Any]? {
    var data = request.httpBody
    if data == nil, let stream = request.httpBodyStream {
        stream.open()
        defer { stream.close() }
        var collected = Data()
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let count = stream.read(buffer, maxLength: 4096)
            if count <= 0 { break }
            collected.append(buffer, count: count)
        }
        data = collected
    }
    return data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
}

// MARK: - The way back from a report (S29)

@Suite @MainActor
struct ReportUndoTests {
    private func reportsAnswer(_ h: Harness) {
        h.answer { request in
            isPost(request, to: "/reports") ? request.respond(204) : request.respond(200, Data("[]".utf8))
        }
    }

    @Test func aReportHidesTheToiletAndOffersTheWayBack() async {
        let h = Harness()
        defer { h.finish() }
        reportsAnswer(h)

        #expect(await h.store.report(toiletId: "t1", reason: "Spam or offensive").isDone)

        #expect(h.store.blocklist.toiletIds.contains("t1"))
        #expect(h.store.hiddenPinNotice?.toiletId == "t1")
    }

    @Test func aFailedReportHidesNothing() async {
        let h = Harness()
        defer { h.finish() }
        h.answer { request in
            isPost(request, to: "/reports") ? request.fail(URLError(.notConnectedToInternet)) : request.respond(200, Data("[]".utf8))
        }

        #expect(!(await h.store.report(toiletId: "t1", reason: "Spam or offensive")).isDone)

        #expect(!h.store.blocklist.toiletIds.contains("t1"))
        #expect(h.store.hiddenPinNotice == nil)
    }

    @Test func undoShowsTheToiletAgainAndClearsTheLine() async throws {
        let h = Harness()
        defer { h.finish() }
        reportsAnswer(h)
        #expect(await h.store.report(toiletId: "t1", reason: "Spam or offensive").isDone)
        let notice = try #require(h.store.hiddenPinNotice)

        h.store.undoHiddenPin(notice)

        #expect(!h.store.blocklist.toiletIds.contains("t1"))
        #expect(h.store.hiddenPinNotice == nil)
    }

    /// A review is hidden on this iPhone too, and the line that stands in for it has an Undo.
    @Test func aReportedReviewIsHiddenAndUndoListsItAgain() async {
        let h = Harness()
        defer { h.finish() }
        h.answer { request in
            request.request.url?.path.hasSuffix("/report") == true
                ? request.respond(204) : request.respond(200, Data("[]".utf8))
        }
        let reviewId = UUID().uuidString
        // The set lives in UserDefaults.standard, which outlasts the test.
        defer { h.store.undoReviewReport(reviewId) }

        #expect(await h.store.reportReview(reviewId: reviewId, reason: "Spam or offensive").isDone)
        #expect(h.store.isReviewReported(reviewId))

        h.store.undoReviewReport(reviewId)

        #expect(!h.store.isReviewReported(reviewId))
    }

    /// A second report has replaced the line: the first one's Undo must not unhide the second.
    @Test func anOldNoticeCannotUndoANewerOne() async throws {
        let h = Harness()
        defer { h.finish() }
        reportsAnswer(h)
        #expect(await h.store.report(toiletId: "t1", reason: "Spam or offensive").isDone)
        let first = try #require(h.store.hiddenPinNotice)
        #expect(await h.store.report(toiletId: "t2", reason: "Spam or offensive").isDone)

        h.store.undoHiddenPin(first)

        #expect(h.store.blocklist.toiletIds.contains("t1"))
        #expect(h.store.blocklist.toiletIds.contains("t2"))
        #expect(h.store.hiddenPinNotice?.toiletId == "t2")
    }
}

// MARK: - Verify (N20)

@MainActor
struct VerifyStateTests {
    private func state(verified: Bool = false, signedIn: Bool = true, distance: CLLocationDistance? = 20) -> VerifyState {
        VerifyState(isVerified: verified, isSignedIn: signedIn, distance: distance)
    }

    @Test func nearAndSignedInCanVerify() {
        #expect(state() == .ready)
        #expect(state().isEnabled)
        #expect(state(distance: 99.9) == .ready)
    }

    @Test func fartherThanTheRangeIsTooFar() {
        #expect(state(distance: 100) == .tooFar)
        #expect(state(distance: 2_500) == .tooFar)
        #expect(!state(distance: 250).isEnabled)
    }

    /// No fix is not "too far": the old label said so for both.
    @Test func noLocationIsUnknownNotTooFar() {
        #expect(state(distance: nil) == .locationUnknown)
        #expect(state(distance: nil).title != state(distance: 500).title)
    }

    /// A guest close enough taps Verify and gets the sign-in sheet, then the verification (V27).
    @Test func aGuestCloseEnoughIsAskedToSignIn() {
        #expect(state(signedIn: false, distance: 20) == .signInNeeded)
        #expect(state(signedIn: false).isEnabled)
        #expect(state(signedIn: false).hint != nil)
    }

    /// Signing in would not bring the toilet closer, so the distance is what a guest is told first.
    @Test func aGuestIsToldTheDistanceFirst() {
        #expect(state(signedIn: false, distance: 5_000) == .tooFar)
        #expect(state(signedIn: false, distance: nil) == .locationUnknown)
        #expect(!state(signedIn: false, distance: 5_000).isEnabled)
        #expect(!state(signedIn: false, distance: nil).isEnabled)
    }

    @Test func aVerifiedToiletStaysVerified() {
        #expect(state(verified: true, distance: 5_000) == .verified)
        #expect(state(verified: true, signedIn: false, distance: nil) == .verified)
    }

    @Test func everyStateButReadyAndVerifiedExplainsItself() {
        #expect(state().hint == nil)
        #expect(state(verified: true).hint == nil)
        #expect(state(distance: nil).hint != nil)
        #expect(state(distance: 500).hint != nil)
        // Each of the three says something different.
        let hints = [state(signedIn: false).hint, state(distance: nil).hint, state(distance: 500).hint]
        #expect(Set(hints.compactMap { $0 }).count == 3)
    }
}

// MARK: - The rating (S30)

struct StarRatingStepTests {
    /// VoiceOver's decrement on "not rated" must not read as one step up.
    @Test func lowerFromNotRatedStaysNotRated() {
        #expect(StarRatingInput.lowered(0, lowest: 1) == 0)
        #expect(StarRatingInput.lowered(0, lowest: 0) == 0)
    }

    @Test func aReviewNeverGoesBackBelowOneStar() {
        #expect(StarRatingInput.lowered(1, lowest: 1) == 1)
        #expect(StarRatingInput.lowered(4, lowest: 1) == 3)
    }

    @Test func aToiletFormMayReturnToNotRated() {
        #expect(StarRatingInput.lowered(1, lowest: 0) == 0)
    }
}
