import CoreLocation
import SwiftUI

/// Why the Verify button of a toilet's card is on or off (design review N20). It said "Too Far"
/// whenever it was off, including when the phone simply had no location, and said nothing to a
/// guest.
enum VerifyState: Equatable {
    case verified
    /// A guest close enough to verify. The button takes the tap and opens the sign-in sheet,
    /// after which the verification follows (design review V27).
    case signInNeeded
    /// No fix yet, or location is off: the distance cannot be known.
    case locationUnknown
    /// Checked before the account: signing in would not bring the toilet any closer.
    case tooFar
    case ready

    /// How close verifying needs you to be, in metres. The Worker enforces it as well.
    static let range: CLLocationDistance = 100

    init(isVerified: Bool, isSignedIn: Bool, distance: CLLocationDistance?) {
        if isVerified {
            self = .verified
        } else if let distance {
            if distance >= Self.range {
                self = .tooFar
            } else {
                self = isSignedIn ? .ready : .signInNeeded
            }
        } else {
            self = .locationUnknown
        }
    }

    /// The button takes a tap: it verifies, or for a guest opens the sign-in sheet first.
    var isEnabled: Bool { self == .ready || self == .signInNeeded }

    /// The button's word. A guest still sees "Verify": the button is what they would use.
    var title: String {
        switch self {
        case .verified: String(localized: "Verified")
        case .signInNeeded, .ready: String(localized: "Verify")
        case .locationUnknown: String(localized: "verify_location_unknown", defaultValue: "Location Unknown")
        case .tooFar: String(localized: "verify_too_far", defaultValue: "Too Far")
        }
    }

    /// The sentence under the buttons that says what to do about it; nil when nothing is wrong.
    var hint: String? {
        switch self {
        case .verified, .ready:
            nil
        case .signInNeeded:
            String(localized: "verify_login_hint", defaultValue: "Sign in to verify toilets.")
        case .locationUnknown:
            String(
                localized: "verify_location_hint",
                defaultValue: "To verify this toilet, WayLoo needs your location.")
        case .tooFar:
            String(localized: "verify_proximity_hint")
        }
    }
}
