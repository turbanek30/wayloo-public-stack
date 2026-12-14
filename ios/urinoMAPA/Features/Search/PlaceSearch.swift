import Combine
import CoreLocation
import MapKit

// Places in the Search tab (design review S50): cities, addresses and points of interest from
// MapKit, next to the toilets the Worker finds. The toilet search itself is unchanged; this only
// answers "where is Brno" so the map can go there.

/// One suggestion under the search field: what MapKit would complete the typing to.
struct PlaceSuggestion: Identifiable, Equatable {
    let id: String
    let title: String
    let subtitle: String
    /// What resolves it to a coordinate. Nil for a suggestion made by a test.
    let completion: MKLocalSearchCompletion?

    init(title: String, subtitle: String, completion: MKLocalSearchCompletion? = nil) {
        self.id = "\(title)\u{1F}\(subtitle)"
        self.title = title
        self.subtitle = subtitle
        self.completion = completion
    }

    /// The most that are listed: the toilets are what the tab is for, and the places only point
    /// the map somewhere.
    static let limit = 4

    /// What is worth a row: no empty title, no row twice (MapKit repeats a place that has two
    /// kinds of result), at most `limit`.
    static func listed(_ suggestions: [PlaceSuggestion]) -> [PlaceSuggestion] {
        var seen = Set<String>()
        let unique = suggestions.filter { suggestion in
            !suggestion.title.trimmingCharacters(in: .whitespaces).isEmpty && seen.insert(suggestion.id).inserted
        }
        return Array(unique.prefix(limit))
    }
}

/// Where the map goes when a place is chosen: the middle of it, and how much of it to show.
struct PlaceFocus: Equatable {
    let name: String
    let coordinate: CLLocationCoordinate2D
    let span: MKCoordinateSpan

    /// A street is a few blocks, a city its centre: a place MapKit reports as huge (a country, a
    /// province) is shown at the size of a big city, because the pins only draw at about this
    /// zoom, and one MapKit reports as a point still shows its surroundings.
    static let minimumSpan: CLLocationDegrees = 0.01
    static let maximumSpan: CLLocationDegrees = 0.08
    /// For a place that came without a usable extent.
    static let defaultSpan: CLLocationDegrees = 0.02

    static func span(for extent: MKCoordinateSpan) -> MKCoordinateSpan {
        func clamped(_ degrees: CLLocationDegrees) -> CLLocationDegrees {
            guard degrees.isFinite, degrees > 0 else { return defaultSpan }
            return min(max(degrees, minimumSpan), maximumSpan)
        }
        return MKCoordinateSpan(
            latitudeDelta: clamped(extent.latitudeDelta), longitudeDelta: clamped(extent.longitudeDelta))
    }

    static func == (lhs: PlaceFocus, rhs: PlaceFocus) -> Bool {
        lhs.name == rhs.name && lhs.coordinate.latitude == rhs.coordinate.latitude
            && lhs.coordinate.longitude == rhs.coordinate.longitude
            && lhs.span.latitudeDelta == rhs.span.latitudeDelta
            && lhs.span.longitudeDelta == rhs.span.longitudeDelta
    }
}

enum PlaceSearchError: Error {
    /// MapKit answered with nothing for the place.
    case notFound
}

/// Completes what is typed into places. Debounced like the toilet search, and quiet: when MapKit
/// has nothing or fails (offline, throttled), there are no suggestions and nothing is said, since
/// the toilet results below are the answer the tab owes.
@MainActor
final class PlaceSearch: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published private(set) var suggestions: [PlaceSuggestion] = []

    private let completer = MKLocalSearchCompleter()
    private var pending: Task<Void, Never>?
    /// What the completer was last asked. A result that arrives after the field was emptied or
    /// changed to something shorter than `minimumLength` must not bring the rows back.
    private var activeQuery = ""

    /// One letter completes to anything.
    static let minimumLength = 2
    static let debounce: Duration = .milliseconds(300)

    override init() {
        super.init()
        completer.delegate = self
        // Cities and addresses, and businesses by name. Not `.query` ("pizza near me"): those
        // complete to a search term, not to a place.
        completer.resultTypes = [.address, .pointOfInterest]
    }

    /// Asks for suggestions for what is typed, once the typing settles. `near` leans the answers
    /// towards where the person is looking, so "Main Street" is the one that is close.
    func update(query: String, near center: CLLocationCoordinate2D?) {
        pending?.cancel()
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= Self.minimumLength else {
            clear()
            return
        }
        pending = Task {
            try? await Task.sleep(for: Self.debounce)
            guard !Task.isCancelled else { return }
            if let center, CLLocationCoordinate2DIsValid(center) {
                completer.region = MKCoordinateRegion(
                    center: center, span: MKCoordinateSpan(latitudeDelta: 4, longitudeDelta: 4))
            }
            activeQuery = trimmed
            completer.queryFragment = trimmed
        }
    }

    func clear() {
        pending?.cancel()
        activeQuery = ""
        completer.cancel()
        if !suggestions.isEmpty { suggestions = [] }
    }

    /// The coordinate and extent of a suggestion.
    func resolve(_ suggestion: PlaceSuggestion) async throws -> PlaceFocus {
        guard let completion = suggestion.completion else { throw PlaceSearchError.notFound }
        let response = try await MKLocalSearch(request: MKLocalSearch.Request(completion: completion)).start()
        guard let item = response.mapItems.first else { throw PlaceSearchError.notFound }
        return PlaceFocus(
            name: suggestion.title,
            coordinate: item.location.coordinate,
            span: PlaceFocus.span(for: response.boundingRegion.span))
    }

    // MARK: - MKLocalSearchCompleterDelegate

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        guard !activeQuery.isEmpty else { return }
        suggestions = PlaceSuggestion.listed(completer.results.map {
            PlaceSuggestion(title: $0.title, subtitle: $0.subtitle, completion: $0)
        })
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        // Quietly: no rows is the whole message.
        suggestions = []
    }
}
