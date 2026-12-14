import Testing
import Combine
import CoreLocation
import MapKit
import Foundation
@testable import LooCation

@MainActor
private final class PendingRoutes: RouteProviding {
    var requests: [CheckedContinuation<NavigationRoute, Error>] = []
    var cancellations = 0
    func route(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D, profile: NavigationProfile) async throws -> NavigationRoute {
        try await withCheckedThrowingContinuation { requests.append($0) }
    }
    func cancel() { cancellations += 1 }
    func waitFor(_ count: Int) async throws {
        for _ in 0..<500 {
            if requests.count >= count { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw NavigationError.invalidResponse
    }
}

@Suite(.serialized) @MainActor
struct NavigationRegressionTests {
    let origin = CLLocationCoordinate2D(latitude: 50, longitude: 14)
    let destination = CLLocationCoordinate2D(latitude: 50.01, longitude: 14.01)
    func route() -> NavigationRoute {
        NavigationRoute(coordinates: [origin, destination], totalDistance: 1000, totalDuration: 700, steps: [])
    }
    @Test func stoppingDiscardsLateSuccess() async throws {
        let provider = PendingRoutes()
        let service = NavigationService(provider: provider)
        let task = Task { await service.startNavigation(from: origin, to: destination) }
        try await provider.waitFor(1)
        service.stopNavigation()
        provider.requests[0].resume(returning: route())
        await task.value
        #expect(service.state == .idle)
        #expect(service.currentRoute == nil)
        #expect(provider.cancellations >= 2)
    }
    @Test func newDestinationWinsOverLateSuccess() async throws {
        let provider = PendingRoutes()
        let service = NavigationService(provider: provider)
        let old = Task { await service.startNavigation(from: origin, to: destination) }
        try await provider.waitFor(1)
        let latest = Task { await service.startNavigation(from: origin, to: origin) }
        try await provider.waitFor(2)
        let current = route()
        provider.requests[1].resume(returning: current)
        await latest.value
        provider.requests[0].resume(returning: route())
        await old.value
        #expect(service.currentRoute?.id == current.id)
        #expect(service.state == .navigating)
    }
    @Test func lateErrorCannotOverwriteNewRoute() async throws {
        let provider = PendingRoutes()
        let service = NavigationService(provider: provider)
        let old = Task { await service.startNavigation(from: origin, to: destination) }
        try await provider.waitFor(1)
        let latest = Task { await service.startNavigation(from: origin, to: origin) }
        try await provider.waitFor(2)
        provider.requests[1].resume(returning: route())
        await latest.value
        provider.requests[0].resume(throwing: NavigationError.noRoute)
        await old.value
        #expect(service.state == .navigating)
    }
    @Test func missingRouteFailsWithoutFallback() async throws {
        let provider = PendingRoutes()
        let service = NavigationService(provider: provider)
        let task = Task { await service.startNavigation(from: origin, to: destination) }
        try await provider.waitFor(1)
        provider.requests[0].resume(throwing: NavigationError.noRoute)
        await task.value
        #expect(service.state == .error(NavigationError.noRoute.localizedDescription))
        #expect(service.currentRoute == nil)
        #expect(provider.requests.count == 1)
    }
    @Test func walkingRequestAndRouteIdentity() {
        let request = AppleRouteProvider.request(from: origin, to: destination, profile: .walking)
        #expect(request.transportType == .walking)
        #expect(!request.requestsAlternateRoutes)
        #expect(route().id != route().id)
    }
    @Test func distanceUsesSegmentsIncludingDuplicateVertices() {
        let start = CLLocationCoordinate2D(latitude: 50, longitude: 14)
        let end = CLLocationCoordinate2D(latitude: 50, longitude: 14.02)
        let middle = CLLocation(latitude: 50, longitude: 14.01)
        #expect(NavigationService.minimumDistance(from: middle, to: [start, start, end]) < 1)
        #expect(NavigationService.minimumDistance(from: CLLocation(latitude: 50.001, longitude: 14.01), to: [start, end]) > 30)
    }
    @Test func freePriceEncodesZeroAndUnknownEncodesNull() throws {
        var changes = ToiletEditChanges()
        changes.priceValue = 0
        let zero = try JSONSerialization.jsonObject(with: JSONEncoder().encode(changes)) as! [String: Any]
        #expect((zero["price_value"] as? Double) == 0)
        changes.priceValue = nil
        let unknown = try JSONSerialization.jsonObject(with: JSONEncoder().encode(changes)) as! [String: Any]
        #expect(unknown["price_value"] is NSNull)
    }
}

private final class MockProtocol: URLProtocol, @unchecked Sendable {
    @MainActor static var handler: ((MockProtocol) -> Void)?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Task { @MainActor in Self.handler?(self) } }
    override func stopLoading() {}
    func respond(_ status: Int, _ data: Data = Data()) {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type":"application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized) @MainActor
struct PersistenceRegressionTests {
    func fixture() -> Toilet {
        Toilet(id: UUID().uuidString, name: "Fixture", type: .public, rating: 4, note: "", priceValue: 0,
               latitude: 50, longitude: 14, createdAt: Date(), createdBy: "test-user", avgRating: 4, reviewCount: 0)
    }
    func makeAPI() -> CloudflareService {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockProtocol.self]
        return CloudflareService(session: URLSession(configuration: configuration))
    }
    func setup(autoRefreshInterval: TimeInterval = 600) -> DataStore {
        let store = DataStore(api: makeAPI(), restorePersistedState: false,
                              autoRefreshInterval: autoRefreshInterval)
        store.currentUser = AppUser(id: "test-user", aud: nil, email: nil, phone: nil, appMetadata: nil, userMetadata: nil)
        return store
    }
    func payload(_ toilets: [Toilet]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(toilets.map(ToiletDTO.init(model:)))
    }
    private func stats(_ request: MockProtocol) -> Bool {
        if request.request.url!.path.hasSuffix("/stats") {
            request.respond(200, Data("{\"toilets_added\":0,\"reviews_written\":0}".utf8))
            return true
        }
        return false
    }
    func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw ApiError.invalidResponse
    }
    @Test func duplicateSaveAndRetryAfterError() async throws {
        let store = setup()
        let responseData = try payload([fixture()])
        var pending: MockProtocol?
        var posts = 0
        MockProtocol.handler = { request in
            if stats(request) { return }
            posts += 1
            pending = request
        }
        defer { MockProtocol.handler = nil }
        var input = NewToiletInput()
        input.coordinate = CLLocationCoordinate2D(latitude: 50, longitude: 14)
        let first = Task { await store.addToilet(from: input) }
        try await wait { pending != nil }
        #expect(store.isAddingToilet)
        #expect(!(await store.addToilet(from: input)).isPublished)
        #expect(posts == 1)
        pending!.respond(503, Data("{\"error\":\"Try again\"}".utf8))
        #expect(!(await first.value).isPublished)
        #expect(!store.isAddingToilet)
        pending = nil
        let retry = Task { await store.addToilet(from: input) }
        try await wait { pending != nil }
        pending!.respond(200, responseData)
        #expect((await retry.value).isPublished)
        #expect(posts == 2)
        #expect(store.toilets.count == 1)
        #expect(!store.isAddingToilet)
    }
    @Test func failedDeleteKeepsToiletAndSuccessfulRetryRemovesIt() async throws {
        let store = setup()
        let toilet = fixture()
        let data = try payload([toilet])
        var fail = true
        MockProtocol.handler = { request in
            if stats(request) { return }
            if request.request.httpMethod == "DELETE" {
                request.respond(fail ? 503 : 204, fail ? Data("{\"error\":\"Try again\"}".utf8) : Data())
            } else { request.respond(200, data) }
        }
        defer { MockProtocol.handler = nil; store.pauseAutoRefresh() }
        await store.load()
        #expect(store.ownToilets.contains { $0.id == toilet.id })
        let failed = await store.delete(toilet)
        // The screen that asked shows it; the root alert lies under it (design review V29).
        #expect(failed.failureMessage != nil)
        #expect(store.errorAlert == nil)
        #expect(store.ownToilets.contains { $0.id == toilet.id })
        fail = false
        #expect(await store.delete(toilet) == .done)
        #expect(store.errorAlert == nil)
        #expect(!store.ownToilets.contains { $0.id == toilet.id })
        #expect(!store.toilets.contains { $0.id == toilet.id })
        #expect(store.userStats?.toilets_added == 0)
    }
    @Test func olderOwnFetchCannotRestoreDeletedRecord() async throws {
        let store = setup()
        let toilet = fixture()
        let data = try payload([toilet])
        var delayed: MockProtocol?
        MockProtocol.handler = { request in
            if stats(request) { return }
            if request.request.httpMethod == "DELETE" { request.respond(204) }
            else if request.request.url!.query?.contains("created_by") == true { delayed = request }
            else { request.respond(200, data) }
        }
        defer { MockProtocol.handler = nil; store.pauseAutoRefresh() }
        let load = Task { await store.load() }
        try await wait { delayed != nil }
        await store.delete(toilet)
        delayed!.respond(200, data)
        await load.value
        #expect(!store.ownToilets.contains { $0.id == toilet.id })
        #expect(!store.toilets.contains { $0.id == toilet.id })
    }
    @Test func successfulReviewReportIsStoredOnlyForReportingAccount() async throws {
        let store = setup()
        let userID = UUID().uuidString
        let reviewID = UUID().uuidString
        let key = "reportedReviewIds.\(userID)"
        store.currentUser = AppUser(id: userID, aud: nil, email: nil, phone: nil, appMetadata: nil, userMetadata: nil)
        let data = try payload([fixture()])
        MockProtocol.handler = { request in
            if stats(request) { return }
            request.respond(request.request.httpMethod == "POST" ? 204 : 200, data)
        }
        defer {
            MockProtocol.handler = nil
            store.pauseAutoRefresh()
            UserDefaults.standard.removeObject(forKey: key)
        }
        await store.load()
        let before = store.toilets
        #expect(await store.reportReview(reviewId: reviewID, reason: "Spam").isDone)
        #expect(store.isReviewReported(reviewID))
        #expect(store.toilets == before)
        store.currentUser = AppUser(id: UUID().uuidString, aud: nil, email: nil, phone: nil, appMetadata: nil, userMetadata: nil)
        #expect(!store.isReviewReported(reviewID))
    }
    @Test func failedReviewReportDoesNotHideReview() async {
        let store = setup()
        let reviewID = UUID().uuidString
        MockProtocol.handler = { $0.respond(503, Data("{\"error\":\"Try again\"}".utf8)) }
        defer { MockProtocol.handler = nil }
        #expect(await store.reportReview(reviewId: reviewID, reason: "Spam").isDone == false)
        #expect(!store.isReviewReported(reviewID))
    }
    private func row(_ id: String, lat: Double = 50, lng: Double = 14, rating: Int = 4, createdAt: String) -> [String: Any] {
        ["id": id, "name": "Row", "type": "public", "rating": rating, "lat": lat, "lng": lng,
         "created_at": createdAt, "created_by": "system"]
    }
    @Test func pausedAutoRefreshSendsNoRequest() async throws {
        let store = setup(autoRefreshInterval: 0.05)
        var mapRequests = 0
        MockProtocol.handler = { request in
            if request.request.url!.path.hasSuffix("/map/features") { mapRequests += 1 }
            request.respond(200, Data("{\"features\":[],\"feature_count\":0,\"source_count\":0,\"max_features\":320}".utf8))
        }
        defer { MockProtocol.handler = nil; store.pauseAutoRefresh() }
        await store.fetchVisibleToilets(bbox: ["minLat": 49.9, "maxLat": 50.1, "minLng": 13.9, "maxLng": 14.1], zoom: 14)
        #expect(mapRequests == 1)
        // Pause mid-sleep, the way leaving the app does. The cancelled sleep used to fall
        // through into a forced refresh.
        store.resumeAutoRefresh()
        try await Task.sleep(for: .milliseconds(20))
        store.pauseAutoRefresh()
        try await Task.sleep(for: .milliseconds(300))
        #expect(mapRequests == 1)
        // Control: left running, the timer does refresh.
        store.resumeAutoRefresh()
        try await wait { mapRequests > 1 }
    }
    @Test func legacyListDecodesBothDateFormats() async throws {
        let api = makeAPI()
        let sqlDate = UUID().uuidString, isoDate = UUID().uuidString
        let rows = [
            row(sqlDate, createdAt: "2026-10-08 12:30:00"),
            row(isoDate, createdAt: "2026-10-08T12:30:00Z"),
        ]
        let data = try JSONSerialization.data(withJSONObject: rows)
        var query = ""
        MockProtocol.handler = { request in
            // The handler is global: a request left over from an earlier test's store
            // can arrive here too, so only record the list request itself.
            if request.request.url!.path.hasSuffix("/toilets"), request.request.url!.query?.contains("created_by") != true {
                query = request.request.url!.query ?? ""
            }
            request.respond(200, data)
        }
        defer { MockProtocol.handler = nil }
        let toilets = try await api.fetchToilets(bbox: ["minLat": 49, "maxLat": 51, "minLng": 13, "maxLng": 15])
            .map { $0.toDomain() }
        #expect(Set(toilets.map(\.id)) == [sqlDate, isoDate])
        #expect(Set(toilets.map(\.createdAt)).count == 1)
        #expect(query.contains("fields=pins"), "\(query)")
        #expect(query.contains("hours=1"), "\(query)")
        #expect(query.contains("minLat=49"), "\(query)")
    }
    @Test func failedFetchKeepsOnScreenFilterMatchingPins() async throws {
        let store = setup()
        // A My Needs profile saved on the simulator would otherwise filter the fixtures out.
        store.resetFilters()
        let kept = UUID().uuidString, dropped = UUID().uuidString
        func pin(_ id: String, rating: Int) -> [String: Any] {
            ["kind": "pin", "id": "pin:\(id)", "lat": 50.0, "lng": 14.0, "count": 1,
             "toilet": row(id, rating: rating, createdAt: "2026-10-08T12:30:00Z")]
        }
        let features = try JSONSerialization.data(withJSONObject: [
            "features": [
                pin(kept, rating: 4),
                pin(dropped, rating: 2),
                ["kind": "cluster", "id": "cluster-fixture", "lat": 50.05, "lng": 14.05, "count": 5],
            ],
            "feature_count": 3, "source_count": 7, "max_features": 320,
        ] as [String: Any])
        var workerDown = false
        MockProtocol.handler = { request in
            if workerDown { request.respond(500, Data("{\"error\":\"Worker down\"}".utf8)) }
            else { request.respond(200, features) }
        }
        defer { MockProtocol.handler = nil }
        func pinIDs() -> [String] {
            store.mapFeatures.compactMap { feature -> String? in
                guard case .pin(let toilet) = feature else { return nil }
                return toilet.id
            }
        }
        await store.fetchVisibleToilets(bbox: ["minLat": 49.9, "maxLat": 50.1, "minLng": 13.9, "maxLng": 14.1], zoom: 14)
        #expect(Set(pinIDs()) == [kept, dropped])
        // The user tightens a filter while the Worker is down: what is on screen stays,
        // minus the pins the new filter rules out.
        store.filterMinimumRating = 3
        workerDown = true
        await store.refreshVisibleMapForFilters()
        #expect(pinIDs() == [kept])
        #expect(store.mapFeatures.contains { $0.isCluster })
    }
}

struct VenueTypeTests {
    @Test func detailKeepsWeeklyHoursSeparateFromLegacyWeekdayHours() throws {
        let schedule = "Su off; Mo off; Tu 13:00-18:00; We 10:00-18:00; Th 12:00-20:00; Fr 10:00-18:00; Sa 10:00-17:00"
        let json: [String: Any] = ["id": "weekly", "name": "Library", "type": "other", "rating": 0,
            "lat": 40.7, "lng": -73.8, "created_at": "2026-10-09T00:00:00Z", "created_by": "system",
            "opening_hours": schedule, "baby_changing": 1,
            "note": "Ask staff for a key.\nListed opening hours: Sun closed; Mon closed."]
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let toilet = try decoder.decode(ToiletDTO.self, from: JSONSerialization.data(withJSONObject: json)).toDomain()
        #expect(toilet.openingHours == schedule)
        #expect(toilet.openFrom == nil)
        #expect(toilet.babyChanging)
        #expect(toilet.displayNote == "Ask staff for a key.")
        var legacy = toilet
        legacy.openingHours = nil
        #expect(legacy.displayNote.contains("Listed opening hours:"))
        legacy.openingHours = schedule
        legacy.openFrom = "09:00"
        legacy.openTo = "17:00"
        #expect(legacy.displayNote.contains("Listed opening hours:"))
    }
    private func decode(venue: Any?) throws -> Toilet {
        var json: [String: Any] = [
            "id": "t1", "name": "A", "type": "public", "rating": 4,
            "lat": 50.0, "lng": 14.0, "created_at": "2026-10-08T00:00:00Z", "created_by": "system",
        ]
        if let venue { json["venue_type"] = venue }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ToiletDTO.self, from: JSONSerialization.data(withJSONObject: json)).toDomain()
    }

    private func object(_ value: some Encodable) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as! [String: Any]
    }

    @Test func decodesKnownVenuesAndToleratesUnknownOrMissingOnes() throws {
        #expect(try decode(venue: "library").venueType == .library)
        #expect(try decode(venue: "rest_area").venueType == .restArea)
        // A venue a later Worker adds must not fail the whole map response.
        #expect(try decode(venue: "beach").venueType == nil)
        #expect(try decode(venue: NSNull()).venueType == nil)
        // Workers from before the venue_type column.
        #expect(try decode(venue: nil).venueType == nil)
    }

    @Test func newToiletSendsVenueOnlyWhenChosen() throws {
        var toilet = try decode(venue: nil)
        #expect(try object(ToiletDTO(model: toilet))["venue_type"] == nil)
        toilet.venueType = .park
        #expect(try object(ToiletDTO(model: toilet))["venue_type"] as? String == "park")
    }

    @Test func editProposalSendsVenueOrExplicitNull() throws {
        #expect(try object(ToiletEditChanges())["venue_type"] == nil)
        var changes = ToiletEditChanges()
        changes.venueType = .restArea
        #expect(try object(changes)["venue_type"] as? String == "rest_area")
        changes.venueType = nil
        #expect(try object(changes)["venue_type"] is NSNull)
    }
}

extension PersistenceRegressionTests {
    @Test(arguments: [0, 1, 2]) func openNowRejectsOldServersAndExpiredClusterSnapshots(scenario: Int) async throws {
        let store = setup()
        defer {
            MockProtocol.handler = nil
            store.pauseAutoRefresh()
        }
        store.filterOpenNowOnly = true
        MockProtocol.handler = { request in
            let query = URLComponents(url: request.request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(query.contains { $0.name == "clockMinute" })
            #expect(query.contains { $0.name == "hours" && $0.value == "1" })
            #expect(!query.contains { $0.name == "localTime" || $0.name == "weekend" })
            var response: [String: Any] = [
                "features": [["kind":"cluster", "id":"clock-fixture", "lat":50, "lng":14, "count":2]],
                "feature_count":1, "source_count":2, "max_features":320,
            ]
            if scenario != 0 {
                response["opening_hours_version"] = 2
                // Two minutes old is expired. One minute off is the phone's clock against the
                // Worker's and is accepted (ReleaseCheckFixTests).
                response["opening_clock_minute"] = Int(Date().timeIntervalSince1970 / 60) - (scenario == 1 ? 2 : 0)
            }
            request.respond(200, try! JSONSerialization.data(withJSONObject: response))
        }
        await store.fetchVisibleToilets(bbox: ["minLat":49.9,"maxLat":50.1,"minLng":13.9,"maxLng":14.1], zoom:13, force:true)
        #expect(store.mapFeatures.count == (scenario == 2 ? 1 : 0))
    }

    /// Owner decision 2026-10-11: "Open now" keeps toilets whose hours or zone are
    /// unknown; only a schedule that says closed removes one. Covers the local
    /// filter (map pruning, detail hint), the search re-check and the nearest re-check.
    func openNowFixtures() -> (unknownHours: Toilet, unknownZone: Toilet, open: Toilet, closed: Toilet) {
        var unknownHours = fixture(); unknownHours.name = "Unknown hours"
        var unknownZone = fixture(); unknownZone.name = "Unknown zone"
        unknownZone.openFrom = "09:00"; unknownZone.openTo = "09:01" // closed nearly all day, if it had a zone
        var open = fixture(); open.name = "Open"; open.openingHours = "24/7"
        var closed = fixture(); closed.name = "Closed"; closed.timezone = "Europe/Prague"
        closed.openingWeek = (1...7).map { OpeningHoursDay(weekday: $0, isClosed: 1, openFrom: nil, openTo: nil, timezone: "Europe/Prague", scope: "restroom", qualifier: nil) }
        return (unknownHours, unknownZone, open, closed)
    }

    @Test func openNowKeepsUnknownHoursInLocalFilterSearchAndNearest() async throws {
        let store = setup()
        defer {
            MockProtocol.handler = nil
            store.pauseAutoRefresh()
        }
        store.resetFilters()
        store.filterOpenNowOnly = true
        let f = openNowFixtures()
        #expect(f.unknownHours.isOpenNow == nil && f.unknownZone.isOpenNow == nil)
        #expect(store.matchesActiveMapFilters(f.unknownHours))
        #expect(store.matchesActiveMapFilters(f.unknownZone))
        #expect(store.matchesActiveMapFilters(f.open))
        #expect(!store.matchesActiveMapFilters(f.closed))

        let searchBody = try payload([f.unknownHours, f.unknownZone, f.open, f.closed])
        func nearestJSON(_ toilet: Toilet) throws -> Data {
            let array = try JSONSerialization.jsonObject(with: payload([toilet])) as! [Any]
            return try JSONSerialization.data(withJSONObject: ["toilet": array[0]])
        }
        var nearestBody = try nearestJSON(f.unknownZone)
        MockProtocol.handler = { request in
            let url = request.request.url!
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let optedIn = query.contains { $0.name == "hours" && $0.value == "1" }
            if url.path.hasSuffix("/search") { #expect(optedIn); request.respond(200, searchBody) }
            else if url.path.hasSuffix("/map/nearest") { #expect(optedIn); request.respond(200, nearestBody) }
            else if url.path.hasSuffix("/toilets/detail-fixture") { #expect(optedIn); request.respond(200, try! nearestJSON(f.closed)) }
            else { request.respond(404) }
        }
        // The detail asks for the hours metadata too (the body is not decoded as a toilet here).
        _ = try? await makeAPI().fetchToilet(id: "detail-fixture")
        let found = try await store.searchToilets(query: "", near: CLLocation(latitude: 50, longitude: 14))
        #expect(Set(found.map(\.name)) == ["Unknown hours", "Unknown zone", "Open"])

        let nearest = await store.nearestToilet(to: CLLocation(latitude: 50, longitude: 14))
        #expect(nearest?.name == "Unknown zone")
        // A toilet that is closed by the time the answer arrives is not offered.
        nearestBody = try nearestJSON(f.closed)
        let closedNearest = await store.nearestToilet(to: CLLocation(latitude: 50, longitude: 14))
        #expect(closedNearest?.name != "Closed")
    }
}

/// A `.both` toilet has a seated AND a squat toilet (owner decision 2026-10-11), so it
/// passes the seated and the squat filter. Mirrors the Worker's `toilet_style IN (?, 'both')`.
@Suite @MainActor
struct ToiletStyleFilterTests {
    func toilet(_ style: ToiletStyle) -> Toilet {
        Toilet(id: UUID().uuidString, name: "Fixture", type: .public, rating: 4, note: "", priceValue: 0,
               latitude: 50, longitude: 14, createdAt: Date(), createdBy: "test-user",
               avgRating: 4, reviewCount: 0, toiletStyle: style)
    }
    func store(filter: ToiletStyle?) -> DataStore {
        let store = DataStore(restorePersistedState: false)
        // A My Needs profile saved on the simulator would otherwise filter the fixtures out.
        store.resetFilters()
        store.filterToiletStyle = filter
        return store
    }
    // (filter, [style: expected to be shown])
    static let matrix: [(ToiletStyle?, [ToiletStyle: Bool])] = [
        (nil, [.seated: true, .squat: true, .both: true]),
        (.seated, [.seated: true, .squat: false, .both: true]),
        (.squat, [.seated: false, .squat: true, .both: true]),
        (.both, [.seated: false, .squat: false, .both: true]),
    ]

    @Test func styleMatchesFilterLikeTheWorker() {
        for (filter, expected) in Self.matrix {
            guard let filter else { continue }
            for style in ToiletStyle.allCases {
                #expect(style.matchesFilter(filter) == expected[style], "\(style) vs filter \(filter)")
            }
        }
    }

    @Test func activeMapFilterKeepsBothToiletsForSeatedAndSquat() {
        for (filter, expected) in Self.matrix {
            let store = store(filter: filter)
            for style in ToiletStyle.allCases {
                #expect(store.matchesActiveMapFilters(toilet(style)) == expected[style],
                        "\(style) toilet with filter \(String(describing: filter))")
            }
        }
    }
}

// MARK: - Map layers (iOS steps 6a and 6b of docs/map-layers-plan.md)

@Suite @MainActor
struct PlaceCategoryTests {
    func toilet(category: PlaceCategory? = nil) -> Toilet {
        Toilet(id: "fixture", name: "Fixture", type: .public, rating: 4, note: "", priceValue: 0,
               latitude: 50, longitude: 14, createdAt: Date(timeIntervalSince1970: 1_700_000_000),
               createdBy: "test-user", avgRating: 4, reviewCount: 0, category: category)
    }
    func dto(category: Any?) throws -> Toilet {
        var json: [String: Any] = [
            "id": "t1", "name": "A", "type": "public", "rating": 4,
            "lat": 50.0, "lng": 14.0, "created_at": "2026-10-08T00:00:00Z", "created_by": "system",
        ]
        if let category { json["category"] = category }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ToiletDTO.self, from: JSONSerialization.data(withJSONObject: json)).toDomain()
    }

    @Test func wireValuesAreLenient() {
        #expect(PlaceCategory(wire: "toilet") == .toilet)
        #expect(PlaceCategory(wire: "water") == .water)
        #expect(PlaceCategory(wire: "changing") == .changing)
        #expect(PlaceCategory(wire: "beach") == nil)
        #expect(PlaceCategory(wire: "") == nil)
        #expect(PlaceCategory(wire: nil) == nil)
    }

    @Test func dtoDecodesKnownUnknownAndMissingCategories() throws {
        #expect(try dto(category: "water").category == .water)
        #expect(try dto(category: "changing").category == .changing)
        // A category a later Worker adds must not fail the whole map response.
        #expect(try dto(category: "beach").category == nil)
        #expect(try dto(category: NSNull()).category == nil)
        // Workers from before the column.
        let legacy = try dto(category: nil)
        #expect(legacy.category == nil)
        #expect(legacy.resolvedCategory == .toilet)
        #expect(try dto(category: "water").resolvedCategory == .water)
    }

    /// `Toilet` is Codable and was persisted without a category; that data must still load.
    @Test func toiletWithoutCategoryStillDecodesFromDisk() throws {
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(toilet(category: .water))) as! [String: Any]
        #expect(object["category"] as? String == "water")
        object.removeValue(forKey: "category")
        let decoded = try JSONDecoder().decode(Toilet.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(decoded.category == nil)
        #expect(decoded.resolvedCategory == .toilet)
        #expect(decoded.id == "fixture")

        // Round trip, and a value this build does not know reads as nil rather than failing.
        let roundTrip = try JSONDecoder().decode(Toilet.self, from: JSONEncoder().encode(toilet(category: .changing)))
        #expect(roundTrip.category == .changing)
        object["category"] = "beach"
        let unknown = try JSONDecoder().decode(Toilet.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(unknown.category == nil)
        #expect(unknown.resolvedCategory == .toilet)
    }

    @Test func requestsNeverCarryACategory() throws {
        let body = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(ToiletDTO(model: toilet(category: .water)))) as! [String: Any]
        #expect(body["category"] == nil)
    }

    @Test func renderSignatureDiffersByCategory() {
        let toiletPin = MapFeature.pin(toilet())
        let waterPin = MapFeature.pin(toilet(category: .water))
        let changingPin = MapFeature.pin(toilet(category: .changing))
        #expect(toiletPin.renderSignature != waterPin.renderSignature)
        #expect(waterPin.renderSignature != changingPin.renderSignature)
        // A missing category is a toilet, so an unchanged row keeps its annotation.
        #expect(toiletPin.renderSignature == MapFeature.pin(toilet(category: .toilet)).renderSignature)
        #expect(toiletPin.category == .toilet && waterPin.category == .water)

        let cluster = MapCluster(id: "c", latitude: 50, longitude: 14, count: 3)
        var water = cluster
        water.category = .water
        #expect(MapFeature.cluster(cluster).renderSignature != MapFeature.cluster(water).renderSignature)
        #expect(MapFeature.cluster(water).category == .water)
    }

    @Test func layerStorageReadsOneLayerAndMigratesTheOldMultiValueList() {
        for layer in PlaceCategory.allCases {
            #expect(PlaceCategory.layer(fromStorage: layer.rawValue) == layer)
        }
        // A set stored by the multi-select builds: its first valid member.
        #expect(PlaceCategory.layer(fromStorage: "toilet,water") == .toilet)
        #expect(PlaceCategory.layer(fromStorage: "water,changing") == .water)
        #expect(PlaceCategory.layer(fromStorage: "beach,changing,") == .changing)
        for unusable in [nil, "", ",", "beach"] {
            #expect(PlaceCategory.layer(fromStorage: unusable) == .toilet, "\(String(describing: unusable))")
        }
    }
}

extension PersistenceRegressionTests {
    private static let area: [String: Double] = ["minLat": 49.9, "maxLat": 50.1, "minLng": 13.9, "maxLng": 14.1]
    private static let farAway: [String: Double] = ["minLat": 40.0, "maxLat": 40.2, "minLng": -74.1, "maxLng": -73.9]

    private func layerRow(_ id: String, category: String? = nil) -> [String: Any] {
        var row = row(id, createdAt: "2026-10-08T12:30:00Z")
        if let category { row["category"] = category }
        return row
    }
    private func pin(_ id: String, category: String? = nil) -> [String: Any] {
        ["kind": "pin", "id": "pin:\(id)", "lat": 50.0, "lng": 14.0, "count": 1, "toilet": layerRow(id, category: category)]
    }
    private func featuresBody(_ features: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "features": features, "feature_count": features.count, "source_count": features.count, "max_features": 320,
        ] as [String: Any])
    }
    private func pinIDs(_ store: DataStore) -> [String] {
        store.mapFeatures.compactMap { feature -> String? in
            guard case .pin(let toilet) = feature else { return nil }
            return toilet.id
        }
    }
    private func hermeticDefaults() -> (UserDefaults, cleanup: () -> Void) {
        let name = "MapLayerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        return (defaults, { defaults.removePersistentDomain(forName: name) })
    }

    /// The map as it was before layers: one `/map/features` request per new area, none for a
    /// pan inside the loaded rectangle, and no parameter that names a layer.
    @Test func defaultStateRequestsExactlyWhatTheToiletMapAlwaysDid() async throws {
        let store = setup()
        store.resetFilters()
        #expect(store.activeLayer == .toilet)
        let id = UUID().uuidString
        let body = try featuresBody([pin(id)])
        var requests: [URL] = []
        MockProtocol.handler = { request in
            if request.request.url!.path.hasSuffix("/map/features") { requests.append(request.request.url!) }
            request.respond(200, body)
        }
        defer { MockProtocol.handler = nil }
        await store.fetchVisibleToilets(bbox: Self.area, zoom: 14)
        await store.fetchVisibleToilets(bbox: Self.area, zoom: 14)
        #expect(requests.count == 1)
        let names = Set(URLComponents(url: requests[0], resolvingAgainstBaseURL: false)?.queryItems?.map(\.name) ?? [])
        #expect(names == ["minLat", "maxLat", "minLng", "maxLng", "zoom", "maxFeatures", "hours"], "\(names.sorted())")
        #expect(pinIDs(store) == [id])
    }

    /// Radio behaviour: a tap makes that layer the only one; tapping the active one is a no-op.
    @Test func exactlyOneLayerIsActiveAndATapReplacesIt() {
        let store = setup()
        #expect(store.activeLayer == .toilet)
        var published: [PlaceCategory] = []
        let subscription = store.$activeLayer.dropFirst().sink { published.append($0) }
        defer { subscription.cancel() }

        store.selectLayer(.toilet)
        #expect(store.activeLayer == .toilet && published.isEmpty, "the active chip does nothing")
        store.selectLayer(.water)
        #expect(store.activeLayer == .water)
        store.selectLayer(.changing)
        #expect(store.activeLayer == .changing)
        store.selectLayer(.changing)
        store.selectLayer(.toilet)
        #expect(store.activeLayer == .toilet)
        #expect(published == [.water, .changing, .toilet])
    }

    @Test func layersPersistOnlyWhenTheStoreRestoresState() throws {
        let (defaults, cleanup) = hermeticDefaults()
        defer { cleanup() }
        let key = DataStore.activeLayersKey
        #expect(key == "map.activeLayers")

        let ephemeral = DataStore(api: makeAPI(), restorePersistedState: false, layerDefaults: defaults)
        ephemeral.selectLayer(.water)
        #expect(defaults.string(forKey: key) == nil, "a store that does not restore state must not write it either")

        let persisting = DataStore(api: makeAPI(), restorePersistedState: true, layerDefaults: defaults)
        #expect(persisting.activeLayer == .toilet, "nothing saved yet")
        persisting.selectLayer(.changing)
        #expect(defaults.string(forKey: key) == "changing")
        persisting.selectLayer(.water)
        #expect(defaults.string(forKey: key) == "water")

        let relaunched = DataStore(api: makeAPI(), restorePersistedState: true, layerDefaults: defaults)
        #expect(relaunched.activeLayer == .water)
        let notRestoring = DataStore(api: makeAPI(), restorePersistedState: false, layerDefaults: defaults)
        #expect(notRestoring.activeLayer == .toilet)

        // A set saved by a multi-select build restores as its first valid member.
        defaults.set("water,changing", forKey: key)
        #expect(DataStore(api: makeAPI(), restorePersistedState: true, layerDefaults: defaults).activeLayer == .water)
        // Junk in the defaults falls back to the default layer.
        defaults.set("beach", forKey: key)
        #expect(DataStore(api: makeAPI(), restorePersistedState: true, layerDefaults: defaults).activeLayer == .toilet)
    }

    @Test func toiletsOffMakesNoMapRequestAndHidesTheFeatures() async throws {
        let store = setup()
        store.resetFilters()
        let id = UUID().uuidString
        let body = try featuresBody([pin(id), ["kind": "cluster", "id": "c1", "lat": 50.05, "lng": 14.05, "count": 5]])
        var requests: [URL] = []
        MockProtocol.handler = { request in
            if request.request.url!.path.hasSuffix("/map/features") { requests.append(request.request.url!) }
            request.respond(200, body)
        }
        defer { MockProtocol.handler = nil }
        await store.fetchVisibleToilets(bbox: Self.area, zoom: 14)
        #expect(requests.count == 1)
        #expect(store.mapFeatures.count == 2)

        store.selectLayer(.water)
        #expect(store.mapFeatures.isEmpty, "toilet features are hidden while another layer is active")

        // Forced refresh, filter change, a pan to another continent: no request at all.
        await store.fetchVisibleToilets(bbox: Self.area, zoom: 14, force: true)
        await store.refreshToilets()
        store.filterMinimumRating = 2
        await store.refreshVisibleMapForFilters()
        await store.fetchVisibleToilets(bbox: Self.farAway, zoom: 14)
        try await Task.sleep(for: .milliseconds(100))
        #expect(requests.count == 1)
        #expect(store.mapFeatures.isEmpty)
        // The water layer is on, so its tile requests are in flight; let them finish before
        // the next test installs its own handler.
        try await wait { store.placeTiles.isIdle }
    }

    @Test func switchingToiletsBackOnReusesTheLoadedRectangle() async throws {
        let store = setup()
        store.resetFilters()
        let id = UUID().uuidString
        let body = try featuresBody([pin(id)])
        var requests: [URL] = []
        MockProtocol.handler = { request in
            if request.request.url!.path.hasSuffix("/map/features") { requests.append(request.request.url!) }
            request.respond(200, body)
        }
        defer { MockProtocol.handler = nil }
        await store.fetchVisibleToilets(bbox: Self.area, zoom: 14)
        store.selectLayer(.water)
        await store.fetchVisibleToilets(bbox: Self.area, zoom: 14)   // the map reports the same view

        store.selectLayer(.toilet)
        #expect(pinIDs(store) == [id], "the cached toilets reappear at once")
        try await Task.sleep(for: .milliseconds(150))
        #expect(requests.count == 1, "the viewport is still inside the loaded rectangle: no refetch")

        // Away, pan elsewhere, back: the viewport left the rectangle, so it fetches for the new one.
        store.selectLayer(.changing)
        await store.fetchVisibleToilets(bbox: Self.farAway, zoom: 14)
        #expect(requests.count == 1)
        store.selectLayer(.toilet)
        try await wait { requests.count == 2 }
        let query = URLComponents(url: requests[1], resolvingAgainstBaseURL: false)?.queryItems ?? []
        let minLat = Double(query.first { $0.name == "minLat" }?.value ?? "") ?? 0
        #expect(minLat < 41, "the request is for the new viewport (\(minLat))")
        try await wait { store.placeTiles.isIdle }
    }

    /// Picking a layer before the map has reported a viewport has nothing to request.
    @Test func waterAndChangingLayersMakeNoRequestWithoutAViewport() async throws {
        let store = setup()
        store.resetFilters()
        var requests = 0
        MockProtocol.handler = { request in
            requests += 1
            request.respond(404)
        }
        defer { MockProtocol.handler = nil }
        store.selectLayer(.water)
        store.selectLayer(.changing)
        try await Task.sleep(for: .milliseconds(100))
        #expect(requests == 0)
        #expect(store.activeLayer == .changing)
    }

    @Test func nonToiletPinsStayOutOfTheWorkingSetAndTheNearestFallback() async throws {
        let store = setup()
        store.resetFilters()
        let toiletID = UUID().uuidString, waterID = UUID().uuidString
        let features = try featuresBody([pin(toiletID), pin(waterID, category: "water")])
        // The user's own rows are the other way into the working set; a water row sits
        // nearer the probe than the real toilet.
        var near = layerRow(waterID, category: "water"); near["lat"] = 50.0001
        var far = layerRow(toiletID); far["lat"] = 50.01
        let own = try JSONSerialization.data(withJSONObject: [near, far])
        MockProtocol.handler = { request in
            let path = request.request.url!.path
            if path.hasSuffix("/map/features") { request.respond(200, features) }
            else if path.hasSuffix("/map/nearest") { request.respond(500, Data("{\"error\":\"down\"}".utf8)) }
            else if path.hasSuffix("/toilets") { request.respond(200, own) }
            else if path.hasSuffix("/stats") { request.respond(200, Data("{\"toilets_added\":0,\"reviews_written\":0}".utf8)) }
            else { request.respond(404) }
        }
        defer { MockProtocol.handler = nil }
        await store.fetchVisibleToilets(bbox: Self.area, zoom: 14)
        await store.refreshToilets()   // loads the own rows, which rebuilds the working set
        #expect(pinIDs(store) == [toiletID])
        #expect(store.toilets.map(\.id) == [toiletID])

        let nearest = await store.nearestToilet(to: CLLocation(latitude: 50, longitude: 14))
        #expect(nearest?.id == toiletID, "the offline fallback never offers a water point as the nearest toilet")
    }
}
