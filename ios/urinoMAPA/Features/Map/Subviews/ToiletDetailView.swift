import Combine
import CoreLocation
import MapKit
import SwiftUI
import TelemetryDeck
import UIKit

struct ToiletDetailView: View {
    @Environment(\.locale) private var openingHoursLocale
    @EnvironmentObject private var store: DataStore
    // Backed by @State so detail opened from a slim map pin can be filled in with
    // full detail (name/note) fetched on appear. The whole view reads `toilet`.
    @State private var toilet: Toilet
    /// The step pushed onto the card (`MapCardSheet`, which sizes the sheet for it).
    @Binding private var task: ToiletCardTask?
    /// The sign-in sheet over the card. Held by the map, with `task`, which has to know whether the
    /// card is holding something typed before it closes it.
    @Binding private var showingAuthSheet: Bool
    /// What a guest tapped to get to the sign-in sheet; it is carried out once they are signed in.
    @State private var pendingGuestAction: GuestAction?
    /// The heading is on screen; the bar shows the name only once it is not.
    @State private var isHeadingVisible = true
    /// Hiding a pin and blocking a user last until Settings undoes them, so both ask first.
    @State private var confirmingHide = false
    @State private var confirmingBlock = false
    /// Kept after the dialog closes, so its title does not change while it animates away.
    @State private var userToBlock: BlockCandidate?
    /// The review the person just reported, which left the list: the line that says so, with Undo.
    @State private var reportedReview: ReportedReviewNotice?
    /// The person's review went in but waits for approval, so it is not listed yet (design review P6).
    @State private var reviewIsPending = false
    /// The success haptic of what the person did on this card, played as the card shows it: their
    /// review in the list, Verified, the reported review gone (design review P4). Failures play
    /// with their alert.
    @State private var successFeedback: ResultFeedback?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Who the block dialog is about: the place's author, or the author of one review.
    private struct BlockCandidate: Identifiable {
        let id: String
        let name: String?
    }

    /// What needs an account on this card (design review V27). A guest who taps one gets the
    /// sign-in sheet, which says what it is for, and then finds the card doing what they asked.
    private enum GuestAction {
        case review
        case verify
        case reportToilet
        case reportReview(ReviewDTO)

        /// The sentence at the top of the sign-in sheet.
        var reason: String {
            switch self {
            case .review:
                String(localized: "auth_gate_review", defaultValue: "Sign in to write a review.")
            case .verify:
                String(localized: "auth_gate_verify", defaultValue: "Sign in to verify this toilet.")
            case .reportToilet:
                String(localized: "auth_gate_report_toilet", defaultValue: "Sign in to report this toilet.")
            case .reportReview:
                String(localized: "auth_gate_report_review", defaultValue: "Sign in to report this review.")
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var address: String? = nil
    /// Reverse geocoding runs once per card, even when a pushed step starts `.task` again.
    @State private var addressLookup = AddressLookup.idle

    private enum AddressLookup { case idle, running, done }
    @State private var reviews: [ReviewDTO] = []
    // A map pin is slim: no name, note, review average or count. Until the full
    // record and reviews arrive, those parts show a placeholder instead of
    // briefly showing "no reviews" and the submitter's rating as the average.
    @State private var isLoadingDetail = true
    @State private var isLoadingReviews = true
    /// The reviews could not be loaded: the heading says so instead of "No reviews yet".
    @State private var reviewsFailed = false
    /// A step pushed on top makes the card disappear and come back, which starts `.task` again.
    @State private var hasLoaded = false
    private let relativeFormatter = RelativeDateTimeFormatter()

    // Verification state
    @ObservedObject private var locationManager = LocationManager.shared
    /// Navigate needs a fix: it waits for one, asks for permission, or says location is off,
    /// instead of closing the card with nothing started.
    @StateObject private var locationGate = LocationGate()
    @State private var verificationCount = 0
    @State private var verifiedByMe = false
    @State private var isVerifying = false
    /// Why the last verification did not go through, in an alert on the card (design review V29).
    @State private var verifyFailure: String?
    @State private var lastVerifiedAt: Date?

    init(toilet: Toilet, task: Binding<ToiletCardTask?>, showingAuthSheet: Binding<Bool>) {
        _toilet = State(initialValue: toilet)
        _task = task
        _showingAuthSheet = showingAuthSheet
    }

    private var verifyState: VerifyState {
        VerifyState(isVerified: verifiedByMe, isSignedIn: store.currentUser != nil, distance: distanceToToilet)
    }

    private var distanceToToilet: CLLocationDistance? {
        guard let userLoc = locationManager.lastLocation else { return nil }
        let toiletLoc = CLLocation(latitude: toilet.latitude, longitude: toilet.longitude)
        return userLoc.distance(from: toiletLoc)
    }

    private var distanceLabel: String? {
        distanceToToilet.map { LocaleFormat.distance($0) }
    }

    /// Walking time from the straight-line distance: ×1.3 for streets that
    /// don't run straight, at 80 m/min. Nil past an hour, where a walking
    /// estimate stops helping and the distance alone says more.
    private var walkingLabel: String? {
        guard let d = distanceToToilet else { return nil }
        let minutes = max(1, Int((d * 1.3 / 80).rounded(.up)))
        guard minutes <= 60 else { return nil }
        return String(localized: "walk_minutes", defaultValue: "\(minutes) min walk")
    }

    private func askToBlock(userId: String, name: String?) {
        userToBlock = BlockCandidate(id: userId, name: name)
        confirmingBlock = true
    }

    private var blockDialogTitle: String {
        if let name = userToBlock?.name, !name.isEmpty {
            return String(localized: "block_user_confirm_title_named", defaultValue: "Block \(name)?")
        }
        return String(localized: "block_user_confirm_title", defaultValue: "Block This User?")
    }

    var body: some View {
        ScrollView {
            VStack(spacing: MapCardMetrics.blockSpacing) {
                topCard
                actionButtons
                reviewsSection
                bottomActions
            }
            .padding([.horizontal, .bottom])
            .padding(.top, MapCardMetrics.topPadding)
        }
        .cardUnderBar(isHeadingVisible: isHeadingVisible)
        // No haptic for the card itself: the pin tap that opened it plays one (design review P15).
        .resultFeedback(successFeedback)
        .task {
            guard !hasLoaded else { return }
            TelemetryDeck.signal(Analytics.toiletDetailOpened)
            // The pin already carries the coordinate and id, so the address, reviews and
            // verification status don't wait for the full record — one round trip, not three.
            let toiletId = toilet.id
            let arrivedWithoutName = toilet.name.isEmpty
            fetchAddress(for: toilet.coordinate)
            // Map pins are slim (no name/note). Pull full detail for this toilet.
            async let fullRecord = store.fullToilet(id: toiletId)
            async let fetchedReviews = store.fetchReviews(toiletId: toiletId)
            async let verificationStatus = store.fetchVerificationStatus(toiletId: toiletId)
            let full = await fullRecord
            withAnimation(.smooth(duration: 0.25)) {
                if let full { toilet = full }
                isLoadingDetail = false
            }
            // The name replaces a "Loading" placeholder that VoiceOver was reading.
            if arrivedWithoutName, full != nil {
                VoiceOverAnnouncement.post(toilet.displayName)
            }
            let fetched = await fetchedReviews
            withAnimation(.smooth(duration: 0.25)) {
                reviewsFailed = fetched == nil
                reviews = (fetched ?? []).filter { !store.isUserBlocked(userId: $0.userId) && !store.isReviewReported($0.id) }
                isLoadingReviews = false
            }
            if let status = await verificationStatus {
                withAnimation(.smooth(duration: 0.25)) {
                    verificationCount = status.count
                    verifiedByMe = status.verifiedByMe
                    lastVerifiedAt = status.lastVerifiedAt
                }
            }
            // A step pushed before all of it arrived cancelled it; coming back loads it again.
            hasLoaded = !Task.isCancelled
        }
        .background(Color(.systemGroupedBackground))
        .locationGateAlert(locationGate) {
            MKMapItem.openWalkingDirections(to: toilet.coordinate, name: toilet.displayName)
        }
        .confirmationDialog(
            String(localized: "hide_toilet_confirm_title", defaultValue: "Hide This Toilet?"),
            isPresented: $confirmingHide,
            titleVisibility: .visible
        ) {
            Button(String(localized: "hide_toilet_confirm_action", defaultValue: "Hide Toilet"), role: .destructive) {
                Task {
                    await store.hide(toilet)
                    dismiss()
                }
            }
            Button(String(localized: "action_cancel", defaultValue: "Cancel"), role: .cancel) {}
        } message: {
            Text(String(
                localized: "hide_toilet_confirm_message",
                defaultValue: "It disappears from your map and search on this iPhone only. You can show it again in Settings."))
        }
        .confirmationDialog(
            blockDialogTitle,
            isPresented: $confirmingBlock,
            titleVisibility: .visible,
            presenting: userToBlock
        ) { candidate in
            Button(String(localized: "block_user_confirm_action", defaultValue: "Block"), role: .destructive) {
                store.blockUser(userId: candidate.id, name: candidate.name)
                reviews.removeAll { $0.userId == candidate.id }
                // Their place is off the map now; nothing is left to look at here.
                if candidate.id == toilet.createdBy { dismiss() }
            }
            Button(String(localized: "action_cancel", defaultValue: "Cancel"), role: .cancel) {}
        } message: { _ in
            Text(String(
                localized: "block_user_confirm_message",
                defaultValue: "Their toilets and reviews are hidden on this iPhone only. You can unblock them in Settings."))
        }
        .cardNavigationTitle(titleText, showsInBar: !isHeadingVisible)
        .errorAlert(
            title: LocalizedStringResource("verify_error_title", defaultValue: "Couldn't Verify Toilet"),
            message: $verifyFailure)
        .navigationDestination(item: $task) { step in
            switch step {
            case .review:
                ReviewSheet(toilet: toilet, onSent: reviewWasSent)
            case .reportToilet:
                // The toilet is hidden once reported, so the card closes with the step, and the
                // map offers Undo (design review S29).
                ReportToiletSheet(toilet: toilet) { dismiss() }
            case .reportReview(let review):
                ReportReviewSheet(review: review) { reviewWasReported(review) }
            case .edit:
                EditToiletView(toilet: toilet)
            }
        }
        // A sheet over the card, not a tab switch under it: signing in keeps this toilet open.
        .sheet(isPresented: $showingAuthSheet, onDismiss: continueAfterSignIn) {
            AuthSheetView(mode: .login, reason: pendingGuestAction?.reason) {
                showingAuthSheet = false
            }
            .environmentObject(store)
        }
    }

    /// Runs `action` for someone who is signed in. A guest gets the sign-in sheet first, and the
    /// action follows when it closes with them signed in.
    private func requireSignIn(for action: GuestAction) {
        if store.currentUser != nil {
            perform(action)
        } else {
            pendingGuestAction = action
            showingAuthSheet = true
        }
    }

    /// The sheet is gone (signed in, closed or swiped down). Only a signed-in person gets what
    /// they asked for; the pending action is dropped either way.
    private func continueAfterSignIn() {
        defer { pendingGuestAction = nil }
        guard store.currentUser != nil, let action = pendingGuestAction else { return }
        perform(action, afterSignIn: true)
    }

    private func perform(_ action: GuestAction, afterSignIn: Bool = false) {
        switch action {
        case .review:
            task = .review
        case .reportToilet:
            task = .reportToilet
        case .reportReview(let review):
            task = .reportReview(review)
        case .verify:
            verify(afterSignIn: afterSignIn)
        }
    }

    private var doesNotMatchFilters: Bool {
        hasActiveFilters && !store.matchesActiveMapFilters(toilet)
    }

    private var hasActiveFilters: Bool {
        store.filterIsFreeOnly || store.filterOpenNowOnly
        || store.filterMinimumRating > 1
        || store.filterSelectedTypes.count < ToiletType.allCases.count
        || store.filterToiletStyle != nil
        || !store.filterVenueTypes.isEmpty
        || store.filterWheelchairOnly || store.filterEurokeyOnly
        || store.filterBabyChangingOnly || store.filterBidetOnly || store.filterSinkOnly
        || store.filterChangingPlacesOnly || store.filterOstomyFriendlyOnly
        || store.filterSympatheticOnly
    }

    // Deliberately an opaque card, not glass: this sits inside a sheet, and the
    // sheet is already Liquid Glass on iOS 26. Glass on glass doesn't read.
    //
    // The card's layout as WayLoo 2.x shipped it: everything about the toilet in one card, then
    // the grid of capsule buttons. The drinking-water and baby-changing cards (`PlaceDetailSheet`)
    // follow it, so all three look alike.
    private var topCard: some View {
        StyledCard {
            VStack(alignment: .leading, spacing: 8) {
                if doesNotMatchFilters {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(AppTheme.warningText)
                        Text(String(localized: "filter_mismatch_warning", defaultValue: "This toilet doesn't match your active filters."))
                            .font(.caption)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AppTheme.warningText.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                }
                titleHeader
                CardAddressRow(address: address, walkingLabel: walkingLabel, distanceLabel: distanceLabel)
                kindAndRatingRow
                priceRow
                if toilet.openingSchedule.hasListedHours {
                    openingHoursRow
                }
                featuresRow
                noteSection
                verificationBadge
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var titleHeader: some View {
        AdaptiveStack(alignment: .firstTextBaseline) {
            Text(titleText)
                .font(.title2.bold())
                .shimmering(isLoadingDetail && toilet.name.isEmpty)
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onScrollVisibilityChange { isHeadingVisible = $0 }
            HStack(spacing: 8) {
                if toilet.isHandicapped {
                    Image(systemName: "figure.roll")
                        .font(.title3)
                        .foregroundStyle(.primary)
                        .accessibilityLabel(String(localized: "access_wheelchair", defaultValue: "Wheelchair Accessible"))
                }
                if toilet.eurokey {
                    Image(systemName: "key.fill")
                        .font(.title3)
                        .foregroundStyle(.primary)
                        .accessibilityLabel(String(localized: "a11y_eurokey", defaultValue: "Eurokey required"))
                }
            }
        }
        .padding(.trailing, MapCardMetrics.closeButtonReserve)
    }

    /// The kind and the rating on one line, with the author on the right, where they fit: each
    /// on a line of its own made the card a row taller than it needed to be. A long venue, a
    /// rating with stars and an author together do not fit, and at accessibility sizes nothing
    /// does; then the rating keeps its own line under the kind.
    @ViewBuilder
    private var kindAndRatingRow: some View {
        let stacked = VStack(alignment: .leading, spacing: 8) {
            authorRow
            ratingRow
        }
        if dynamicTypeSize.isAccessibilitySize {
            stacked
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    kindLabel
                    Text(verbatim: "·")
                        .font(.subheadline)
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                    ratingRow
                    Spacer(minLength: 8)
                    authorText
                }
                stacked
            }
        }
    }

    /// The venue and type of the place, with the author on the right.
    private var authorRow: some View {
        AdaptiveStack {
            kindLabel
                .frame(maxWidth: .infinity, alignment: .leading)
            authorText
        }
    }

    private var kindLabel: some View {
        Group {
            if let venue = toilet.venueType {
                Label("\(venue.label) · \(toilet.type.label)", systemImage: venue.symbolName)
            } else {
                Label(toilet.type.label, systemImage: toilet.type.symbolName)
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var authorText: some View {
        if let author = toilet.authorName, !author.isEmpty {
            Text(String(localized: "detail_author", defaultValue: "by \(author)"))
                .font(.caption)
                .fontWeight(.medium)
                .foregroundStyle(.secondary)
        }
    }

    private var priceRow: some View {
        CardPriceRow(price: toilet.price)
    }

    /// The slim pin has no name; while the full record loads, a sample-length
    /// title holds the line so the card doesn't grow when the real one arrives.
    private var titleText: String {
        if isLoadingDetail && toilet.name.isEmpty {
            return String(localized: "toilet_fallback_name", defaultValue: "Public Toilet")
        }
        return toilet.displayName
    }

    /// A toilet nobody has rated: 0 is the importers' "no rating" mark, not a score. Five empty
    /// stars with "0.0 (0)" read as the worst possible one (design review S40).
    private var isUnrated: Bool {
        toilet.reviewCount == 0 && toilet.rating == 0
    }

    @ViewBuilder
    private var ratingRow: some View {
        if !isLoadingDetail && isUnrated {
            HStack(spacing: 6) {
                Image(systemName: "star")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(String(localized: "detail_no_ratings", defaultValue: "No ratings yet"))
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline)
            .accessibilityElement(children: .combine)
        } else {
            StarRatingDisplay(
                rating: isLoadingDetail ? 0 : toilet.avgRating,
                reviewCount: isLoadingDetail ? 0 : toilet.reviewCount,
                starSize: .body,
                showsValue: true
            )
            // The title already says the card is loading.
            .shimmering(isLoadingDetail, announced: false)
        }
    }

    /// What the hours leave out, in small print under them: the notes that apply, then the general
    /// caveat about listed hours.
    private enum HoursNote: Identifiable {
        case localTime, venue, seasonal, source

        var id: Self { self }

        var text: LocalizedStringKey {
            switch self {
            case .localTime: "detail_hours_local_time"
            case .venue: "detail_hours_venue"
            case .seasonal: "detail_hours_seasonal"
            case .source: "detail_hours_source_status"
            }
        }
    }

    /// The times are the toilet's own. That is only worth saying when the phone is elsewhere: at the
    /// same offset they read as the clock on the wall.
    private var hoursAreInAnotherZone: Bool {
        guard let name = toilet.timezone, let zone = TimeZone(identifier: name) else { return false }
        let now = Date()
        return zone.secondsFromGMT(for: now) != TimeZone.current.secondsFromGMT(for: now)
    }

    /// The notes that apply to these hours, most important first, without the general caveat.
    private var specificHoursNotes: [HoursNote] {
        var notes: [HoursNote] = []
        if hoursAreInAnotherZone { notes.append(.localTime) }
        if toilet.openingWeek?.contains(where: { $0.scope == "venue" }) == true { notes.append(.venue) }
        if toilet.openingWeek?.contains(where: { $0.qualifier?.localizedCaseInsensitiveContains("seasonally") == true }) == true {
            notes.append(.seasonal)
        }
        return notes
    }

    private var openingHoursRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            CardHoursHeader(schedule: toilet.openingSchedule)
            if let week = toilet.openingWeek, week.contains(where: \.isKnown) {
                Text(OpeningHoursFormat.week(week, locale: openingHoursLocale))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let raw = toilet.openingHours, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(OpeningHoursFormat.rules(raw, locale: openingHoursLocale))
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                if let from = toilet.openFrom, let to = toilet.openTo {
                    Text("\(String(localized: "Weekdays:")) \(from) – \(to)")
                        .font(.subheadline)
                }
                if let from = toilet.openFromWeekend, let to = toilet.openToWeekend {
                    Text("\(String(localized: "Weekends:")) \(from) – \(to)")
                        .font(.subheadline)
                }
            }
            ForEach(specificHoursNotes + [.source]) { note in
                Text(note.text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var featuresRow: some View {
        // Wraps onto further lines: in a sideways scroll without an indicator most badges were off
        // screen at large text sizes, with nothing to say so.
        FlowLayout(spacing: 8, lineSpacing: 8) {
            CardFeatureBadge(symbol: toilet.toiletStyle.symbol, text: toilet.toiletStyle.label)
            if toilet.hasBidet { CardFeatureBadge(symbol: "shower.fill", text: String(localized: "amenity_bidet")) }
            if toilet.hasSink { CardFeatureBadge(symbol: "drop.fill", text: String(localized: "amenity_sink")) }
            if toilet.babyChanging { CardFeatureBadge(symbol: "stroller.fill", text: String(localized: "access_baby")) }
            if toilet.changingPlaces { CardFeatureBadge(symbol: "bed.double.fill", text: String(localized: "changing_places", defaultValue: "Changing Places")) }
            if toilet.ostomyFriendly { CardFeatureBadge(symbol: "cross.case.fill", text: String(localized: "ostomy_friendly", defaultValue: "Ostomy-Friendly")) }
            if toilet.sympathetic { CardFeatureBadge(symbol: "door.left.hand.open", text: String(localized: "no_purchase_needed", defaultValue: "No Purchase Needed")) }
        }
    }

    @ViewBuilder
    private var noteSection: some View {
        if !toilet.displayNote.isEmpty {
            CardNoteSection(note: toilet.displayNote)
        }
    }

    private var verificationBadge: some View {
        Group {
            if verificationCount > 0 {
                // The count and the date stack at accessibility sizes, without the dot between them.
                AdaptiveStack(spacing: 4) {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(AppTheme.brandText)
                        Text(String(localized: "\(verificationCount)× verified"))
                            .font(.caption)
                            .foregroundStyle(.primary)
                    }
                    if let lastDate = lastVerifiedAt {
                        if !dynamicTypeSize.isAccessibilitySize {
                            Text("·")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text(relativeFormatter.localizedString(for: lastDate, relativeTo: .now))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var navigateButton: some View {
        Button {
            // A second tap while waiting must not restart the wait.
            guard locationGate.waiting != .navigate else { return }
            locationGate.perform(.navigate) { location in
                TelemetryDeck.signal(Analytics.navigationStarted)
                NotificationCenter.default.post(
                    name: .startInAppNavigation,
                    object: nil,
                    userInfo: ["toilet": toilet, "origin": location]
                )
                dismiss()
            }
        } label: {
            NavigateButtonLabel(isWaiting: locationGate.waiting == .navigate)
        }
    }

    /// Navigate, Share, Review and Verify as a grid of capsules, two to a row.
    private var actionButtons: some View {
        VStack(alignment: .leading, spacing: 8) {
            actionButtonGrid

            // Why Verify is off, in words. The button's title alone ("Too Far", "Location
            // Unknown") left out the rule; the water and changing cards say theirs too.
            if !verifyState.isEnabled, let hint = verifyState.hint {
                Text(hint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    // The Verify button reads it as its hint.
                    .accessibilityHidden(true)
            }
        }
    }

    private var actionButtonGrid: some View {
        CardButtonGrid {
            navigateButton

            if let url = URL(string: "https://urinomapa.com/toilet/\(toilet.id)") {
                ShareLink(item: url, subject: Text(toilet.displayName), message: Text(shareMessage)) {
                    CardShareButtonLabel()
                }
                .simultaneousGesture(TapGesture().onEnded {
                    TelemetryDeck.signal(Analytics.shareTapped)
                })
            }

            Button {
                requireSignIn(for: .review)
            } label: {
                Label(String(localized: "Review"), systemImage: "text.bubble.fill")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(AppTheme.secondaryOn)
                    .foregroundStyle(.white)
                    .clipShape(Capsule())
            }

            verifyButton
        }
    }

    private var verifyButton: some View {
        let state = verifyState
        let isReady = state.isEnabled
        let isDone = state == .verified
        return Button {
            guard state.isEnabled, !isVerifying else { return }
            requireSignIn(for: .verify)
        } label: {
            VStack(spacing: 2) {
                Label {
                    // "Location Unknown" and "Too Far" are told apart (design review N20).
                    Text(state.title)
                } icon: {
                    // Done is the brand's mark. Green is kept for open. While it runs, a spinner
                    // stands where the glyph is, so nothing moves (design review P14).
                    Image(systemName: isDone ? "checkmark.seal.fill" : "checkmark.seal")
                        .foregroundStyle(isDone ? AppTheme.brandText : (isReady ? Color.white : Color.secondary))
                        .contentTransition(.symbolEffect(.replace))
                        .opacity(isVerifying ? 0 : 1)
                        .overlay {
                            if isVerifying { ProgressView().controlSize(.small).tint(.white) }
                        }
                }
                .font(.subheadline.bold())

                if state == .tooFar, let label = distanceLabel, store.currentUser != nil {
                    Text(label)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(isDone ? Color(.tertiarySystemFill) : (isReady ? AppTheme.brandFill : Color.gray.opacity(0.3)))
            .foregroundStyle(isDone ? Color.primary : (isReady ? Color.white : Color.secondary))
            .clipShape(Capsule())
            .overlay(isDone ? Capsule().strokeBorder(AppTheme.brandText.opacity(0.4), lineWidth: 1) : nil)
        }
        // A guest who is close enough can tap it: the sign-in sheet follows, then the verification.
        // Being too far or having no location is the first thing in the way, since signing in
        // would not help with that.
        .disabled(!verifyState.isEnabled || isVerifying)
        .accessibilityValue(
            isVerifying ? String(localized: "verify_in_progress", defaultValue: "Verifying…") : "")
        .accessibilityHint(verifyState.hint ?? "")
        // VoiceOver read "Verify, selected" to someone who had not verified anything. The title
        // already says "Verified" when it is.
        .accessibilityRemoveTraits(.isSelected)
    }

    /// `afterSignIn`: the card loaded as a guest, so whether this account has verified the toilet
    /// is fetched first. Busy from the tap on, so a second tap cannot start another round, and a
    /// late answer cannot put an older count over the new one.
    private func verify(afterSignIn: Bool = false) {
        guard !isVerifying else { return }
        withAnimation(Motion.reveal) { isVerifying = true }
        Task {
            // The spinner gives way to the answer in the same animation, not one frame later.
            defer { if isVerifying { withAnimation(Motion.reveal) { isVerifying = false } } }
            if afterSignIn, let status = await store.fetchVerificationStatus(toiletId: toilet.id) {
                withAnimation(.smooth(duration: 0.25)) {
                    verificationCount = status.count
                    verifiedByMe = status.verifiedByMe
                    lastVerifiedAt = status.lastVerifiedAt
                }
            }
            // After a sign-in the person may have walked off, or already verified it with this
            // account; the button says so then.
            guard verifyState == .ready else { return }
            let result = await store.verifyToilet(toiletId: toilet.id)
            withAnimation(Motion.reveal) {
                isVerifying = false
                if result.isDone {
                    verifiedByMe = true
                    verificationCount += 1
                }
            }
            switch result {
            case .done:
                successFeedback = .success
            case .failed(let message):
                verifyFailure = message
            }
        }
    }

    private var reviewsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveStack {
                Text(String(localized: "Reviews"))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if reviews.isEmpty && !isLoadingReviews {
                    Text(reviewsFailed
                         ? String(localized: "reviews_load_failed", defaultValue: "Couldn't load reviews.")
                         : String(localized: "No reviews yet"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if isLoadingReviews {
                reviewPlaceholder
                    .transition(.opacity)
            }

            if reviewIsPending {
                Label(
                    String(
                        localized: "review_pending_notice",
                        defaultValue: "Sent for review. Your review appears here once approved."),
                    systemImage: "clock")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(rowTransition)
            }

            // Where the reported review stood, until it goes by itself or Undo brings it back.
            if let notice = reportedReview {
                ReportedReviewNoticeRow(
                    notice: notice,
                    onUndo: { undoReviewReport(notice) },
                    onExpire: { withAnimation(.smooth(duration: 0.25)) { reportedReview = nil } })
                    .transition(rowTransition)
            }

            ForEach(reviews.filter { !store.isReviewReported($0.id) }) { review in
                reviewCard(review)
            }
        }
        .padding(.top, 4)
    }

    /// A review or a line arriving in the list rises into place; under Reduce Motion it fades in.
    private var rowTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom))
    }

    /// The person's review went in (design review P6). A published one is listed at once, first, as
    /// the newest; the Worker keeps one review per person and toilet, so it takes the place of an
    /// earlier one. The header's average and count are the Worker's to work out (the submitter's
    /// own rating counts as a vote there), so the record is fetched again, without holding anything up.
    private func reviewWasSent(_ outcome: ReviewOutcome) {
        switch outcome {
        case .published(let review):
            withAnimation(Motion.reveal) {
                reviews.removeAll { $0.id == review.id || (!review.userId.isEmpty && $0.userId == review.userId) }
                reviews.insert(review, at: 0)
                reviewsFailed = false
                isLoadingReviews = false
                reviewIsPending = false
            }
            Task {
                guard let full = await store.fullToilet(id: toilet.id) else { return }
                withAnimation(Motion.reveal) { toilet = full }
            }
        case .pendingReview:
            // The Worker updates the person's one review in place and hides the row, so an earlier
            // review of theirs is no longer public either.
            withAnimation(Motion.reveal) {
                if let me = store.currentUser?.id { reviews.removeAll { $0.userId == me } }
                reviewIsPending = true
            }
        case .failed:
            return
        }
        successFeedback = .success
    }

    /// The report went through: the review leaves the list, and a line stands in its place (design
    /// review S29).
    private func reviewWasReported(_ review: ReviewDTO) {
        withAnimation(.smooth(duration: 0.25)) {
            let index = reviews.firstIndex { $0.id == review.id } ?? 0
            reviews.removeAll { $0.id == review.id }
            reportedReview = ReportedReviewNotice(review: review, index: index)
        }
        successFeedback = .success
    }

    /// Undo of the local half: the review is listed again, where it was. The report is sent, and
    /// the Worker counts it once per person.
    private func undoReviewReport(_ notice: ReportedReviewNotice) {
        store.undoReviewReport(notice.review.id)
        withAnimation(.smooth(duration: 0.25)) {
            if !reviews.contains(where: { $0.id == notice.review.id }) {
                reviews.insert(notice.review, at: min(notice.index, reviews.count))
            }
            reportedReview = nil
        }
        VoiceOverAnnouncement.post(
            String(localized: "report_review_undone", defaultValue: "The review is shown again."), urgent: true)
    }

    /// The same two actions in the card's menu button, its long-press menu and the VoiceOver
    /// actions rotor, so none of them is the only way in.
    @ViewBuilder
    private func reviewActions(for review: ReviewDTO) -> some View {
        // UGC Safety: Report & Block for each review
        Button {
            requireSignIn(for: .reportReview(review))
        } label: {
            Label(String(localized: "action_report_review"), systemImage: "flag")
        }

        if store.canBlockUser(userId: review.userId) {
            Button(role: .destructive) {
                askToBlock(userId: review.userId, name: review.userName)
            } label: {
                Label(String(localized: "action_block_user"), systemImage: "person.slash")
            }
        }
    }

    private func reviewCard(_ review: ReviewDTO) -> some View {
        let reviewer = review.userName ?? String(localized: "Anonymous")
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                // One element for VoiceOver ("Name, 4 out of 5 stars") that carries the actions;
                // the menu button stays its own element, with its own name, for Voice Control.
                // Stacked at accessibility sizes: beside five scaled stars the name shrank to a
                // one-word column.
                AdaptiveStack {
                    Text(reviewer)
                        .font(.subheadline.bold())
                        .frame(maxWidth: .infinity, alignment: .leading)
                    StarRatingDisplay(rating: Double(review.rating))
                }
                .accessibilityElement(children: .combine)
                .accessibilityActions { reviewActions(for: review) }

                Menu {
                    reviewActions(for: review)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        // Color.secondary: in a Menu the hierarchical .secondary takes the tint.
                        .foregroundStyle(Color.secondary)
                        // The glyph stays small; the touch area is the recommended 44 pt.
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
                .accessibilityLabel(
                    String(localized: "a11y_review_more_actions",
                           defaultValue: "More actions for review by \(reviewer)"))
            }

            if let comment = review.comment, !comment.isEmpty {
                Text(comment)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
            }

            if let date = review.createdAt {
                Text(relativeFormatter.localizedString(for: date, relativeTo: .now))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(AppTheme.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .contextMenu { reviewActions(for: review) }
        .transition(rowTransition)
    }

    /// Same shape as a review card, so the list fills in rather than jumping.
    private var reviewPlaceholder: some View {
        VStack(alignment: .leading, spacing: 4) {
            AdaptiveStack {
                Text(verbatim: "Reviewer name")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: "★★★★★")
                    .font(.caption2)
            }
            Text(verbatim: "A short review comment about this place.")
                .font(.subheadline)
            Text(verbatim: "2 days ago")
                .font(.caption2)
        }
        .shimmering()
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var bottomActions: some View {
        VStack(spacing: 12) {
            if store.currentUser != nil {
                Button {
                    task = .edit
                } label: {
                    CardTintedCapsuleLabel(
                        title: String(localized: "action_edit_pin", defaultValue: "Suggest an Edit"),
                        symbol: "square.and.pencil", symbolColor: AppTheme.brandText,
                        fill: AppTheme.accent.opacity(0.12), stroke: AppTheme.accent.opacity(0.3))
                }
            }

            Button(role: .destructive) {
                requireSignIn(for: .reportToilet)
            } label: {
                CardTintedCapsuleLabel(
                    title: String(localized: "action_report_toilet", defaultValue: "Report This Toilet"),
                    symbol: "flag.fill", symbolColor: AppTheme.errorText,
                    fill: AppTheme.errorText.opacity(0.1), stroke: AppTheme.errorText.opacity(0.2))
            }

            Menu {
                Button(role: .destructive) {
                    confirmingHide = true
                } label: {
                    Label(String(localized: "action_hide_toilet", defaultValue: "Hide This Toilet"), systemImage: "eye.slash.fill")
                }

                // Not for the importers' accounts: blocking one hides every imported place.
                if store.canBlockUser(userId: toilet.createdBy) {
                    Button(role: .destructive) {
                        askToBlock(userId: toilet.createdBy, name: toilet.authorName)
                    } label: {
                        Label(String(localized: "action_block_user", defaultValue: "Block User"), systemImage: "person.slash.fill")
                    }
                }
            } label: {
                // systemGray6 is the page's own color in light mode (1.00:1), so a fill and an
                // outline from the system fill and separator roles draw the shape in both.
                Label(String(localized: "action_more"), systemImage: "ellipsis.circle")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color(.secondarySystemFill))
                    .foregroundStyle(Color.primary)
                    .clipShape(Capsule())
                    .overlay(Capsule().strokeBorder(Color(.separator), lineWidth: 1))
            }
        }
        .padding(.top, 20)
    }

    private var shareMessage: String {
        var msg = toilet.displayName
        msg += "\nGPS: \(String(format: "%.6f", toilet.latitude)), \(String(format: "%.6f", toilet.longitude))"
        if let addr = address {
            msg += "\n\(String(localized: "detail_address_label", defaultValue: "Address")): \(addr)"
        }
        return msg
    }

    private func fetchAddress(for coordinate: CLLocationCoordinate2D) {
        // A step pushed before the card finished loading starts `.task` again; one lookup is enough.
        guard addressLookup == .idle else { return }
        addressLookup = .running
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard let request = MKReverseGeocodingRequest(location: location) else {
            addressLookup = .done
            return
        }
        Task {
            let shortAddress = try? await request.mapItems.first?.address?.shortAddress
            await MainActor.run {
                withAnimation(.smooth(duration: 0.25)) {
                    if let shortAddress { address = shortAddress }
                    addressLookup = .done
                }
            }
        }
    }
}
