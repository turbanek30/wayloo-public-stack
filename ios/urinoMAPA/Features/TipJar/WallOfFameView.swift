import SwiftUI

struct WallOfFameView: View {
    @EnvironmentObject private var store: DataStore
    @State private var supporters: [SupporterEntryDTO] = []
    @State private var isLoading = false
    /// Why the last load failed, in the person's language. Set only when it did, so a failure is
    /// never drawn as the empty wall (design review S38).
    @State private var errorMessage: String?

    private let api = CloudflareService()

    private var grouped: [(tier: SupporterTier, entries: [SupporterEntryDTO])] {
        // Champion → Lunch → Coffee
        let order: [SupporterTier] = [.champion, .lunch, .coffee]
        return order.compactMap { tier in
            let entries = supporters.filter { $0.supporterTier == tier }
            return entries.isEmpty ? nil : (tier, entries)
        }
    }

    var body: some View {
        Group {
            if isLoading && supporters.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if supporters.isEmpty, let errorMessage {
                failedState(message: errorMessage)
            } else if supporters.isEmpty {
                emptyState
            } else {
                List {
                    ForEach(grouped, id: \.tier) { group in
                        Section(header: sectionHeader(tier: group.tier)) {
                            ForEach(group.entries) { entry in
                                row(entry: entry)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle(String(localized: "tipjar.wall_of_fame.nav_title", defaultValue: "Wall of Fame"))
        .navigationBarTitleDisplayMode(.inline)
        .animation(Motion.quickFade, value: supporters.count)
        .task { await load() }
        .refreshable { await load() }
    }

    /// What a failed load says when there is no earlier list to keep showing.
    static var failureFallback: String {
        String(
            localized: "tipjar.wall_of_fame.failed",
            defaultValue: "Supporters couldn't be loaded. Check your connection and try again.")
    }

    /// The description of the failed state: the title already says what failed, so this is only the
    /// next step (design review S38). The Tip Jar's preview has no title and keeps the full sentence.
    private static var failureHint: String {
        String(
            localized: "tipjar.wall_of_fame.failed_hint",
            defaultValue: "Check your connection and try again.")
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(String(localized: "tipjar.wall_of_fame.empty", defaultValue: "Be the first to support!"),
                  systemImage: "heart")
        }
    }

    private func failedState(message: String) -> some View {
        ContentUnavailableView {
            Label(String(localized: "tipjar.wall_of_fame.failed_title", defaultValue: "Couldn't Load Supporters"),
                  systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
                .font(AppTheme.bodyFont)
        } actions: {
            Button(String(localized: "tipjar.retry", defaultValue: "Try Again")) {
                Task { await load() }
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.brandFill)
        }
    }

    private func sectionHeader(tier: SupporterTier) -> some View {
        HStack(spacing: 6) {
            Text(tier.emoji)
                .accessibilityHidden(true)
            Text(tier.displayName)
                .font(AppTheme.subheadlineFont.weight(.bold))
        }
    }

    private func row(entry: SupporterEntryDTO) -> some View {
        // No emoji: the section header above the rows already carries their tier's.
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.displayName ?? String(localized: "tipjar.anonymous_supporter", defaultValue: "Anonymous"))
                    .font(AppTheme.bodyFont.weight(entry.supporterTier == .champion ? .bold : .medium))
                    .foregroundStyle(entry.supporterTier == .champion ? AppTheme.brandText : .primary)
                if let date = entry.purchasedAt {
                    Text(date, style: .date)
                        .font(AppTheme.captionFont)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
        // Name and date in one stop.
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            supporters = try await api.fetchSupporters(limit: nil)
            errorMessage = nil
        } catch {
            // A cancelled load (the screen went away) is not a failure; what is shown stays.
            guard let message = store.explain(error, fallback: Self.failureHint) else { return }
            errorMessage = message
        }
    }
}
