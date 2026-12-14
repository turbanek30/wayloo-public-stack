import CoreLocation
import MapKit
import SwiftUI

// MARK: - Localized text of the layer fields

extension PlaceExtras {
    /// "Seasonal", "Seasonal (summer)" for the common OSM values, "Seasonal (<raw>)" for any
    /// other. Nil when the place is not seasonal.
    var seasonalLabel: String? {
        let raw = (seasonal ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, raw.lowercased() != "no" else { return nil }
        let season: String?
        switch raw.lowercased() {
        case "yes", "true", "seasonal": season = nil
        case "summer": season = String(localized: "place_season_summer", defaultValue: "summer")
        case "winter": season = String(localized: "place_season_winter", defaultValue: "winter")
        case "spring": season = String(localized: "place_season_spring", defaultValue: "spring")
        case "autumn", "fall": season = String(localized: "place_season_autumn", defaultValue: "autumn")
        default: season = raw
        }
        guard let season else { return String(localized: "place_seasonal", defaultValue: "Seasonal") }
        return String(
            format: String(localized: "place_seasonal_season", defaultValue: "Seasonal (%@)"), season)
    }

    /// Only access that restricts something is worth a row: "customers" and "private" are
    /// translated, anything else is shown as sent. Nil for open access.
    var accessLabel: String? {
        let raw = (access ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch raw.lowercased() {
        case "", "yes", "public", "permissive": return nil
        case "customers": return String(localized: "place_access_customers", defaultValue: "For customers only")
        case "private": return String(localized: "place_access_private", defaultValue: "Private")
        default: return raw
        }
    }

    /// `checked_on` ("YYYY-MM-DD") as a medium date in the user's locale; nil when unparsable.
    func checkedDate(locale: Locale = .current) -> String? {
        guard let checkedOn else { return nil }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: checkedOn) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}

// MARK: - The compact sheet

/// What a tap on a drinking-water or baby-changing pin opens. A toilet row keeps the full
/// `ToiletDetailView`, and this sheet is laid out like it, from the same parts (`CardComponents`):
/// one card with what is known, Navigate and Share as capsules side by side, then the feedback
/// answers where a toilet has its reviews. Everything shown comes from the tile (`GET /places/tile`),
/// so opening it makes no request to the Worker: it does not call `/toilets/:id`, counts towards
/// nothing, and the only calls it ever makes there are the feedback buttons the user taps. The
/// address comes from MapKit's reverse geocoding, as on a toilet's card.
struct PlaceDetailSheet: View {
    @EnvironmentObject private var store: DataStore
    @ObservedObject private var locationManager = LocationManager.shared
    /// Navigate needs a fix, as on a toilet's card.
    @StateObject private var locationGate = LocationGate()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale

    let place: Toilet
    /// What the card needs to show all of itself. `MapCardSheet` fits its first detent to it.
    var onFittingHeightChange: (Fit) -> Void = { _ in }

    struct Fit: Equatable {
        /// The whole sheet: the bar, the content and the bottom safe area.
        var height: CGFloat
        /// The bottom safe area alone, which a `.height` detent does not count.
        var bottomInset: CGFloat
    }

    @State private var address: String?
    @State private var sent: Set<DataStore.PlaceFeedback> = []
    @State private var sending: DataStore.PlaceFeedback?
    /// Why the last feedback did not go through, in an alert on the card (design review V29).
    @State private var feedbackFailure: String?
    /// Played as a button turns into "Thanks!" (design review P4); a failure plays with its alert.
    @State private var feedbackSent: ResultFeedback?
    /// The header is on screen; the bar shows the name only once it is not.
    @State private var isHeadingVisible = true
    @State private var showingAuthSheet = false

    private var layer: PlaceCategory { place.resolvedCategory }
    private var extras: PlaceExtras { place.placeExtras ?? PlaceExtras() }

    private var distance: CLLocationDistance? {
        guard let user = locationManager.lastLocation else { return nil }
        return user.distance(from: CLLocation(latitude: place.latitude, longitude: place.longitude))
    }

    /// The "within 100 m" rule of a toilet's Verify button.
    private var isNearby: Bool {
        guard let distance else { return false }
        return distance < 100
    }

    /// Spelled as on a toilet's card.
    private var distanceLabel: String? {
        distance.map { LocaleFormat.distance($0) }
    }

    /// The toilet card's estimate: ×1.3 for streets that don't run straight, at 80 m/min, nil past an hour.
    private var walkingLabel: String? {
        guard let d = distance else { return nil }
        let minutes = max(1, Int((d * 1.3 / 80).rounded(.up)))
        guard minutes <= 60 else { return nil }
        return String(localized: "walk_minutes", defaultValue: "\(minutes) min walk")
    }

    private var isSignedIn: Bool { store.currentUser != nil }

    private var hasPrice: Bool { place.priceValue != nil || place.rawPrice != nil }

    /// The hours as the toilet card writes them, not the importer's OSM syntax (design review S47).
    private var hoursText: String? {
        guard let raw = place.openingHours?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let text = OpeningHoursFormat.rules(raw, locale: locale)
        return text.isEmpty ? nil : text
    }

    var body: some View {
        ScrollView {
            VStack(spacing: MapCardMetrics.blockSpacing) {
                topCard
                actionButtons
                feedbackSection
            }
            .padding([.horizontal, .bottom])
            .padding(.top, MapCardMetrics.topPadding)
        }
        .cardUnderBar(isHeadingVisible: isHeadingVisible)
        // Fitted to its detent, the card has nothing to scroll and should not bounce.
        .scrollBounceBehavior(.basedOnSize)
        .onScrollGeometryChange(for: Fit?.self) { geometry in
            // The card starts at the top of the sheet (`cardUnderBar`), so the bar adds nothing;
            // `MapCardSheet` waits for the measure to settle before it moves the detent.
            guard geometry.containerSize.height > 0 else { return nil }
            return Fit(
                height: geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom,
                bottomInset: geometry.contentInsets.bottom)
        } action: { _, fit in
            if let fit { onFittingHeightChange(fit) }
        }
        .background(Color(.systemGroupedBackground))
        .cardNavigationTitle(place.displayName, showsInBar: !isHeadingVisible)
        .task { fetchAddress() }
        .locationGateAlert(locationGate) {
            MKMapItem.openWalkingDirections(to: place.coordinate, name: place.displayName)
        }
        .errorAlert(
            title: LocalizedStringResource("place_feedback_error_title", defaultValue: "Feedback Not Sent"),
            message: $feedbackFailure)
        .resultFeedback(feedbackSent)
        .accessibilityIdentifier("place.detail.\(layer.rawValue)")
        // A sheet over the card: signing in leaves this place open, and the buttons turn on.
        .sheet(isPresented: $showingAuthSheet) {
            AuthSheetView(
                mode: .login,
                reason: String(localized: "place_feedback_login", defaultValue: "Sign in to send feedback.")
            ) {
                showingAuthSheet = false
            }
            .environmentObject(store)
        }
    }

    // MARK: Card

    /// The toilet card's top card, row for row: name, address and walk, what it is, price, hours,
    /// tags and note.
    private var topCard: some View {
        StyledCard {
            VStack(alignment: .leading, spacing: 8) {
                titleHeader
                CardAddressRow(address: address, walkingLabel: walkingLabel, distanceLabel: distanceLabel)
                // The layer is the title when the place has no name; otherwise it is this row,
                // where a toilet's card names its kind.
                if !place.name.isEmpty {
                    Label(layer.label, systemImage: layer.symbolName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if hasPrice {
                    CardPriceRow(price: place.price)
                }
                if let hours = hoursText {
                    VStack(alignment: .leading, spacing: 6) {
                        CardHoursHeader(schedule: place.openingSchedule)
                        Text(hours)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                featuresRow
                if !place.displayNote.isEmpty {
                    CardNoteSection(note: place.displayNote)
                }
                if let checked = extras.checkedDate(locale: locale) {
                    Text(String(format: String(localized: "place_last_checked", defaultValue: "Last checked %@"), checked))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if layer == .water {
                    potabilityNotice
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Nobody checks a tap on site: the import keeps only points OSM marks as potable, but a tap
    /// can be off for the season or contaminated. Drawn as the toilet card's filter warning.
    private var potabilityNotice: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(AppTheme.warningText)
                .accessibilityHidden(true)
            Text(String(localized: "place_water_check_potable", defaultValue: "Always check on site that the water is safe to drink."))
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.warningText.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        .padding(.top, 4)
        .accessibilityIdentifier("place.detail.potability")
    }

    /// The toilet card's heading: the name, with the wheelchair glyph on the right.
    private var titleHeader: some View {
        AdaptiveStack(alignment: .firstTextBaseline) {
            Text(place.displayName)
                .font(.title2.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onScrollVisibilityChange { isHeadingVisible = $0 }
            if place.isHandicapped {
                Image(systemName: "figure.roll")
                    .font(.title3)
                    .foregroundStyle(.primary)
                    .accessibilityLabel(String(localized: "a11y_wheelchair", defaultValue: "Wheelchair accessible"))
            }
        }
        .padding(.trailing, MapCardMetrics.closeButtonReserve)
    }

    @ViewBuilder
    private var featuresRow: some View {
        let seasonal = extras.seasonalLabel
        let access = extras.accessLabel
        if seasonal != nil || access != nil || extras.bottleRefill {
            // Wraps onto further lines, as on a toilet's card.
            FlowLayout(spacing: 8, lineSpacing: 8) {
                if extras.bottleRefill {
                    CardFeatureBadge(symbol: "waterbottle", text: String(localized: "place_bottle_refill", defaultValue: "Bottle refill"))
                }
                if let seasonal { CardFeatureBadge(symbol: "calendar", text: seasonal) }
                if let access { CardFeatureBadge(symbol: "lock", text: access) }
            }
        }
    }

    // MARK: Navigate and share

    /// Navigate and Share side by side, the first row of a toilet's button grid.
    private var actionButtons: some View {
        CardButtonGrid {
            navigateButton
            if let url = shareURL {
                ShareLink(item: url, subject: Text(place.displayName), message: Text(shareMessage)) {
                    CardShareButtonLabel()
                }
                .accessibilityIdentifier("place.detail.share")
            }
        }
    }

    /// The same walking navigation as a toilet: `MapScreen` listens for this notification.
    private var navigateButton: some View {
        Button {
            // A second tap while waiting must not restart the wait.
            guard locationGate.waiting != .navigate else { return }
            locationGate.perform(.navigate) { location in
                NotificationCenter.default.post(
                    name: .startInAppNavigation,
                    object: nil,
                    userInfo: ["toilet": place, "origin": location]
                )
                dismiss()
            }
        } label: {
            NavigateButtonLabel(isWaiting: locationGate.waiting == .navigate)
        }
        .accessibilityIdentifier("place.detail.navigate")
    }

    /// The website has pages for toilets only, so a place is shared as an Apple Maps link.
    private var shareURL: URL? {
        var components = URLComponents(string: "https://maps.apple.com/")
        components?.queryItems = [
            URLQueryItem(name: "ll", value: String(format: "%.6f,%.6f", place.latitude, place.longitude)),
            URLQueryItem(name: "q", value: place.displayName),
        ]
        return components?.url
    }

    private var shareMessage: String {
        var msg = place.displayName
        msg += "\nGPS: \(String(format: "%.6f", place.latitude)), \(String(format: "%.6f", place.longitude))"
        if let address {
            msg += "\n\(String(localized: "detail_address_label", defaultValue: "Address")): \(address)"
        }
        return msg
    }

    // MARK: Feedback

    private var feedbackSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "place_feedback_title", defaultValue: "Is it working?"))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 10))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
            layout {
                reportButton(.works, symbol: "checkmark.circle", title: String(localized: "place_feedback_works", defaultValue: "Works"), tint: AppTheme.statusOpen, needsNearby: true)
                reportButton(.closed, symbol: "door.left.hand.closed", title: String(localized: "place_feedback_closed", defaultValue: "Closed"), tint: AppTheme.warningText)
                reportButton(.broken, symbol: "wrench.and.screwdriver", title: String(localized: "place_feedback_broken", defaultValue: "Broken"), tint: AppTheme.errorText)
            }

            if let hint = feedbackHint {
                if isSignedIn {
                    Text(hint)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    // The hint alone left a guest with the rule and no way to meet it (design
                    // review V27). The hint is the way in, so the card keeps to one line for it.
                    Button {
                        showingAuthSheet = true
                    } label: {
                        Text(hint)
                            .font(.footnote.weight(.semibold))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(.borderless)
                    .tint(AppTheme.brandText)
                    .accessibilityIdentifier("place.feedback.signin")
                }
            }
        }
        // Spaced from the buttons as a toilet card's Reviews heading is.
        .padding(.top, 10)
    }

    /// Why a button is off, when it is: the login rule first, then the 100 m rule of "Works".
    private var feedbackHint: String? {
        if !isSignedIn {
            return String(localized: "place_feedback_login", defaultValue: "Sign in to send feedback.")
        }
        if !sent.contains(.works), !isNearby {
            // No fix is not the same as too far (design review N20).
            if locationManager.lastLocation == nil {
                return String(
                    localized: "place_feedback_location",
                    defaultValue: "To confirm that it works, WayLoo needs your location.")
            }
            return String(localized: "place_feedback_far", defaultValue: "To confirm that it works, you need to be within 100 m of it.")
        }
        return nil
    }

    private func send(_ feedback: DataStore.PlaceFeedback) {
        withAnimation(Motion.reveal) { sending = feedback }
        Task {
            let result = await store.sendPlaceFeedback(feedback, placeID: place.id)
            // The spinner, the glyph and the word change in one animation (design review P14).
            withAnimation(Motion.reveal) {
                if result.isDone { sent.insert(feedback) }
                sending = nil
            }
            switch result {
            case .done: feedbackSent = .success
            case .failed(let message): feedbackFailure = message
            }
        }
    }

    /// The three answers are the toilet card's tinted capsule ("Report pin"): the hue on the
    /// glyph and a light wash behind it, the word in the primary color so it stays readable.
    /// One shape and one height for all three; "Works" is only dimmed beyond 100 m.
    private func reportButton(
        _ feedback: DataStore.PlaceFeedback, symbol: String, title: String, tint: Color, needsNearby: Bool = false
    ) -> some View {
        let isSent = sent.contains(feedback)
        let isEnabled = isSignedIn && !isSent && sending == nil && (!needsNearby || isNearby)
        let isLit = isEnabled || isSent
        return Button {
            guard isEnabled else { return }
            send(feedback)
        } label: {
            // The glyph stays under the spinner, so "Thanks!" replaces its symbol instead of a blank.
            Label {
                Text(isSent ? String(localized: "place_feedback_thanks", defaultValue: "Thanks!") : title)
                    .contentTransition(.opacity)
            } icon: {
                Image(systemName: isSent ? "checkmark.circle.fill" : symbol)
                    .foregroundStyle(isLit ? tint : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
                    .opacity(sending == feedback ? 0 : 1)
                    .overlay {
                        if sending == feedback { ProgressView().controlSize(.small) }
                    }
            }
            .font(.subheadline.bold())
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(tint.opacity(isLit ? 0.1 : 0.05))
            .foregroundStyle(isLit ? Color.primary : Color.secondary)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(tint.opacity(isLit ? 0.3 : 0.1), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(title)
        .accessibilityValue(isSent ? String(localized: "place_feedback_thanks", defaultValue: "Thanks!") : "")
        .accessibilityIdentifier("place.feedback.\(feedback.rawValue)")
    }

    // MARK: Address

    private func fetchAddress() {
        let location = CLLocation(latitude: place.latitude, longitude: place.longitude)
        guard let request = MKReverseGeocodingRequest(location: location) else { return }
        Task {
            guard let mapItems = try? await request.mapItems,
                  let shortAddress = mapItems.first?.address?.shortAddress else { return }
            await MainActor.run { address = shortAddress }
        }
    }
}
