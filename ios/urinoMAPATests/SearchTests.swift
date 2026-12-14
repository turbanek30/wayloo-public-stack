import Testing
import CoreLocation
import Foundation
@testable import LooCation

// The Search tab (design review V25, V26, S34, S33): a search that could not run is told apart from
// one that found nothing, the map's filters are named and stay in every query, and a chip narrows
// them instead of replacing them. HTTP is mocked; nothing here reaches the network.

// MARK: - Support

/// Its own protocol class and handler, like the other suites.
private final class SearchMock: URLProtocol, @unchecked Sendable {
    @MainActor static var handler: ((SearchMock) -> Void)?
    @MainActor static var requests: [URL] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Task { @MainActor in
            Self.requests.append(request.url!)
            if let handler = Self.handler { handler(self) } else { respond(200, Data("[]".utf8)) }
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
private func makeStore() -> DataStore {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [SearchMock.self]
    let name = "SearchTests.\(UUID().uuidString)"
    let store = DataStore(
        api: CloudflareService(session: URLSession(configuration: configuration)),
        restorePersistedState: false,
        blockDefaults: UserDefaults(suiteName: name)!)
    // A My Needs profile saved on the simulator would otherwise filter the fixtures out.
    store.resetFilters()
    SearchMock.handler = nil
    SearchMock.requests = []
    return store
}

private func queryItems(_ url: URL) -> [String: String] {
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    return Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
}

private func toilet(_ id: String = UUID().uuidString) -> Toilet {
    Toilet(id: id, name: "Fixture", type: .public, rating: 4, note: "", priceValue: 0,
           latitude: 50, longitude: 14, createdAt: Date(), createdBy: "test-user", avgRating: 4, reviewCount: 0)
}

// MARK: - Phase and failure

struct SearchPhaseTests {
    @Test(arguments: [
        URLError.Code.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff,
    ])
    func anOfflinePhoneIsOffline(code: URLError.Code) {
        #expect(SearchFailure(URLError(code)) == .offline)
    }

    /// Checking the connection does not help against these, so they do not say it does.
    @Test(arguments: [URLError.Code.timedOut, .cannotConnectToHost, .badServerResponse, .cannotParseResponse])
    func otherNetworkErrorsAreNotOffline(code: URLError.Code) {
        #expect(SearchFailure(URLError(code)) == .unavailable)
    }

    @Test func aServerErrorOrAnUnreadableAnswerIsUnavailable() {
        #expect(SearchFailure(ApiError.message("Failed to search toilets")) == .unavailable)
        #expect(SearchFailure(ApiError.invalidResponse) == .unavailable)
        let unreadable = DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "x"))
        #expect(SearchFailure(unreadable) == .unavailable)
    }

    /// A search that a newer one replaced, or that the tab's leaving cut short, shows no error.
    @Test func cancellationIsNotAFailure() {
        #expect(SearchFailure.isCancellation(CancellationError()))
        #expect(SearchFailure.isCancellation(URLError(.cancelled)))
        #expect(!SearchFailure.isCancellation(URLError(.timedOut)))
        #expect(!SearchFailure.isCancellation(ApiError.message("x")))
    }

    @Test func nothingFoundIsNotTheSameAsNotAskedOrFailed() {
        #expect(SearchPhase.loaded([]).results == [])
        #expect(SearchPhase.idle.results == nil)
        #expect(SearchPhase.loading.results == nil)
        #expect(SearchPhase.failed(.offline).results == nil)
        #expect(SearchPhase.loaded([]) != .idle)
    }

    /// A new list of results changes the rows only; the stage is what the screen animates on.
    @Test func theStageIgnoresWhichToiletsWereFound() {
        let a = toilet(), b = toilet()
        #expect(SearchPhase.loaded([a]) != .loaded([b]))
        #expect(SearchPhase.loaded([a]).stage == SearchPhase.loaded([b]).stage)
        #expect(SearchPhase.failed(.offline).stage == SearchPhase.failed(.unavailable).stage)
        #expect(SearchPhase.loading.stage != SearchPhase.loaded([]).stage)
    }
}

// MARK: - The map's filters, named

struct MapFilterStateTests {
    @Test func nothingIsFilteredByDefault() {
        #expect(MapFilterState().labels.isEmpty)
        #expect(MapFilterState().isDefault)
    }

    @Test func eachControlAwayFromItsDefaultNamesItselfOnce() {
        var state = MapFilterState()
        state.freeOnly = true
        state.openNowOnly = true
        state.minimumRating = 4
        // However many rows a list has, it is one control.
        state.types = [.cafe, .mall, .hotel]
        state.toiletStyle = .seated
        state.venueTypes = [.library, .park, .restArea]
        state.wheelchairOnly = true
        state.eurokeyOnly = true
        state.babyChangingOnly = true
        state.bidetOnly = true
        state.sinkOnly = true
        state.changingPlacesOnly = true
        state.ostomyFriendlyOnly = true
        state.sympatheticOnly = true
        #expect(state.labels.count == 14)
        #expect(!state.isDefault)
        #expect(Set(state.labels).count == 14)
    }

    @Test func aRatingBelowTwoIsNoMinimum() {
        var state = MapFilterState()
        state.minimumRating = 1
        #expect(state.isDefault)
        state.minimumRating = 2
        #expect(state.labels.count == 1)
    }

    @Test func aShortListOfKindsIsNamedAndALongOneIsNot() {
        var state = MapFilterState()
        state.types = [.mall]
        #expect(state.labels == [ToiletType.mall.label])
        state.types = [.mall, .cafe]
        // In the order of the sheet, not of the set.
        #expect(state.labels == ["\(ToiletType.cafe.label), \(ToiletType.mall.label)"])
        state.types = [.cafe, .mall, .hotel]
        #expect(state.labels.count == 1)
        #expect(!state.labels[0].contains(ToiletType.cafe.label))

        state = MapFilterState()
        state.venueTypes = [.park]
        #expect(state.labels == [VenueType.park.label])
        state.venueTypes = [.library, .park, .restArea]
        #expect(state.labels.count == 1)
        #expect(!state.labels[0].contains(VenueType.park.label))
    }

    /// The Search tab queries again when this changes: a different set of three kinds has the same
    /// label as another, but is not the same query.
    @Test func twoSetsWithTheSameLabelAreNotEqual() {
        var a = MapFilterState(), b = MapFilterState()
        a.types = [.cafe, .mall, .hotel]
        b.types = [.cafe, .mall, .parking]
        #expect(a.labels == b.labels)
        #expect(a != b)
    }
}

// MARK: - The query

@Suite(.serialized) @MainActor
struct SearchQueryTests {
    private let here = CLLocation(latitude: 50, longitude: 14)

    // In this suite, not with the pure ones above: the mock's handler and request list are shared, and
    // suites run in parallel.
    @Test @MainActor func theStoreReportsItsFiltersAndResetClearsThem() {
        let store = makeStore()
        #expect(store.filterState.isDefault)
        store.filterWheelchairOnly = true
        store.filterMinimumRating = 3
        store.filterSelectedTypes = [.cafe]
        store.filterVenueTypes = [.park]
        store.filterOpenNowOnly = true
        let state = store.filterState
        #expect(state.wheelchairOnly && state.openNowOnly)
        #expect(state.minimumRating == 3 && state.types == [.cafe] && state.venueTypes == [.park])
        #expect(state.labels.count == 5)

        store.resetFilters()
        #expect(store.filterState.isDefault)
        #expect(store.filterState == MapFilterState())
    }

    /// An empty list was what every failure turned into, so "no internet" read as "no toilets here".
    @Test func aServerErrorIsThrown() async {
        let store = makeStore()
        defer { SearchMock.handler = nil }
        SearchMock.handler = { $0.respond(500, Data(#"{"error":"boom"}"#.utf8)) }
        await #expect(throws: ApiError.self) {
            try await store.searchToilets(query: "park", near: self.here)
        }
    }

    @Test func anOfflinePhoneIsThrownAsOffline() async {
        let store = makeStore()
        defer { SearchMock.handler = nil }
        SearchMock.handler = { $0.fail(URLError(.notConnectedToInternet)) }
        do {
            _ = try await store.searchToilets(query: "park", near: here)
            Issue.record("expected a throw")
        } catch {
            #expect(SearchFailure(error) == .offline)
        }
    }

    @Test func nothingFoundIsAnEmptyListNotAnError() async throws {
        let store = makeStore()
        defer { SearchMock.handler = nil }
        SearchMock.handler = { $0.respond(200, Data("[]".utf8)) }
        let found = try await store.searchToilets(query: "zzz", near: here)
        #expect(found.isEmpty)
        #expect(SearchMock.requests.count == 1)
    }

    /// The tab names the map's type filter above its results, so a chip may not widen it.
    @Test func aChipTypeNarrowsTheMapsTypesAndNeverWidensThem() async throws {
        let store = makeStore()
        defer { SearchMock.handler = nil }
        store.filterSelectedTypes = [.cafe, .mall]

        let narrowed = try await store.searchToilets(
            query: "", near: here,
            extraFilters: (freeOnly: false, accessibleOnly: false, babyOnly: false, type: .mall, venue: nil))
        #expect(narrowed.isEmpty)
        #expect(queryItems(SearchMock.requests[0])["types"] == "mall")

        SearchMock.requests = []
        let excluded = try await store.searchToilets(
            query: "", near: here,
            extraFilters: (freeOnly: false, accessibleOnly: false, babyOnly: false, type: .hotel, venue: nil))
        // Nothing can match, so nothing is asked (an empty `types` would mean "no filter" to the Worker).
        #expect(excluded.isEmpty)
        #expect(SearchMock.requests.isEmpty)
    }

    @Test func aChipTypeAloneIsTheOnlyType() async throws {
        let store = makeStore()
        defer { SearchMock.handler = nil }
        _ = try await store.searchToilets(
            query: "", near: here,
            extraFilters: (freeOnly: false, accessibleOnly: false, babyOnly: false, type: .cafe, venue: nil))
        #expect(queryItems(SearchMock.requests[0])["types"] == "cafe")
    }

    @Test func aChipPlaceNarrowsTheMapsPlaces() async throws {
        let store = makeStore()
        defer { SearchMock.handler = nil }
        store.filterVenueTypes = [.park]

        _ = try await store.searchToilets(
            query: "", near: here,
            extraFilters: (freeOnly: false, accessibleOnly: false, babyOnly: false, type: nil, venue: .park))
        #expect(queryItems(SearchMock.requests[0])["venueTypes"] == "park")

        SearchMock.requests = []
        let excluded = try await store.searchToilets(
            query: "", near: here,
            extraFilters: (freeOnly: false, accessibleOnly: false, babyOnly: false, type: nil, venue: .library))
        #expect(excluded.isEmpty)
        #expect(SearchMock.requests.isEmpty)

        // No place filter on the map: the chip's place is the filter.
        store.filterVenueTypes = []
        _ = try await store.searchToilets(
            query: "", near: here,
            extraFilters: (freeOnly: false, accessibleOnly: false, babyOnly: false, type: nil, venue: .library))
        #expect(queryItems(SearchMock.requests[0])["venueTypes"] == "library")
    }

    @Test func chipsAddToTheMapsFiltersAndKeepThem() async throws {
        let store = makeStore()
        defer { SearchMock.handler = nil }
        store.filterWheelchairOnly = true
        store.filterMinimumRating = 4
        store.filterOpenNowOnly = true
        _ = try await store.searchToilets(
            query: "", near: here,
            extraFilters: (freeOnly: true, accessibleOnly: false, babyOnly: true, type: nil, venue: nil))
        let query = queryItems(SearchMock.requests[0])
        #expect(query["freeOnly"] == "1" && query["babyChangingOnly"] == "1")
        #expect(query["wheelchairOnly"] == "1" && query["minRating"] == "4" && query["openNowOnly"] == "1")
        #expect(query["lat"] != nil && query["lng"] != nil)
    }
}
