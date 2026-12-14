import CoreLocation
import MapKit

/// The street address of a point, for text that says where something is (design review V31):
/// "Vinohradská 12" tells a person whether the pin is on the right building, and "Lat 50.0880 ·
/// Lon 14.4200" did not.
enum ShortAddress {
    /// Nil when Apple Maps has no address there (open water, no network) or the lookup failed.
    /// Callers fall back to words, not coordinates.
    static func lookup(_ coordinate: CLLocationCoordinate2D) async -> String? {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard let request = MKReverseGeocodingRequest(location: location),
              let mapItems = try? await request.mapItems
        else { return nil }
        return mapItems.first?.address?.shortAddress
    }
}
