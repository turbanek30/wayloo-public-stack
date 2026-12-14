import SwiftUI
import RevenueCat

struct SupporterEntryDTO: Codable, Identifiable, Hashable {
    let userId: String
    let displayName: String?
    let tier: String
    let purchasedAt: Date?

    var id: String { "\(userId)-\(tier)" }
    var supporterTier: SupporterTier? { SupporterTier(rawValue: tier) }
}

/// What the Tip Jar last said about a purchase or a restore, drawn as a row under what the person
/// tapped (design review V12). An icon and the sentence in the primary color, so the state does
/// not rest on the red of a small caption; the same sentence is announced to VoiceOver.
struct TipNotice: Equatable {
    enum Kind { case failure, pending, success, info }

    let kind: Kind
    let text: String

    /// The notice for a purchase or restore that did not complete, or nil when there is nothing to
    /// say (the person dismissed the payment sheet).
    init?(failure: TipFailure, restoring: Bool = false) {
        guard let text = failure.message(restoring: restoring) else { return nil }
        self.text = text
        switch failure {
        case .pending: kind = .pending
        case .notAllowed: kind = .info
        default: kind = .failure
        }
    }

    init(kind: Kind, text: String) {
        self.kind = kind
        self.text = text
    }

    var symbol: String {
        switch kind {
        case .failure: "exclamationmark.triangle.fill"
        case .pending: "clock.fill"
        case .success: "checkmark.circle.fill"
        case .info: "info.circle.fill"
        }
    }

    var tint: Color {
        switch kind {
        case .failure: AppTheme.errorText
        case .success: AppTheme.statusOpen
        case .pending, .info: .secondary
        }
    }
}

struct TipJarView: View {
    @EnvironmentObject private var store: DataStore
    @StateObject private var supporterManager = SupporterManager.shared
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var supporters: [SupporterEntryDTO] = []
    @State private var isLoadingSupporters = false
    /// Why the supporters could not be loaded, in the person's language; nil after a load that worked.
    @State private var supportersError: String?
    @State private var purchaseInFlight: SupporterTier?
    /// Set once the first attempt to load the offering has finished, so the cards show a loading
    /// state until then and "unavailable" only when loading really came back empty.
    @State private var offeringLoadAttempted = false
    @State private var showingWallOfFame = false
    @State private var isRestoring = false
    @State private var purchaseNotice: TipNotice?
    @State private var restoreNotice: TipNotice?
    @State private var showingAuthSheet = false
    /// The tier a guest tapped; the purchase starts once they have signed in (design review S16).
    @State private var pendingTier: SupporterTier?
    /// Counts completed tips. The thank-you moment (haptic, symbol bounce) is keyed on it rather
    /// than on the tier, which also changes when the screen merely loads the customer.
    @State private var tipThanks = 0

    private let api = CloudflareService()

    /// One purchase or restore at a time: a second tap while one is completing would start another.
    private var isBusy: Bool { purchaseInFlight != nil || isRestoring }

    // Pushed from Settings (design review S7): the back button is the way out, where a sheet
    // offered only a prominent checkmark.
    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                header
                if let tier = supporterManager.supporterTier {
                    currentSupporterBanner(tier: tier)
                        // No scale with Reduce Motion: the banner only fades in.
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96)))
                }
                VStack(spacing: 10) {
                    tierGrid
                    if !supporterManager.canMakePayments {
                        noticeRow(TipNotice(kind: .info, text: TipFailure.notAllowedMessage))
                    }
                    purchaseNoticeRow
                    Text(String(localized: "tipjar.footnote",
                                defaultValue: "Tipping is voluntary and unlocks nothing in the app."))
                        .font(AppTheme.footnoteFont)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                wallOfFamePreview
                restoreFooter
            }
            .padding(.bottom, 32)
            // The banner comes in with the tier, and the cards move to make room for it.
            .animation(reduceMotion ? Motion.quickFade : Motion.softSpring, value: supporterManager.supporterTier)
            .animation(Motion.quickFade, value: purchaseNotice)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(String(localized: "tipjar.nav_title", defaultValue: "Tip Jar"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showingWallOfFame) {
            WallOfFameView()
        }
        // The tip goes through once they are signed in (or not at all, when they close the sheet).
        .sheet(isPresented: $showingAuthSheet, onDismiss: continueAfterSignIn) {
            AuthSheetView(
                mode: .login,
                reason: String(localized: "auth_gate_tip",
                               defaultValue: "Sign in to leave a tip. Tips appear on the Wall of Fame with your name.")
            ) {
                showingAuthSheet = false
            }
            .environmentObject(store)
        }
        // The thank-you moment: the banner comes in above, the haptic and the seal's bounce with it.
        .sensoryFeedback(.success, trigger: tipThanks)
        // A row that appears is not read by VoiceOver on its own (design review V12).
        .onChange(of: purchaseNotice) { _, notice in
            if let notice { VoiceOverAnnouncement.post(notice.text, urgent: true) }
        }
        .onChange(of: restoreNotice) { _, notice in
            if let notice { VoiceOverAnnouncement.post(notice.text, urgent: true) }
        }
        // An approved Ask to Buy arrives as the tier; the "waiting" row is then out of date.
        .onChange(of: supporterManager.supporterTier) { _, tier in
            if tier != nil, purchaseNotice?.kind == .pending { purchaseNotice = nil }
        }
        // The person may have lifted a Screen Time restriction in Settings and come back.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { supporterManager.refreshPaymentCapability() }
        }
        .task {
            supporterManager.refreshPaymentCapability()
            if supporterManager.tipJarOffering == nil {
                await supporterManager.refresh()
            }
            offeringLoadAttempted = true
            await loadSupporters()
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 10) {
            Text(String(localized: "tipjar.header", defaultValue: "Support WayLoo"))
                .font(AppTheme.titleFont.weight(.black))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)

            Text(String(localized: "tipjar.subheadline",
                        defaultValue: "WayLoo is built by one developer. Your support keeps it free for everyone."))
                .font(AppTheme.subheadlineFont)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
        }
        .padding(.top, 16)
    }

    private func supporterTitle(_ tier: SupporterTier) -> String {
        String(localized: "tipjar.current_supporter_title", defaultValue: "You're a \(tier.displayName) Supporter")
    }

    private func currentSupporterBanner(tier: SupporterTier) -> some View {
        HStack(spacing: 10) {
            Text(tier.emoji)
                .font(.title2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(supporterTitle(tier))
                    .font(AppTheme.subheadlineFont.weight(.bold))
                Text(String(localized: "tipjar.current_supporter_subtitle",
                            defaultValue: "Thank you for keeping WayLoo alive."))
                    .font(AppTheme.captionFont)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .background(AppTheme.cardBg, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius))
        .padding(.horizontal, 16)
    }

    // MARK: - Tier cards

    private var tierGrid: some View {
        // Side by side only where there is room: a wide screen at a larger text size is one column,
        // since three cards of that text would not fit across (design review N19).
        let sideBySide = horizontalSizeClass == .regular && !dynamicTypeSize.isAccessibilitySize
        let layout: AnyLayout = sideBySide
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            : AnyLayout(VStackLayout(spacing: 12))
        return layout {
            ForEach(SupporterTier.allCases, id: \.self) { tier in
                tierCard(tier: tier)
            }
        }
        // The cards of a row are as tall as the tallest of them.
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 16)
    }

    private func tierCard(tier: SupporterTier) -> some View {
        let alreadyOwned = (supporterManager.supporterTier ?? .coffee) >= tier && supporterManager.supporterTier != nil
        let isLoading = purchaseInFlight == tier
        let priceText = priceString(for: tier)
        let isPriceLoading = priceText == nil && (!offeringLoadAttempted || supporterManager.isFetching)
        let isUnavailable = priceText == nil && !isPriceLoading
        // Dimmed when it cannot be tapped for a reason of its own; an owned card keeps its look.
        let isDimmed = priceText == nil || !supporterManager.canMakePayments || (isBusy && !isLoading && !alreadyOwned)

        return Button {
            tapped(tier)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text(tier.emoji)
                        .scaledGlyph(28, relativeTo: .title)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(tier.displayName)
                            .font(AppTheme.headlineFont.weight(.bold))
                        if let priceText {
                            // A price is a figure, not a link: weight, not teal.
                            Text(priceText)
                                .font(AppTheme.subheadlineFont.weight(.semibold))
                                .foregroundStyle(.primary)
                        } else if isPriceLoading {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(String(localized: "tipjar.price_unavailable", defaultValue: "Unavailable"))
                                .font(AppTheme.subheadlineFont.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if alreadyOwned {
                        ownedSeal
                    } else if isLoading {
                        ProgressView()
                    }
                }
                Text(tier.benefitDescription)
                    .font(AppTheme.footnoteFont)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(AppTheme.cardBg, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.cardRadius)
                    .stroke(alreadyOwned ? Color.green.opacity(0.5) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(CardPressStyle())
        // One purchase at a time (design review N21), and none where the device cannot pay (S15).
        .disabled(isLoading || alreadyOwned || priceText == nil || isBusy || !supporterManager.canMakePayments)
        .opacity(isDimmed ? 0.6 : 1)
        // The card reads as one thing: what it is, what it costs and what it gives, with where it
        // stands (design review S4) as the value, since the seal and outline are only seen.
        .accessibilityLabel(Text(cardLabel(tier: tier, priceText: priceText)))
        .accessibilityValue(Text(
            alreadyOwned ? String(localized: "tipjar.card_purchased", defaultValue: "Purchased")
                : isLoading ? String(localized: "tipjar.card_processing", defaultValue: "Processing")
                : isUnavailable ? String(localized: "tipjar.price_unavailable", defaultValue: "Unavailable")
                : ""))
    }

    /// The seal on a card the person owns. Inserted by the first tip it has no earlier value to
    /// bounce from, so it appears with its own effect; for an upgrade, the bounce plays (design review P16).
    @ViewBuilder
    private var ownedSeal: some View {
        let seal = Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
        if reduceMotion {
            seal.transition(.opacity)
        } else {
            seal
                .transition(.symbolEffect(.appear))
                .symbolEffect(.bounce, options: .nonRepeating, value: tipThanks)
        }
    }

    private func cardLabel(tier: SupporterTier, priceText: String?) -> String {
        [tier.displayName, priceText, tier.benefitDescription]
            .compactMap { $0 }
            .joined(separator: ", ")
    }

    /// The storefront price from RevenueCat, or nil until the offering has loaded. There is no
    /// hard-coded fallback: a guessed price can be wrong for the user's storefront.
    private func priceString(for tier: SupporterTier) -> String? {
        guard let offering = supporterManager.tipJarOffering else { return nil }
        if let pkg = offering.package(identifier: tier.packageIdentifier) {
            return pkg.localizedPriceString
        }
        return offering.availablePackages
            .first(where: { $0.storeProduct.productIdentifier == tier.productIdentifier })?
            .localizedPriceString
    }

    /// An icon and a sentence in a card: what the last purchase or restore did (design review V12).
    private func noticeRow(_ notice: TipNotice) -> some View {
        Label {
            Text(notice.text)
                .font(AppTheme.footnoteFont)
                .foregroundStyle(.primary)
        } icon: {
            Image(systemName: notice.symbol)
                .foregroundStyle(notice.tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(AppTheme.cardBg, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius))
        .padding(.horizontal, 16)
        .accessibilityElement(children: .combine)
    }

    /// The reason the last tip did not go through, or a way to retry when the offering could not
    /// be loaded.
    @ViewBuilder
    private var purchaseNoticeRow: some View {
        if let purchaseNotice {
            noticeRow(purchaseNotice)
        } else if offeringLoadAttempted, !supporterManager.isFetching, supporterManager.tipJarOffering == nil {
            VStack(spacing: 8) {
                Text(String(localized: "tipjar.prices_unavailable",
                            defaultValue: "Tip prices couldn't be loaded."))
                    .font(AppTheme.footnoteFont)
                    .foregroundStyle(.secondary)
                Button {
                    Task { await supporterManager.refresh() }
                } label: {
                    Text(String(localized: "tipjar.retry", defaultValue: "Try Again"))
                        .font(AppTheme.subheadlineFont)
                        .foregroundStyle(AppTheme.brandText)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
        }
    }

    /// A tap on a tier. A guest sees the prices first and is asked to sign in only now, since the
    /// tip is credited to an account (design review S16); the purchase follows the sign-in.
    private func tapped(_ tier: SupporterTier) {
        // No haptic for the tap: it starts a sheet, and the thank-you is the one that is felt (design review P4).
        guard store.currentUser != nil else {
            pendingTier = tier
            showingAuthSheet = true
            return
        }
        Task { await purchase(tier: tier) }
    }

    /// The sign-in sheet is gone (signed in, closed or swiped down). Only a signed-in person gets
    /// the tip they tapped; the pending tier is dropped either way.
    private func continueAfterSignIn() {
        defer { pendingTier = nil }
        guard store.currentUser != nil, let tier = pendingTier else { return }
        // Signing in has refreshed the customer: a tier that account already owns is not bought twice.
        guard !(supporterManager.supporterTier.map { $0 >= tier } ?? false),
              supporterManager.canMakePayments else { return }
        Task { await purchase(tier: tier) }
    }

    private func purchase(tier: SupporterTier) async {
        purchaseNotice = nil
        purchaseInFlight = tier
        defer { purchaseInFlight = nil }
        switch await supporterManager.purchaseTip(tier: tier, userID: store.currentUser?.id) {
        case .purchased:
            tipThanks += 1
            // The banner is only seen; this is how a VoiceOver user hears the thanks.
            VoiceOverAnnouncement.post(supporterTitle(supporterManager.supporterTier ?? tier), urgent: true)
            await loadSupporters()
        case .notCompleted(let failure):
            // Nothing to say for a dismissed payment sheet; "waiting for approval" is not an error.
            guard let notice = TipNotice(failure: failure) else { return }
            if failure.isError { HapticManager.shared.trigger(.error) }
            purchaseNotice = notice
        }
    }

    // MARK: - Wall of Fame preview

    private var wallOfFamePreview: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Side by side when they fit; at a large text size the link goes under the title.
            ViewThatFits(in: .horizontal) {
                HStack {
                    wallOfFameTitle
                    Spacer()
                    seeAllButton
                }
                VStack(alignment: .leading, spacing: 0) {
                    wallOfFameTitle
                    seeAllButton
                }
            }

            if isLoadingSupporters && supporters.isEmpty {
                HStack { Spacer(); ProgressView(); Spacer() }
                    .padding(.vertical, 24)
            } else if supporters.isEmpty, let supportersError {
                // A load that failed is not an empty wall (design review S38).
                VStack(spacing: 8) {
                    Text(supportersError)
                        .font(AppTheme.footnoteFont)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button {
                        Task { await loadSupporters() }
                    } label: {
                        Text(String(localized: "tipjar.retry", defaultValue: "Try Again"))
                            .font(AppTheme.subheadlineFont)
                            .foregroundStyle(AppTheme.brandText)
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            } else if supporters.isEmpty {
                Text(String(localized: "tipjar.wall_of_fame.empty",
                            defaultValue: "Be the first to support!"))
                    .font(AppTheme.subheadlineFont)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 24)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(supporters.prefix(20)) { entry in
                            supporterChip(entry: entry)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .padding(16)
        .background(AppTheme.cardBg, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius))
        .padding(.horizontal, 16)
    }

    private var wallOfFameTitle: some View {
        Text(String(localized: "tipjar.wall_of_fame.title", defaultValue: "Wall of Fame"))
            .font(AppTheme.headlineFont.weight(.bold))
            .accessibilityAddTraits(.isHeader)
    }

    /// The system's "See All" link: the words and a chevron, which says it opens a screen. Not
    /// offered when there is nothing to see (design review N13).
    @ViewBuilder
    private var seeAllButton: some View {
        if !supporters.isEmpty {
            Button {
                showingWallOfFame = true
            } label: {
                HStack(spacing: 4) {
                    Text(String(localized: "tipjar.wall_of_fame.see_all", defaultValue: "See All"))
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .font(AppTheme.subheadlineFont)
                .foregroundStyle(AppTheme.brandText)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            // "See All" alone does not say what of.
            .accessibilityLabel(String(localized: "tipjar.wall_of_fame.view_all", defaultValue: "See All Supporters"))
        }
    }

    private func supporterChip(entry: SupporterEntryDTO) -> some View {
        HStack(spacing: 6) {
            Text(entry.supporterTier?.emoji ?? "💛")
                .accessibilityHidden(true)
            Text(entry.displayName ?? String(localized: "tipjar.anonymous_supporter", defaultValue: "Anonymous"))
                .font(AppTheme.footnoteFont.weight(.medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(AppTheme.accent.opacity(0.12), in: Capsule())
    }

    private func loadSupporters() async {
        isLoadingSupporters = true
        defer { isLoadingSupporters = false }
        do {
            supporters = try await api.fetchSupporters(limit: 20)
            supportersError = nil
        } catch {
            // A cancelled load (the screen went away) is not a failure; what is shown stays.
            guard let message = store.explain(error, fallback: WallOfFameView.failureFallback) else { return }
            supportersError = message
        }
    }

    // MARK: - Restore Footer (Apple Guideline 3.1.1)

    private var restoreFooter: some View {
        VStack(spacing: 10) {
            Button {
                Task { await restorePurchases() }
            } label: {
                HStack(spacing: 6) {
                    if isRestoring {
                        ProgressView().controlSize(.small)
                    }
                    Text(String(localized: "tipjar_restore", defaultValue: "Restore Purchases"))
                        .font(AppTheme.subheadlineFont.weight(.semibold))
                }
            }
            // A bordered button, so it reads as a control and not as one more caption (design
            // review V7); the large size is the 44 pt target.
            .buttonStyle(.bordered)
            .controlSize(.large)
            .tint(AppTheme.brandText)
            .disabled(isBusy)

            if let restoreNotice {
                noticeRow(restoreNotice)
            }
        }
        .padding(.top, 12)
        .animation(Motion.quickFade, value: restoreNotice)
    }

    private func restorePurchases() async {
        isRestoring = true
        restoreNotice = nil
        defer { isRestoring = false }
        do {
            _ = try await supporterManager.restorePurchases()
            if supporterManager.supporterTier != nil {
                HapticManager.shared.trigger(.success)
                restoreNotice = TipNotice(
                    kind: .success,
                    text: String(localized: "tipjar.restore_success", defaultValue: "Purchases restored."))
                await loadSupporters()
            } else {
                restoreNotice = TipNotice(
                    kind: .info,
                    text: String(localized: "tipjar.restore_no_purchases",
                                 defaultValue: "No previous tip purchases found."))
            }
        } catch {
            let failure = SupporterManager.failure(for: error)
            guard let notice = TipNotice(failure: failure, restoring: true) else { return }
            if failure.isError { HapticManager.shared.trigger(.error) }
            restoreNotice = notice
        }
    }
}

// MARK: - SupporterTier display helpers (TipJar UI only)

extension SupporterTier {
    var emoji: String {
        switch self {
        case .coffee: return "☕"
        case .lunch: return "🍕"
        case .champion: return "💎"
        }
    }

    var displayName: String {
        switch self {
        case .coffee:
            return String(localized: "supporter.tier.coffee", defaultValue: "Coffee")
        case .lunch:
            return String(localized: "supporter.tier.lunch", defaultValue: "Lunch")
        case .champion:
            return String(localized: "supporter.tier.champion", defaultValue: "Champion")
        }
    }

    var benefitDescription: String {
        switch self {
        case .coffee:
            return String(localized: "tipjar.tier.coffee.benefit",
                          defaultValue: "A coffee for the dev")
        case .lunch:
            return String(localized: "tipjar.tier.lunch.benefit",
                          defaultValue: "A lunch + your name on the Wall of Fame")
        case .champion:
            return String(localized: "tipjar.tier.champion.benefit",
                          defaultValue: "Highlighted name + champion badge")
        }
    }
}
