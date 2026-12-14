import CoreLocation
import MapKit
import SwiftUI
import UIKit

extension View {
    /// The alert of a `LocationGate`: why location is off, with a button into Settings, or
    /// that no fix arrived. A navigation target can offer Apple Maps as the way around it
    /// (`openInMaps`). Attach it to the view that owns the gate: an alert on the map is not
    /// shown over a sheet that is open, so each sheet carries its own. A view that cannot
    /// present right now passes `isActive: false`, and a notice raised meanwhile waits for it
    /// (or for another view showing the same gate).
    func locationGateAlert(
        _ gate: LocationGate, isActive: Bool = true, openInMaps: (() -> Void)? = nil
    ) -> some View {
        modifier(LocationGateAlert(gate: gate, isActive: isActive, openInMaps: openInMaps))
    }
}

private struct LocationGateAlert: ViewModifier {
    @ObservedObject var gate: LocationGate
    let isActive: Bool
    let openInMaps: (() -> Void)?
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content.alert(title, isPresented: Binding(
            get: { isActive && gate.isShowingNotice },
            set: { gate.isShowingNotice = $0 }
        )) {
            switch gate.notice {
            case .settings(let purpose):
                Button(String(localized: "location_open_settings", defaultValue: "Open Settings")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                if purpose == .navigate, let openInMaps {
                    Button(String(localized: "location_open_in_maps", defaultValue: "Open in Maps"), action: openInMaps)
                }
                Button(String(localized: "action_cancel", defaultValue: "Cancel"), role: .cancel) {}
            case .noFix:
                Button("OK", role: .cancel) {}
            }
        } message: {
            Text(message)
        }
    }

    private var title: String {
        switch gate.notice {
        case .settings:
            String(localized: "location_off_title", defaultValue: "Location Is Off")
        case .noFix:
            String(localized: "location_nofix_title", defaultValue: "Can't Find Your Location")
        }
    }

    private var message: String {
        switch gate.notice {
        case .settings(.nearest):
            String(
                localized: "location_off_nearest",
                defaultValue: "Turn on location and we'll find the nearest toilet.")
        case .settings(.myLocation):
            String(
                localized: "location_off_my_location",
                defaultValue: "Turn on location to see where you are on the map.")
        case .settings(.navigate):
            String(
                localized: "location_off_navigate",
                defaultValue: "Turn on location and we'll show you the way there.")
        case .noFix:
            String(
                localized: "location_nofix_message",
                defaultValue: "Move to a spot with a clearer view of the sky or check your connection, then try again.")
        }
    }
}

extension MKMapItem {
    /// Apple Maps with walking directions to a point: the way around when WayLoo itself has
    /// no location to start from.
    static func openWalkingDirections(to coordinate: CLLocationCoordinate2D, name: String) {
        let item = MKMapItem(
            location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude), address: nil)
        item.name = name
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
    }
}

/// The Navigate button of a toilet or place card: the teal capsule of the card's button grid.
/// While the permission prompt or the first fix is awaited (`LocationGate.waiting`) it shows
/// progress instead of looking dead.
struct NavigateButtonLabel: View {
    let isWaiting: Bool

    var body: some View {
        Group {
            if isWaiting {
                HStack(spacing: 8) {
                    ProgressView()
                        .tint(.white)
                    Text(String(localized: "location_waiting", defaultValue: "Waiting for location…"))
                }
            } else {
                Label(
                    String(localized: "Navigate"),
                    systemImage: "arrow.triangle.turn.up.right.diamond.fill")
            }
        }
        .font(AppTheme.subheadlineFont.weight(.bold))
        // No line limit or scaling: at accessibility sizes the label wraps in its half-width cell.
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(AppTheme.brandFill)
        .foregroundStyle(.white)
        .clipShape(Capsule())
    }
}
