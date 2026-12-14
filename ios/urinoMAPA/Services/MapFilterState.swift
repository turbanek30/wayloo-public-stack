import Foundation

/// The filter sheet's controls as one value. The map's badge counts what is away from its default,
/// and the Search tab names it above its results and queries again when it changes: both ask the
/// same question, so they read it from here. The clock of "Open Now" is not part of it, so equal
/// states are equal queries.
nonisolated struct MapFilterState: Equatable {
    var freeOnly = false
    var openNowOnly = false
    /// 1 is the stored "no minimum".
    var minimumRating = 1
    /// Every type is "no filter".
    var types = Set(ToiletType.allCases)
    var toiletStyle: ToiletStyle?
    /// Empty is "no filter".
    var venueTypes: Set<VenueType> = []
    var wheelchairOnly = false
    var eurokeyOnly = false
    var babyChangingOnly = false
    var bidetOnly = false
    var sinkOnly = false
    var changingPlacesOnly = false
    var ostomyFriendlyOnly = false
    var sympatheticOnly = false

    /// A list of kinds names its rows up to this many; a longer one is named by its title, because
    /// the line above the results is a reminder, not the list.
    private static let namedKindsLimit = 2

    /// One short name for each control of the sheet that is away from its default, in the sheet's
    /// order. The type list and the place list count once each, however many rows they hold.
    var labels: [String] {
        var labels: [String] = []
        if freeOnly {
            labels.append(String(localized: "label_free", defaultValue: "Free"))
        }
        if openNowOnly {
            labels.append(String(localized: "filter_open_now", defaultValue: "Open Now"))
        }
        if minimumRating > 1 {
            labels.append(String(localized: "search_filter_rating", defaultValue: "Rating \(minimumRating)+"))
        }
        if types.count < ToiletType.allCases.count {
            labels.append(Self.name(
                ToiletType.allCases.filter(types.contains).map(\.label),
                title: String(localized: "filter_kind_section", defaultValue: "Kind of Place")))
        }
        if let toiletStyle {
            labels.append(toiletStyle.label)
        }
        if !venueTypes.isEmpty {
            labels.append(Self.name(
                VenueType.allCases.filter(venueTypes.contains).map(\.label),
                title: String(localized: "venue_section", defaultValue: "Special Places")))
        }
        if wheelchairOnly { labels.append(String(localized: "access_wheelchair")) }
        if eurokeyOnly { labels.append(String(localized: "access_eurokey")) }
        if babyChangingOnly { labels.append(String(localized: "access_baby")) }
        if bidetOnly { labels.append(String(localized: "amenity_bidet")) }
        if sinkOnly { labels.append(String(localized: "amenity_sink")) }
        if changingPlacesOnly {
            labels.append(String(localized: "changing_places", defaultValue: "Changing Places"))
        }
        if ostomyFriendlyOnly {
            labels.append(String(localized: "ostomy_friendly", defaultValue: "Ostomy-Friendly"))
        }
        if sympatheticOnly {
            labels.append(String(localized: "no_purchase_needed", defaultValue: "No Purchase Needed"))
        }
        return labels
    }

    /// Nothing is filtered: what "Reset Filters" leaves.
    var isDefault: Bool { labels.isEmpty }

    private static func name(_ kinds: [String], title: String) -> String {
        (1...namedKindsLimit).contains(kinds.count) ? kinds.joined(separator: ", ") : title
    }
}

extension DataStore {
    /// The map's filters as they are now (see `MapFilterState`).
    var filterState: MapFilterState {
        MapFilterState(
            freeOnly: filterIsFreeOnly,
            openNowOnly: filterOpenNowOnly,
            minimumRating: filterMinimumRating,
            types: filterSelectedTypes,
            toiletStyle: filterToiletStyle,
            venueTypes: filterVenueTypes,
            wheelchairOnly: filterWheelchairOnly,
            eurokeyOnly: filterEurokeyOnly,
            babyChangingOnly: filterBabyChangingOnly,
            bidetOnly: filterBidetOnly,
            sinkOnly: filterSinkOnly,
            changingPlacesOnly: filterChangingPlacesOnly,
            ostomyFriendlyOnly: filterOstomyFriendlyOnly,
            sympatheticOnly: filterSympatheticOnly)
    }
}
