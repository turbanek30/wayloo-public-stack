import MapKit
import SwiftUI
import UIKit

struct AddToiletView: View {
    @Binding var input: NewToiletInput
    /// Saves the toilet and says what came of it. The tab acts on a published toilet (it shows it
    /// on the map and resets the draft); the form itself shows the other two.
    var onSave: (CLLocationCoordinate2D) async -> AddOutcome
    private let initialRegion: MKCoordinateRegion?

    @ObservedObject private var locationManager = LocationManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// "Use My Location" waits here for the permission prompt or the first fix, and says why
    /// when location is off (design review V31).
    @StateObject private var locationGate = LocationGate()
    @State private var searchText: String = ""
    @State private var searchResults: [MKMapItem] = []
    @State private var isSearching = false
    /// Why there is nothing to pick: no match, or the search itself failed. Never silent (S48).
    @State private var searchMessage: String?
    @State private var mapCenterOn: CLLocationCoordinate2D?
    @State private var visibleRegion: MKCoordinateRegion?
    @State private var isSaving: Bool = false
    /// The short address of the chosen point, once Apple Maps has answered.
    @State private var address: String?
    /// What the last save came to, when the person has to hear it on this screen.
    @State private var status: Status?
    @State private var confirmingDiscard = false

    /// A save that did not end on the map (design review V28). Both stay until dismissed or
    /// until the person leaves the tab.
    private enum Status: Equatable {
        case pendingReview
        case failed(String)

        var message: String {
            switch self {
            case .pendingReview:
                String(
                    localized: "add_status_pending",
                    defaultValue: "Sent for review. It appears on the map once approved.")
            case .failed(let message):
                message
            }
        }
    }

    private struct CoordinateKey: Equatable {
        let latitude: Double
        let longitude: Double
    }

    /// The chosen point at about a metre's resolution, to restart the address lookup only for a
    /// point that moved.
    private var coordinateKey: CoordinateKey? {
        input.coordinate.map {
            CoordinateKey(latitude: ($0.latitude * 100_000).rounded(), longitude: ($0.longitude * 100_000).rounded())
        }
    }

    private var saveRequirements: [RequirementChecklist.Item] {
        [
            .init(
                label: String(localized: "save_requirement_location", defaultValue: "Pick a location on the map"),
                isMet: input.coordinate != nil),
            .init(
                label: String(localized: "save_requirement_title", defaultValue: "Enter a name"),
                isMet: !input.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty),
        ]
    }

    private var saveRequirementsTitle: String {
        String(localized: "save_requirements_title", defaultValue: "To save:")
    }

    private var canSave: Bool { saveRequirements.allSatisfy(\.isMet) }

    init(
        input: Binding<NewToiletInput>, initialRegion: MKCoordinateRegion? = nil,
        onSave: @escaping (CLLocationCoordinate2D) async -> AddOutcome
    ) {
        self._input = input
        self.initialRegion = initialRegion
        self.onSave = onSave
    }

    var body: some View {
        Form {
            locationSection
            ToiletFormSections(input: $input)
        }
        .disabled(isSaving)
        // Over the form wherever it is scrolled to: Save is in the bar, so the person may be
        // at the bottom of a long form when the answer comes.
        .safeAreaInset(edge: .bottom) {
            statusBanner
                .animation(reduceMotion ? Motion.quickFade : Motion.softSpring, value: status)
        }
        .navigationTitle(String(localized: "add_toilet_title", defaultValue: "Add Toilet"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // The tab is a place, not a dialog, so it has no Cancel: the old one only switched to
            // the map and kept the draft. What it can do is start over (design review S9).
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(role: .destructive) {
                        confirmingDiscard = true
                    } label: {
                        Label(
                            String(localized: "discard_draft_action", defaultValue: "Discard Draft"),
                            systemImage: "trash")
                    }
                    .disabled(!input.hasDraft)
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel(String(localized: "action_more"))
                .disabled(isSaving)
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(role: .confirm) {
                    save()
                } label: {
                    if isSaving {
                        InlineSpinner()
                    } else {
                        Label(String(localized: "Save"), systemImage: "checkmark")
                    }
                }
                .disabled(!canSave || isSaving)
                .accessibilityHint(
                    RequirementChecklist.accessibilitySummary(title: saveRequirementsTitle, items: saveRequirements) ?? "")
                .tint(AppTheme.brandFill)
            }
        }
        .confirmationDialog(
            String(localized: "discard_draft_title", defaultValue: "Discard Draft?"),
            isPresented: $confirmingDiscard,
            titleVisibility: .visible
        ) {
            Button(String(localized: "discard_draft_action", defaultValue: "Discard Draft"), role: .destructive) {
                discardDraft()
            }
            Button(String(localized: "discard_changes_keep", defaultValue: "Keep Editing"), role: .cancel) {}
        } message: {
            Text(String(localized: "discard_draft_message", defaultValue: "Everything you filled in is deleted."))
        }
        .locationGateAlert(locationGate)
        .onChange(of: status) { _, status in
            // A banner is not announced by itself.
            if let status { VoiceOverAnnouncement.post(status.message, urgent: true) }
        }
        // Felt as the banner appears (design review P4). A published toilet is felt on the map,
        // where it is shown.
        .sensoryFeedback(trigger: status) { _, new in
            switch new {
            case .pendingReview: .success
            case .failed: .error
            case nil: nil
            }
        }
        .onAppear {
            if let coordinate = input.coordinate {
                mapCenterOn = coordinate
            } else if let initialRegion {
                mapCenterOn = initialRegion.center
            }
            // Request location so map centers on user
            switch locationManager.authorizationStatus {
            case .authorizedAlways, .authorizedWhenInUse:
                locationManager.requestLocation()
            case .notDetermined:
                locationManager.requestPermission()
            default: break
            }
        }
        // A result from before the person left is not news when they come back.
        .onDisappear { status = nil }
    }

    private func save() {
        guard !isSaving, let coordinate = input.coordinate else { return }
        isSaving = true
        status = nil
        Task {
            defer { isSaving = false }
            switch await onSave(coordinate) {
            case .published:
                break  // The map shows the new toilet.
            case .pendingReview:
                status = .pendingReview
            case .failed(let message):
                status = .failed(message)
            }
        }
    }

    private func discardDraft() {
        input = NewToiletInput()
        searchText = ""
        searchResults = []
        searchMessage = nil
        address = nil
        status = nil
    }

    @ViewBuilder
    private var statusBanner: some View {
        if let status {
            AdaptiveStack(spacing: 12) {
                Label {
                    Text(status.message)
                        .font(AppTheme.subheadlineFont)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: status == .pendingReview ? "clock" : "exclamationmark.triangle.fill")
                        .foregroundStyle(status == .pendingReview ? Color.secondary : AppTheme.warningText)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 4) {
                    if case .failed = status {
                        Button(String(localized: "add_retry", defaultValue: "Try Again")) { save() }
                            .font(AppTheme.subheadlineFont.weight(.bold))
                            .foregroundStyle(AppTheme.brandText)
                            .frame(minHeight: 44)
                    }
                    Button {
                        self.status = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.bold())
                            .foregroundStyle(Color.secondary)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .accessibilityLabel(String(localized: "action_close", defaultValue: "Close"))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))
            .padding(.horizontal)
            .padding(.bottom, 8)
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
            .accessibilityElement(children: .contain)
        }
    }

    @ViewBuilder
    private var locationSection: some View {
        Section {
            searchBar
            useLocationButton
            mapView
            locationInfo
        } header: {
            Text(String(localized: "add_pick_location", defaultValue: "Pick Location"))
        } footer: {
            // Under the map, the first thing in view: what still keeps Save grey (S31).
            if !canSave {
                RequirementChecklist(title: saveRequirementsTitle, items: saveRequirements)
            }
        }
    }

    @ViewBuilder
    private var searchBar: some View {
        VStack(spacing: 8) {
            HStack {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(
                    String(localized: "add_search_placeholder", defaultValue: "Search for a restaurant, mall…"), text: $searchText
                )
                .submitLabel(.search)
                .onSubmit {
                    performSearch()
                }
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                        searchResults = []
                        searchMessage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            // Color.secondary: the hierarchical .secondary in a Button takes the tint.
                            .foregroundStyle(Color.secondary)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                    }
                    // Borderless, or the Form row turns the whole search bar into this button.
                    .buttonStyle(.borderless)
                    .accessibilityLabel(String(localized: "a11y_clear_search", defaultValue: "Clear Search"))
                }
            }
            .padding(.horizontal, 10)
            // The clear button's 44 pt target; about what 10 pt of padding gave the field alone.
            .frame(minHeight: 44)
            // systemGray6 is the form row's own color in dark mode, which left the field with no edge.
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(.separator), lineWidth: 1))

            if isSearching {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(String(localized: "add_search_searching", defaultValue: "Searching…"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                // One element: "Searching…" is announced, the spinner alone would be a silent stop.
                .accessibilityElement(children: .combine)
                .transition(.opacity)
            } else if let searchMessage {
                Text(searchMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }

            if !searchResults.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(searchResults, id: \.self) { item in
                            Button {
                                selectSearchItem(item)
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(item.name ?? String(localized: "label_unknown", defaultValue: "Unknown"))
                                        .font(.subheadline)
                                        .fontWeight(.medium)
                                    // The address tells two branches of one chain apart; the
                                    // category's raw identifier ("MKPointOfInterestCategory…") did not.
                                    if let address = item.address?.shortAddress {
                                        Text(address)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(AppTheme.accent.opacity(0.1))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(AppTheme.accent.opacity(0.3), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.bottom, 4)
        // What the search answers comes in place, and the row grows to it, instead of jumping
        // (design review P19).
        .animation(reveal, value: isSearching)
        .animation(reveal, value: searchMessage)
    }

    /// A row or a line appearing in the form: a short settle, a fade under Reduce Motion.
    private var reveal: Animation { Motion.respecting(reduceMotion, Motion.reveal) }

    /// Whoever adds a toilet is usually standing at it, and had to hit their own blue dot on a
    /// 220-pt map with a fingertip. This puts the pin there in one tap, and is the way in for
    /// people who cannot tap the map at all (design review V31).
    private var useLocationButton: some View {
        Button {
            // A second tap while waiting must not restart the wait.
            guard locationGate.waiting != .myLocation else { return }
            locationGate.perform(.myLocation) { location in
                useLocation(location.coordinate)
            }
        } label: {
            if locationGate.waiting == .myLocation {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(String(localized: "location_waiting", defaultValue: "Waiting for location…"))
                }
            } else {
                Label(
                    String(localized: "add_use_my_location", defaultValue: "Use My Location"),
                    // Slashed when only Settings can turn location on, as on the map.
                    systemImage: locationManager.isBlocked ? "location.slash.fill" : "location.fill")
            }
        }
    }

    private func useLocation(_ coordinate: CLLocationCoordinate2D) {
        withAnimation(reveal) {
            input.coordinate = coordinate
            mapCenterOn = coordinate
        }
    }

    @ViewBuilder
    private var mapView: some View {
        AppleLocationPickerMap(
            selectedCoordinate: $input.coordinate.animation(reveal),
            visibleRegion: $visibleRegion,
            centerOn: mapCenterOn
        )
        .frame(height: 220)
        // The pin landing is felt, however it was placed: a tap, Use My Location or a search
        // result (design review P20). Not when the draft is cleared, and not for a draft restored
        // as the tab opens, which changes nothing.
        .sensoryFeedback(trigger: coordinateKey) { _, new in new == nil ? nil : .impact(weight: .light) }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        // At the top, so it never covers the Apple Maps logo or the Legal link at the bottom
        // (design review N11), and gone once there is a pin to look at.
        .overlay(alignment: .top) {
            if input.coordinate == nil {
                Text(String(localized: "add_map_hint", defaultValue: "Tap the map to mark the toilet"))
                    .font(.footnote)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 12)
                    .glassEffect(.regular, in: .capsule)
                    .padding(8)
                    // The map is a fixed 220 pt tall: at accessibility sizes the hint would cover it,
                    // and it must never swallow the tap that drops the pin.
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(Motion.quickFade, value: input.coordinate == nil)
    }

    /// Where the chosen point is, in words. Raw coordinates said nothing about whether it was the
    /// right building (design review V31); until Apple Maps answers, or when it has no address
    /// there, the row still says a location is set.
    @ViewBuilder
    private var locationInfo: some View {
        if input.coordinate != nil {
            Label(
                address ?? String(localized: "add_location_selected", defaultValue: "Location Selected"),
                systemImage: "mappin.and.ellipse"
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
            // The street replaces "Location Selected" in a fade when Apple Maps answers (design review P19).
            .contentTransition(.opacity)
            .animation(reveal, value: address)
            .task(id: coordinateKey) {
                guard let coordinate = input.coordinate else { return }
                await loadAddress(for: coordinate)
            }
        }
    }

    private func loadAddress(for coordinate: CLLocationCoordinate2D) async {
        address = nil
        // Several taps in a row would each ask Apple Maps; the point the finger stays on does.
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }
        let found = await ShortAddress.lookup(coordinate)
        guard !Task.isCancelled else { return }
        address = found
        if let found {
            VoiceOverAnnouncement.post(
                "\(String(localized: "add_location_selected", defaultValue: "Location Selected")). \(found)")
        }
    }

    private func performSearch() {
        guard !searchText.isEmpty else { return }
        isSearching = true
        searchMessage = nil
        searchResults = []
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = searchText
        request.region =
            visibleRegion
            ?? MKCoordinateRegion(
                center: input.coordinate
                    ?? CLLocationCoordinate2D(latitude: 50.088, longitude: 14.42),
                span: MKCoordinateSpan(latitudeDelta: 0.1, longitudeDelta: 0.1)
            )

        MKLocalSearch(request: request).start { response, error in
            isSearching = false
            guard let response else {
                searchMessage = String(localized: "add_search_error", defaultValue: "Search didn't work. Check your connection and try again.")
                return
            }
            withAnimation(reveal) {
                searchResults = response.mapItems
            }
            if response.mapItems.isEmpty {
                searchMessage = String(localized: "add_search_empty", defaultValue: "Nothing found. Try another name.")
            }
        }
    }

    private func selectSearchItem(_ item: MKMapItem) {
        let coordinate = item.location.coordinate
        withAnimation(reveal) {
            input.coordinate = coordinate
            if let name = item.name {
                input.title = name
            }
            if let category = item.pointOfInterestCategory {
                input.type = mapCategoryToType(category)
                input.venueType = mapCategoryToVenue(category)
            }
            mapCenterOn = coordinate
            searchResults = []
            searchMessage = nil
            searchText = ""
        }
    }

    private func mapCategoryToVenue(_ category: MKPointOfInterestCategory) -> VenueType? {
        switch category {
        case .library: return .library
        case .park, .nationalPark: return .park
        default: return nil
        }
    }

    private func mapCategoryToType(_ category: MKPointOfInterestCategory) -> ToiletType {
        switch category {
        case .restaurant, .foodMarket: return .restaurant
        case .cafe: return .cafe
        case .bakery, .brewery: return .cafe
        case .hotel, .campground: return .hotel
        case .parking: return .parking
        case .gasStation: return .other
        case .laundry: return .other
        case .postOffice, .library: return .public
        case .publicTransport: return .public
        case .store, .pharmacy: return .mall
        default: return .public
        }
    }

}

// MARK: - Location Picker Maps

private final class SelectedLocationAnnotation: NSObject, MKAnnotation {
    @objc dynamic var coordinate: CLLocationCoordinate2D
    /// Placed by the person just now, so MapKit drops the marker in with a small spring.
    var dropsIn = false

    init(coordinate: CLLocationCoordinate2D) {
        self.coordinate = coordinate
        super.init()
    }
}

private struct AppleLocationPickerMap: UIViewRepresentable {
    @Binding var selectedCoordinate: CLLocationCoordinate2D?
    @Binding var visibleRegion: MKCoordinateRegion?
    var centerOn: CLLocationCoordinate2D?

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView(frame: .zero)
        mapView.delegate = context.coordinator
        mapView.showsUserLocation = true
        mapView.isPitchEnabled = false

        let tap = UITapGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        for recognizer in mapView.gestureRecognizers ?? [] where recognizer is UITapGestureRecognizer {
            tap.require(toFail: recognizer)
        }
        mapView.addGestureRecognizer(tap)
        return mapView
    }

    func updateUIView(_ uiView: MKMapView, context: Context) {
        context.coordinator.parent = self

        if let coord = centerOn {
            let last = context.coordinator.lastCenterOn
            let changed = last.map {
                abs($0.latitude - coord.latitude) > 0.00001
                    || abs($0.longitude - coord.longitude) > 0.00001
            } ?? true
            if changed {
                // The first one places the map as it opens; a later one (Use My Location, a search
                // result) glides there, or cuts under Reduce Motion.
                let animated = context.coordinator.lastCenterOn != nil && !UIAccessibility.isReduceMotionEnabled
                context.coordinator.lastCenterOn = coord
                context.coordinator.stopFollowing = true
                let region = MKCoordinateRegion(
                    center: coord,
                    latitudinalMeters: 900,
                    longitudinalMeters: 900
                )
                uiView.setRegion(region, animated: animated)
            }
        }

        let sel = selectedCoordinate
        let lastSel = context.coordinator.lastSelectedCoordinate
        let selChanged: Bool
        if let sel, let lastSel {
            selChanged = abs(sel.latitude - lastSel.latitude) > 0.000001
                || abs(sel.longitude - lastSel.longitude) > 0.000001
        } else {
            selChanged = (sel == nil) != (lastSel == nil)
        }

        if selChanged {
            context.coordinator.lastSelectedCoordinate = sel
            context.coordinator.syncSelection(on: uiView, coordinate: sel)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: AppleLocationPickerMap
        var lastCenterOn: CLLocationCoordinate2D?
        var lastSelectedCoordinate: CLLocationCoordinate2D?
        /// Set once the person has placed the camera or the pin: the first fix of their location
        /// must not pull the map back to them afterwards (design review P20).
        var stopFollowing = false
        var hasCenteredOnUser = false
        private var selectedAnnotation: SelectedLocationAnnotation?
        /// The first selection is the draft as the tab opens: it is already there, so it does not drop.
        private var hasSyncedSelection = false

        init(_ parent: AppleLocationPickerMap) {
            self.parent = parent
        }

        @objc func handleTap(_ sender: UITapGestureRecognizer) {
            guard let mapView = sender.view as? MKMapView else { return }
            let coordinate = mapView.convert(sender.location(in: mapView), toCoordinateFrom: mapView)
            stopFollowing = true
            parent.selectedCoordinate = coordinate
        }

        /// One pin for the whole session (design review P20). It drops in with MapKit's own marker
        /// animation when first placed, and a new point moves it there on a short spring with no
        /// bounce, instead of a pin vanishing and another appearing in the same frame. Under Reduce
        /// Motion it is simply where it was put.
        func syncSelection(on mapView: MKMapView, coordinate: CLLocationCoordinate2D?) {
            defer { hasSyncedSelection = true }
            guard let coordinate else {
                if let annotation = selectedAnnotation {
                    mapView.removeAnnotation(annotation)
                    selectedAnnotation = nil
                }
                return
            }
            if let annotation = selectedAnnotation {
                if UIAccessibility.isReduceMotionEnabled {
                    annotation.coordinate = coordinate
                } else {
                    UIView.animate(springDuration: 0.3, bounce: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                        annotation.coordinate = coordinate
                    }
                }
                return
            }
            let annotation = SelectedLocationAnnotation(coordinate: coordinate)
            annotation.dropsIn = hasSyncedSelection && !UIAccessibility.isReduceMotionEnabled
            selectedAnnotation = annotation
            mapView.addAnnotation(annotation)
        }

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            // A pan or a pinch: the person is choosing where to look.
            if Self.isUserGesturing(on: mapView) { stopFollowing = true }
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            parent.visibleRegion = mapView.region
        }

        /// Whether one of the map's own pan, pinch or rotate recognizers is moving it.
        private static func isUserGesturing(on mapView: MKMapView) -> Bool {
            func isMoving(_ view: UIView, depth: Int) -> Bool {
                if view.gestureRecognizers?.contains(where: {
                    ($0 is UIPanGestureRecognizer || $0 is UIPinchGestureRecognizer || $0 is UIRotationGestureRecognizer)
                        && ($0.state == .began || $0.state == .changed)
                }) == true {
                    return true
                }
                return depth > 0 && view.subviews.contains { isMoving($0, depth: depth - 1) }
            }
            return isMoving(mapView, depth: 2)
        }

        func mapView(_ mapView: MKMapView, didUpdate userLocation: MKUserLocation) {
            guard !hasCenteredOnUser, !stopFollowing, let location = userLocation.location,
                  location.horizontalAccuracy > 0 else { return }
            hasCenteredOnUser = true
            let region = MKCoordinateRegion(
                center: location.coordinate,
                latitudinalMeters: 900,
                longitudinalMeters: 900
            )
            mapView.setRegion(region, animated: !UIAccessibility.isReduceMotionEnabled)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is MKUserLocation { return nil }

            let identifier = "selected-location"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: identifier)
                as? MKMarkerAnnotationView ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: identifier)
            view.annotation = annotation
            view.markerTintColor = .systemTeal
            view.glyphImage = UIImage(systemName: "mappin.circle.fill")
            view.displayPriority = .required
            view.animatesWhenAdded = (annotation as? SelectedLocationAnnotation)?.dropsIn ?? false
            return view
        }
    }
}

#Preview {
    NavigationStack {
        AddToiletView(input: .constant(NewToiletInput())) { _ in .pendingReview }
    }
}
