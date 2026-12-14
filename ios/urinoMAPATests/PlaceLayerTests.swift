import Testing
import CoreLocation
import Foundation
@testable import LooCation

// Map layers, iOS steps 6c and 6d of docs/map-layers-plan.md: the places tile client
// (tile math, wire format, cache, queue rules), how the one active layer composes the map, and
// the feedback calls of the compact sheet. HTTP is mocked; nothing here reaches the network.

// MARK: - Support

/// Its own protocol class and handler: these suites cannot be reached by, or reach, the mock
/// of `urinoMAPATests.swift`.
private final class PlacesMock: URLProtocol, @unchecked Sendable {
    @MainActor static var handler: ((PlacesMock) -> Void)?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Task { @MainActor in
            // No handler: answer, so a request never hangs on the real network's timeout.
            if let handler = Self.handler { handler(self) } else { respond(599) }
        }
    }
    override func stopLoading() {}
    func respond(_ status: Int, _ data: Data = Data(), headers: [String: String] = [:]) {
        var all = ["Content-Type": "application/json"]
        all.merge(headers) { _, new in new }
        client?.urlProtocol(
            self,
            didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: all)!,
            cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

private struct WaitTimeout: Error {}

private struct TileRequest: Equatable {
    let category: String
    let z: Int
    let x: Int
    let y: Int
}

private func tileRequest(of mock: PlacesMock) -> TileRequest? {
    guard let url = mock.request.url else { return nil }
    let parts = url.pathComponents
    guard let tile = parts.lastIndex(of: "tile"), parts.count >= tile + 4,
        let z = Int(parts[tile + 1]), let x = Int(parts[tile + 2]), let y = Int(parts[tile + 3])
    else { return nil }
    let category = URLComponents(url: url, resolvingAgainstBaseURL: false)?
        .queryItems?.first { $0.name == "cat" }?.value ?? ""
    return TileRequest(category: category, z: z, x: x, y: y)
}

/// A request body: `URLProtocol` receives it as a stream, not as `httpBody`.
private func bodyData(of request: URLRequest) -> Data? {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return nil }
    stream.open()
    defer { stream.close() }
    var data = Data()
    let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
    defer { buffer.deallocate() }
    while stream.hasBytesAvailable {
        let count = stream.read(buffer, maxLength: 4096)
        if count <= 0 { break }
        data.append(buffer, count: count)
    }
    return data
}

private func wait(_ seconds: TimeInterval = 5, _ condition: () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    throw WaitTimeout()
}

private func pause(_ milliseconds: Int = 150) async throws {
    try await Task.sleep(for: .milliseconds(milliseconds))
}

/// Tile and toilet-map JSON, shaped like the Worker's.
private enum Wire {
    static func place(
        _ id: String, category: String = "water", lat: Double = 50.078, lng: Double = 14.436,
        name: String? = nil, extra: [String: Any] = [:]
    ) -> [String: Any] {
        var place: [String: Any] = [
            "id": id, "category": category, "lat": lat, "lng": lng, "name": name ?? NSNull(), "note": NSNull(),
            "price": "Free", "price_value": 0, "currency_code": NSNull(), "wheelchair": 0,
            "opening_hours": NSNull(), "baby_changing": 0, "changing_places": 0,
            "type": category == "toilet" ? "public" : "other", "toilet_style": "seated", "venue_type": NSNull(),
            "seasonal": NSNull(), "bottle_refill": false, "access": NSNull(), "checked_on": NSNull(),
        ]
        place.merge(extra) { _, new in new }
        return place
    }

    static func pin(
        _ id: String, category: String = "water", lat: Double = 50.078, lng: Double = 14.436,
        name: String? = nil, extra: [String: Any] = [:]
    ) -> [String: Any] {
        [
            "kind": "pin", "id": id, "category": category, "lat": lat, "lng": lng,
            "place": place(id, category: category, lat: lat, lng: lng, name: name, extra: extra),
        ]
    }

    static func cluster(_ id: String, category: String = "water", count: Int, lat: Double = 50.078, lng: Double = 14.436) -> [String: Any] {
        ["kind": "cluster", "id": id, "category": category, "lat": lat, "lng": lng, "count": count]
    }

    static func tile(_ features: [[String: Any]], z: Int = 13, x: Int = 4424, y: Int = 2775, category: String = "water") -> Data {
        try! JSONSerialization.data(withJSONObject: [
            "z": z, "x": x, "y": y, "category": category,
            "features": features, "feature_count": features.count,
        ] as [String: Any])
    }

    static let emptyTile = tile([])

    /// A toilet pin of `/map/features`.
    static func toiletPin(_ id: String, babyChanging: Bool = false, lat: Double = 50.078, lng: Double = 14.436) -> [String: Any] {
        [
            "kind": "pin", "id": "pin:\(id)", "lat": lat, "lng": lng, "count": 1,
            "toilet": [
                "id": id, "name": "Toilet \(id)", "type": "public", "rating": 4, "lat": lat, "lng": lng,
                "created_at": "2026-10-08T12:30:00Z", "created_by": "system", "baby_changing": babyChanging ? 1 : 0,
            ] as [String: Any],
        ]
    }

    static func toiletMap(_ features: [[String: Any]]) -> Data {
        try! JSONSerialization.data(withJSONObject: [
            "features": features, "feature_count": features.count, "source_count": features.count, "max_features": 320,
        ] as [String: Any])
    }
}

/// A viewport inside one z 13 tile (4424, 2775), and one that straddles it and its eastern
/// neighbour (4425, 2775). At `zoom: 14` both resolve to z 13. Tile bounds computed with the
/// standard slippy-map formula.
private enum Area {
    static let one: [String: Double] = ["minLat": 50.0763, "maxLat": 50.0803, "minLng": 14.4310, "maxLng": 14.4410]
    static let two: [String: Double] = ["minLat": 50.0763, "maxLat": 50.0803, "minLng": 14.4530, "maxLng": 14.4630]
}

/// A store wired to a mock Worker that records what it is asked.
@MainActor
private final class Harness {
    let api: CloudflareService
    let store: DataStore
    var tileRequests: [TileRequest] = []
    var tileAuthorization: [String?] = []
    var toiletRequests = 0
    var other: [(method: String, path: String, body: Data?, authorization: String?)] = []
    var toiletMap = Wire.toiletMap([])
    var respondToTile: (TileRequest, PlacesMock) -> Void = { _, mock in mock.respond(200, Wire.emptyTile) }

    init(signedIn: Bool = false) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PlacesMock.self]
        api = CloudflareService(session: URLSession(configuration: configuration))
        store = DataStore(api: api, restorePersistedState: false)
        store.resetFilters()
        if signedIn {
            let user = AppUser(id: "test-user", aud: nil, email: nil, phone: nil, appMetadata: nil, userMetadata: nil)
            store.currentUser = user
            api.updateSession(AppSession(accessToken: "tok", refreshToken: "ref", tokenType: "bearer", expiresIn: 3600, user: user))
        }
        PlacesMock.handler = { [weak self] mock in
            // A straggler from a finished test: answer it, record nothing.
            guard let self else { mock.respond(500); return }
            let url = mock.request.url!
            if let tile = tileRequest(of: mock) {
                tileRequests.append(tile)
                tileAuthorization.append(mock.request.value(forHTTPHeaderField: "Authorization"))
                respondToTile(tile, mock)
            } else if url.path.hasSuffix("/map/features") {
                toiletRequests += 1
                mock.respond(200, toiletMap)
            } else if url.path.hasSuffix("/stats") {
                mock.respond(200, Data("{\"toilets_added\":0,\"reviews_written\":0}".utf8))
            } else {
                other.append((
                    mock.request.httpMethod ?? "GET", url.path,
                    bodyData(of: mock.request), mock.request.value(forHTTPHeaderField: "Authorization")))
                mock.respond(200, Data("{}".utf8))
            }
        }
    }

    func finish() {
        PlacesMock.handler = nil
        store.pauseAutoRefresh()
    }

    /// Water pin ids on the map.
    func ids(_ layer: PlaceCategory) -> [String] {
        store.mapFeatures.compactMap { feature -> String? in
            guard case .pin(let toilet) = feature, toilet.drawnCategory == layer else { return nil }
            return toilet.id
        }.sorted()
    }

    /// The loader has nothing in flight and the last tile has been drawn.
    func settle() async throws {
        try await wait { store.placeTiles.isIdle }
        try await pause(200)
    }
}

// MARK: - Tile math

@Suite struct PlaceTilingTests {
    @Test func knownRegionMapsToTheExpectedTiles() {
        // Prague at z 10, from the standard slippy-map formula.
        let tiles = PlaceTiling.tiles(minLat: 50.0, maxLat: 50.2, minLng: 14.3, maxLng: 14.5, z: 10)
        #expect(Set(tiles.map { "\($0.x),\($0.y)" }) == ["552,346", "553,346", "552,347", "553,347"])
        #expect(tiles.count == 4)

        // A viewport inside one tile is that tile; one across a column boundary is two.
        let single = PlaceTiling.tiles(minLat: 50.0753, maxLat: 50.0813, minLng: 14.4285, maxLng: 14.4435, z: 13)
        #expect(single.map { "\($0.x),\($0.y)" } == ["4424,2775"])
        let pair = PlaceTiling.tiles(minLat: 50.0753, maxLat: 50.0813, minLng: 14.4505, maxLng: 14.4655, z: 13)
        #expect(Set(pair.map { "\($0.x),\($0.y)" }) == ["4424,2775", "4425,2775"])
    }

    @Test func tileZoomMapsToZWithTheClampAndNothingBelowFive() {
        // z = clamp(floor(tileZoom) - 1, 4, 15)
        #expect(PlaceTiling.z(forTileZoom: 5) == 4)
        #expect(PlaceTiling.z(forTileZoom: 5.99) == 4)
        #expect(PlaceTiling.z(forTileZoom: 6) == 5)
        #expect(PlaceTiling.z(forTileZoom: 10.5) == 9)
        #expect(PlaceTiling.z(forTileZoom: 14) == 13)
        #expect(PlaceTiling.z(forTileZoom: 16.9) == 15)
        #expect(PlaceTiling.z(forTileZoom: 17) == 15)
        #expect(PlaceTiling.z(forTileZoom: 22) == 15)
        // Below tileZoom 5 the layers request nothing.
        #expect(PlaceTiling.z(forTileZoom: 4.99) == nil)
        #expect(PlaceTiling.z(forTileZoom: 0) == nil)
        #expect(PlaceTiling.z(forTileZoom: -3) == nil)
        #expect(PlaceTiling.z(forTileZoom: .nan) == nil)
        #expect(PlaceTiling.tiles(minLat: 50, maxLat: 51, minLng: 14, maxLng: 15, z: 3).isEmpty)
        #expect(PlaceTiling.tiles(minLat: 50, maxLat: 51, minLng: 14, maxLng: 15, z: 16).isEmpty)
    }

    @Test func edgesAreHalfOpenAndTheWorldIsClamped() {
        // The last column includes lng 180; the first row holds the north edge.
        #expect(PlaceTiling.tiles(minLat: -1, maxLat: 1, minLng: 179.9, maxLng: 180, z: 5).allSatisfy { $0.x == 31 })
        #expect(PlaceTiling.tiles(minLat: -1, maxLat: 1, minLng: -180, maxLng: -179.9, z: 5).allSatisfy { $0.x == 0 })
        let polar = PlaceTiling.tiles(minLat: 85.5, maxLat: 90, minLng: 0, maxLng: 1, z: 5)
        #expect(polar.allSatisfy { $0.y == 0 })
        let south = PlaceTiling.tiles(minLat: -90, maxLat: -85.5, minLng: 0, maxLng: 1, z: 5)
        #expect(south.allSatisfy { $0.y == 31 })
        // Empty or inverted rectangles yield nothing.
        #expect(PlaceTiling.tiles(minLat: 50, maxLat: 50, minLng: 14, maxLng: 15, z: 8).isEmpty)
        #expect(PlaceTiling.tiles(minLat: 51, maxLat: 50, minLng: 14, maxLng: 15, z: 8).isEmpty)
    }

    @Test func tilesComeNearestFirstAndAreCapped() {
        let wide = PlaceTiling.tiles(minLat: 40, maxLat: 60, minLng: -10, maxLng: 30, z: 10)
        #expect(wide.count == PlaceTiling.maxTilesPerLayer)
        // Nearest the middle of the covered tile range first: every kept tile is at least as
        // close to it as any tile that was cut.
        let all = PlaceTiling.tiles(minLat: 40, maxLat: 60, minLng: -10, maxLng: 30, z: 10, limit: 100_000)
        #expect(all.count > wide.count)
        let centreX = Double(all.map(\.x).min()! + all.map(\.x).max()!) / 2
        let centreY = Double(all.map(\.y).min()! + all.map(\.y).max()!) / 2
        func distance(_ tile: (x: Int, y: Int)) -> Double { hypot(Double(tile.x) - centreX, Double(tile.y) - centreY) }
        #expect(wide.map(distance) == all.prefix(wide.count).map(distance))
        #expect(wide.map(distance) == wide.map(distance).sorted())
        #expect(PlaceTiling.tiles(minLat: 40, maxLat: 60, minLng: -10, maxLng: 30, z: 10, limit: 3).count == 3)
    }

    @Test func boundsRoundTripAndOverlapFollowsTheQuadtree() {
        let bounds = PlaceTiling.bounds(z: 13, x: 4424, y: 2775)
        #expect(abs(bounds.minLat - 50.0642) < 0.0001 && abs(bounds.maxLat - 50.0924) < 0.0001)
        #expect(abs(bounds.minLng - 14.4141) < 0.0001 && abs(bounds.maxLng - 14.4580) < 0.0001)
        let inside = PlaceTiling.tiles(
            minLat: bounds.minLat + 0.001, maxLat: bounds.maxLat - 0.001,
            minLng: bounds.minLng + 0.001, maxLng: bounds.maxLng - 0.001, z: 13)
        #expect(inside.map { "\($0.x),\($0.y)" } == ["4424,2775"])

        let parent = TileKey(category: .water, z: 12, x: 2212, y: 1387)
        let child = TileKey(category: .water, z: 13, x: 4425, y: 2775)
        let stranger = TileKey(category: .water, z: 13, x: 4426, y: 2775)
        #expect(parent.overlaps(child) && child.overlaps(parent))
        #expect(!parent.overlaps(stranger))
        #expect(child.overlaps(child))
        #expect(PlaceTiling.defaultMaxAge(z: 4) == 3600 && PlaceTiling.defaultMaxAge(z: 9) == 3600)
        #expect(PlaceTiling.defaultMaxAge(z: 10) == 1800 && PlaceTiling.defaultMaxAge(z: 12) == 1800)
        #expect(PlaceTiling.defaultMaxAge(z: 13) == 600 && PlaceTiling.defaultMaxAge(z: 15) == 600)
    }
}

/// Everything that shares `PlacesMock.handler` sits under one serialized parent: Swift Testing
/// runs separate suites in parallel, and two of them would swap each other's handler.
@Suite(.serialized)
enum PlacesNetwork {
    // MARK: - Wire format

    @Suite(.serialized) @MainActor
    struct PlaceTileDecodingTests {
        private func decode(_ json: Data) throws -> PlaceTileDTO {
            try CloudflareService.makeJSONDecoder().decode(PlaceTileDTO.self, from: json)
        }

        @Test func decodesPinsAndClustersWithTheLayerExtras() throws {
            let body = Wire.tile([
                Wire.pin("w1", name: "Pítko", extra: [
                    "note": "Seasonal (April–October)", "seasonal": "summer", "bottle_refill": true,
                    "access": "customers", "checked_on": "2026-09-14", "wheelchair": 1,
                    "opening_hours": "Mo-Su 06:00-22:00",
                ]),
                Wire.pin("w2"),
                Wire.cluster("cluster:water:water:13:4424:2775:3:5", count: 17, lat: 50.09, lng: 14.43),
            ])
            let tile = try decode(body)
            #expect(tile.features.count == 3 && tile.skipped == 0)
            guard case .pin(let named) = tile.features[0], case .pin(let unnamed) = tile.features[1],
                case .cluster(let cluster) = tile.features[2]
            else { Issue.record("unexpected shapes"); return }

            #expect(named.id == "w1" && named.resolvedCategory == .water && named.name == "Pítko")
            #expect(named.note == "Seasonal (April–October)" && named.wheelchair && named.openingHours == "Mo-Su 06:00-22:00")
            #expect(named.placeExtras == PlaceExtras(seasonal: "summer", bottleRefill: true, access: "customers", checkedOn: "2026-09-14"))
            #expect(named.priceValue == 0 && named.isFree)
            #expect(named.presentation == nil && named.drawnCategory == .water)

            // No name: the layer labels it, never "Public Toilet".
            #expect(unnamed.name.isEmpty && unnamed.displayName == PlaceCategory.water.label)
            #expect(unnamed.placeExtras == PlaceExtras())

            #expect(cluster.id == "cluster:water:water:13:4424:2775:3:5" && cluster.count == 17 && cluster.category == .water)
            #expect(cluster.latitude == 50.09)
        }

        @Test func aToiletRowOnAChangingTileKeepsItsCategory() throws {
            let tile = try decode(Wire.tile([
                Wire.pin("t1", category: "toilet", name: "Mall toilet", extra: ["baby_changing": 1, "type": "mall"]),
                Wire.pin("c1", category: "changing"),
                Wire.cluster("cluster:changing:toilet:13:4424:2775:1:1", category: "toilet", count: 3),
            ], category: "changing"))
            guard case .pin(let toilet) = tile.features[0], case .pin(let changing) = tile.features[1],
                case .cluster(let cluster) = tile.features[2]
            else { Issue.record("unexpected shapes"); return }
            #expect(toilet.resolvedCategory == .toilet && toilet.babyChanging && toilet.type == .mall)
            #expect(toilet.placeExtras == nil, "a toilet row carries no layer extras")
            #expect(changing.resolvedCategory == .changing)
            #expect(cluster.category == .toilet && cluster.count == 3)
        }

        /// An unknown kind or category skips that feature, never the whole tile.
        @Test func unknownKindsAndCategoriesAreSkippedNotFatal() throws {
            let junk: [Any] = [
                Wire.pin("keep-1"),
                ["kind": "heatmap", "id": "h", "category": "water", "lat": 50.0, "lng": 14.0] as [String: Any],
                Wire.pin("beach-1", category: "beach"),
                Wire.cluster("c-beach", category: "beach", count: 4),
                ["kind": "pin", "id": "no-place", "category": "water", "lat": 50.0, "lng": 14.0] as [String: Any],
                ["kind": "cluster", "id": "no-count", "category": "water", "lat": 50.0, "lng": 14.0] as [String: Any],
                ["kind": "pin", "id": "bad-coords", "category": "water", "lat": "north", "lng": 14.0] as [String: Any],
                42,
                "text",
                Wire.cluster("keep-2", count: 5),
            ]
            let data = try JSONSerialization.data(withJSONObject: ["features": junk, "feature_count": junk.count] as [String: Any])
            let tile = try decode(data)
            #expect(tile.features.map(\.id) == ["pin:keep-1", "keep-2"])
            #expect(tile.skipped == 8)
        }

        @Test func aPinSurvivesFieldsOfTheWrongType() throws {
            let place = Wire.place("odd", extra: [
                "wheelchair": "yes", "price_value": "free", "type": 7, "toilet_style": "lounge", "venue_type": "moon",
                "bottle_refill": 1, "seasonal": 3,
            ])
            let feature: [String: Any] = ["kind": "pin", "id": "odd", "category": "water", "lat": 50.0, "lng": 14.0, "place": place]
            let tile = try decode(JSONSerialization.data(withJSONObject: ["features": [feature]] as [String: Any]))
            guard case .pin(let pin)? = tile.features.first else { Issue.record("dropped"); return }
            #expect(!pin.wheelchair && pin.priceValue == nil && pin.type == .other && pin.toiletStyle == .seated)
            #expect(pin.venueType == nil && pin.placeExtras?.bottleRefill == true && pin.placeExtras?.seasonal == nil)
        }

        @Test func aBodyWithoutFeaturesIsNotATile() {
            #expect(throws: (any Error).self) { try decode(Data("{}".utf8)) }
            #expect(throws: (any Error).self) { try decode(Data("{\"features\":{}}".utf8)) }
        }

        // MARK: Request

        private func makeAPI() -> CloudflareService {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [PlacesMock.self]
            return CloudflareService(session: URLSession(configuration: configuration))
        }

        @Test func tileRequestIsAnonymousAndNamesTheLayerAndTile() async throws {
            let api = makeAPI()
            api.updateSession(AppSession(
                accessToken: "secret-token", refreshToken: "r", tokenType: "bearer", expiresIn: 60,
                user: AppUser(id: "u", aud: nil, email: nil, phone: nil, appMetadata: nil, userMetadata: nil)))
            var seen: URLRequest?
            PlacesMock.handler = { mock in
                seen = mock.request
                mock.respond(200, Wire.tile([Wire.pin("w1")]), headers: ["Cache-Control": "public, max-age=600"])
            }
            defer { PlacesMock.handler = nil }
            let response = try await api.fetchPlacesTile(category: .water, z: 13, x: 4424, y: 2775)
            #expect(response.features.count == 1 && response.maxAge == 600)
            let url = try #require(seen?.url)
            #expect(url.path.hasSuffix("/rest/v1/places/tile/13/4424/2775"), "\(url)")
            #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map { "\($0.name)=\($0.value ?? "")" } == ["cat=water"])
            #expect(seen?.value(forHTTPHeaderField: "Authorization") == nil, "the tile is public: no Authorization")
            #expect(seen?.httpMethod == "GET")
        }

        private func failure(_ status: Int, headers: [String: String] = [:], body: Data = Data()) async -> PlacesTileError? {
            let api = makeAPI()
            PlacesMock.handler = { $0.respond(status, body, headers: headers) }
            defer { PlacesMock.handler = nil }
            do {
                _ = try await api.fetchPlacesTile(category: .water, z: 13, x: 1, y: 1)
                return nil
            } catch {
                return error as? PlacesTileError
            }
        }

        @Test func statusCodesMapToTheErrorsTheQueueActsOn() async {
            #expect(await failure(404) == .unsupported)
            #expect(await failure(405) == .unsupported)
            #expect(await failure(429, headers: ["Retry-After": "90"]) == .rateLimited(retryAfter: 90))
            #expect(await failure(429) == .rateLimited(retryAfter: nil))
            #expect(await failure(503, headers: ["Retry-After": "7"]) == .unavailable(retryAfter: 7))
            #expect(await failure(503) == .unavailable(retryAfter: nil))
            #expect(await failure(500) == .failed(status: 500))
            #expect(await failure(400, body: Data("{\"error\":\"bad\"}".utf8)) == .failed(status: 400))
            #expect(await failure(200, body: Data("{\"nope\":1}".utf8)) == .malformed)
            #expect(await failure(200, body: Data("<html>".utf8)) == .malformed)
        }

        @Test func headersParseAsTheContractSaysThey() {
            func response(_ headers: [String: String]) -> HTTPURLResponse {
                HTTPURLResponse(url: URL(string: "https://example.test")!, statusCode: 200, httpVersion: nil, headerFields: headers)!
            }
            #expect(CloudflareService.maxAge(of: response(["Cache-Control": "public, s-maxage=3600, max-age=600"])) == 600)
            #expect(CloudflareService.maxAge(of: response(["Cache-Control": "public, s-maxage=3600"])) == nil)
            #expect(CloudflareService.maxAge(of: response(["Cache-Control": "no-store"])) == nil)
            #expect(CloudflareService.maxAge(of: response([:])) == nil)
            #expect(CloudflareService.retryAfter(of: response(["Retry-After": "60"])) == 60)
            #expect(CloudflareService.retryAfter(of: response(["Retry-After": "999999"])) == 3600)
            #expect(CloudflareService.retryAfter(of: response(["Retry-After": "soon"])) == nil)
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            let date = "Fri, 15 Jan 2027 08:05:00 GMT"   // 1_800_000_000 is 2027-01-15 08:00:00 UTC
            #expect(CloudflareService.retryAfter(of: response(["Retry-After": date]), now: now) == 300)
        }
    }

    // MARK: - Cache and queue

    @Suite(.serialized) @MainActor
    struct PlaceTileLoaderTests {
        final class Clock {
            var now = Date(timeIntervalSince1970: 1_800_000_000)
        }

        private func makeLoader(_ clock: Clock) -> PlaceTileLoader {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [PlacesMock.self]
            let loader = PlaceTileLoader(api: CloudflareService(session: URLSession(configuration: configuration)))
            loader.clock = { clock.now }
            return loader
        }

        private func key(_ x: Int = 4424, y: Int = 2775, z: Int = 13, _ category: PlaceCategory = .water) -> TileKey {
            TileKey(category: category, z: z, x: x, y: y)
        }

        @Test func anEmptyTileIsStoredAndNotAskedForAgain() async throws {
            let clock = Clock()
            let loader = makeLoader(clock)
            var requests = 0
            PlacesMock.handler = { requests += 1; $0.respond(200, Wire.emptyTile) }
            defer { PlacesMock.handler = nil }
            let tile = key()
            loader.setWanted([tile])
            #expect(await loader.load([tile]) == nil)
            #expect(requests == 1)
            let cache = loader.cache(for: .water)
            #expect(cache.contains(tile) && cache.isFresh(tile, now: clock.now))
            #expect(cache.entry(for: tile)?.features.isEmpty == true, "stored as a real, empty answer")
            #expect(await loader.load([tile]) == nil)
            #expect(requests == 1, "a fresh tile, empty or not, is not requested again")
        }

        @Test func aFailedTileIsNeverRecordedAsLoaded() async throws {
            let clock = Clock()
            let loader = makeLoader(clock)
            var status = 500
            var requests = 0
            PlacesMock.handler = { mock in
                requests += 1
                mock.respond(status, status == 200 ? Wire.tile([Wire.pin("w1")]) : Data("{\"error\":\"boom\"}".utf8))
            }
            defer { PlacesMock.handler = nil }
            let tile = key()
            loader.setWanted([tile])
            let retry = await loader.load([tile])
            #expect(retry != nil, "the caller is told when to try again")
            #expect(!loader.cache(for: .water).contains(tile))
            #expect(!loader.isFresh(tile))

            clock.now.addTimeInterval(10)   // past the backoff
            status = 200
            #expect(await loader.load([tile]) == nil)
            #expect(requests == 2, "it was asked for again, not remembered as loaded")
            #expect(loader.cache(for: .water).contains(tile))
        }

        @Test func aFailedTileCountsAsRetryingUntilItLandsOrLeavesTheViewport() async throws {
            let clock = Clock()
            let loader = makeLoader(clock)
            var status = 503
            PlacesMock.handler = { mock in
                mock.respond(status, status == 200 ? Wire.tile([Wire.pin("w1")]) : Data("{\"error\":\"boom\"}".utf8))
            }
            defer { PlacesMock.handler = nil }
            let failing = key(), neverSent = key(4425)
            loader.setWanted([failing, neverSent])
            #expect(!loader.isRetrying([failing, neverSent]), "nothing has failed yet")

            _ = await loader.load([failing])
            #expect(loader.isRetrying([failing]))
            #expect(loader.isRetrying([neverSent]), "the stopped queue holds the tile that was never sent")

            // Past the backoff the queue may run again, but the tile has still not landed.
            clock.now.addTimeInterval(10)
            #expect(loader.pauseRemaining == nil)
            #expect(loader.isRetrying([failing]) && !loader.isRetrying([neverSent]))

            // A viewport that no longer wants it forgets the failure.
            loader.setWanted([neverSent])
            #expect(!loader.isRetrying([failing]))
            loader.setWanted([failing, neverSent])
            #expect(!loader.isRetrying([failing]), "forgotten, not remembered for later")

            // Landing clears it at once.
            _ = await loader.load([failing])
            #expect(loader.isRetrying([failing]))
            clock.now.addTimeInterval(10)
            status = 200
            #expect(await loader.load([failing]) == nil)
            #expect(!loader.isRetrying([failing]) && loader.cache(for: .water).contains(failing))
        }

        @Test func aTileExpiresAfterItsDeviceMaxAgeButStaysDrawable() async throws {
            let clock = Clock()
            let loader = makeLoader(clock)
            var requests = 0
            PlacesMock.handler = { mock in
                requests += 1
                mock.respond(200, Wire.tile([Wire.pin("w\(requests)")]), headers: ["Cache-Control": "public, s-maxage=3600, max-age=600"])
            }
            defer { PlacesMock.handler = nil }
            let tile = key()
            loader.setWanted([tile])
            _ = await loader.load([tile])
            clock.now.addTimeInterval(599)
            #expect(loader.isFresh(tile))
            _ = await loader.load([tile])
            #expect(requests == 1)

            clock.now.addTimeInterval(2)   // 601 s
            #expect(!loader.isFresh(tile))
            #expect(loader.cache(for: .water).contains(tile), "a stale tile is still there to draw")
            _ = await loader.load([tile])
            #expect(requests == 2, "past its TTL it is fetched again")
            #expect(loader.isFresh(tile))
        }

        @Test func withoutACacheControlHeaderTheTTLFollowsTheZoomTable() async throws {
            let clock = Clock()
            let loader = makeLoader(clock)
            PlacesMock.handler = { $0.respond(200, Wire.emptyTile) }
            defer { PlacesMock.handler = nil }
            let far = key(8, y: 5, z: 4)
            let near = key()
            loader.setWanted([far, near])
            _ = await loader.load([far, near])
            clock.now.addTimeInterval(601)
            #expect(loader.isFresh(far) && !loader.isFresh(near))
            clock.now.addTimeInterval(3000)
            #expect(!loader.isFresh(far))
        }

        @Test func concurrentLoadsOfOneTileShareOneRequest() async throws {
            let clock = Clock()
            let loader = makeLoader(clock)
            var pending: [PlacesMock] = []
            PlacesMock.handler = { pending.append($0) }
            defer { PlacesMock.handler = nil }
            let tile = key()
            loader.setWanted([tile])
            let first = Task { await loader.load([tile]) }
            let second = Task { await loader.load([tile]) }
            try await wait { !pending.isEmpty }
            try await pause()
            #expect(pending.count == 1 && loader.requestCount == 1, "in-flight dedupe")
            pending[0].respond(200, Wire.tile([Wire.pin("w1")]))
            _ = await first.value
            _ = await second.value
            #expect(loader.requestCount == 1)
            #expect(loader.cache(for: .water).contains(tile))
            #expect(loader.isIdle)
        }

        @Test func atMostFourRequestsAreInFlight() async throws {
            let clock = Clock()
            let loader = makeLoader(clock)
            var pending: [PlacesMock] = []
            PlacesMock.handler = { pending.append($0) }
            defer { PlacesMock.handler = nil }
            let tiles = (0..<7).map { key(4420 + $0) }
            loader.setWanted(Set(tiles))
            let all = Task { await loader.load(tiles) }
            try await wait { pending.count == 4 }
            try await pause()
            #expect(pending.count == 4, "the fifth waits for a slot")
            var answered = 0
            while answered < 7 {
                pending[answered].respond(200, Wire.emptyTile)
                answered += 1
                try await wait { pending.count == min(7, answered + 4) }
                #expect(pending.count - answered <= 4)
            }
            _ = await all.value
            #expect(loader.requestCount == 7)
            #expect(loader.cache(for: .water).count == 7)
        }

        @Test func aQueuedTileTheViewportNoLongerWantsIsNotFetched() async throws {
            let clock = Clock()
            let loader = makeLoader(clock)
            var pending: [PlacesMock] = []
            PlacesMock.handler = { pending.append($0) }
            defer { PlacesMock.handler = nil }
            let tiles = (0..<6).map { key(4420 + $0) }
            loader.setWanted(Set(tiles))
            let all = Task { await loader.load(tiles) }
            try await wait { pending.count == 4 }
            loader.setWanted([tiles[0]])   // the user panned away
            for mock in pending { mock.respond(200, Wire.emptyTile) }
            _ = await all.value
            try await pause()
            #expect(pending.count == 4, "the two queued tiles were dropped, not requested")
            #expect(loader.requestCount == 4)
            // Those that were already on their way still land and stay for later.
            #expect(loader.cache(for: .water).count == 4)
        }

        @Test func rateLimitStopsTheQueueAndHonoursRetryAfter() async throws {
            let clock = Clock()
            let loader = makeLoader(clock)
            var pending: [PlacesMock] = []
            var immediate = false
            PlacesMock.handler = { mock in
                if immediate { mock.respond(200, Wire.emptyTile) } else { pending.append(mock) }
            }
            defer { PlacesMock.handler = nil }
            let tiles = (0..<8).map { key(4420 + $0) }
            loader.setWanted(Set(tiles))
            let all = Task { await loader.load(tiles) }
            try await wait { pending.count == 4 }
            // Requests may reach the handler in any order: the limited tile is whichever came first.
        let limited = try #require(tileRequest(of: pending[0])).x - 4420
        pending[0].respond(429, Data("{\"error\":\"slow down\"}".utf8), headers: ["Retry-After": "120"])
            try await pause(50)
            for mock in pending.dropFirst() { mock.respond(200, Wire.emptyTile) }
            let retry = await all.value
            #expect(loader.requestCount == 4, "the four queued tiles were not sent into a 429")
            #expect(retry.map { abs($0 - 120) < 1 } == true, "\(String(describing: retry))")
            #expect(loader.pauseRemaining.map { abs($0 - 120) < 1 } == true)
            #expect(!loader.cache(for: .water).contains(tiles[limited]), "the limited tile was not stored")

            // Still inside Retry-After: no request at all, and the caller is told how long is left.
            immediate = true
            clock.now.addTimeInterval(60)
            let stillWaiting = await loader.load(tiles)
            #expect(stillWaiting.map { abs($0 - 60) < 1 } == true)
            #expect(loader.requestCount == 4)

            // After it, the queue resumes and fetches exactly what is missing (1 limited + 4 queued).
            clock.now.addTimeInterval(61)
            #expect(await loader.load(tiles) == nil)
            #expect(loader.requestCount == 9)
            #expect(loader.cache(for: .water).count == 8)
        }

        @Test func rateLimitWithoutRetryAfterWaitsAMinute() async throws {
            let clock = Clock()
            let loader = makeLoader(clock)
            PlacesMock.handler = { $0.respond(429) }
            defer { PlacesMock.handler = nil }
            let tile = key()
            loader.setWanted([tile])
            let retry = await loader.load([tile])
            #expect(retry.map { abs($0 - PlaceTileLoader.defaultRateLimitDelay) < 1 } == true)
        }

        @Test func aWorkerWithoutPlacesIsLeftAloneForAnHour() async throws {
            let clock = Clock()
            let loader = makeLoader(clock)
            var status = 404
            PlacesMock.handler = { mock in
                mock.respond(status, status == 404 ? Data("Not Found".utf8) : Wire.emptyTile)
            }
            defer { PlacesMock.handler = nil }
            let tiles = (0..<3).map { key(4420 + $0) }
            loader.setWanted(Set(tiles))
            #expect(await loader.load(tiles) == nil, "no retry is asked for")
            #expect(loader.isUnsupported)
            let sent = loader.requestCount
            #expect(sent >= 1 && sent <= 3)

            clock.now.addTimeInterval(3599)
            #expect(await loader.load(tiles) == nil)
            #expect(loader.requestCount == sent, "no retry storm inside the hour")

            clock.now.addTimeInterval(2)   // 3601 s
            #expect(!loader.isUnsupported)
            status = 200
            #expect(await loader.load(tiles) == nil)
            #expect(loader.requestCount > sent, "after an hour it asks again")
            #expect(loader.cache(for: .water).count == 3)
        }

        @Test func serviceUnavailableBacksOffAndRetryAfterOverridesTheBackoff() async throws {
            let clock = Clock()
            let loader = makeLoader(clock)
            var mode = "503"
            PlacesMock.handler = { mock in
                switch mode {
                case "503": mock.respond(503, Data("{\"error\":\"places unavailable\"}".utf8))
                case "503-retry-after": mock.respond(503, Data(), headers: ["Retry-After": "7"])
                default: mock.respond(200, Wire.emptyTile)
                }
            }
            defer { PlacesMock.handler = nil }
            let tile = key()
            loader.setWanted([tile])
            func delay() async -> TimeInterval? {
                let result = await loader.load([tile])
                clock.now.addTimeInterval((result ?? 0) + 0.1)
                return result
            }
            #expect(await delay().map { abs($0 - 2) < 0.5 } == true)
            #expect(await delay().map { abs($0 - 5) < 0.5 } == true)
            #expect(await delay().map { abs($0 - 15) < 0.5 } == true)
            #expect(await delay().map { abs($0 - 30) < 0.5 } == true)
            #expect(await delay().map { abs($0 - 60) < 0.5 } == true)
            #expect(await delay().map { abs($0 - 60) < 0.5 } == true, "the last step repeats")
            #expect(!loader.cache(for: .water).contains(tile))

            mode = "503-retry-after"
            #expect(await delay().map { abs($0 - 7) < 0.5 } == true, "Retry-After wins")

            mode = "ok"
            #expect(await delay() == nil)
            #expect(loader.cache(for: .water).contains(tile))

            // A success resets the backoff.
            clock.now.addTimeInterval(3600)
            mode = "503"
            #expect(await delay().map { abs($0 - 2) < 0.5 } == true)
        }

        @Test func networkErrorsPauseWithBackoffToo() async throws {
            let clock = Clock()
            let loader = makeLoader(clock)
            PlacesMock.handler = { mock in
                mock.client?.urlProtocol(mock, didFailWithError: URLError(.notConnectedToInternet))
            }
            defer { PlacesMock.handler = nil }
            let tile = key()
            loader.setWanted([tile])
            let retry = await loader.load([tile])
            #expect(retry.map { abs($0 - 2) < 0.5 } == true)
            #expect(!loader.cache(for: .water).contains(tile))
        }

        @Test func theCacheEvictsTheLeastRecentlyUsedTile() {
            let clock = Clock()
            let cache = PlaceTileCache(capacity: 3)
            let keys = (0..<4).map { key(4420 + $0) }
            for tile in keys.prefix(3) { cache.store([], for: tile, maxAge: 600, now: clock.now) }
            _ = cache.entry(for: keys[0])   // reading is use: tile 0 is now the freshest
            cache.store([], for: keys[3], maxAge: 600, now: clock.now)
            #expect(cache.count == 3)
            #expect(cache.contains(keys[0]) && cache.contains(keys[3]) && cache.contains(keys[2]))
            #expect(!cache.contains(keys[1]), "the least recently used one went")
            #expect(PlaceTileLoader.capacityPerLayer == 200)
        }

        @Test func eachLayerHasItsOwnCache() async throws {
            let clock = Clock()
            let loader = makeLoader(clock)
            PlacesMock.handler = { $0.respond(200, Wire.emptyTile) }
            defer { PlacesMock.handler = nil }
            let water = key(4424), changing = key(4424, .changing)
            loader.setWanted([water, changing])
            _ = await loader.load([water])
            #expect(loader.cache(for: .water).contains(water))
            #expect(!loader.cache(for: .changing).contains(changing))
            _ = await loader.load([changing])
            #expect(loader.requestCount == 2, "the same tile of another layer is another tile")
        }
    }

    // MARK: - The map

    @Suite(.serialized) @MainActor
    struct PlaceLayerMapTests {
        @Test func switchingAwayKeepsTheLayersCacheAndBackFetchesOnlyTheMissingTiles() async throws {
            let h = Harness()
            defer { h.finish() }
            h.respondToTile = { tile, mock in
                mock.respond(200, Wire.tile([Wire.pin("w-\(tile.x)", lat: 50.078, lng: 14.436 + Double(tile.x - 4424) * 0.0439)], x: tile.x, y: tile.y))
            }
            h.store.selectLayer(.water)
            #expect(h.tileRequests.isEmpty, "no viewport yet: nothing to request")

            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 14)
            try await wait { h.ids(.water) == ["w-4424"] }
            #expect(h.tileRequests == [TileRequest(category: "water", z: 13, x: 4424, y: 2775)])

            // Another layer: the pins leave the map at once, the cache stays.
            h.store.selectLayer(.toilet)
            #expect(h.ids(.water).isEmpty)
            #expect(h.store.placeTiles.cache(for: .water).count == 1)
            try await h.settle()

            // Back: the cached pins are there before any request could have been made.
            h.store.selectLayer(.water)
            #expect(h.ids(.water) == ["w-4424"])
            try await pause(250)
            #expect(h.tileRequests.count == 1, "nothing was missing")

            // A pan that needs one more tile requests that one only.
            await h.store.fetchVisibleToilets(bbox: Area.two, zoom: 14)
            try await wait { h.ids(.water) == ["w-4424", "w-4425"] }
            #expect(h.tileRequests.map(\.x) == [4424, 4425])
            #expect(Set(h.tileRequests.map(\.x)).count == h.tileRequests.count, "no tile twice")
        }

        @Test func aLayerThatIsNotActiveMakesNoTileRequestOnPan() async throws {
            let h = Harness()
            defer { h.finish() }
            h.store.selectLayer(.water)
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 14)
            try await h.settle()
            #expect(h.tileRequests.count == 1)
            h.store.selectLayer(.toilet)
            await h.store.fetchVisibleToilets(bbox: Area.two, zoom: 14)
            try await pause(250)
            #expect(h.tileRequests.count == 1)
            // Picking it again asks only for the tile it lacks.
            h.store.selectLayer(.water)
            try await wait { h.tileRequests.count == 2 }
            #expect(h.tileRequests.last?.x == 4425)
        }

        @Test func onlyTheActiveLayersTilesAreRequested() async throws {
            let h = Harness()
            defer { h.finish() }
            h.store.selectLayer(.water)
            await h.store.fetchVisibleToilets(bbox: Area.two, zoom: 14.7)   // z = floor(14.7) - 1 = 13
            try await h.settle()
            #expect(Set(h.tileRequests.map { "\($0.category):\($0.z)/\($0.x)/\($0.y)" })
                == ["water:13/4424/2775", "water:13/4425/2775"])

            // Water to baby changing: the changing tiles only, and no water tile is wanted any more.
            h.tileRequests.removeAll()
            h.store.selectLayer(.changing)
            try await h.settle()
            #expect(Set(h.tileRequests.map { "\($0.category):\($0.z)/\($0.x)/\($0.y)" })
                == ["changing:13/4424/2775", "changing:13/4425/2775"])
            #expect(h.store.placeTiles.wanted.allSatisfy { $0.category == .changing })

            // Zoom out three levels: coarser tiles, still only the active layer.
            h.tileRequests.removeAll()
            await h.store.fetchVisibleToilets(bbox: Area.two, zoom: 11.2)   // z = 10
            try await h.settle()
            #expect(h.tileRequests.allSatisfy { $0.z == 10 } && !h.tileRequests.isEmpty)
            #expect(Set(h.tileRequests.map(\.category)) == ["changing"])
            #expect(h.toiletRequests == 0, "Toilets is not active: no /map/features request")
        }

        @Test func belowTileZoomFiveNothingIsRequestedAndTheHintShows() async throws {
            let h = Harness()
            defer { h.finish() }
            h.store.selectLayer(.water)
            let world: [String: Double] = ["minLat": 20, "maxLat": 70, "minLng": -40, "maxLng": 60]
            await h.store.fetchVisibleToilets(bbox: world, zoom: 4.5)
            try await pause(200)
            #expect(h.tileRequests.isEmpty)
            #expect(h.store.zoomHintLayer == .water)

            h.store.selectLayer(.changing)
            #expect(h.store.zoomHintLayer == .changing)

            // Zoomed in far enough, the hint goes and the tiles are requested.
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 5)
            try await h.settle()
            #expect(h.store.zoomHintLayer == nil)
            #expect(!h.tileRequests.isEmpty && h.tileRequests.allSatisfy { $0.z == 4 && $0.category == "changing" })

            // With Toilets active there is nothing to hint about.
            h.store.selectLayer(.toilet)
            await h.store.fetchVisibleToilets(bbox: world, zoom: 3)
            #expect(h.store.zoomHintLayer == nil)
        }

        @Test func zoomingOutBelowTheRangeHidesTheLayersFeatures() async throws {
            let h = Harness()
            defer { h.finish() }
            h.respondToTile = { _, mock in mock.respond(200, Wire.tile([Wire.pin("w1")])) }
            h.store.selectLayer(.water)
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 14)
            try await wait { h.ids(.water) == ["w1"] }
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 4)
            #expect(h.ids(.water).isEmpty)
            #expect(h.store.zoomHintLayer == .water)
        }

        // MARK: Loading and empty

        @Test func aLayerWithNothingCachedSaysItIsLoadingThenWhatItFound() async throws {
            let h = Harness()
            defer { h.finish() }
            var held: [(TileRequest, PlacesMock)] = []
            h.respondToTile = { tile, mock in held.append((tile, mock)) }
            #expect(h.store.layerStatus == .idle)

            h.store.selectLayer(.water)
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 14)
            try await wait { held.count == 1 }
            #expect(h.store.layerStatus == .loading(.water))

            // Every tile in, none with anything: empty, not loading for ever.
            held.removeFirst().1.respond(200, Wire.emptyTile)
            try await wait { h.store.layerStatus == .empty(.water) }

            // A pan that needs one more tile is loading again until it has something.
            await h.store.fetchVisibleToilets(bbox: Area.two, zoom: 14)
            try await wait { held.count == 1 }
            #expect(h.store.layerStatus == .loading(.water))
            let (tile, mock) = held.removeFirst()
            mock.respond(200, Wire.tile([Wire.pin("w1", lng: 14.458)], x: tile.x, y: tile.y))
            try await wait { h.ids(.water) == ["w1"] }
            #expect(h.store.layerStatus == .idle)

            // Below the tile range the zoom hint explains, so there is no status.
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 4)
            #expect(h.store.zoomHintLayer == .water)
            #expect(h.store.layerStatus == .idle)

            // Toilets with its map loaded has nothing to say either.
            h.store.selectLayer(.toilet)
            try await wait { h.toiletRequests >= 1 }
            try await h.settle()
            #expect(h.store.layerStatus == .idle)
        }

        @Test func aWorkerWithoutPlacesLeavesTheLayerEmptyNotLoading() async throws {
            let h = Harness()
            defer { h.finish() }
            h.respondToTile = { _, mock in mock.respond(404, Data("Not Found".utf8)) }
            h.store.selectLayer(.changing)
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 14)
            try await h.settle()
            #expect(h.store.placeTiles.isUnsupported)
            #expect(h.store.layerStatus == .empty(.changing))
        }

        @Test func backToToiletsAfterAZoomElsewhereDropsPinsOfTheOldZoom() async throws {
            let h = Harness()
            defer { h.finish() }
            h.toiletMap = Wire.toiletMap([Wire.toiletPin("A"), Wire.toiletPin("B", lat: 50.0785)])
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 14)
            try await h.settle()
            #expect(h.store.mapFeatures.map(\.id).sorted() == ["pin:A", "pin:B"])

            // Half a level on another layer: the pins stay for the switch back.
            h.store.selectLayer(.water)
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 14.5)
            h.store.selectLayer(.toilet)
            #expect(h.store.mapFeatures.map(\.id).sorted() == ["pin:A", "pin:B"])
            try await wait { h.toiletRequests == 2 }
            try await h.settle()

            // Three levels: they are not drawn at the old density; the refetch draws the map.
            h.store.selectLayer(.water)
            let wider: [String: Double] = ["minLat": 50.00, "maxLat": 50.16, "minLng": 14.30, "maxLng": 14.56]
            await h.store.fetchVisibleToilets(bbox: wider, zoom: 11.5)
            h.toiletMap = Wire.toiletMap([["kind": "cluster", "id": "c1", "lat": 50.078, "lng": 14.436, "count": 2]])
            h.store.selectLayer(.toilet)
            #expect(h.store.mapFeatures.isEmpty)
            try await wait { h.store.mapFeatures.map(\.id) == ["c1"] }
            #expect(h.toiletRequests == 3)
        }

        // MARK: Toilets and baby changing

        private func overlapHarness() -> Harness {
            let h = Harness()
            h.toiletMap = Wire.toiletMap([
                Wire.toiletPin("A", babyChanging: true, lat: 50.0775, lng: 14.4355),
                Wire.toiletPin("B", babyChanging: false, lat: 50.0785, lng: 14.4365),
            ])
            h.respondToTile = { tile, mock in
                guard tile.category == "changing" else { mock.respond(200, Wire.emptyTile); return }
                mock.respond(200, Wire.tile([
                    // The same toilet as "A", reported by the changing tile with its row category.
                    Wire.pin("A", category: "toilet", lat: 50.0775, lng: 14.4355, name: "Toilet A", extra: ["baby_changing": 1]),
                    Wire.pin("C", category: "changing", lat: 50.0790, lng: 14.4370, name: "Parents' room"),
                    Wire.cluster("cluster:changing:toilet:13:4424:2775:2:2", category: "toilet", count: 4, lat: 50.070, lng: 14.420),
                    Wire.cluster("cluster:changing:changing:13:4424:2775:2:2", category: "changing", count: 6, lat: 50.072, lng: 14.422),
                ], category: "changing"))
            }
            return h
        }

        private func pin(_ id: String, in store: DataStore) -> Toilet? {
            for case .pin(let toilet) in store.mapFeatures where toilet.id == id { return toilet }
            return nil
        }

        @Test func babyChangingShowsItsOwnRowsAndToiletsWithATableAsChangingPins() async throws {
            let h = overlapHarness()
            defer { h.finish() }
            h.store.selectLayer(.changing)
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 14)
            try await wait { h.store.mapFeatures.contains { $0.category == .changing } }
            try await h.settle()

            #expect(pin("B", in: h.store) == nil, "the toilet layer is not active")
            let a = try #require(pin("A", in: h.store))
            #expect(a.resolvedCategory == .toilet, "a tap still opens the toilet's own sheet")
            #expect(a.drawnCategory == .changing, "it is drawn as a baby-changing pin")
            #expect(a.presentation == PinPresentation(layer: .changing))
            #expect(MapFeature.pin(a).category == .changing)
            #expect(pin("C", in: h.store)?.drawnCategory == .changing)
            #expect(h.store.mapFeatures.allSatisfy { $0.category == .changing }, "nothing of another layer")

            // The toilet and changing clusters of one grid cell are one baby-changing cluster.
            let clusters = h.store.mapFeatures.compactMap { feature -> MapCluster? in
                if case .cluster(let cluster) = feature { return cluster }
                return nil
            }
            #expect(clusters.count == 1)
            #expect(clusters.first?.count == 10 && clusters.first?.category == .changing)
            let merged = try #require(clusters.first)
            // Weighted centroid of (4 at 50.070) and (6 at 50.072).
            #expect(abs(merged.latitude - 50.0712) < 0.00001)
            #expect(h.toiletRequests == 0, "no toilet request while Toilets is not active")

            // Toilets: exactly the toilet map, none of the changing tile's rows.
            h.store.selectLayer(.toilet)
            try await wait { pin("B", in: h.store) != nil }
            #expect(h.toiletRequests == 1)
            #expect(h.store.mapFeatures.map(\.id).sorted() == ["pin:A", "pin:B"])
            #expect(pin("A", in: h.store)?.presentation == nil)
        }

        @Test func toiletsShowTheToiletMapUnchangedAfterBabyChanging() async throws {
            let h = overlapHarness()
            defer { h.finish() }
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 14)
            try await h.settle()
            let toiletMap = h.store.mapFeatures
            #expect(toiletMap.map(\.id).sorted() == ["pin:A", "pin:B"])
            #expect(h.tileRequests.isEmpty)

            h.store.selectLayer(.changing)
            try await wait { pin("A", in: h.store)?.drawnCategory == .changing }
            #expect(pin("B", in: h.store) == nil)

            // Back to Toilets: the loaded rectangle is reused without a request, and the map is
            // the toilet layer exactly as it was.
            h.store.selectLayer(.toilet)
            #expect(h.store.mapFeatures == toiletMap)
            try await pause(250)
            #expect(h.toiletRequests == 1)
            #expect(pin("C", in: h.store) == nil)
        }

        @Test func eachLayerIsCappedAtThreeHundredWithTheVisibleFeaturesFirst() async throws {
            let h = Harness()
            defer { h.finish() }
            var features: [[String: Any]] = []
            // 100 inside the viewport, 250 elsewhere in the same tile.
            for i in 0..<100 {
                features.append(Wire.pin("in-\(i)", lat: 50.0766 + Double(i / 10) * 0.0003, lng: 14.4315 + Double(i % 10) * 0.0009))
            }
            for i in 0..<250 {
                features.append(Wire.pin("out-\(i)", lat: 50.066 + Double(i / 25) * 0.0005, lng: 14.416 + Double(i % 25) * 0.0010))
            }
            h.respondToTile = { _, mock in mock.respond(200, Wire.tile(features)) }
            h.store.selectLayer(.water)
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 14)
            try await wait { !h.ids(.water).isEmpty }
            try await h.settle()
            let ids = h.ids(.water)
            #expect(ids.count == 300)
            #expect(ids.filter { $0.hasPrefix("in-") }.count == 100, "everything in view made the cut")
        }

        // MARK: Failures through the store

        @Test func aWorkerWithoutPlacesShowsTheLayerEmptyAndStaysQuiet() async throws {
            let h = Harness()
            defer { h.finish() }
            h.respondToTile = { _, mock in mock.respond(404, Data("Not Found".utf8)) }
            h.store.selectLayer(.water)
            await h.store.fetchVisibleToilets(bbox: Area.two, zoom: 14)
            try await h.settle()
            #expect(h.store.placeTiles.isUnsupported)
            let sent = h.tileRequests.count
            #expect(sent >= 1 && sent <= 4)
            #expect(h.ids(.water).isEmpty)
            #expect(h.store.errorAlert == nil, "no alert for a layer the Worker does not have")

            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 14)
            h.store.selectLayer(.changing)
            try await pause(300)
            #expect(h.tileRequests.count == sent, "no retry storm")
            h.store.selectLayer(.toilet)
            try await wait { h.toiletRequests >= 1 }   // the toilet map is unaffected
        }

        @Test func rateLimitThroughTheStoreStopsRequestsUntilRetryAfter() async throws {
            let h = Harness()
            defer { h.finish() }
            h.respondToTile = { _, mock in mock.respond(429, Data(), headers: ["Retry-After": "30"]) }
            h.store.selectLayer(.water)
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 14)
            try await h.settle()
            #expect(h.tileRequests.count == 1)
            let remaining = try #require(h.store.placeTiles.pauseRemaining)
            #expect(remaining > 25 && remaining <= 30)

            await h.store.fetchVisibleToilets(bbox: Area.two, zoom: 14)
            try await pause(300)
            #expect(h.tileRequests.count == 1, "the pan inside Retry-After sent nothing")
            #expect(h.store.errorAlert == nil)
        }

        @Test func serviceUnavailableKeepsWhatIsShownAndRetriesLater() async throws {
            let h = Harness()
            defer { h.finish() }
            var attempts = 0
            h.respondToTile = { tile, mock in
                attempts += 1
                if attempts == 1 { mock.respond(503, Data("{\"error\":\"places unavailable\"}".utf8), headers: ["Retry-After": "1"]) }
                else { mock.respond(200, Wire.tile([Wire.pin("w1")])) }
            }
            h.store.selectLayer(.water)
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 14)
            try await h.settle()
            #expect(attempts == 1 && h.ids(.water).isEmpty)
            #expect(h.store.errorAlert == nil)
            // The store retries on its own once the pause is over.
            try await wait(6) { h.ids(.water) == ["w1"] }
            #expect(attempts == 2)
        }

        @Test func aFailedTileIsNotRememberedSoThePanAfterwardsAsksAgain() async throws {
            let h = Harness()
            defer { h.finish() }
            var failing = true
            h.respondToTile = { _, mock in
                if failing { mock.respond(500, Data("{\"error\":\"boom\"}".utf8), headers: ["Retry-After": "1"]) }
                else { mock.respond(200, Wire.tile([Wire.pin("w1")])) }
            }
            h.store.selectLayer(.water)
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 14)
            try await h.settle()
            #expect(h.tileRequests.count == 1 && !h.store.placeTiles.cache(for: .water).contains(TileKey(category: .water, z: 13, x: 4424, y: 2775)))
            failing = false
            try await wait(6) { h.ids(.water) == ["w1"] }
        }

        @Test func tilesThatFailSayTheLayerIsTryingAgainInsteadOfLoadingForEver() async throws {
            let h = Harness()
            defer { h.finish() }
            var failing = true
            var statusAtEachRequest: [DataStore.LayerStatus] = []
            h.respondToTile = { _, mock in
                statusAtEachRequest.append(h.store.layerStatus)
                if failing { mock.respond(503, Data("{\"error\":\"places unavailable\"}".utf8), headers: ["Retry-After": "1"]) }
                else { mock.respond(200, Wire.tile([Wire.pin("w1")])) }
            }
            h.store.selectLayer(.water)
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 14)
            try await wait { h.store.layerStatus == .failed(.water) }

            // The retry goes out and fails again: still "failed", never back to a spinner.
            try await wait(6) { h.tileRequests.count >= 2 }
            try await h.settle()
            #expect(h.store.layerStatus == .failed(.water))
            #expect(statusAtEachRequest.dropFirst().allSatisfy { $0 == .failed(.water) })

            // The tile lands: the notice goes with it.
            failing = false
            try await wait(6) { h.ids(.water) == ["w1"] }
            #expect(h.store.layerStatus == .idle)
        }

        @Test func aTileThatLandsEmptyAfterFailingEndsInEmptyNotFailed() async throws {
            let h = Harness()
            defer { h.finish() }
            var failing = true
            h.respondToTile = { _, mock in
                if failing { mock.respond(500, Data("{\"error\":\"boom\"}".utf8), headers: ["Retry-After": "1"]) }
                else { mock.respond(200, Wire.emptyTile) }
            }
            h.store.selectLayer(.changing)
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 14)
            try await wait { h.store.layerStatus == .failed(.changing) }
            failing = false
            try await wait(6) { h.store.layerStatus == .empty(.changing) }
        }

        @Test func beingOfflineIsAFailureToo() async throws {
            let h = Harness()
            defer { h.finish() }
            h.respondToTile = { _, mock in
                mock.client?.urlProtocol(mock, didFailWithError: URLError(.notConnectedToInternet))
            }
            h.store.selectLayer(.water)
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 14)
            try await wait { h.store.layerStatus == .failed(.water) }
            #expect(h.store.errorAlert == nil, "the notice is the report; no alert on top")
        }

        @Test func someTilesFailingDoesNotHideWhatTheOthersDrew() async throws {
            let h = Harness()
            defer { h.finish() }
            h.respondToTile = { tile, mock in
                if tile.x == 4424 { mock.respond(200, Wire.tile([Wire.pin("w1")], x: tile.x, y: tile.y)) }
                else { mock.respond(503, Data(), headers: ["Retry-After": "30"]) }
            }
            h.store.selectLayer(.water)
            await h.store.fetchVisibleToilets(bbox: Area.two, zoom: 14)
            try await h.settle()
            #expect(h.tileRequests.contains { $0.x != 4424 }, "a tile of the viewport did fail")
            #expect(h.ids(.water) == ["w1"])
            #expect(h.store.layerStatus == .idle, "the layer has something to show: no notice")
        }

        @Test func aPanWhileTheQueueIsStoppedSaysFailedNotLoading() async throws {
            let h = Harness()
            defer { h.finish() }
            h.respondToTile = { _, mock in mock.respond(429, Data(), headers: ["Retry-After": "30"]) }
            h.store.selectLayer(.water)
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 14)
            try await h.settle()
            #expect(h.store.layerStatus == .failed(.water))

            // Tiles nobody has asked for yet cannot load before Retry-After: not "Loading".
            await h.store.fetchVisibleToilets(bbox: Area.two, zoom: 14)
            try await pause(300)
            #expect(h.tileRequests.count == 1)
            #expect(h.store.layerStatus == .failed(.water))
        }

        // MARK: The toilet path

        @Test func withToiletsActiveThereIsNoPlacesRequestAndTheFeaturesAreUntouched() async throws {
            let h = Harness()
            defer { h.finish() }
            h.toiletMap = Wire.toiletMap([
                Wire.toiletPin("A", babyChanging: true), Wire.toiletPin("B"),
                ["kind": "cluster", "id": "c1", "lat": 50.05, "lng": 14.05, "count": 5],
            ])
            #expect(h.store.activeLayer == .toilet)
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 14)
            await h.store.fetchVisibleToilets(bbox: Area.two, zoom: 14)
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 4)
            try await pause(250)
            #expect(h.tileRequests.isEmpty)
            #expect(h.store.zoomHintLayer == nil)
            #expect(h.toiletRequests >= 1)
            // No presentation: exactly what the toilet map delivered.
            for case .pin(let toilet) in h.store.mapFeatures {
                #expect(toilet.presentation == nil && toilet.placeExtras == nil && toilet.category == nil)
            }
            #expect(h.store.mapFeatures.map(\.id).sorted() == ["c1", "pin:A", "pin:B"])
        }

        // MARK: Feedback

        @Test func worksIsAVerificationAndClosedAndBrokenAreReportsWithTheirReason() async throws {
            let h = Harness(signedIn: true)
            defer { h.finish() }
            #expect(await h.store.sendPlaceFeedback(.works, placeID: "place-1").isDone)
            #expect(await h.store.sendPlaceFeedback(.closed, placeID: "place-2").isDone)
            #expect(await h.store.sendPlaceFeedback(.broken, placeID: "place-3").isDone)

            let calls = h.other
            #expect(calls.count == 3, "\(calls.map(\.path))")
            func json(_ data: Data?) -> [String: String] {
                (try? JSONSerialization.jsonObject(with: data ?? Data()) as? [String: String]) ?? [:]
            }
            #expect(calls[0].method == "POST" && calls[0].path.hasSuffix("/rest/v1/verifications"))
            #expect(json(calls[0].body) == ["toilet_id": "place-1"])
            #expect(calls[1].method == "POST" && calls[1].path.hasSuffix("/rest/v1/reports"))
            #expect(json(calls[1].body) == ["toilet_id": "place-2", "reason": "closed"])
            #expect(calls[2].method == "POST" && calls[2].path.hasSuffix("/rest/v1/reports"))
            #expect(json(calls[2].body) == ["toilet_id": "place-3", "reason": "broken"])
            #expect(calls.allSatisfy { $0.authorization == "Bearer tok" }, "feedback is signed in, unlike the tiles")
            #expect(h.tileRequests.isEmpty, "none of it asks for /toilets/:id or a tile")
            #expect(!h.other.contains { $0.path.contains("/toilets/") })
        }

        @Test func aReportOfAPlaceDoesNotBlockItOnTheDevice() async throws {
            let h = Harness(signedIn: true)
            defer { h.finish() }
            h.respondToTile = { _, mock in mock.respond(200, Wire.tile([Wire.pin("fountain")])) }
            h.store.selectLayer(.water)
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 14)
            try await wait { h.ids(.water) == ["fountain"] }
            #expect(await h.store.sendPlaceFeedback(.broken, placeID: "fountain").isDone)
            #expect(h.ids(.water) == ["fountain"], "feedback is not a block: the pin stays")
            #expect(!(UserDefaults.standard.stringArray(forKey: "blockedToiletIds") ?? []).contains("fountain"))
        }

        @Test func feedbackThatFailsTellsTheSheetNotTheRootAlert() async throws {
            let h = Harness(signedIn: true)
            defer { h.finish() }
            PlacesMock.handler = { $0.respond(503, Data("{\"error\":\"Try again\"}".utf8)) }
            // Not a word the Worker sent: a sentence about what failed here (design review V29, V38).
            let fallback = String(localized: "place_feedback_error_generic", defaultValue: "Couldn't send your feedback. Please try again.")
            #expect(await h.store.sendPlaceFeedback(.closed, placeID: "x") == .failed(fallback))
            #expect(await h.store.sendPlaceFeedback(.works, placeID: "x") == .failed(fallback))
            #expect(h.store.errorAlert == nil)
        }

        @Test func tileRequestsCarryNoAuthorizationEvenWhenSignedIn() async throws {
            let h = Harness(signedIn: true)
            defer { h.finish() }
            h.store.selectLayer(.water)
            await h.store.fetchVisibleToilets(bbox: Area.one, zoom: 14)
            try await h.settle()
            #expect(h.tileRequests.count == 1)
            #expect(h.tileAuthorization == [nil])
        }
    }
}

// MARK: - Display text

@Suite @MainActor
struct PlaceDetailTextTests {
    @Test func seasonalValuesAreLocalizedOrShownAsSent() {
        #expect(PlaceExtras(seasonal: nil).seasonalLabel == nil)
        #expect(PlaceExtras(seasonal: "no").seasonalLabel == nil)
        #expect(PlaceExtras(seasonal: "").seasonalLabel == nil)
        #expect(PlaceExtras(seasonal: "yes").seasonalLabel == String(localized: "place_seasonal", defaultValue: "Seasonal"))
        let summer = PlaceExtras(seasonal: "summer").seasonalLabel
        #expect(summer?.contains(String(localized: "place_season_summer", defaultValue: "summer")) == true)
        #expect(summer != PlaceExtras(seasonal: "yes").seasonalLabel)
        #expect(PlaceExtras(seasonal: "Winter").seasonalLabel == PlaceExtras(seasonal: "winter").seasonalLabel)
        #expect(PlaceExtras(seasonal: "fall").seasonalLabel == PlaceExtras(seasonal: "autumn").seasonalLabel)
        #expect(PlaceExtras(seasonal: "May-Sep").seasonalLabel?.contains("May-Sep") == true)
    }

    @Test func onlyRestrictiveAccessGetsARow() {
        #expect(PlaceExtras(access: nil).accessLabel == nil)
        #expect(PlaceExtras(access: "yes").accessLabel == nil)
        #expect(PlaceExtras(access: "permissive").accessLabel == nil)
        #expect(PlaceExtras(access: "customers").accessLabel != nil)
        #expect(PlaceExtras(access: "private").accessLabel != nil)
        #expect(PlaceExtras(access: "permit").accessLabel == "permit")
    }

    @Test func lastCheckedIsADateOrNothing() {
        #expect(PlaceExtras(checkedOn: "2026-09-14").checkedDate(locale: Locale(identifier: "en_US"))?.contains("2026") == true)
        #expect(PlaceExtras(checkedOn: "14.9.2026").checkedDate() == nil)
        #expect(PlaceExtras(checkedOn: nil).checkedDate() == nil)
    }

    @Test func aNamelessPlaceIsLabelledByItsLayer() {
        func place(_ category: PlaceCategory?, name: String) -> Toilet {
            Toilet(id: "p", name: name, type: .other, rating: 0, note: "", latitude: 50, longitude: 14,
                   createdAt: Date(), createdBy: "", avgRating: 0, reviewCount: 0, category: category)
        }
        #expect(place(.water, name: "").displayName == PlaceCategory.water.label)
        #expect(place(.changing, name: "").displayName == PlaceCategory.changing.label)
        #expect(place(.water, name: "Fountain").displayName == "Fountain")
        // A toilet keeps its fallback.
        #expect(place(nil, name: "").displayName == String(localized: "toilet_fallback_name", defaultValue: "Public Toilet"))
        // An importer's "Point 1234" is a placeholder; a real place named "Point ..." is not.
        #expect(place(.toilet, name: "Point 1234").displayName == String(localized: "toilet_fallback_name", defaultValue: "Public Toilet"))
        #expect(place(.toilet, name: "Point Walter Changerooms").displayName == "Point Walter Changerooms")
    }
}
