import Combine
import CoreLocation
import Foundation

final class LocationManager: NSObject, ObservableObject {
    /// One manager for the whole app. Every screen used to create its own, and each one
    /// started tracking as soon as it was created — so the detail sheet showed no
    /// distance until its fresh manager got a first fix.
    static let shared = LocationManager()

    @Published var authorizationStatus: CLAuthorizationStatus
    @Published var lastLocation: CLLocation?
    @Published var lastError: Error?

    private let manager: CLLocationManager
    private var isNavigationTracking = false
    private var isInBackground = false
    /// The current configuration's distance filter, which `requestFreshLocation` lifts until a
    /// fix taken after the request arrives.
    private var trackingDistanceFilter: CLLocationDistance = 50
    private var freshFixRequestedAt: Date?
    private let supportsBackgroundLocationUpdates: Bool

    private override init() {
        let manager = CLLocationManager()
        self.manager = manager
        self.authorizationStatus = manager.authorizationStatus
        self.supportsBackgroundLocationUpdates = (Bundle.main.object(
            forInfoDictionaryKey: "UIBackgroundModes"
        ) as? [String])?.contains("location") == true
        super.init()
        manager.delegate = self
        applyStandardTrackingConfiguration()
    }

    var isAuthorized: Bool {
        switch authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            return true
        default:
            return false
        }
    }

    /// Reduced when the person turned Precise Location off for the app.
    var accuracyAuthorization: CLAccuracyAuthorization {
        manager.accuracyAuthorization
    }

    func requestPermission() {
        manager.requestWhenInUseAuthorization()
    }

    /// Navigation keeps getting fixes while the app is in the background, so the Live Activity's
    /// distance stays live and arrival is noticed with the phone locked. When In Use is enough:
    /// updates that began in the foreground go on in the background once
    /// `allowsBackgroundLocationUpdates` is set, with the system's location indicator shown.
    /// False only when the build has no location background mode.
    var tracksNavigationInBackground: Bool {
        isNavigationTracking && manager.allowsBackgroundLocationUpdates
    }

    func requestLocation() {
        if isAuthorized {
            manager.startUpdatingLocation()
        } else if authorizationStatus == .notDetermined {
            requestPermission()
        }
    }

    /// A fix taken now, for Nearest and Navigate. `requestLocation` gives none to a person who
    /// stands still: starting updates that already run delivers nothing, the automatic pause has
    /// stopped them, and the distance filter holds back every fix within 50 m of the last one.
    /// So updates restart, which delivers a new first event, and the filter is off until a fix
    /// taken after this call arrives (the first event can be an old cached one).
    func requestFreshLocation() {
        // The manager's own status: the published one is still the old value while
        // `authorizationUpdates` reports a change.
        let status = manager.authorizationStatus
        guard status == .authorizedAlways || status == .authorizedWhenInUse else {
            requestLocation()
            return
        }
        freshFixRequestedAt = Date()
        applyDistanceFilter()
        // In the background only navigation tracks; `resumeForForeground` starts the rest.
        guard !isInBackground || isNavigationTracking else { return }
        manager.stopUpdatingLocation()
        manager.startUpdatingLocation()
    }

    /// Called when the app moves to the background. Active navigation keeps tracking so
    /// the Live Activity can keep updating the distance (`tracksNavigationInBackground`);
    /// everything else stops.
    func pauseForBackground() {
        isInBackground = true
        guard !isNavigationTracking else { return }
        manager.stopUpdatingLocation()
    }

    func resumeForForeground() {
        isInBackground = false
        if isAuthorized {
            manager.startUpdatingLocation()
        }
    }

    /// When In Use is all navigation asks for. It used to ask for Always right here, so the system
    /// prompt covered the route the moment the walk began, and asked again from the delegate.
    func startNavigationTracking() {
        isNavigationTracking = true
        applyNavigationTrackingConfiguration()

        if isAuthorized {
            manager.startUpdatingLocation()
        } else if authorizationStatus == .notDetermined {
            requestPermission()
        }
    }

    func stopNavigationTracking() {
        isNavigationTracking = false
        manager.allowsBackgroundLocationUpdates = false
        manager.showsBackgroundLocationIndicator = false
        manager.pausesLocationUpdatesAutomatically = true
        applyStandardTrackingConfiguration()

        // Navigation can end while the phone is locked; don't restart plain tracking then.
        if isAuthorized, !isInBackground {
            manager.startUpdatingLocation()
        } else {
            manager.stopUpdatingLocation()
        }
    }

    private func applyDistanceFilter() {
        manager.distanceFilter = freshFixRequestedAt == nil ? trackingDistanceFilter : kCLDistanceFilterNone
    }

    private func applyStandardTrackingConfiguration() {
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        trackingDistanceFilter = 50
        applyDistanceFilter()
        manager.allowsBackgroundLocationUpdates = false
        manager.pausesLocationUpdatesAutomatically = true
        manager.activityType = .other
    }

    /// The walk goes on with the phone locked or in a pocket: background updates are on for its
    /// length only, and the system shows its location indicator meanwhile (with When In Use; it
    /// has no effect with Always). Setting `allowsBackgroundLocationUpdates` without the
    /// background mode in Info.plist is a crash, hence the guard.
    private func applyNavigationTrackingConfiguration() {
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        trackingDistanceFilter = 10
        applyDistanceFilter()
        manager.allowsBackgroundLocationUpdates = supportsBackgroundLocationUpdates
        manager.showsBackgroundLocationIndicator = supportsBackgroundLocationUpdates
        manager.pausesLocationUpdatesAutomatically = false
        manager.activityType = .otherNavigation
    }
}

extension LocationManager: CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        DispatchQueue.main.async {
            self.authorizationStatus = manager.authorizationStatus
            if self.isAuthorized {
                if self.isNavigationTracking {
                    self.applyNavigationTrackingConfiguration()
                } else {
                    self.applyStandardTrackingConfiguration()
                }
                if self.isNavigationTracking || !self.isInBackground {
                    manager.startUpdatingLocation()
                }
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        DispatchQueue.main.async {
            if let requestedAt = self.freshFixRequestedAt, location.timestamp >= requestedAt {
                self.freshFixRequestedAt = nil
                self.applyDistanceFilter()
            }
            self.lastLocation = location
            self.lastError = nil
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        DispatchQueue.main.async {
            self.lastError = error
        }
    }
}
