import CoreLocation
import Foundation
import Security
import SwiftUI

// `ToiletType`, `VenueType`, `ToiletStyle`, `Toilet` and `ToiletDTO` are `nonisolated` so
// their Codable conformances can run off the main actor (the legacy bbox list is
// decoded there). Members that touch shared formatters or SwiftUI stay `@MainActor`.
nonisolated public enum ToiletType: String, CaseIterable, Identifiable {
    case `public`
    case cafe
    case mall
    case restaurant
    case parking
    case hotel
    case fastfood
    case other

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .public: return String(localized: "type_public", defaultValue: "Public")
        case .cafe: return String(localized: "type_cafe", defaultValue: "Cafe")
        case .mall: return String(localized: "type_mall", defaultValue: "Shopping Mall")
        case .restaurant: return String(localized: "type_restaurant", defaultValue: "Restaurant")
        case .parking: return String(localized: "type_parking", defaultValue: "Parking")
        case .hotel: return String(localized: "type_hotel", defaultValue: "Hotel")
        case .fastfood: return String(localized: "type_fastfood", defaultValue: "Fast Food")
        case .other: return String(localized: "type_other", defaultValue: "Other")
        }
    }

    /// The one SF Symbol for this type, on the map pin, the search tile and chip, the filter row
    /// and the detail. Filled, like every pin glyph, and one per type.
    public var symbolName: String {
        switch self {
        case .public: return "toilet.fill"
        case .cafe: return "cup.and.saucer.fill"
        case .mall: return "bag.fill"
        case .restaurant: return "fork.knife"
        case .parking: return "p.square.fill"
        case .hotel: return "suitcase.rolling.fill"  // bed.double.fill is the Changing Places amenity.
        case .fastfood: return "takeoutbag.and.cup.and.straw.fill"
        case .other: return "building.2.fill"
        }
    }

    /// Only where there is no room for a symbol image: the Live Activity attributes. Everything
    /// the app draws itself takes `symbolName`.
    public var emoji: String {
        switch self {
        case .public: return "🚻"
        case .cafe: return "☕"
        case .mall: return "🏬"
        case .restaurant: return "🍽️"
        case .parking: return "🅿️"
        case .hotel: return "🏨"
        case .fastfood: return "🍔"
        case .other: return "❓"
        }
    }
}

extension ToiletType: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        self = ToiletType(rawValue: rawValue) ?? .other
    }
}

/// Where a toilet is (`venue_type`), independent of `ToiletType`; most toilets have
/// none. Kept out of `type` because shipped Android builds cannot decode an unknown
/// `type`. Server values are decoded leniently in `ToiletDTO`: an unknown one becomes nil.
nonisolated public enum VenueType: String, CaseIterable, Identifiable, Codable {
    case library
    case park
    case restArea = "rest_area"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .library: return String(localized: "venue_library", defaultValue: "Library")
        case .park: return String(localized: "venue_park", defaultValue: "Park")
        case .restArea: return String(localized: "venue_rest_area", defaultValue: "Highway Rest Area")
        }
    }

    /// The one SF Symbol for this venue. A place with a venue shows it instead of its type's
    /// (`Toilet.symbolName`), on the map pin as in the lists.
    public var symbolName: String {
        switch self {
        case .library: return "books.vertical.fill"
        case .park: return "tree.fill"
        case .restArea: return "car.fill"
        }
    }

    /// Only where there is no room for a symbol image: the Live Activity attributes.
    public var emoji: String {
        switch self {
        case .library: return "📚"
        case .park: return "🌳"
        case .restArea: return "🚗"
        }
    }
}

/// Which map layer a place belongs to: the `category` of the places API
/// (`docs/places-api.md`). Not `ToiletType` (what kind of venue a toilet is in) and not
/// `VenueType`; a water point or a baby-changing room is a different kind of place.
///
/// Lenient, like `VenueType` on the wire: a category this build does not know becomes
/// nil (see `init(wire:)` and the `decodeIfPresent` overload below), never an error, so a
/// later Worker can add one without failing a whole map response. Rows from Workers that
/// predate the column have no category and count as `.toilet` (`Toilet.resolvedCategory`).
nonisolated public enum PlaceCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case toilet
    case water
    case changing

    public var id: String { rawValue }

    /// What the map shows when the user has chosen nothing: today's toilet map.
    public static let defaultLayer: PlaceCategory = .toilet

    /// Wire value to category; nil when absent or unknown.
    public init?(wire raw: String?) {
        guard let raw, let value = PlaceCategory(rawValue: raw) else { return nil }
        self = value
    }

    /// Short chip label.
    public var label: String {
        switch self {
        case .toilet: return String(localized: "layer_toilets", defaultValue: "Toilets")
        case .water: return String(localized: "layer_water", defaultValue: "Drinking Water")
        case .changing: return String(localized: "layer_changing", defaultValue: "Baby Changing")
        }
    }

    /// SF Symbol for the chip and the map pin.
    public var symbolName: String {
        switch self {
        case .toilet: return "toilet"
        case .water: return "waterbottle.fill"
        case .changing: return "stroller.fill"
        }
    }

    /// Where the Live Activity has no room for a symbol image.
    public var emoji: String {
        switch self {
        case .toilet: return "🚻"
        case .water: return "💧"
        case .changing: return "🍼"
        }
    }

    // MARK: Persisted layer selection (`DataStore.activeLayer`)

    /// The stored value is the layer's raw value ("water"). Builds that allowed several
    /// layers at once stored a comma-separated list ("toilet,water"); its first valid member
    /// wins. Unknown tokens are skipped; nothing usable (nil, empty, garbage) gives
    /// `defaultLayer`.
    public static func layer(fromStorage string: String?) -> PlaceCategory {
        (string ?? "").split(separator: ",").lazy
            .compactMap { PlaceCategory(rawValue: $0.trimmingCharacters(in: .whitespaces)) }
            .first ?? defaultLayer
    }
}

extension KeyedDecodingContainer {
    /// Picked over the generic `decodeIfPresent` for `PlaceCategory?` properties (including
    /// the synthesized `Toilet` decoder): an unknown or malformed value is nil, not a throw,
    /// so the persisted `Toilet` array stays readable across versions.
    nonisolated func decodeIfPresent(_ type: PlaceCategory.Type, forKey key: Key) throws -> PlaceCategory? {
        guard let raw = try? decodeIfPresent(String.self, forKey: key) else { return nil }
        return PlaceCategory(rawValue: raw)
    }
}

/// What only a drinking-water or baby-changing row carries (`docs/places-api.md`, the extra
/// `place` fields). The raw OSM values: the detail sheet localizes them. Nil on every
/// toilet row, and on rows from a Worker that has no places API.
nonisolated public struct PlaceExtras: Codable, Equatable {
    /// `seasonal`: "yes", "summer", ... (the Worker sends nil for absent or "no").
    public var seasonal: String?
    public var bottleRefill: Bool
    /// `access`: "customers", "private", ... (nil when absent or "yes").
    public var access: String?
    /// "YYYY-MM-DD": when the source was last checked.
    public var checkedOn: String?

    public init(seasonal: String? = nil, bottleRefill: Bool = false, access: String? = nil, checkedOn: String? = nil) {
        self.seasonal = seasonal
        self.bottleRefill = bottleRefill
        self.access = access
        self.checkedOn = checkedOn
    }
}

/// How `DataStore.recomposeMapFeatures` wants one pin drawn when that differs from what
/// the row is: on the Baby changing layer a toilet with a changing table is drawn as a
/// baby-changing pin. Never decoded from the server; nil (the default) means "draw it as
/// its own category".
nonisolated public struct PinPresentation: Codable, Equatable {
    /// The layer whose pin style draws this row.
    public var layer: PlaceCategory

    public init(layer: PlaceCategory) {
        self.layer = layer
    }
}

nonisolated public enum ToiletStyle: String, CaseIterable, Identifiable, Codable {
    case seated
    case squat
    case both

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .seated: return String(localized: "style_seated", defaultValue: "Seated")
        case .squat: return String(localized: "style_squat", defaultValue: "Squat")
        case .both: return String(localized: "style_both", defaultValue: "Both")
        }
    }

    public var symbol: String {
        switch self {
        case .seated: return "toilet"
        case .squat: return "arrow.down.to.line"
        case .both: return "arrow.left.and.right"
        }
    }

    /// Whether a toilet of this style passes the map's style filter. A `.both` toilet has a
    /// seated AND a squat toilet, so it matches the `.seated` and the `.squat` filter; the
    /// `.both` filter keeps strict equality (only places that really have both). Mirror of
    /// `appendMapFilters` in backend/src/services/map-features.ts — keep the two in step.
    public func matchesFilter(_ filter: ToiletStyle) -> Bool {
        self == filter || self == .both
    }
}

// MARK: - Currency Registry
struct CurrencyDefinition: Identifiable {
    let code: String
    let symbol: String
    let maxPrice: Double
    let step: Double
    var id: String { code }

    static let supported: [CurrencyDefinition] = [
        CurrencyDefinition(code: "CZK", symbol: "Kč", maxPrice: 50, step: 5),
        CurrencyDefinition(code: "EUR", symbol: "€", maxPrice: 5, step: 0.5),
        CurrencyDefinition(code: "USD", symbol: "$", maxPrice: 5, step: 0.5),
        CurrencyDefinition(code: "SEK", symbol: "kr", maxPrice: 50, step: 5),
        CurrencyDefinition(code: "INR", symbol: "₹", maxPrice: 100, step: 10),
        CurrencyDefinition(code: "JPY", symbol: "¥", maxPrice: 500, step: 50),
        CurrencyDefinition(code: "GBP", symbol: "£", maxPrice: 5, step: 0.5),
        CurrencyDefinition(code: "PLN", symbol: "zł", maxPrice: 10, step: 1),
        CurrencyDefinition(code: "HUF", symbol: "Ft", maxPrice: 500, step: 50),
        CurrencyDefinition(code: "CHF", symbol: "CHF", maxPrice: 5, step: 0.5),
        CurrencyDefinition(code: "DKK", symbol: "kr", maxPrice: 50, step: 5),
        CurrencyDefinition(code: "NOK", symbol: "kr", maxPrice: 50, step: 5),
        CurrencyDefinition(code: "BRL", symbol: "R$", maxPrice: 10, step: 1),
        CurrencyDefinition(code: "AUD", symbol: "A$", maxPrice: 5, step: 0.5),
        CurrencyDefinition(code: "CAD", symbol: "CA$", maxPrice: 5, step: 0.5),
    ]

    /// The picker's rows. A form can hold a code that is not listed (the phone's region, or an
    /// imported toilet's currency); without its own row the picker showed nothing selected and
    /// the code could not be chosen again.
    static func options(including code: String) -> [CurrencyDefinition] {
        guard !code.isEmpty, !supported.contains(where: { $0.code == code }) else { return supported }
        return supported + [find(code)]
    }

    static func find(_ code: String) -> CurrencyDefinition {
        supported.first { $0.code == code }
            ?? CurrencyDefinition(code: code, symbol: code, maxPrice: 10, step: 1)
    }
}

nonisolated public struct Toilet: Identifiable, Codable, Equatable {
    public let id: String
    public var name: String
    public var type: ToiletType
    public var rating: Int
    public var note: String
    private var legacyPrice: String?
    public var priceValue: Double?
    public var currencyCode: String?
    public var latitude: Double
    public var longitude: Double
    public var createdAt: Date
    public var createdBy: String
    public var authorName: String?
    public var avgRating: Double
    public var reviewCount: Int
    public var openFrom: String?
    public var openTo: String?
    public var openingHours: String?
    public var timezone: String?
    public var openingWeek: [OpeningHoursDay]?

    // New feature fields
    public var toiletStyle: ToiletStyle
    public var hasBidet: Bool
    public var hasSink: Bool
    public var wheelchair: Bool
    public var eurokey: Bool
    public var babyChanging: Bool
    public var changingPlaces: Bool
    public var ostomyFriendly: Bool
    public var sympathetic: Bool
    public var openFromWeekend: String?
    public var openToWeekend: String?
    public var venueType: VenueType?
    /// Which map layer this row belongs to. Nil for rows from Workers that predate the
    /// column and for everything persisted before it existed (optional, so those still
    /// decode); read `resolvedCategory`.
    public var category: PlaceCategory?
    /// Seasonal / bottle refill / access / last checked, for water and baby-changing rows.
    public var placeExtras: PlaceExtras?
    /// Set only by `DataStore.recomposeMapFeatures`; see `PinPresentation`.
    public var presentation: PinPresentation?

    /// Absent means a toilet: that is all the API returned before layers.
    public var resolvedCategory: PlaceCategory { category ?? .toilet }

    /// The layer whose pin style draws this row: its own category unless the map composes
    /// it into another layer (`presentation`).
    public var drawnCategory: PlaceCategory { presentation?.layer ?? resolvedCategory }

    /// Backward-compatible: checks the structured field first, falls back to note-based detection
    public var isHandicapped: Bool {
        wheelchair ||
        note.localizedCaseInsensitiveContains("wheelchair") ||
        note.localizedCaseInsensitiveContains("vozík") ||
        note.localizedCaseInsensitiveContains("handicap")
    }

    public var displayNote: String {
        var text = note
        // Imported schedules remain in notes for older clients. The detail now
        // displays them separately; only hide the fallback when it can do so.
        if let openingHours, !openingHours.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           openFrom == nil, openTo == nil,
           let fallback = text.range(of: "\nListed opening hours: ") {
            text = String(text[..<fallback.lowerBound])
        }
        return text.replacingOccurrences(of: "\nWheelchair accessible.", with: "")
            .replacingOccurrences(of: "Wheelchair accessible.", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // CurrencyFormatter mutates one shared NumberFormatter.
    @MainActor public var price: String {
        if let val = priceValue {
            return CurrencyFormatter.format(value: val, currencyCode: currencyCode)
        }
        // A legacy "Free" is stored English text, so it is shown through the catalog (design review V1).
        if legacyPriceIsFree { return String(localized: "label_free", defaultValue: "Free") }
        // So are the importers' "Paid" and "Fee unconfirmed", which sit in the card's status line.
        switch legacyPrice?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "paid": return String(localized: "label_paid", defaultValue: "Paid")
        case "fee unconfirmed": return String(localized: "label_fee_unconfirmed", defaultValue: "Fee unconfirmed")
        default: return legacyPrice ?? ""
        }
    }

    // Helper for original price data if needed
    public var rawPrice: String? { legacyPrice }

    public var isFree: Bool {
        if let val = priceValue { return val <= 0 }
        return legacyPriceIsFree
    }

    /// The free spellings of the `price` text older records carry, as Android's `isFree()` reads them.
    private var legacyPriceIsFree: Bool {
        guard let legacy = legacyPrice?.trimmingCharacters(in: .whitespacesAndNewlines) else { return true }
        return ["0", "free", "zdarma"].contains(legacy.lowercased())
    }

    /// An importer's placeholder name, "Point 1234". Only that exact shape: a real place called
    /// "Point Walter Changerooms" must keep its name.
    private var hasPlaceholderName: Bool {
        guard name.hasPrefix("Point ") else { return false }
        let number = name.dropFirst("Point ".count)
        return !number.isEmpty && number.allSatisfy { $0.isASCII && $0.isNumber }
    }

    public var displayName: String {
        if name.isEmpty || hasPlaceholderName {
            // A water point or baby-changing row stored without a name is labelled by its
            // layer ("Drinking water"), not as a toilet.
            if resolvedCategory != .toilet, name.isEmpty { return resolvedCategory.label }
            return String(localized: "toilet_fallback_name", defaultValue: "Public Toilet")
        }
        return name
    }

    /// The glyph for a toilet wherever it is listed or pinned: its venue's when it has one, else
    /// its type's, so the map and the search rows draw the same place the same way.
    public var symbolName: String { venueType?.symbolName ?? type.symbolName }

    /// What the Live Activity shows in place of `symbolName`.
    public var emoji: String { venueType?.emoji ?? type.emoji }

    public var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    public func distance(to location: CLLocation) -> CLLocationDistance {
        let point = CLLocation(latitude: latitude, longitude: longitude)
        return point.distance(from: location)
    }

    public var openingSchedule: OpeningHoursSchedule {
        OpeningHoursSchedule(timezone: timezone, week: openingWeek, raw: openingHours,
                             from: openFrom, to: openTo, weekendFrom: openFromWeekend, weekendTo: openToWeekend)
    }

    public var isOpenNow: Bool? { openingSchedule.isOpen(at: Date()) }

    /// Unknown hours or zone pass "Open now"; only a schedule that says closed fails it.
    public var passesOpenNowFilter: Bool { openingSchedule.passesOpenNowFilter(at: Date()) }

    public init(
        id: String, name: String, type: ToiletType, rating: Int, note: String, price: String? = nil,
        priceValue: Double? = nil, currencyCode: String? = nil, latitude: Double, longitude: Double,
        createdAt: Date, createdBy: String, authorName: String? = nil, avgRating: Double,
        reviewCount: Int, openFrom: String? = nil, openTo: String? = nil,
        toiletStyle: ToiletStyle = .seated, hasBidet: Bool = false, hasSink: Bool = false,
        wheelchair: Bool = false, eurokey: Bool = false, babyChanging: Bool = false,
        changingPlaces: Bool = false, ostomyFriendly: Bool = false, sympathetic: Bool = false,
        openFromWeekend: String? = nil, openToWeekend: String? = nil,
        venueType: VenueType? = nil, openingHours: String? = nil,
        timezone: String? = nil, openingWeek: [OpeningHoursDay]? = nil,
        category: PlaceCategory? = nil, placeExtras: PlaceExtras? = nil,
        presentation: PinPresentation? = nil
    ) {
        self.id = id
        self.name = name
        self.type = type
        self.rating = rating
        self.note = note
        self.legacyPrice = price
        self.priceValue = priceValue
        self.currencyCode = currencyCode
        self.latitude = latitude
        self.longitude = longitude
        self.createdAt = createdAt
        self.createdBy = createdBy
        self.authorName = authorName
        self.avgRating = avgRating
        self.reviewCount = reviewCount
        self.openFrom = openFrom
        self.openTo = openTo
        self.openingHours = openingHours
        self.timezone = timezone
        self.openingWeek = openingWeek
        self.toiletStyle = toiletStyle
        self.hasBidet = hasBidet
        self.hasSink = hasSink
        self.wheelchair = wheelchair
        self.eurokey = eurokey
        self.babyChanging = babyChanging
        self.changingPlaces = changingPlaces
        self.ostomyFriendly = ostomyFriendly
        self.sympathetic = sympathetic
        self.openFromWeekend = openFromWeekend
        self.openToWeekend = openToWeekend
        self.venueType = venueType
        self.category = category
        self.placeExtras = placeExtras
        self.presentation = presentation
    }
}

struct NewToiletInput {
    var title: String = ""
    var type: ToiletType = .public
    /// 0 = unrated. No default score: the map's minimum-rating filter reads
    /// this field, so a pre-filled 4 inflated every skipped rating.
    var rating: Int = 0
    var note: String = ""
    var price: Double = 0
    var selectedCurrency: String = Locale.current.currency?.identifier ?? "CZK" {
        didSet {
            // Reset price to 0 when currency changes to avoid invalid ranges
            price = 0
        }
    }
    var coordinate: CLLocationCoordinate2D?
    var hasOpeningHours: Bool = false
    /// Open around the clock on weekdays, sent as "00:00"–"24:00". Every reader of these
    /// columns (this app, Android, the Worker's open-now SQL) takes "24:00" as the end of the
    /// day; builds before 3.0 cannot parse it and show the hours as unconfirmed instead.
    /// Weekends still follow `hasDifferentWeekendHours`, and fall back to these hours.
    var isNonstop: Bool = false
    var openFrom: Date = Calendar.current.date(from: DateComponents(hour: 8)) ?? Date()
    var openTo: Date = Calendar.current.date(from: DateComponents(hour: 22)) ?? Date()

    // New feature fields
    var toiletStyle: ToiletStyle = .seated
    var venueType: VenueType? = nil
    var hasBidet: Bool = false
    var hasSink: Bool = false
    var wheelchair: Bool = false
    var eurokey: Bool = false
    var babyChanging: Bool = false
    var changingPlaces: Bool = false
    var ostomyFriendly: Bool = false
    var sympathetic: Bool = false
    var hasDifferentWeekendHours: Bool = false
    var openFromWeekend: Date = Calendar.current.date(from: DateComponents(hour: 9)) ?? Date()
    var openToWeekend: Date = Calendar.current.date(from: DateComponents(hour: 20)) ?? Date()

    var priceLabel: String {
        CurrencyFormatter.format(value: price, currencyCode: selectedCurrency)
    }

    private var currencyDef: CurrencyDefinition {
        CurrencyDefinition.find(selectedCurrency)
    }

    var maxPrice: Double { currencyDef.maxPrice }
    var priceStep: Double { currencyDef.step }

    static let nonstopFrom = "00:00"
    static let nonstopTo = "24:00"

    /// The wire format of the opening-hour columns. en_US_POSIX keeps "HH" a 24-hour clock
    /// when the phone is set to 12-hour time, which would otherwise override a fixed format.
    static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f
    }()

    var openFromString: String? {
        guard hasOpeningHours else { return nil }
        return isNonstop ? Self.nonstopFrom : Self.clockFormatter.string(from: openFrom)
    }

    var openToString: String? {
        guard hasOpeningHours else { return nil }
        return isNonstop ? Self.nonstopTo : Self.clockFormatter.string(from: openTo)
    }

    var openFromWeekendString: String? {
        guard hasOpeningHours && hasDifferentWeekendHours else { return nil }
        return Self.clockFormatter.string(from: openFromWeekend)
    }

    var openToWeekendString: String? {
        guard hasOpeningHours && hasDifferentWeekendHours else { return nil }
        return Self.clockFormatter.string(from: openToWeekend)
    }
}

struct UserProfile: Identifiable, Codable {
    var id: String
    var name: String
    var email: String
    var showAuthorName: Bool
}



// MARK: - Currency Formatter
struct CurrencyFormatter {
    private static let formatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.maximumFractionDigits = 2
        f.minimumFractionDigits = 0
        return f
    }()

    static func format(value: Double, currencyCode: String?) -> String {
        if value <= 0 {
            return String(localized: "label_free", defaultValue: "Free")
        }

        let f = formatter
        f.currencyCode = currencyCode ?? Locale.current.currency?.identifier ?? "USD"

        return f.string(from: NSNumber(value: value))
            ?? "\(value) \(currencyCode ?? "")"
    }
}

// MARK: - DTOs (Data Transfer Objects)

nonisolated public struct ToiletDTO: Codable {
    public let id: String
    public let name: String?
    public let type: ToiletType
    public let rating: Int
    public let note: String?
    public let price: String?
    public let priceValue: Double?
    public let currencyCode: String?
    public let lat: Double
    public let lng: Double
    public let createdAt: Date
    public let createdBy: String
    public let createdByName: String?
    public let avgRating: Double?
    public let reviewCount: Int?
    public let openFrom: String?
    public let openTo: String?
    public let openingHours: String?
    public let timezone: String?
    public let openingWeek: [OpeningHoursDay]?

    // New feature fields (optional for backward compat with API)
    public let toiletStyle: ToiletStyle?
    public let hasBidet: Int?
    public let hasSink: Int?
    public let wheelchair: Int?
    public let eurokey: Int?
    public let babyChanging: Int?
    public let changingPlaces: Int?
    public let ostomyFriendly: Int?
    public let sympathetic: Int?
    public let openFromWeekend: String?
    public let openToWeekend: String?
    /// Raw string, not `VenueType`: a value this build does not know must not fail
    /// the whole map response. Absent from older Workers. Omitted when nil on encode.
    public let venueType: String?
    /// Raw string, like `venueType`: an unknown category must not fail the response, and
    /// Workers from before layers omit it. Read-only on the wire: `init(model:)` leaves it
    /// nil so a request never sends it (the server decides a row's category).
    public let category: String?
    /// Set by the Worker on a new toilet it stored hidden because moderation had no verdict
    /// (`pending_review`, design review V28). Absent from older Workers and from every other
    /// response. Read-only on the wire: `init(model:)` leaves it nil so a request never sends it.
    public let pendingReview: Bool?

    public enum CodingKeys: String, CodingKey {
        case id, name, type, rating, note, price
        case priceValue = "price_value"
        case currencyCode = "currency_code"
        case lat
        case lng
        case createdAt = "created_at"
        case createdBy = "created_by"
        case createdByName = "created_by_name"
        case avgRating = "avg_rating"
        case reviewCount = "review_count"
        case openFrom = "open_from"
        case openTo = "open_to"
        case openingHours = "opening_hours"
        case timezone
        case openingWeek = "opening_week"
        case toiletStyle = "toilet_style"
        case hasBidet = "has_bidet"
        case hasSink = "has_sink"
        case wheelchair
        case eurokey
        case babyChanging = "baby_changing"
        case changingPlaces = "changing_places"
        case ostomyFriendly = "ostomy_friendly"
        case sympathetic
        case openFromWeekend = "open_from_weekend"
        case openToWeekend = "open_to_weekend"
        case venueType = "venue_type"
        case category
        case pendingReview = "pending_review"
    }

    public init(model: Toilet) {
        self.id = model.id
        self.name = model.name
        self.type = model.type
        self.rating = model.rating
        self.note = model.note
        self.price = model.rawPrice
        self.priceValue = model.priceValue
        self.currencyCode = model.currencyCode
        self.lat = model.latitude
        self.lng = model.longitude
        self.createdAt = model.createdAt
        self.createdBy = model.createdBy
        self.createdByName = model.authorName
        self.avgRating = model.avgRating
        self.reviewCount = model.reviewCount
        self.openFrom = model.openFrom
        self.openTo = model.openTo
        self.openingHours = model.openingHours
        self.timezone = model.timezone
        self.openingWeek = model.openingWeek
        self.toiletStyle = model.toiletStyle
        self.hasBidet = model.hasBidet ? 1 : 0
        self.hasSink = model.hasSink ? 1 : 0
        self.wheelchair = model.wheelchair ? 1 : 0
        self.eurokey = model.eurokey ? 1 : 0
        self.babyChanging = model.babyChanging ? 1 : 0
        self.changingPlaces = model.changingPlaces ? 1 : 0
        self.ostomyFriendly = model.ostomyFriendly ? 1 : 0
        self.sympathetic = model.sympathetic ? 1 : 0
        self.openFromWeekend = model.openFromWeekend
        self.openToWeekend = model.openToWeekend
        self.venueType = model.venueType?.rawValue
        self.category = nil
        self.pendingReview = nil
    }

    public func toDomain() -> Toilet {
        Toilet(
            id: id,
            // No name stays empty, so `Toilet.displayName` supplies the localized fallback.
            name: name ?? "",
            type: type,
            rating: rating,
            note: note ?? "",
            price: price,
            priceValue: priceValue,
            currencyCode: currencyCode,
            latitude: lat,
            longitude: lng,
            createdAt: createdAt,
            createdBy: createdBy,
            authorName: createdByName,
            avgRating: avgRating ?? Double(rating),
            reviewCount: reviewCount ?? 0,
            openFrom: openFrom,
            openTo: openTo,
            toiletStyle: toiletStyle ?? .seated,
            hasBidet: (hasBidet ?? 0) != 0,
            hasSink: (hasSink ?? 0) != 0,
            wheelchair: (wheelchair ?? 0) != 0,
            eurokey: (eurokey ?? 0) != 0,
            babyChanging: (babyChanging ?? 0) != 0,
            changingPlaces: (changingPlaces ?? 0) != 0,
            ostomyFriendly: (ostomyFriendly ?? 0) != 0,
            sympathetic: (sympathetic ?? 0) != 0,
            openFromWeekend: openFromWeekend,
            openToWeekend: openToWeekend,
            venueType: venueType.flatMap(VenueType.init(rawValue:)),
            openingHours: openingHours, timezone: timezone, openingWeek: openingWeek,
            category: PlaceCategory(wire: category)
        )
    }
}

// MARK: - Bounded map payload

public struct MapBoundsDTO: Decodable {
    public let minLat: Double
    public let maxLat: Double
    public let minLng: Double
    public let maxLng: Double
}

public struct MapFeaturesResponseDTO: Decodable {
    public let features: [MapFeatureDTO]
    public let openingHoursVersion: Int?
    public let openingClockMinute: Int?
    public let featureCount: Int
    public let sourceCount: Int
    public let maxFeatures: Int
    /// Rectangle the server actually queried after snapping to its grid. Recording
    /// this (rather than the bbox we asked for) as the loaded envelope means small
    /// pans resolve to the same request URL and hit the HTTP cache.
    /// Absent on older Workers.
    public let snappedBounds: MapBoundsDTO?

    public enum CodingKeys: String, CodingKey {
        case features
        case openingHoursVersion = "opening_hours_version"
        case openingClockMinute = "opening_clock_minute"
        case featureCount = "feature_count"
        case sourceCount = "source_count"
        case maxFeatures = "max_features"
        case snappedBounds = "snapped_bounds"
    }
}

public struct MapFeatureDTO: Decodable {
    public enum Kind: String, Decodable {
        case pin
        case cluster
    }

    public let kind: Kind
    public let id: String
    public let lat: Double
    public let lng: Double
    public let count: Int
    public let toilet: ToiletDTO?

    public func toDomain() -> MapFeature? {
        switch kind {
        case .pin:
            guard let toilet else { return nil }
            return .pin(toilet.toDomain())
        case .cluster:
            return .cluster(
                MapCluster(
                    id: id,
                    latitude: lat,
                    longitude: lng,
                    count: max(2, count)
                )
            )
        }
    }
}

public struct MapCluster: Identifiable, Equatable {
    public let id: String
    public let latitude: Double
    public let longitude: Double
    public let count: Int
    /// The layer this cluster summarises (and is drawn for): `.toilet` for the toilet map,
    /// the row category on a places tile, `.changing` for the toilet-row clusters of a
    /// baby-changing tile (the Baby changing layer draws them as its own).
    public var category: PlaceCategory = .toilet

    public var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

public enum MapFeature: Identifiable, Equatable {
    case pin(Toilet)
    case cluster(MapCluster)

    public var id: String {
        switch self {
        case .pin(let toilet): return "pin:\(toilet.id)"
        case .cluster(let cluster): return cluster.id
        }
    }

    public var coordinate: CLLocationCoordinate2D {
        switch self {
        case .pin(let toilet): return toilet.coordinate
        case .cluster(let cluster): return cluster.coordinate
        }
    }

    public var isCluster: Bool {
        if case .cluster = self { return true }
        return false
    }

    /// The layer this feature is drawn for (a pin's `Toilet.drawnCategory`).
    public var category: PlaceCategory {
        switch self {
        case .pin(let toilet): return toilet.drawnCategory
        case .cluster(let cluster): return cluster.category
        }
    }

    /// Diff key of a rendered annotation (`AppleMapViewRepresentable.syncAnnotations`). It
    /// includes the category, so a place drawn by another layer is swapped, not reused.
    public var renderSignature: String {
        switch self {
        case .pin(let toilet):
            return "\(id):\(toilet.latitude):\(toilet.longitude):\(toilet.type.rawValue):\(toilet.venueType?.rawValue ?? ""):\(toilet.drawnCategory.rawValue)"
        case .cluster(let cluster):
            return "\(id):\(cluster.latitude):\(cluster.longitude):\(cluster.count):\(cluster.category.rawValue)"
        }
    }
}

struct MapFeatureFilterRequest {
    let freeOnly: Bool
    let openNowOnly: Bool
    let minRating: Int
    let types: Set<ToiletType>
    /// Empty = no venue filter.
    let venueTypes: Set<VenueType>
    let toiletStyle: ToiletStyle?
    let wheelchairOnly: Bool
    let eurokeyOnly: Bool
    let babyChangingOnly: Bool
    let bidetOnly: Bool
    let sinkOnly: Bool
    let changingPlacesOnly: Bool
    let ostomyFriendlyOnly: Bool
    let sympatheticOnly: Bool
    let clockMinute: Int
}

/// Payload for `POST /rest/v1/toilets/:id/propose-edits`.
/// Fields are only encoded after being explicitly assigned, which lets the client
/// distinguish between "unchanged" and "clear this value to null".
public struct ToiletEditChanges: Encodable {
    private var includedFields: Set<CodingKeys> = []

    public var name: String? { didSet { includedFields.insert(.name) } }
    public var type: ToiletType? { didSet { includedFields.insert(.type) } }
    public var rating: Int? { didSet { includedFields.insert(.rating) } }
    public var note: String? { didSet { includedFields.insert(.note) } }
    public var priceValue: Double? { didSet { includedFields.insert(.priceValue) } }
    public var currencyCode: String? { didSet { includedFields.insert(.currencyCode) } }
    public var openFrom: String? { didSet { includedFields.insert(.openFrom) } }
    public var openTo: String? { didSet { includedFields.insert(.openTo) } }
    public var openFromWeekend: String? { didSet { includedFields.insert(.openFromWeekend) } }
    public var openToWeekend: String? { didSet { includedFields.insert(.openToWeekend) } }
    public var toiletStyle: ToiletStyle? { didSet { includedFields.insert(.toiletStyle) } }
    public var hasBidet: Int? { didSet { includedFields.insert(.hasBidet) } }
    public var hasSink: Int? { didSet { includedFields.insert(.hasSink) } }
    public var wheelchair: Int? { didSet { includedFields.insert(.wheelchair) } }
    public var eurokey: Int? { didSet { includedFields.insert(.eurokey) } }
    public var babyChanging: Int? { didSet { includedFields.insert(.babyChanging) } }
    public var changingPlaces: Int? { didSet { includedFields.insert(.changingPlaces) } }
    public var ostomyFriendly: Int? { didSet { includedFields.insert(.ostomyFriendly) } }
    public var sympathetic: Int? { didSet { includedFields.insert(.sympathetic) } }
    public var venueType: VenueType? { didSet { includedFields.insert(.venueType) } }

    public enum CodingKeys: String, CodingKey {
        case name, type, rating, note
        case priceValue = "price_value"
        case currencyCode = "currency_code"
        case openFrom = "open_from"
        case openTo = "open_to"
        case openFromWeekend = "open_from_weekend"
        case openToWeekend = "open_to_weekend"
        case toiletStyle = "toilet_style"
        case hasBidet = "has_bidet"
        case hasSink = "has_sink"
        case wheelchair, eurokey
        case babyChanging = "baby_changing"
        case changingPlaces = "changing_places"
        case ostomyFriendly = "ostomy_friendly"
        case sympathetic
        case venueType = "venue_type"
    }

    public init() {}

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)

        if includedFields.contains(.name) {
            if let name { try container.encode(name, forKey: .name) } else { try container.encodeNil(forKey: .name) }
        }
        if includedFields.contains(.type) {
            if let type { try container.encode(type, forKey: .type) } else { try container.encodeNil(forKey: .type) }
        }
        if includedFields.contains(.rating) {
            if let rating { try container.encode(rating, forKey: .rating) } else { try container.encodeNil(forKey: .rating) }
        }
        if includedFields.contains(.note) {
            if let note { try container.encode(note, forKey: .note) } else { try container.encodeNil(forKey: .note) }
        }
        if includedFields.contains(.priceValue) {
            if let priceValue { try container.encode(priceValue, forKey: .priceValue) } else { try container.encodeNil(forKey: .priceValue) }
        }
        if includedFields.contains(.currencyCode) {
            if let currencyCode { try container.encode(currencyCode, forKey: .currencyCode) } else { try container.encodeNil(forKey: .currencyCode) }
        }
        if includedFields.contains(.openFrom) {
            if let openFrom { try container.encode(openFrom, forKey: .openFrom) } else { try container.encodeNil(forKey: .openFrom) }
        }
        if includedFields.contains(.openTo) {
            if let openTo { try container.encode(openTo, forKey: .openTo) } else { try container.encodeNil(forKey: .openTo) }
        }
        if includedFields.contains(.openFromWeekend) {
            if let openFromWeekend { try container.encode(openFromWeekend, forKey: .openFromWeekend) } else { try container.encodeNil(forKey: .openFromWeekend) }
        }
        if includedFields.contains(.openToWeekend) {
            if let openToWeekend { try container.encode(openToWeekend, forKey: .openToWeekend) } else { try container.encodeNil(forKey: .openToWeekend) }
        }
        if includedFields.contains(.toiletStyle) {
            if let toiletStyle { try container.encode(toiletStyle, forKey: .toiletStyle) } else { try container.encodeNil(forKey: .toiletStyle) }
        }
        if includedFields.contains(.hasBidet) {
            if let hasBidet { try container.encode(hasBidet, forKey: .hasBidet) } else { try container.encodeNil(forKey: .hasBidet) }
        }
        if includedFields.contains(.hasSink) {
            if let hasSink { try container.encode(hasSink, forKey: .hasSink) } else { try container.encodeNil(forKey: .hasSink) }
        }
        if includedFields.contains(.wheelchair) {
            if let wheelchair { try container.encode(wheelchair, forKey: .wheelchair) } else { try container.encodeNil(forKey: .wheelchair) }
        }
        if includedFields.contains(.eurokey) {
            if let eurokey { try container.encode(eurokey, forKey: .eurokey) } else { try container.encodeNil(forKey: .eurokey) }
        }
        if includedFields.contains(.babyChanging) {
            if let babyChanging { try container.encode(babyChanging, forKey: .babyChanging) } else { try container.encodeNil(forKey: .babyChanging) }
        }
        if includedFields.contains(.changingPlaces) {
            if let changingPlaces { try container.encode(changingPlaces, forKey: .changingPlaces) } else { try container.encodeNil(forKey: .changingPlaces) }
        }
        if includedFields.contains(.ostomyFriendly) {
            if let ostomyFriendly { try container.encode(ostomyFriendly, forKey: .ostomyFriendly) } else { try container.encodeNil(forKey: .ostomyFriendly) }
        }
        if includedFields.contains(.sympathetic) {
            if let sympathetic { try container.encode(sympathetic, forKey: .sympathetic) } else { try container.encodeNil(forKey: .sympathetic) }
        }
        if includedFields.contains(.venueType) {
            if let venueType { try container.encode(venueType, forKey: .venueType) } else { try container.encodeNil(forKey: .venueType) }
        }
    }
}

/// Hashable so the card can push a report of one review (`ToiletCardTask`).
struct ReviewDTO: Codable, Identifiable, Hashable {
    let id: String
    let toiletId: String
    let userId: String
    let userName: String?
    let rating: Int
    let comment: String?
    let createdAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, rating, comment
        case toiletId = "toilet_id"
        case userId = "user_id"
        case userName = "user_name"
        case createdAt = "created_at"
    }
}

struct UserStats: Codable {
    let toilets_added: Int
    let reviews_written: Int
}

struct VerificationStatusDTO: Codable {
    let count: Int
    let verifiedByMe: Bool
    let lastVerifiedAt: Date?
    enum CodingKeys: String, CodingKey {
        case count
        case verifiedByMe = "verified_by_me"
        case lastVerifiedAt = "last_verified_at"
    }
}

// MARK: - My Needs Profile (stored in Keychain — never in UserDefaults)

enum MedicalCondition: String, Codable, CaseIterable, Identifiable {
    case none
    case ibd        // Inflammatory Bowel Disease
    case crohns     // Crohn's Disease
    case colitis    // Ulcerative Colitis
    case ostomy     // Ostomy bag user
    case pregnancy
    case other

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: return String(localized: "needs_condition_none", defaultValue: "None")
        case .ibd: return String(localized: "needs_condition_ibd", defaultValue: "IBD")
        case .crohns: return String(localized: "needs_condition_crohns", defaultValue: "Crohn's Disease")
        case .colitis: return String(localized: "needs_condition_colitis", defaultValue: "Ulcerative Colitis")
        case .ostomy: return String(localized: "needs_condition_ostomy", defaultValue: "Ostomy")
        case .pregnancy: return String(localized: "needs_condition_pregnancy", defaultValue: "Pregnancy")
        case .other: return String(localized: "needs_condition_other", defaultValue: "Other")
        }
    }
}

struct MyNeedsProfile: Codable, Equatable {
    var condition: MedicalCondition = .none
    var needsChangingPlaces: Bool = false
    var needsOstomyFriendly: Bool = false
    var needsSympathetic: Bool = false
    var needsBabyChanging: Bool = false
    var needsWheelchair: Bool = false
    var needsFreeOnly: Bool = false
    var isEnabled: Bool = false  // Master toggle: auto-apply on map
    /// Explicit consent (GDPR art. 9) given in My Needs. Profiles saved by versions up
    /// to 2.4 have none, so they stay unused until the user agrees.
    var consentGiven: Bool = false

    /// Whether the profile may switch map filters on.
    var isActive: Bool { isEnabled && consentGiven }

    init() {}

    // Decoded by hand so profiles saved before a field existed (e.g. consentGiven)
    // still load instead of silently resetting to an empty profile.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        condition = try c.decodeIfPresent(MedicalCondition.self, forKey: .condition) ?? .none
        needsChangingPlaces = try c.decodeIfPresent(Bool.self, forKey: .needsChangingPlaces) ?? false
        needsOstomyFriendly = try c.decodeIfPresent(Bool.self, forKey: .needsOstomyFriendly) ?? false
        needsSympathetic = try c.decodeIfPresent(Bool.self, forKey: .needsSympathetic) ?? false
        needsBabyChanging = try c.decodeIfPresent(Bool.self, forKey: .needsBabyChanging) ?? false
        needsWheelchair = try c.decodeIfPresent(Bool.self, forKey: .needsWheelchair) ?? false
        needsFreeOnly = try c.decodeIfPresent(Bool.self, forKey: .needsFreeOnly) ?? false
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        consentGiven = try c.decodeIfPresent(Bool.self, forKey: .consentGiven) ?? false
    }

    static let keychainKey = "myNeedsProfile"
    /// Health data: kept out of backups restored to another device, never synced.
    private static let accessibility = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    /// Set on the first launch of an install. The Keychain survives deleting the app,
    /// UserDefaults does not, so a missing flag next to a stored profile means reinstall.
    private static let installedKey = "myNeedsStorageInstalled"

    static func load() -> MyNeedsProfile {
        KeychainService.load(MyNeedsProfile.self, forKey: keychainKey) ?? MyNeedsProfile()
    }

    @discardableResult
    func save() -> Bool {
        KeychainService.save(self, forKey: Self.keychainKey, accessibility: Self.accessibility)
    }

    static func delete() {
        KeychainService.delete(key: keychainKey)
    }

    /// Run once at launch, before the profile is first read.
    static func prepareStorage() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: installedKey) else { return }
        defaults.set(true, forKey: installedKey)

        guard let stored = KeychainService.accessibility(forKey: keychainKey) else { return }
        if stored == (accessibility as String) {
            // Saved by this version before the app was deleted: whoever deleted the app
            // expects the health data gone with it.
            delete()
        } else if let profile = KeychainService.load(MyNeedsProfile.self, forKey: keychainKey) {
            // Saved by a version up to 2.4, which allowed backups to other devices:
            // keep it, but device-only from now on.
            profile.save()
        }
    }
}

// MARK: - Auth Models

struct AppSession: Codable {
    let accessToken: String
    let refreshToken: String
    let tokenType: String
    let expiresIn: Int
    var user: AppUser

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case tokenType = "token_type"
        case expiresIn = "expires_in"
        case user
    }
}

struct AppUser: Codable, Identifiable {
    let id: String
    let aud: String?
    let email: String?
    let phone: String?
    let appMetadata: AppMetadata?
    let userMetadata: AppUserMetadata?

    enum CodingKeys: String, CodingKey {
        case id, aud, email, phone
        case appMetadata = "app_metadata"
        case userMetadata = "user_metadata"
    }
}

extension AppUser {
    /// The name this account publishes next to its places and reviews: the one the person
    /// chose, trimmed, or nil. Never the e-mail address (it can be a private relay address)
    /// or the account id: an account without a name stays anonymous.
    var publicDisplayName: String? {
        let name = userMetadata?.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let name, !name.isEmpty else { return nil }
        return name
    }
}

/// Ids that imported places are filed under in `toilets.created_by`: `system` (the OSM and
/// open-data importers), `LOOCATION-SYSTEM` (the first imports) and `SYSTEM-BOT-001` (the
/// per-country OSM scripts), plus the persona accounts those scripts spread a country's
/// imports over (`USER-CZ-001`, `USER-AU-004`, with made-up names). The backend lists the
/// first three in `src/seo/repository.ts`. Also `deleted-user`, the anonymous owner the
/// backend hands the toilets of every deleted account to (`DELETED_USER_ID` in
/// `src/services/deletion.ts`). None of them is a person, and blocking one hides every place
/// it owns (a fifth of a country, for a persona; everything every former user added, for
/// `deleted-user`). Real ids are UUIDs, so nothing a person owns can match.
nonisolated func isSystemAccount(_ id: String) -> Bool {
    let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
    return systemAccountIds.contains(trimmed.lowercased())
        || trimmed.range(of: importerPersonaPattern, options: [.regularExpression, .caseInsensitive]) != nil
}

nonisolated private let systemAccountIds: Set<String> = ["system", "loocation-system", "system-bot-001", "deleted-user"]
nonisolated private let importerPersonaPattern = #"^USER-[A-Z]{2}-[0-9]{3}$"#

/// Whether "Block this user" makes sense for an author id: a person's account, not an
/// importer's and not an empty id (an anonymous record).
nonisolated func canBlockAccount(_ id: String) -> Bool {
    !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSystemAccount(id)
}

struct AppMetadata: Codable {
    let provider: String?
    let providers: [String]?
}

struct AppUserMetadata: Codable {
    let email: String?
    let emailVerified: Bool?
    let name: String?
    let phoneVerified: Bool?
    let sub: String?

    enum CodingKeys: String, CodingKey {
        case email, name, sub
        case emailVerified = "email_verified"
        case phoneVerified = "phone_verified"
    }
}
