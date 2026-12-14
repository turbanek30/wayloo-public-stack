import CoreLocation
import Foundation

// The map-layer tile client's pure parts: tile math, keys, the wire format and the
// per-layer cache. Contract: `docs/places-api.md` (GET /rest/v1/places/tile/{z}/{x}/{y}).
// Networking is `CloudflareService.fetchPlacesTile`, scheduling `PlaceTileLoader`.

// MARK: - Tile keys and math

/// One XYZ tile of one layer: the cache and in-flight key.
nonisolated public struct TileKey: Hashable, Sendable {
    public let category: PlaceCategory
    public let z: Int
    public let x: Int
    public let y: Int

    public init(category: PlaceCategory, z: Int, x: Int, y: Int) {
        self.category = category
        self.z = z
        self.x = x
        self.y = y
    }

    /// Whether the two tiles cover some of the same ground (the same layer is not required:
    /// this is geometry). A tile contains every finer tile whose ancestor it is.
    public func overlaps(_ other: TileKey) -> Bool {
        if z == other.z { return x == other.x && y == other.y }
        let (coarse, fine) = z < other.z ? (self, other) : (other, self)
        let shift = fine.z - coarse.z
        return fine.x >> shift == coarse.x && fine.y >> shift == coarse.y
    }
}

nonisolated public enum PlaceTiling {
    /// Standard 256-px XYZ zoom range the Worker accepts.
    public static let minZ = 4
    public static let maxZ = 15
    /// Layers request nothing below this `tileZoom` (the 256-px zoom MapKit reports): a tile
    /// at z 4 already spans a quarter of a continent and holds only grid clusters.
    public static let minTileZoom = 5.0
    /// A wide, tall padded viewport (an iPad) needs about 20 tiles at the coarsest sensible z.
    public static let maxTilesPerLayer = 24

    /// Tile zoom for a view: `clamp(floor(tileZoom) - 1, 4, 15)`, so one tile spans 512-1024
    /// points and a padded viewport needs roughly 6-12 of them. Nil below `minTileZoom`
    /// (or for a non-finite zoom): request nothing.
    public static func z(forTileZoom tileZoom: Double) -> Int? {
        guard tileZoom.isFinite, tileZoom >= minTileZoom else { return nil }
        return min(maxZ, max(minZ, Int(tileZoom.rounded(.down)) - 1))
    }

    /// Web Mercator reaches only this far; the Worker's tiles end there.
    private static let maxLatitude = 85.05112878

    private static func column(lng: Double, z: Int) -> Int {
        let n = Double(1 << z)
        // Half-open [min, max): the last column also holds lng = 180.
        return min((1 << z) - 1, max(0, Int(((lng + 180) / 360 * n).rounded(.down))))
    }

    private static func row(lat: Double, z: Int) -> Int {
        let n = Double(1 << z)
        let clamped = min(maxLatitude, max(-maxLatitude, lat))
        let radians = clamped * .pi / 180
        let y = (1 - log(tan(radians) + 1 / cos(radians)) / .pi) / 2 * n
        return min((1 << z) - 1, max(0, Int(y.rounded(.down))))
    }

    /// The (x, y) tiles at `z` that cover a lat/lng rectangle, nearest to its centre first,
    /// at most `limit`. Nothing for an empty or inverted rectangle.
    public static func tiles(
        minLat: Double, maxLat: Double, minLng: Double, maxLng: Double,
        z: Int, limit: Int = maxTilesPerLayer
    ) -> [(x: Int, y: Int)] {
        guard (minZ...maxZ).contains(z), minLat < maxLat, minLng < maxLng,
            [minLat, maxLat, minLng, maxLng].allSatisfy(\.isFinite)
        else { return [] }
        let west = column(lng: minLng, z: z)
        let east = column(lng: maxLng, z: z)
        // North is the smaller row.
        let north = row(lat: maxLat, z: z)
        let south = row(lat: minLat, z: z)
        guard west <= east, north <= south else { return [] }

        var result: [(x: Int, y: Int)] = []
        for y in north...south {
            for x in west...east { result.append((x, y)) }
        }
        guard result.count > 1 else { return result }
        let centreX = Double(west + east) / 2
        let centreY = Double(north + south) / 2
        // Ties break by position, so the order (and the request order) is deterministic.
        result.sort {
            let a = hypot(Double($0.x) - centreX, Double($0.y) - centreY)
            let b = hypot(Double($1.x) - centreX, Double($1.y) - centreY)
            return a != b ? a < b : ($0.y, $0.x) < ($1.y, $1.x)
        }
        return Array(result.prefix(max(0, limit)))
    }

    /// The ground a tile covers (Web Mercator envelope, as the Worker computes it).
    public static func bounds(z: Int, x: Int, y: Int) -> (minLat: Double, maxLat: Double, minLng: Double, maxLng: Double) {
        let n = Double(1 << z)
        func latitude(row: Double) -> Double {
            atan(sinh(.pi * (1 - 2 * row / n))) * 180 / .pi
        }
        return (
            minLat: latitude(row: Double(y + 1)),
            maxLat: latitude(row: Double(y)),
            minLng: Double(x) / n * 360 - 180,
            maxLng: Double(x + 1) / n * 360 - 180
        )
    }

    /// The device `max-age` the contract lists, for a response that carries no header.
    public static func defaultMaxAge(z: Int) -> TimeInterval {
        switch z {
        case ...9: return 3600
        case 10...12: return 1800
        default: return 600
        }
    }
}

// MARK: - Wire format

/// Decodes one element or yields nil: an unknown shape never fails the whole array.
private struct Lossy<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}

/// `place` of a tile pin: the slim toilet row fields plus the layer extras.
/// Everything past `id` and the coordinate is optional, so a field a later Worker drops or
/// retypes degrades one pin, not the tile.
nonisolated struct PlaceDTO: Decodable {
    let id: String
    let category: String?
    let lat: Double
    let lng: Double
    let name: String?
    let note: String?
    let price: String?
    let priceValue: Double?
    let currencyCode: String?
    let wheelchair: Int?
    let openingHours: String?
    let babyChanging: Int?
    let changingPlaces: Int?
    let type: String?
    let toiletStyle: String?
    let venueType: String?
    let seasonal: String?
    let bottleRefill: Bool
    let access: String?
    let checkedOn: String?

    enum CodingKeys: String, CodingKey {
        case id, category, lat, lng, name, note, price, wheelchair, type, seasonal, access
        case priceValue = "price_value"
        case currencyCode = "currency_code"
        case openingHours = "opening_hours"
        case babyChanging = "baby_changing"
        case changingPlaces = "changing_places"
        case toiletStyle = "toilet_style"
        case venueType = "venue_type"
        case bottleRefill = "bottle_refill"
        case checkedOn = "checked_on"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        lat = try c.decode(Double.self, forKey: .lat)
        lng = try c.decode(Double.self, forKey: .lng)
        category = try? c.decodeIfPresent(String.self, forKey: .category)
        name = try? c.decodeIfPresent(String.self, forKey: .name)
        note = try? c.decodeIfPresent(String.self, forKey: .note)
        price = try? c.decodeIfPresent(String.self, forKey: .price)
        priceValue = try? c.decodeIfPresent(Double.self, forKey: .priceValue)
        currencyCode = try? c.decodeIfPresent(String.self, forKey: .currencyCode)
        wheelchair = try? c.decodeIfPresent(Int.self, forKey: .wheelchair)
        openingHours = try? c.decodeIfPresent(String.self, forKey: .openingHours)
        babyChanging = try? c.decodeIfPresent(Int.self, forKey: .babyChanging)
        changingPlaces = try? c.decodeIfPresent(Int.self, forKey: .changingPlaces)
        type = try? c.decodeIfPresent(String.self, forKey: .type)
        toiletStyle = try? c.decodeIfPresent(String.self, forKey: .toiletStyle)
        venueType = try? c.decodeIfPresent(String.self, forKey: .venueType)
        seasonal = try? c.decodeIfPresent(String.self, forKey: .seasonal)
        access = try? c.decodeIfPresent(String.self, forKey: .access)
        checkedOn = try? c.decodeIfPresent(String.self, forKey: .checkedOn)
        // A bool on the wire; 0/1 tolerated.
        if let flag = try? c.decodeIfPresent(Bool.self, forKey: .bottleRefill) {
            bottleRefill = flag
        } else if let number = try? c.decodeIfPresent(Int.self, forKey: .bottleRefill) {
            bottleRefill = number != 0
        } else {
            bottleRefill = false
        }
    }

    /// The pin as the map's `Toilet` model: a layer row has no rating, author or date, and
    /// its name is empty when the Worker sent none (`Toilet.displayName` labels it).
    func toDomain(category row: PlaceCategory) -> Toilet {
        Toilet(
            id: id,
            name: name ?? "",
            type: type.flatMap(ToiletType.init(rawValue:)) ?? .other,
            rating: 0,
            note: note ?? "",
            price: price,
            priceValue: priceValue,
            currencyCode: currencyCode,
            latitude: lat,
            longitude: lng,
            createdAt: Date(timeIntervalSince1970: 0),
            createdBy: "",
            avgRating: 0,
            reviewCount: 0,
            toiletStyle: toiletStyle.flatMap(ToiletStyle.init(rawValue:)) ?? .seated,
            wheelchair: (wheelchair ?? 0) != 0,
            babyChanging: (babyChanging ?? 0) != 0,
            changingPlaces: (changingPlaces ?? 0) != 0,
            venueType: venueType.flatMap(VenueType.init(rawValue:)),
            openingHours: openingHours,
            category: row,
            placeExtras: row == .toilet
                ? nil
                : PlaceExtras(seasonal: seasonal, bottleRefill: bottleRefill, access: access, checkedOn: checkedOn)
        )
    }
}

/// One tile feature. `toDomain()` is nil for a kind or category this build does not know,
/// and for a pin without its `place`: such a feature is skipped, never an error.
struct PlaceTileFeatureDTO: Decodable {
    let kind: String
    let id: String
    let category: String
    let lat: Double
    let lng: Double
    let count: Int?
    let place: PlaceDTO?

    func toDomain() -> MapFeature? {
        guard let row = PlaceCategory(wire: category) else { return nil }
        switch kind {
        case "pin":
            guard let place else { return nil }
            return .pin(place.toDomain(category: row))
        case "cluster":
            guard let count else { return nil }
            var cluster = MapCluster(id: id, latitude: lat, longitude: lng, count: max(1, count))
            cluster.category = row
            return .cluster(cluster)
        default:
            return nil
        }
    }
}

/// A decoded tile response. `features` already dropped everything it could not read.
struct PlaceTileDTO: Decodable {
    let z: Int?
    let x: Int?
    let y: Int?
    let category: String?
    let features: [MapFeature]
    /// Features the response carried that this build could not use.
    let skipped: Int

    enum CodingKeys: String, CodingKey {
        case z, x, y, category, features
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        z = try? c.decodeIfPresent(Int.self, forKey: .z)
        x = try? c.decodeIfPresent(Int.self, forKey: .x)
        y = try? c.decodeIfPresent(Int.self, forKey: .y)
        category = try? c.decodeIfPresent(String.self, forKey: .category)
        // Only a missing or non-array `features` fails the tile.
        let raw = try c.decode([Lossy<PlaceTileFeatureDTO>].self, forKey: .features)
        let mapped = raw.map { $0.value?.toDomain() }
        features = mapped.compactMap { $0 }
        skipped = mapped.count - features.count
    }
}

// MARK: - Cache

/// What one landed tile holds.
struct PlaceTileEntry {
    let features: [MapFeature]
    let fetchedAt: Date
    /// `fetchedAt` + the response's device `max-age`. Past it the entry is stale: still
    /// drawn (an expired tile is better than a hole) but refetched.
    let expiresAt: Date
}

/// Least-recently-used tile cache of one layer. An empty tile is stored like any other
/// (it is a real answer: nothing here), and a failure is never stored.
@MainActor
final class PlaceTileCache {
    let capacity: Int
    private var entries: [TileKey: PlaceTileEntry] = [:]
    private var lastUse: [TileKey: UInt64] = [:]
    private var tick: UInt64 = 0

    init(capacity: Int = 200) {
        self.capacity = max(1, capacity)
    }

    var count: Int { entries.count }
    var keys: Set<TileKey> { Set(entries.keys) }

    func contains(_ key: TileKey) -> Bool { entries[key] != nil }

    /// Fresh = stored and not past `expiresAt`: nothing to fetch.
    func isFresh(_ key: TileKey, now: Date) -> Bool {
        guard let entry = entries[key] else { return false }
        return entry.expiresAt > now
    }

    /// Reading counts as use, so a tile on screen outlives one nobody looks at.
    func entry(for key: TileKey) -> PlaceTileEntry? {
        guard let entry = entries[key] else { return nil }
        tick += 1
        lastUse[key] = tick
        return entry
    }

    func store(_ features: [MapFeature], for key: TileKey, maxAge: TimeInterval, now: Date) {
        entries[key] = PlaceTileEntry(features: features, fetchedAt: now, expiresAt: now.addingTimeInterval(max(0, maxAge)))
        tick += 1
        lastUse[key] = tick
        while entries.count > capacity, let oldest = lastUse.min(by: { $0.value < $1.value })?.key {
            entries[oldest] = nil
            lastUse[oldest] = nil
        }
    }

    func removeAll() {
        entries.removeAll()
        lastUse.removeAll()
    }
}
