#if DEBUG
import Foundation

/// DEBUG only. Serves canned places tiles so the water and baby-changing layers can be run
/// and screenshotted without a Worker that has them: start the app with the launch argument
/// `-placesFixture`. Only the tile requests are answered (`CloudflareService.placesSession`);
/// everything else still reaches the network.
///
/// The whole file sits inside `#if DEBUG`, so nothing of it exists in a Release build.
enum PlacesDebugFixture {
    static var isEnabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-placesFixture")
    }

    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PlacesFixtureProtocol.self]
        return URLSession(configuration: configuration)
    }()

    /// SplitMix64: the same tile always yields the same places.
    private struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private static let waterNames: [String?] = [
        "Pítko u fontány", nil, "Water fountain", nil, "Kašna Na Příkopě", nil,
    ]
    private static let seasons: [String?] = [nil, "yes", "summer", nil, nil, "winter"]

    /// A tile body shaped like `docs/places-api.md`: pins from z 13 (at most a handful per
    /// tile), otherwise grid clusters.
    static func tileBody(category: String, z: Int, x: Int, y: Int) -> Data {
        var generator = Generator(state: UInt64(truncatingIfNeeded: x &* 73_856_093 ^ y &* 19_349_663 ^ z &* 83_492_791 ^ category.hashValueStable))
        let bounds = PlaceTiling.bounds(z: z, x: x, y: y)
        func point() -> (lat: Double, lng: Double) {
            (
                Double.random(in: (bounds.minLat + (bounds.maxLat - bounds.minLat) * 0.05)...(bounds.maxLat - (bounds.maxLat - bounds.minLat) * 0.05), using: &generator),
                Double.random(in: (bounds.minLng + (bounds.maxLng - bounds.minLng) * 0.05)...(bounds.maxLng - (bounds.maxLng - bounds.minLng) * 0.05), using: &generator)
            )
        }

        var features: [[String: Any]] = []
        if z >= 13 {
            let count = Int.random(in: 8...14, using: &generator)
            for index in 0..<count {
                let spot = point()
                let id = "fx-\(category)-\(z)-\(x)-\(y)-\(index)"
                let isToiletRow = category == "changing" && index == 0
                let rowCategory = isToiletRow ? "toilet" : category
                var place: [String: Any] = [
                    "id": id, "category": rowCategory, "lat": spot.lat, "lng": spot.lng,
                    "name": NSNull(), "note": NSNull(),
                    "price": "Free", "price_value": 0, "currency_code": NSNull(),
                    "wheelchair": index % 2, "opening_hours": index % 3 == 0 ? "Mo-Su 06:00-22:00" : NSNull(),
                    "baby_changing": category == "changing" ? 1 : 0, "changing_places": 0,
                    "type": rowCategory == "toilet" ? "public" : "other", "toilet_style": "seated",
                    "venue_type": NSNull(),
                    "seasonal": NSNull(), "bottle_refill": false, "access": NSNull(), "checked_on": NSNull(),
                ]
                if category == "water" {
                    place["name"] = waterNames[index % waterNames.count] ?? NSNull()
                    place["note"] = index % 2 == 0 ? "Seasonal (April–October)" : NSNull()
                    place["seasonal"] = seasons[index % seasons.count] ?? NSNull()
                    place["bottle_refill"] = index % 2 == 0
                    place["checked_on"] = "2026-09-14"
                } else if isToiletRow {
                    place["name"] = "Fixture mall toilet"
                } else {
                    place["name"] = index % 2 == 0 ? "Mateřské centrum" : NSNull()
                    place["note"] = index % 2 == 0 ? "Changing table in the accessible toilet." : NSNull()
                    place["checked_on"] = "2026-08-30"
                }
                features.append(["kind": "pin", "id": id, "category": rowCategory, "lat": spot.lat, "lng": spot.lng, "place": place])
            }
        } else {
            let count = Int.random(in: 10...16, using: &generator)
            for index in 0..<count {
                let spot = point()
                let cellX = Int.random(in: 0..<8, using: &generator)
                let cellY = Int.random(in: 0..<8, using: &generator)
                features.append([
                    "kind": "cluster",
                    "id": "cluster:\(category):\(category):\(z):\(x):\(y):\(cellX):\(cellY)-\(index)",
                    "category": category, "lat": spot.lat, "lng": spot.lng,
                    "count": Int.random(in: 2...48, using: &generator),
                ])
            }
        }
        let body: [String: Any] = [
            "z": z, "x": x, "y": y, "category": category,
            "features": features, "feature_count": features.count,
        ]
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data("{}".utf8)
    }
}

private extension String {
    /// `hashValue` differs per launch; the fixture must not.
    var hashValueStable: Int {
        unicodeScalars.reduce(5381) { ($0 &* 33) &+ Int($1.value) }
    }
}

final class PlacesFixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let parts = url.pathComponents
        var status = 404
        var body = Data("{\"error\":\"not part of the fixture\"}".utf8)
        var headers = ["Content-Type": "application/json"]
        if let tile = parts.lastIndex(of: "tile"), parts.count >= tile + 4,
            let z = Int(parts[tile + 1]), let x = Int(parts[tile + 2]), let y = Int(parts[tile + 3])
        {
            let category = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "cat" }?.value ?? "water"
            status = 200
            body = PlacesDebugFixture.tileBody(category: category, z: z, x: x, y: y)
            headers["Cache-Control"] = "public, max-age=\(Int(PlaceTiling.defaultMaxAge(z: z)))"
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
        // A little latency, so the skeleton of a slow network is visible too.
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.15) { [self] in
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}
}
#endif
