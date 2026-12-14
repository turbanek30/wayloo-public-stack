import CoreLocation
import SwiftUI
import TelemetryDeck
import UIKit

/// A first-launch path to the map. Needs stay in a draft until the user finishes;
/// skipping personalisation never saves the draft or changes an existing profile.
struct NeedsOnboardingView: View {
    static let seenKey = "didSeeNeedsOnboarding"

    static var isUITest: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["WAYLOO_UI_TEST_ONBOARDING"] == "1"
        #else
        false
        #endif
    }

    private enum Step: String, CaseIterable {
        case welcome, needs, location

        var number: Int {
            switch self {
            case .welcome: 1
            case .needs: 2
            case .location: 3
            }
        }
    }

    let onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject private var locationManager = LocationManager.shared
    // One-time seed; all selections are local until finish() succeeds.
    @State private var profile = NeedsOnboardingView.isUITest ? MyNeedsProfile() : MyNeedsProfile.load()
    @State private var step = Step.welcome
    /// Which way the last step went (design review P17): forward pages come in from the trailing
    /// edge, a step back from the leading edge, as a push and a pop do.
    @State private var movingForward = true
    /// How far a swipe from the leading edge has pulled the page, which follows the finger.
    @State private var swipeOffset: CGFloat = 0
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var applyNeeds = false
    @State private var waitingForPermission = false
    @State private var showingSaveError = false
    @State private var showingConsent = false
    @AccessibilityFocusState private var headingFocused: Bool
    // The glyph columns of the benefit and option rows grow with the symbol next to them.
    @ScaledMetric(relativeTo: .title3) private var benefitIconWidth: CGFloat = 28
    @ScaledMetric(relativeTo: .title3) private var optionIconWidth: CGFloat = 22

    private var hasSelection: Bool {
        profile.needsFreeOnly || profile.needsWheelchair || profile.needsBabyChanging
            || profile.needsSympathetic || profile.needsChangingPlaces || profile.needsOstomyFriendly
    }

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < 700
            let horizontal = geometry.size.width > 650 && geometry.size.width > geometry.size.height

            VStack(spacing: 0) {
                navigation
                if horizontal {
                    HStack(spacing: 16) {
                        page(compact: true, horizontal: true)
                            // A page sliding in or out stays in its own column, off the buttons.
                            .clipped()
                        // A landscape phone is short: at a large text size the buttons scroll too.
                        CenteredScrollView { actions(secondaryInline: false) }
                            .frame(width: 210)
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    // The page scrolls and the buttons stay under it, so a large text size never
                    // pushes Continue off the screen.
                    page(compact: compact, horizontal: false)
                        .safeAreaInset(edge: .bottom, spacing: 0) { actions(secondaryInline: dynamicTypeSize.isAccessibilitySize) }
                }
            }
            .frame(maxWidth: horizontal ? 1100 : 560)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Back is a swipe from the edge too, as on any pushed screen.
            .gesture(EdgeSwipeBack(
                edge: layoutDirection == .rightToLeft ? .right : .left,
                isEnabled: showsBack && !waitingForPermission,
                onChanged: { distance in
                    // Under Reduce Motion the page stays put and the step fades when it is let go.
                    if !reduceMotion { swipeOffset = max(0, distance) }
                },
                onEnded: { distance, velocity in
                    if distance > geometry.size.width * 0.3 || velocity > 600 {
                        goBack()
                    } else {
                        withAnimation(Motion.reveal) { swipeOffset = 0 }
                    }
                }))
        }
        .background(AppTheme.background.ignoresSafeArea())
        // A short fade under Reduce Motion: before, the steps cut from one to the next.
        .animation(Motion.respecting(reduceMotion, Motion.page), value: step)
        // VoiceOver's two-finger scrub is the way back as well.
        .accessibilityAction(.escape) { if showsBack && !waitingForPermission { goBack() } }
        .sensoryFeedback(.selection, trigger: profile)
        .onAppear { trackStep() }
        .onChange(of: step) { _, _ in
            trackStep()
            headingFocused = true
        }
        .onChange(of: locationManager.authorizationStatus) { _, status in
            guard waitingForPermission, status != .notDetermined else { return }
            waitingForPermission = false
            finish()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, waitingForPermission else { return }
            // The prompt can end without an answer (the app was sent to the background over it),
            // and the only button on this step stays disabled while it is awaited. An answer
            // reaches the manager just after the app is active, hence the short wait.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                if waitingForPermission, locationManager.authorizationStatus == .notDetermined {
                    waitingForPermission = false
                }
            }
        }
        .alert(String(localized: "onboarding_save_error_title", defaultValue: "Preferences Not Saved"), isPresented: $showingSaveError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(String(localized: "onboarding_save_error", defaultValue: "Your preferences couldn't be saved. Please try again."))
        }
        // Needs reveal health information (GDPR art. 9): the same explicit consent My Needs
        // asks for, given before any picked need is used. An alert, so the page keeps its fit.
        .alert(String(localized: "needs_consent_title", defaultValue: "Your consent"), isPresented: $showingConsent) {
            Button(String(localized: "needs_consent_agree", defaultValue: "I agree")) {
                profile.consentGiven = true
                next()
            }
            .accessibilityIdentifier("onboarding.consent.agree")
            Button(String(localized: "action_cancel", defaultValue: "Cancel"), role: .cancel) {}
        } message: {
            Text(String(localized: "needs_consent_text", defaultValue: "My Needs uses information about your health. By tapping “I agree” you give your explicit consent to storing it on this device and to sending the matching map filters (for example “ostomy-friendly”) with map searches, without your account. You must be at least 16. You can withdraw consent at any time with “Delete My Needs data”."))
        }
    }

    /// No way back from the explanation that opens the system prompt: with Back, "Straight to the
    /// map" and the page before it become a second route around the prompt (see `actions`).
    private var showsBack: Bool {
        switch step {
        case .welcome: false
        case .needs: true
        case .location: locationManager.authorizationStatus != .notDetermined
        }
    }

    private var navigation: some View {
        VStack(spacing: 8) {
            HStack {
                if showsBack {
                    Button {
                        goBack()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.headline)
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(String(localized: "onboarding_back", defaultValue: "Back"))
                    .accessibilityIdentifier("onboarding.back")
                }

                Text("WayLoo")
                    .font(AppTheme.headlineFont)
                    .foregroundStyle(AppTheme.brandText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 44)

            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.self) { item in
                    // The steps still to come are .secondary (3.3:1): systemGray4 was 1.36:1 and
                    // the bar read as one segment.
                    Capsule()
                        .fill(item.number <= step.number ? AppTheme.brandText : Color.secondary)
                        .frame(height: 4)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(localized: "onboarding_progress", defaultValue: "Step \(step.number) of 3"))
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .disabled(waitingForPermission)
    }

    private func page(compact: Bool, horizontal: Bool) -> some View {
        CenteredScrollView {
            VStack(spacing: 8) {
                switch step {
                case .welcome: welcome(compact: compact, horizontal: horizontal)
                case .needs: needs(compact: compact, horizontal: horizontal)
                case .location: location(compact: compact, horizontal: horizontal)
                }
                // At a large text size the buttons pinned under the page would leave it a sliver
                // to scroll in. Only Continue stays pinned; the alternatives end the page.
                if !horizontal && dynamicTypeSize.isAccessibilitySize {
                    secondaryActions(note: true)
                        .padding(.top, 12)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, compact ? 10 : 18)
        }
        .id(step)
        .offset(x: layoutDirection == .rightToLeft ? -swipeOffset : swipeOffset)
        .transition(pageTransition)
    }

    /// Slides in the direction of travel; a cross-fade under Reduce Motion.
    private var pageTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .move(edge: movingForward ? .trailing : .leading),
            removal: .move(edge: movingForward ? .leading : .trailing))
    }

    /// Changes the step in the direction it goes. The direction is set in its own update first: a
    /// page leaves with the transition it was last drawn with, so setting both at once would send a
    /// page going back off the wrong edge after a step forward.
    private func go(to newStep: Step) {
        let forward = newStep.number > step.number
        guard forward != movingForward else {
            setStep(newStep)
            return
        }
        movingForward = forward
        Task { @MainActor in setStep(newStep) }
    }

    private func setStep(_ newStep: Step) {
        step = newStep
        swipeOffset = 0
    }

    private func goBack() {
        go(to: step == .location ? .needs : .welcome)
    }

    private func welcome(compact: Bool, horizontal: Bool) -> some View {
        let layout = sideBySide(horizontal) ? AnyLayout(HStackLayout(spacing: 20)) : AnyLayout(VStackLayout(spacing: 16))
        return layout {
            VStack(spacing: 14) {
                hero(icon: "mappin.and.ellipse", compact: compact)
                heading(
                    title: String(localized: "onboarding_welcome_title", defaultValue: "Find a toilet.\nFeel at ease."),
                    subtitle: String(localized: "onboarding_welcome_subtitle", defaultValue: "Find a toilet nearby that works for you. Get back to enjoying your day."),
                    compact: compact
                )
            }
            .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: 16) {
                benefit(icon: "location.fill", title: String(localized: "onboarding_nearby_title", defaultValue: "Find a toilet nearby"))
                benefit(icon: "slider.horizontal.3", title: String(localized: "onboarding_match_title", defaultValue: "Know before you go"))
                benefit(icon: "figure.walk", title: String(localized: "onboarding_route_title", defaultValue: "Get there with confidence"))
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.cardBg, in: RoundedRectangle(cornerRadius: 20))
        }
    }

    /// Two columns of text are too narrow at a large text size, and in a short landscape window
    /// they cannot scroll side by side: the page stacks instead.
    private func sideBySide(_ horizontal: Bool) -> Bool {
        horizontal && !dynamicTypeSize.isAccessibilitySize
    }

    private func needs(compact: Bool, horizontal: Bool) -> some View {
        let sideBySide = sideBySide(horizontal)
        let layout = sideBySide ? AnyLayout(HStackLayout(spacing: 20)) : AnyLayout(VStackLayout(spacing: 14))
        return layout {
            VStack(spacing: 12) {
                heading(
                    title: String(localized: "needs_onboarding_title", defaultValue: "What matters to you?"),
                    subtitle: String(localized: "needs_onboarding_subtitle", defaultValue: "Choose what you need. Change it anytime in your profile."),
                    compact: true
                )
                if sideBySide { needsFootnote }
            }
            .frame(maxWidth: .infinity)

            needOptions(compact: compact)
                .frame(maxWidth: .infinity)

            if !sideBySide { needsFootnote }
        }
    }

    private struct NeedChoice: Identifiable {
        let id: String
        let icon: String
        let title: String
        var detail: String?
        let isOn: WritableKeyPath<MyNeedsProfile, Bool>
    }

    private var needChoices: [NeedChoice] {
        [
            NeedChoice(id: "free", icon: "banknote", title: String(localized: "onboarding_need_free", defaultValue: "Free Toilets"), isOn: \.needsFreeOnly),
            NeedChoice(id: "wheelchair", icon: "figure.roll", title: String(localized: "access_wheelchair", defaultValue: "Wheelchair Accessible"), isOn: \.needsWheelchair),
            NeedChoice(id: "baby", icon: "stroller.fill", title: String(localized: "onboarding_need_baby", defaultValue: "Baby Changing"), isOn: \.needsBabyChanging),
            NeedChoice(id: "sympathetic", icon: "door.left.hand.open", title: String(localized: "no_purchase_needed", defaultValue: "No Purchase Needed"), isOn: \.needsSympathetic),
            NeedChoice(id: "changing_places", icon: "bed.double.fill", title: String(localized: "changing_places", defaultValue: "Changing Places"), detail: String(localized: "onboarding_need_changing_places_detail", defaultValue: "Hoist, bench"), isOn: \.needsChangingPlaces),
            NeedChoice(id: "ostomy", icon: "cross.case.fill", title: String(localized: "ostomy_friendly", defaultValue: "Ostomy-Friendly"), detail: String(localized: "onboarding_need_ostomy_detail", defaultValue: "Shelf, mirror"), isOn: \.needsOstomyFriendly),
        ]
    }

    /// Two columns, or one at a large text size: "Accessible" and "Changing Places" broke in the
    /// middle of a word in a half-width tile.
    @ViewBuilder
    private func needOptions(compact: Bool) -> some View {
        let choices = needChoices
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 8) {
                ForEach(choices) { option($0, compact: compact) }
            }
        } else {
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(0..<(choices.count / 2), id: \.self) { row in
                    GridRow {
                        option(choices[row * 2], compact: compact)
                        option(choices[row * 2 + 1], compact: compact)
                    }
                }
            }
        }
    }

    private var needsFootnote: some View {
        VStack(spacing: 8) {
            Text(String(localized: "onboarding_filter_hint", defaultValue: "Toilets must match every selected need."))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Label(String(localized: "onboarding_private", defaultValue: "Your choices are sent only as map filters, without your account."), systemImage: "lock.fill")
                .font(AppTheme.captionFont)
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func location(compact: Bool, horizontal: Bool) -> some View {
        let layout = sideBySide(horizontal) ? AnyLayout(HStackLayout(spacing: 20)) : AnyLayout(VStackLayout(spacing: 20))
        return layout {
            VStack(spacing: 14) {
                hero(icon: "location.circle.fill", compact: compact)
                heading(
                    title: String(localized: "onboarding_location_title", defaultValue: "What's nearby?"),
                    subtitle: String(localized: "onboarding_location_subtitle", defaultValue: "Use your location to see the nearest toilets that match your needs."),
                    compact: compact
                )
            }
            .frame(maxWidth: .infinity)
            benefit(icon: "magnifyingglass", title: String(localized: "onboarding_without_location_title", defaultValue: "You can look around anywhere"),
                    detail: String(localized: "onboarding_without_location_detail", defaultValue: "Move the map to any area, or search toilets by name or note. No location needed."))
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.cardBg, in: RoundedRectangle(cornerRadius: 20))
        }
    }

    /// `secondaryInline`: the alternatives to Continue are at the end of the page, not pinned.
    private func actions(secondaryInline: Bool) -> some View {
        VStack(spacing: 4) {
            Button(action: next) {
                HStack(spacing: 10) {
                    if waitingForPermission { ProgressView().tint(.white) }
                    Text(primaryTitle)
                        .font(AppTheme.buttonFont)
                        .multilineTextAlignment(.center)
                    if !waitingForPermission { Image(systemName: "arrow.right") }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .frame(minHeight: 52)
                .foregroundStyle(.white)
                .background(AppTheme.brandFill, in: RoundedRectangle(cornerRadius: AppTheme.buttonRadius))
            }
            .buttonStyle(CardPressStyle())
            .accessibilityIdentifier("onboarding.continue")

            if !secondaryInline { secondaryActions(note: true) }
        }
        .disabled(waitingForPermission)
        .frame(maxWidth: 520)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(AppTheme.background)
    }

    /// What else can be done instead of Continue. `note` adds the line about needing no account.
    @ViewBuilder
    private func secondaryActions(note: Bool) -> some View {
        VStack(spacing: 4) {
            switch step {
            case .welcome:
                // The way round the setup is a button under the main one, where the thumb is, not
                // a link in the corner: setup the person did not ask for should be easy to postpone.
                Button {
                    finish(shortcut: true)
                } label: {
                    Text(String(localized: "onboarding_direct_map", defaultValue: "Straight to the Map"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PlayfulButtonStyle(role: .secondary))
                .frame(minHeight: 44)
                .padding(.top, 8)
                .accessibilityIdentifier("onboarding.skip")
                if note { noAccountNote.padding(.top, 6) }
            case .needs:
                Button {
                    applyNeeds = false
                    go(to: .location)
                } label: {
                    Text(String(localized: "onboarding_skip_needs", defaultValue: "Skip Personalization"))
                        .font(.subheadline.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("onboarding.skip")
            case .location:
                // The screen before the system prompt has one button, and it opens the prompt.
                // A pre-prompt screen with a way round it, or a button that imitates Allow, risks
                // rejection under App Review guideline 5.1.1. Declining happens in the system
                // alert itself; "Straight to the map" on the first step is the way out for anyone
                // who does not want to be asked at all.
                EmptyView()
            }
        }
        .disabled(waitingForPermission)
    }

    private var noAccountNote: some View {
        Text(String(localized: "onboarding_no_account", defaultValue: "Explore the map for free. No account needed."))
            .font(AppTheme.captionFont)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var primaryTitle: String {
        switch step {
        case .welcome:
            String(localized: "onboarding_get_started", defaultValue: "Personalize the Map")
        case .needs:
            hasSelection
                ? String(localized: "onboarding_apply_needs", defaultValue: "Use These Preferences")
                : String(localized: "onboarding_continue", defaultValue: "Continue")
        case .location:
            // "Continue", not "Use my location": a label that reads like the alert's Allow
            // button would pre-empt the system's own choice.
            locationManager.authorizationStatus == .notDetermined
                ? String(localized: "onboarding_continue", defaultValue: "Continue")
                : String(localized: "needs_onboarding_show_map", defaultValue: "Show the Map")
        }
    }

    private func next() {
        switch step {
        case .welcome:
            go(to: .needs)
        case .needs:
            if hasSelection && !profile.consentGiven {
                showingConsent = true
                return
            }
            applyNeeds = true
            go(to: .location)
        case .location:
            if locationManager.authorizationStatus == .notDetermined {
                waitingForPermission = true
                locationManager.requestPermission()
            } else {
                finish()
            }
        }
    }

    private func finish(shortcut: Bool = false) {
        if applyNeeds && !shortcut && (profile.consentGiven || !hasSelection) {
            profile.isEnabled = hasSelection
            guard profile.save() else {
                showingSaveError = true
                return
            }
            NotificationCenter.default.post(name: .myNeedsDidChange, object: nil)
        }
        TelemetryDeck.signal(Analytics.onboardingCompleted, parameters: ["path": shortcut ? "shortcut" : "guided"])
        onFinish()
    }

    private func trackStep() {
        // Only measure the flow, never send the chosen needs or medical profile.
        TelemetryDeck.signal(Analytics.onboardingStepViewed, parameters: ["step": step.rawValue])
    }

    private func heading(title: String, subtitle: String, compact: Bool) -> some View {
        VStack(spacing: 8) {
            Text(title)
                .font(compact ? AppTheme.title2Font : AppTheme.titleFont)
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($headingFocused)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Decoration. It stays a fixed size, so at a large text size it would only take room from the
    /// text, and it is left out there.
    @ViewBuilder
    private func hero(icon: String, compact: Bool) -> some View {
        if !dynamicTypeSize.isAccessibilitySize {
            Image(systemName: icon)
                // Fixed: the glyph sits in a 72 or 88-pt tile that does not grow.
                .font(.system(size: compact ? 40 : 48, weight: .medium))
                .foregroundStyle(AppTheme.brandText)
                .frame(width: compact ? 72 : 88, height: compact ? 72 : 88)
                .background(AppTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 26))
                .rotationEffect(.degrees(-5))
                .accessibilityHidden(true)
        }
    }

    private func benefit(icon: String, title: String, detail: String? = nil) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(AppTheme.brandText)
                .frame(width: benefitIconWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(AppTheme.subheadlineFont.weight(.semibold))
                if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func option(_ choice: NeedChoice, compact: Bool) -> some View {
        let isOn = $profile[dynamicMember: choice.isOn]
        let icon = choice.icon, title = choice.title, detail = choice.detail, id = choice.id
        return Button {
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(AppTheme.brandText)
                    // At least: a wide symbol (the banknote) grows past the column with the text.
                    .frame(minWidth: optionIconWidth)
                    .fixedSize()
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(AppTheme.subheadlineFont.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: isOn.wrappedValue ? "checkmark.circle.fill" : "circle")
                            .font(.caption)
                            // An empty circle is the control, so it needs 3:1: systemGray3 was 1.68:1.
                            .foregroundStyle(isOn.wrappedValue ? AppTheme.brandText : Color.secondary)
                            .accessibilityHidden(true)
                    }
                    if let detail {
                        Text(detail).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: compact ? 66 : 78)
            .background(isOn.wrappedValue ? AppTheme.accent.opacity(0.10) : AppTheme.cardBg,
                        in: RoundedRectangle(cornerRadius: AppTheme.cardRadius))
            .overlay {
                RoundedRectangle(cornerRadius: AppTheme.cardRadius)
                    .strokeBorder(isOn.wrappedValue ? AppTheme.brandText : .clear, lineWidth: 1.5)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("onboarding.need.\(id)")
        .accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
    }

}

#Preview {
    NeedsOnboardingView(onFinish: {})
}

/// A swipe from the screen's leading edge, reported as it goes (design review P17). The steps are
/// pages of one screen, not a navigation stack, so they have no system swipe back; this is that
/// gesture. A screen-edge recognizer, so it never takes a vertical scroll of the page.
private struct EdgeSwipeBack: UIGestureRecognizerRepresentable {
    let edge: UIRectEdge
    let isEnabled: Bool
    /// How far the finger has come from the edge, in points.
    let onChanged: (CGFloat) -> Void
    /// The distance and the speed away from the edge, in points per second, when the finger lifts.
    let onEnded: (CGFloat, CGFloat) -> Void

    func makeUIGestureRecognizer(context: Context) -> UIScreenEdgePanGestureRecognizer {
        let recognizer = UIScreenEdgePanGestureRecognizer()
        recognizer.edges = edge
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UIScreenEdgePanGestureRecognizer, context: Context) {
        recognizer.edges = edge
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIScreenEdgePanGestureRecognizer, context: Context) {
        let sign: CGFloat = edge == .right ? -1 : 1
        let distance = recognizer.translation(in: recognizer.view).x * sign
        switch recognizer.state {
        case .changed:
            onChanged(distance)
        case .ended:
            onEnded(distance, recognizer.velocity(in: recognizer.view).x * sign)
        case .cancelled, .failed:
            onEnded(0, 0)
        default:
            break
        }
    }
}
