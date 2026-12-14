import SwiftUI

/// Settings > Blocked users and Hidden pins: what this iPhone hides, and the way back for each
/// entry, or for all of them. Only ids are stored, so an entry shows the name saved when it was
/// hidden, and a neutral label when there is none (entries from before names were kept).
struct BlocklistView: View {
    enum Kind {
        case users
        case pins
    }

    let kind: Kind
    @EnvironmentObject private var store: DataStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var confirmingBulkChange = false

    private var entries: [BlocklistEntry] {
        kind == .users ? store.blocklist.blockedUsers : store.blocklist.hiddenPins
    }

    var body: some View {
        List {
            if !entries.isEmpty {
                Section {
                    ForEach(entries) { entry in
                        row(entry)
                    }
                } footer: {
                    Text(footer)
                }

                Section {
                    // Rebuilding a list one entry at a time means finding each one again, so the
                    // bulk change asks first. A single row stays immediate.
                    Button(allTitle) { confirmingBulkChange = true }
                }
            }
        }
        .overlay {
            if entries.isEmpty {
                ContentUnavailableView {
                    Label(emptyTitle, systemImage: kind == .users ? "person.slash" : "eye.slash")
                } description: {
                    Text(emptyMessage)
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(allConfirmTitle, isPresented: $confirmingBulkChange, titleVisibility: .visible) {
            Button(allTitle, role: .destructive) {
                change { kind == .users ? store.unblockAllUsers() : store.unhideAllPins() }
            }
            Button(String(localized: "action_cancel", defaultValue: "Cancel"), role: .cancel) {}
        } message: {
            Text(allConfirmMessage)
        }
    }

    private func row(_ entry: BlocklistEntry) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 12))
        let name = entry.label ?? neutralName
        return layout {
            Text(name)
                .foregroundStyle(entry.label == nil ? .secondary : .primary)
            if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 0)
            }
            Button {
                change { remove(entry) }
            } label: {
                Text(actionTitle)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
            // Borderless: only the button takes the tap, not the whole row.
            .buttonStyle(.borderless)
            .accessibilityLabel(actionLabel(for: name))
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(actionTitle) { change { remove(entry) } }
                .tint(AppTheme.brandFill)
        }
    }

    private func remove(_ entry: BlocklistEntry) {
        switch kind {
        case .users: store.unblockUser(id: entry.id)
        case .pins: store.unhidePin(id: entry.id)
        }
    }

    private func change(_ action: () -> Void) {
        HapticManager.shared.trigger(.selection)
        withAnimation(reduceMotion ? nil : Motion.quickFade, action)
    }

    // MARK: Wording

    private var title: String {
        switch kind {
        case .users: String(localized: "settings_blocked_users_row", defaultValue: "Blocked Users")
        case .pins: String(localized: "settings_hidden_pins_row", defaultValue: "Hidden Toilets")
        }
    }

    private var footer: String {
        switch kind {
        case .users:
            String(
                localized: "blocklist_users_footer",
                defaultValue: "Their toilets and reviews show up again once you unblock them.")
        case .pins:
            String(
                localized: "blocklist_pins_footer",
                defaultValue: "Toilets you reported are hidden here too.")
        }
    }

    private var emptyTitle: String {
        switch kind {
        case .users: String(localized: "blocklist_users_empty_title", defaultValue: "No Blocked Users")
        case .pins: String(localized: "blocklist_pins_empty_title", defaultValue: "No Hidden Toilets")
        }
    }

    private var emptyMessage: String {
        switch kind {
        case .users:
            String(
                localized: "blocklist_users_empty_message",
                defaultValue: "Users you block from a toilet or a review appear here.")
        case .pins:
            String(
                localized: "blocklist_pins_empty_message",
                defaultValue: "Toilets you hide from a toilet card appear here.")
        }
    }

    private var neutralName: String {
        switch kind {
        case .users: String(localized: "blocklist_user_unnamed", defaultValue: "Unknown user")
        case .pins: String(localized: "blocklist_pin_unnamed", defaultValue: "Hidden toilet")
        }
    }

    private var actionTitle: String {
        switch kind {
        case .users: String(localized: "action_unblock", defaultValue: "Unblock")
        case .pins: String(localized: "action_unhide", defaultValue: "Show Again")
        }
    }

    private var allTitle: String {
        switch kind {
        case .users: String(localized: "action_unblock_all", defaultValue: "Unblock All")
        case .pins: String(localized: "action_unhide_all", defaultValue: "Show All Again")
        }
    }

    private var allConfirmTitle: String {
        switch kind {
        case .users: String(localized: "blocklist_unblock_all_confirm_title", defaultValue: "Unblock all users?")
        case .pins: String(localized: "blocklist_unhide_all_confirm_title", defaultValue: "Show all hidden toilets again?")
        }
    }

    private var allConfirmMessage: String {
        switch kind {
        case .users:
            String(
                localized: "blocklist_unblock_all_confirm_message",
                defaultValue: "Their toilets and reviews show up again. You can block them again from a toilet or a review.")
        case .pins:
            String(
                localized: "blocklist_unhide_all_confirm_message",
                defaultValue: "They show up on your map and in search again.")
        }
    }

    /// VoiceOver reads which entry the button belongs to.
    private func actionLabel(for name: String) -> String {
        switch kind {
        case .users: String(localized: "unblock_a11y", defaultValue: "Unblock \(name)")
        case .pins: String(localized: "unhide_a11y", defaultValue: "Show \(name) again")
        }
    }
}
