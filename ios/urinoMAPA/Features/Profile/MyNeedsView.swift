import SwiftUI

struct MyNeedsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: DataStore
    @State private var profile: MyNeedsProfile
    @State private var showingDeleteConfirm = false
    /// The needs the chosen condition switched on, so that choosing another one (or none) takes
    /// back what it did, and only that, instead of leaving switches on that nobody chose (design review N23).
    @State private var needsSetByCondition: [WritableKeyPath<MyNeedsProfile, Bool>] = []

    init() {
        _profile = State(initialValue: MyNeedsProfile.load())
    }

    var body: some View {
        Form {
            // Nothing about the user's health is entered or stored before explicit consent
            // (GDPR art. 9); the profile controls only appear afterwards.
            if !profile.consentGiven {
                Section {
                    Text(String(localized: "needs_consent_text", defaultValue: "My Needs uses information about your health. By tapping “I agree” you give your explicit consent to storing it on this device and to sending the matching map filters (for example “ostomy-friendly”) with map searches, without your account. You must be at least 16. You can withdraw consent at any time with “Delete My Needs data”."))
                        .font(.subheadline)
                    if let privacyURL {
                        Link(String(localized: "Privacy Policy"), destination: privacyURL)
                            .font(.subheadline)
                    }
                    Button(String(localized: "needs_consent_agree", defaultValue: "I agree")) {
                        profile.consentGiven = true
                    }
                    .bold()
                } header: {
                    Text(String(localized: "needs_consent_title", defaultValue: "Your consent"))
                }
            } else {
                needsSections
            }

            if profile != MyNeedsProfile() {
                Section {
                    Button(String(localized: "needs_delete_button", defaultValue: "Delete My Needs data"), role: .destructive) {
                        showingDeleteConfirm = true
                    }
                }
            }
        }
        .navigationTitle(String(localized: "needs_nav_title", defaultValue: "My Needs"))
        .navigationBarTitleDisplayMode(.inline)
        .alert(String(localized: "needs_delete_title", defaultValue: "Delete My Needs data?"), isPresented: $showingDeleteConfirm) {
            Button(String(localized: "needs_delete_confirm", defaultValue: "Delete"), role: .destructive) {
                // An all-default profile is never stored (see onChange), so this deletes it.
                needsSetByCondition = []
                profile = MyNeedsProfile()
                store.resetFilters()
            }
            Button(String(localized: "action_cancel", defaultValue: "Cancel"), role: .cancel) {}
        } message: {
            Text(String(localized: "needs_delete_message", defaultValue: "Your condition and needs will be removed from this device, and map filters will no longer be switched on automatically."))
        }
        .onChange(of: profile.condition) { _, newCondition in
            applyConditionDefaults(newCondition)
        }
        .onChange(of: profile) { _, newValue in
            // Nothing entered means nothing to keep: don't leave an empty profile behind.
            if newValue == MyNeedsProfile() {
                MyNeedsProfile.delete()
            } else {
                newValue.save()
            }
            NotificationCenter.default.post(name: .myNeedsDidChange, object: nil)
        }
    }

    private var privacyURL: URL? {
        URL(string: String(localized: "legal_privacy_url", defaultValue: "https://urinomapa.com/privacy"))
    }

    @ViewBuilder
    private var needsSections: some View {
        // First, like Wi-Fi: the six needs below do nothing until this is on, and they used to
        // look active under a switch at the very end (design review S37).
        Section {
            Toggle(isOn: $profile.isEnabled) {
                Label(String(localized: "needs_auto_filter", defaultValue: "Auto-Filter Map"), systemImage: "sparkles")
                    .font(.body.bold())
            }
            .tint(AppTheme.brandText)
        } footer: {
            Text(profile.isEnabled
                ? String(localized: "needs_auto_filter_footer", defaultValue: "When enabled, the map automatically shows only toilets matching your needs.")
                : String(localized: "needs_auto_filter_footer_off", defaultValue: "Turn this on to choose what you need. The map then shows only matching toilets."))
        }

        // The answer only sets some of the switches below, so it is marked optional and says
        // so (design review N23). The condition and the needs follow the master switch.
        Section {
            Picker(String(localized: "needs_condition_label", defaultValue: "My Condition"), selection: $profile.condition) {
                ForEach(MedicalCondition.allCases) { condition in
                    Text(condition.label).tag(condition)
                }
            }
        } header: {
            Text(String(localized: "needs_condition_header", defaultValue: "Condition (Optional)"))
        } footer: {
            Text(String(localized: "needs_condition_footer", defaultValue: "Only pre-fills the needs below. Stays on this iPhone."))
        }
        .disabled(!profile.isEnabled)

        Section {
            needsToggle(
                icon: "bed.double.fill",
                text: String(localized: "needs_changing_places", defaultValue: "Changing Places (hoist and adult changing bench)"),
                color: .indigo,
                isOn: $profile.needsChangingPlaces
            )
            needsToggle(
                icon: "cross.case.fill",
                text: String(localized: "needs_ostomy", defaultValue: "Ostomy-Friendly (shelf, mirror)"),
                color: .mint,
                isOn: $profile.needsOstomyFriendly
            )
            needsToggle(
                icon: "door.left.hand.open",
                text: String(localized: "no_purchase_needed", defaultValue: "No Purchase Needed"),
                color: .green,
                isOn: $profile.needsSympathetic
            )
            needsToggle(
                icon: "stroller.fill",
                text: String(localized: "access_baby", defaultValue: "Baby Changing"),
                color: .pink,
                isOn: $profile.needsBabyChanging
            )
            needsToggle(
                icon: "figure.roll",
                text: String(localized: "access_wheelchair", defaultValue: "Wheelchair Accessible"),
                color: .blue,
                isOn: $profile.needsWheelchair
            )
            needsToggle(
                icon: "banknote",
                text: String(localized: "needs_free", defaultValue: "Free Toilets Only"),
                color: .orange,
                isOn: $profile.needsFreeOnly
            )
        } header: {
            Text(String(localized: "needs_requirements_header", defaultValue: "I Need"))
        } footer: {
            // The one privacy note: this screen used to say it twice, in the header card and at the end.
            Label {
                Text(String(localized: "needs_privacy_note", defaultValue: "Your condition never leaves this device. With auto-filter on, only the map filters it switches on (e.g. ostomy-friendly) are sent to our server, without your account, and they are not stored."))
            } icon: {
                Image(systemName: "lock.shield.fill")
                    .foregroundStyle(AppTheme.statusOpen)
            }
        }
        .tint(AppTheme.brandText)
        .disabled(!profile.isEnabled)
    }

    private func applyConditionDefaults(_ condition: MedicalCondition) {
        // Take back what the previous answer switched on.
        for keyPath in needsSetByCondition { profile[keyPath: keyPath] = false }
        needsSetByCondition = []

        let wanted: WritableKeyPath<MyNeedsProfile, Bool>?
        switch condition {
        case .pregnancy: wanted = \.needsBabyChanging
        case .ibd, .crohns, .colitis: wanted = \.needsSympathetic
        case .ostomy: wanted = \.needsOstomyFriendly
        case .none, .other: wanted = nil
        }
        // A need that was already on is the person's own, not the condition's: it stays when the answer changes.
        if let wanted, !profile[keyPath: wanted] {
            profile[keyPath: wanted] = true
            needsSetByCondition = [wanted]
        }
    }

    private func needsToggle(icon: String, text: String, color: Color, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .foregroundStyle(color)
                    .opacity(profile.isEnabled ? 1 : 0.4)
                    .frame(width: 24)
                Text(text)
                    .font(.subheadline)
                    // Disabled while Auto-Filter is off, and it should look it (design review S37).
                    .foregroundStyle(profile.isEnabled ? .primary : .secondary)
            }
        }
    }
}

extension Notification.Name {
    static let myNeedsDidChange = Notification.Name("myNeedsDidChange")
    static let startInAppNavigation = Notification.Name("startInAppNavigation")
}
