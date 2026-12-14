import Foundation

/// The one "Place" picker of the Add and Edit forms (design review S45). A toilet has two fields
/// that both answer "where is it": `type` (café, mall, hotel…) and `venue_type` (library, park,
/// highway rest area). The forms used to show two pickers with overlapping answers.
///
/// A venue wins over the type on the map pin and in the lists (`Toilet.symbolName`), so a toilet
/// with a venue shows as that venue here, and picking a type clears the venue. The wire fields
/// stay as they are.
enum PlaceChoice: Hashable, Identifiable {
    case type(ToiletType)
    case venue(VenueType)

    var id: String {
        switch self {
        case .type(let type): "type.\(type.rawValue)"
        case .venue(let venue): "venue.\(venue.rawValue)"
        }
    }

    var label: String {
        switch self {
        case .type(let type): type.label
        case .venue(let venue): venue.label
        }
    }

    var symbolName: String {
        switch self {
        case .type(let type): type.symbolName
        case .venue(let venue): venue.symbolName
        }
    }

    /// Types, then venues, with "Other" last so it stays the catch-all at the bottom.
    static let all: [PlaceChoice] =
        ToiletType.allCases.filter { $0 != .other }.map(PlaceChoice.type)
        + VenueType.allCases.map(PlaceChoice.venue)
        + [.type(.other)]

    static func current(type: ToiletType, venue: VenueType?) -> PlaceChoice {
        venue.map(PlaceChoice.venue) ?? .type(type)
    }

    /// The `type` and `venue_type` a choice stands for. A venue leaves the type alone when the
    /// toilet already had one, and sets "public" when it had none: a library or a park is not a café.
    static func applying(
        _ choice: PlaceChoice, type: ToiletType, venue: VenueType?
    ) -> (type: ToiletType, venue: VenueType?) {
        switch choice {
        case .type(let newType): (newType, nil)
        case .venue(let newVenue): (venue == nil ? .public : type, newVenue)
        }
    }
}
