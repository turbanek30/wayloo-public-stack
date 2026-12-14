import SwiftUI

/// The support mailbox, written to from Settings and from a forgotten password.
enum SupportMail {
    static let address = "support@urinomapa.com"

    /// A new e-mail to support in the mail app; nil when the parts do not make a URL.
    static func url(subject: String, body: String) -> URL? {
        let encodedSubject = subject.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let encodedBody = body.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        return URL(string: "mailto:\(address)?subject=\(encodedSubject)&body=\(encodedBody)")
    }
}

struct SettingsScreen: View {
    @EnvironmentObject private var store: DataStore
    @AppStorage("profileShowAuthor") private var showAuthorName = true
    /// Whether the walk's Live Activity names the toilet (design review N10). On by default, as
    /// `NavigationLiveActivityManager.showsDestinationName` reads it.
    @AppStorage(NavigationLiveActivityManager.showsDestinationNameKey) private var showsNameOnLockScreen = true
    @State private var showingLoginSheet = false
    @State private var showingSignupSheet = false
    @State private var showingDeleteAlert = false
    @State private var showingSignOutAlert = false
    /// The account is being deleted: the form is off until the Worker has answered (design review V33).
    @State private var isDeleting = false
    @State private var profileName = ""
    @State private var isSavingName = false
    /// The answer to the last Save, under the field until the next edit.
    @State private var nameStatus: NameStatus?
    @State private var isSavingAuthorPreference = false
    /// The switch was just put back after a failure. That change is not a new request.
    @State private var isRevertingAuthorPreference = false
    @State private var failure: AccountFailure?
    @State private var showingFailure = false
    /// Refresh Map is running: its row shows progress and is off until the Worker has answered (design review P8).
    @State private var isRefreshingMap = false
    /// The answer to the last Refresh Map, under its title until the next one.
    @State private var refreshStatus: RefreshStatus?
    @State private var showingMailFailure = false
    @StateObject private var supporterManager = SupporterManager.shared
    @Environment(\.dismiss) private var dismiss

    private enum NameStatus: Equatable {
        case saved
        case failed(String)
    }

    private enum RefreshStatus {
        case updated
        case failed
    }

    /// What an alert on this screen is about, kept after it closes so its text does not change
    /// while it animates away. Its Try Again does the same again.
    private struct AccountFailure {
        enum Action {
            case deleteAccount
            /// The value the person had switched "Show My Name" to.
            case authorPreference(Bool)
        }

        let action: Action
        let message: String

        var title: String {
            switch action {
            case .deleteAccount:
                String(localized: "settings_delete_account_failed_title", defaultValue: "Couldn't Delete Account")
            case .authorPreference:
                String(localized: "settings_author_failed_title", defaultValue: "Couldn't Change Setting")
            }
        }
    }

    // Localized so Czech users get the Czech pages under /cs/.
    private let privacyURL = URL(string: String(localized: "legal_privacy_url", defaultValue: "https://urinomapa.com/privacy"))
    private let termsURL = URL(string: String(localized: "legal_terms_url", defaultValue: "https://urinomapa.com/terms"))
    private let dataSourcesURL = URL(string: String(localized: "legal_data_sources_url", defaultValue: "https://urinomapa.com/terms#data-sources"))
    private let openStreetMapURL = URL(string: "https://www.openstreetmap.org/copyright")
    private let timezoneDataURL = URL(string: "https://github.com/evansiroky/timezone-boundary-builder/blob/master/DATA_LICENSE")

    private var isSignedIn: Bool { store.currentUser != nil }
    private var trimmedProfileName: String {
        profileName.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var currentStoredName: String {
        store.currentUser?.publicDisplayName ?? ""
    }
    private var canSaveName: Bool {
        isSignedIn && !trimmedProfileName.isEmpty && trimmedProfileName != currentStoredName
            && !isSavingName
    }

    var body: some View {
        Form {
            // Grouped by what the rows are about: Account, Hidden, Health and accessibility, Tip Jar,
            // Help and legal, and the two ways out at the end (design review S13). The headers are
            // the system's own: a custom gray at caption size read 2.9:1 (S24).
            Section(String(localized: "Account")) {
                if isSignedIn {
                    // Rows of their own, so what the account is and how it signed in read as a pair
                    // (design review S53).
                    LabeledContent(
                        String(localized: "auth_email", defaultValue: "Email"),
                        value: store.currentUser?.email ?? "")
                    if let method = store.signInMethod {
                        LabeledContent(
                            String(localized: "settings_sign_in_method", defaultValue: "Signed In With"),
                            value: method.label)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "Display Name"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack {
                            TextField(String(localized: "settings_name_placeholder", defaultValue: "Your name"), text: $profileName)
                                .textContentType(.name)
                                .disabled(isSavingName)

                            Button {
                                saveName()
                            } label: {
                                // The word stays, hidden, so the button does not change width while it works.
                                Text(String(localized: "Save"))
                                    .opacity(isSavingName ? 0 : 1)
                                    .overlay { if isSavingName { ProgressView() } }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AppTheme.brandFill)
                            .disabled(!canSaveName)
                        }

                        nameStatusLine
                    }
                    .padding(.vertical, 4)
                    // The answer fades in under the field and the row grows to it (design review
                    // P19). It stays until the next edit, which clears it: no timer to outlive it.
                    .animation(Motion.reveal, value: nameStatus)
                    // Felt as the line appears (design review P4).
                    .sensoryFeedback(trigger: nameStatus) { _, new in
                        switch new {
                        case .saved: .success
                        case .failed: .error
                        case nil: nil
                        }
                    }
                } else {
                    VStack(spacing: 12) {
                        Text(String(localized: "settings_guest_sync", defaultValue: "Sign in to sync your toilets and reviews across all your devices."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.vertical, 8)

                        Button {
                            showingLoginSheet = true
                        } label: {
                            Label(String(localized: "auth_sign_in", defaultValue: "Sign In"), systemImage: "person.fill.checkmark")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PlayfulButtonStyle(role: .primary))

                        Button {
                            showingSignupSheet = true
                        } label: {
                            Label(String(localized: "auth_create_account", defaultValue: "Create Account"), systemImage: "person.badge.plus")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PlayfulButtonStyle(role: .secondary))
                    }
                    .padding(.vertical, 4)
                }

                Toggle(isOn: $showAuthorName) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(String(localized: "settings_show_name", defaultValue: "Show My Name"))
                            if isSavingAuthorPreference { ProgressView().controlSize(.small) }
                        }
                        Text(authorPreferenceDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
                .disabled(isSavingAuthorPreference)
                // The tab bar no longer sets a tint, so a switch is system green unless it says otherwise.
                .tint(AppTheme.brandText)
            }

            Section {
                NavigationLink {
                    BlocklistView(kind: .users)
                } label: {
                    blocklistRowLabel(
                        String(localized: "settings_blocked_users_row", defaultValue: "Blocked Users"),
                        symbol: "person.slash", count: store.blocklist.userIds.count)
                }
                NavigationLink {
                    BlocklistView(kind: .pins)
                } label: {
                    blocklistRowLabel(
                        String(localized: "settings_hidden_pins_row", defaultValue: "Hidden Toilets"),
                        symbol: "eye.slash", count: store.blocklist.toiletIds.count)
                }
            } header: {
                Text(String(localized: "settings_hidden_section_header", defaultValue: "Hidden on This iPhone"))
            } footer: {
                Text(String(
                    localized: "settings_hidden_section_footer",
                    defaultValue: "Blocking and hiding change only what you see on this iPhone."))
            }

            Section {
                NavigationLink {
                    MyNeedsView()
                } label: {
                    HStack {
                        Label(String(localized: "needs_nav_title", defaultValue: "My Needs"), systemImage: "heart.text.clipboard")
                            .foregroundColor(.primary)
                        Spacer()
                        if MyNeedsProfile.load().isActive {
                            Text(String(localized: "status_active", defaultValue: "Active"))
                                .font(.caption.bold())
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(AppTheme.successOn)
                                .clipShape(Capsule())
                        }
                    }
                }

                Toggle(isOn: $showsNameOnLockScreen) {
                    Label(
                        String(localized: "settings_lock_screen_name", defaultValue: "Show Toilet Name on Lock Screen"),
                        systemImage: "lock.iphone")
                        .foregroundStyle(.primary)
                }
                .toggleStyle(.switch)
                // The tab bar no longer sets a tint, so a switch is system green unless it says otherwise.
                .tint(AppTheme.brandText)
                // A walk under way is redrawn at once: the switch is most likely turned off right
                // after the name was seen on the Lock Screen.
                .onChange(of: showsNameOnLockScreen) {
                    NavigationLiveActivityManager.shared.lockScreenPrivacyDidChange()
                }
            } header: {
                Text(String(localized: "needs_section_header", defaultValue: "Health and Accessibility"))
            } footer: {
                // Why it is here, in one line: whom it protects.
                Text(String(
                    localized: "settings_lock_screen_name_footer",
                    defaultValue: "When off, the Lock Screen says only “Destination”, so people with IBD or a stoma can keep a trip to the toilet private."))
            }

            // No header: the row names itself, and "Support WayLoo" over it sounded like the
            // support contact two sections down (design review S13).
            Section {
                // Pushed, as its chevron promises: a sheet here stacked on the Settings sheet, and
                // its only way out was a prominent checkmark (design review S7).
                NavigationLink {
                    TipJarView()
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: "tipjar.settings_row_title", defaultValue: "Tip Jar"))
                                .foregroundColor(.primary)
                            if let tier = supporterManager.supporterTier {
                                HStack(spacing: 4) {
                                    Text(tier.emoji).accessibilityHidden(true)
                                    Text(String(localized: "tipjar.supporter_status", defaultValue: "\(tier.displayName) Supporter"))
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            } else {
                                Text(String(localized: "tipjar.settings_row_subtitle", defaultValue: "Buy the dev a coffee"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } icon: {
                        Image(systemName: "heart.fill")
                            .foregroundColor(.pink)
                    }
                }
            }

            Section(String(localized: "settings_help_section", defaultValue: "Help and Legal")) {
                Button(action: refreshMap) {
                    HStack(spacing: 12) {
                        // The glyph gives way to progress while the map reloads.
                        ZStack {
                            Image(systemName: "arrow.clockwise").opacity(isRefreshingMap ? 0 : 1)
                            if isRefreshingMap { ProgressView() }
                        }
                        .foregroundStyle(AppTheme.brandText)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: "settings_refresh_map", defaultValue: "Refresh Map Data"))
                                .foregroundStyle(AppTheme.brandText)
                            refreshStatusLine
                        }
                    }
                }
                .disabled(isRefreshingMap)

                Button(action: contactSupport) {
                    ExternalRowLabel(
                        title: String(localized: "Contact Support"), systemImage: "envelope",
                        detail: String(localized: "settings_contact_support_detail", defaultValue: "Opens your email app"))
                }
                if let privacyURL {
                    Link(destination: privacyURL) {
                        ExternalRowLabel(title: String(localized: "Privacy Policy"), systemImage: "doc.text")
                    }
                }
                if let termsURL {
                    Link(destination: termsURL) {
                        ExternalRowLabel(title: String(localized: "Terms of Service"), systemImage: "list.bullet.rectangle")
                    }
                }
                // Attribution for the toilet data (OpenStreetMap ODbL, city open data).
                if let dataSourcesURL {
                    Link(destination: dataSourcesURL) {
                        ExternalRowLabel(
                            title: String(localized: "settings_data_sources", defaultValue: "Data sources"), systemImage: "server.rack")
                    }
                }
                if let openStreetMapURL {
                    Link(destination: openStreetMapURL) {
                        ExternalRowLabel(title: "© OpenStreetMap contributors", systemImage: nil, isCredit: true)
                    }
                }
                if let timezoneDataURL {
                    Link(destination: timezoneDataURL) {
                        ExternalRowLabel(
                            title: "timezone-boundary-builder · ODbL 1.0", systemImage: nil, isCredit: true,
                            detail: String(localized: "timezone_data_credit"))
                    }
                }
            }

            if isSignedIn {
                // The two ways out, last and apart from the rest (design review S13).
                Section {
                    Button(role: .destructive) {
                        showingSignOutAlert = true
                    } label: {
                        Label(String(localized: "auth_sign_out", defaultValue: "Sign Out"), systemImage: "rectangle.portrait.and.arrow.right")
                    }
                    // The role colors the word; the glyph takes the tint, which is teal on this screen.
                    .tint(.red)
                }

                Section {
                    Button(role: .destructive) {
                        showingDeleteAlert = true
                    } label: {
                        if isDeleting {
                            HStack(spacing: 12) {
                                ProgressView()
                                Text(String(localized: "settings_deleting_account", defaultValue: "Deleting Account…"))
                            }
                        } else {
                            Label(String(localized: "settings_delete_account", defaultValue: "Delete Account"), systemImage: "trash")
                        }
                    }
                    .tint(.red)
                } footer: {
                    // What the backend deletes (src/services/deletion.ts): the toilets are handed to
                    // an anonymous owner, because other people's reviews point at them.
                    Text(String(
                        localized: "settings_delete_account_footer",
                        defaultValue: "Permanently deletes your account, reviews and verifications. Toilets you added stay on the map without your name."))
                }
            }

            #if DEBUG
            // Last, below the account's ways out: a developer's switch is not part of the product.
            BackendDeveloperSection()
            #endif
        }
        // Nothing to change or leave through while the Worker is deleting the account.
        .disabled(isDeleting)
        .navigationBarBackButtonHidden(isDeleting)
        .navigationTitle(String(localized: "Settings"))
        .alert(String(localized: "auth_sign_out_confirm", defaultValue: "Are you sure you want to sign out?"), isPresented: $showingSignOutAlert) {
            Button(String(localized: "action_cancel", defaultValue: "Cancel"), role: .cancel) {}
            Button(String(localized: "auth_sign_out", defaultValue: "Sign Out"), role: .destructive) {
                Task {
                    await store.signOut()
                    HapticManager.shared.trigger(.medium)
                    dismiss()
                }
            }
        }
        .alert(String(localized: "Delete_Account_Prompt", defaultValue: "Delete Account?"), isPresented: $showingDeleteAlert) {
            Button(String(localized: "Delete"), role: .destructive) {
                deleteAccount()
            }
            Button(String(localized: "action_cancel", defaultValue: "Cancel"), role: .cancel) {}
        } message: {
            Text(String(localized: "settings_delete_account_message", defaultValue: "This action cannot be undone. Your account, reviews and verifications will be deleted. Toilets you added stay on the map without your name."))
        }
        // On this screen, not the root's: that one is the app's, and says nothing at all for an
        // offline phone (design review V33).
        .alert(failure?.title ?? "", isPresented: $showingFailure, presenting: failure) { failure in
            Button(String(localized: "delete_toilet_retry", defaultValue: "Try Again")) {
                retry(failure.action)
            }
            Button(String(localized: "action_cancel", defaultValue: "Cancel"), role: .cancel) {}
        } message: { failure in
            Text(failure.message)
        }
        // Without a mail app set up the tap opens nothing; the address is there to copy instead.
        .alert(
            String(localized: "settings_mail_failed_title", defaultValue: "Couldn't Open Email"),
            isPresented: $showingMailFailure
        ) {
            Button(String(localized: "settings_mail_copy", defaultValue: "Copy Address")) {
                UIPasteboard.general.string = SupportMail.address
                HapticManager.shared.trigger(.success)
            }
            Button(String(localized: "action_cancel", defaultValue: "Cancel"), role: .cancel) {}
        } message: {
            Text(String(
                localized: "settings_mail_failed_message",
                defaultValue: "Write to \(SupportMail.address) from any email app."))
        }
        .sheet(isPresented: $showingLoginSheet) {
            AuthSheetView(mode: .login) {
                showingLoginSheet = false
            }
            .environmentObject(store)
        }
        .sheet(isPresented: $showingSignupSheet) {
            AuthSheetView(mode: .signup) {
                showingSignupSheet = false
            }
            .environmentObject(store)
        }
        .onAppear(perform: syncProfileName)
        .onChange(of: store.currentUser?.id) { _, _ in
            syncProfileName()
        }
        .onChange(of: profileName) { _, _ in
            nameStatus = nil
        }
        .onChange(of: showAuthorName) { oldValue, newValue in
            guard !isRevertingAuthorPreference else {
                isRevertingAuthorPreference = false
                return
            }
            saveAuthorPreference(newValue, was: oldValue)
        }
    }

    /// Says which name new places and reviews carry, so "Show My Name" is not a promise
    /// without a name behind it.
    private var authorPreferenceDescription: String {
        if showAuthorName, let name = store.currentUser?.publicDisplayName {
            return String(
                localized: "settings_privacy_description_named",
                defaultValue: "New toilets and reviews show you as: \(name)")
        }
        if showAuthorName {
            guard isSignedIn else {
                return String(localized: "settings_privacy_description", defaultValue: "New contributions will include your display name.")
            }
            return String(
                localized: "settings_privacy_description_unnamed",
                defaultValue: "You have no display name yet, so new toilets and reviews show as anonymous.")
        }
        return String(
            localized: "settings_privacy_description_anonymous",
            defaultValue: "New toilets and reviews will show as anonymous.")
    }

    /// What the last Refresh Map did, in words under its title: the haptic alone said nothing to
    /// someone who looked away, and a failure looked the same as success (design review P8).
    @ViewBuilder
    private var refreshStatusLine: some View {
        switch refreshStatus {
        case .updated:
            Label(
                String(localized: "settings_refresh_map_done", defaultValue: "Map updated"),
                systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(AppTheme.brandText)
        case .failed:
            Label(
                String(localized: "settings_refresh_map_failed", defaultValue: "Couldn't refresh. Check your connection and try again."),
                systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(AppTheme.errorText)
        case nil:
            EmptyView()
        }
    }

    private func blocklistRowLabel(_ title: String, symbol: String, count: Int) -> some View {
        HStack {
            Label(title, systemImage: symbol)
                .foregroundColor(.primary)
            Spacer()
            if count > 0 {
                Text(count, format: .number)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Only a name the person chose. The e-mail address is never offered here: one tap on
    /// Save would publish it as their name.
    private func syncProfileName() {
        profileName = store.currentUser?.publicDisplayName ?? ""
    }

    @ViewBuilder
    private var nameStatusLine: some View {
        switch nameStatus {
        case .saved:
            Label(
                String(localized: "settings_name_updated_confirm", defaultValue: "Name updated"),
                systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(AppTheme.brandText)
                .transition(.opacity)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(AppTheme.errorText)
                .transition(.opacity)
        case nil:
            EmptyView()
        }
    }

    /// The haptic follows what the Worker answered, not the tap (design review P8).
    private func refreshMap() {
        guard !isRefreshingMap else { return }
        isRefreshingMap = true
        refreshStatus = nil
        Task {
            let refreshed = await store.refreshToilets()
            isRefreshingMap = false
            refreshStatus = refreshed ? .updated : .failed
            HapticManager.shared.trigger(refreshed ? .success : .error)
            // The line under the title is silent for VoiceOver.
            VoiceOverAnnouncement.post(
                refreshed
                    ? String(localized: "settings_refresh_map_done", defaultValue: "Map updated")
                    : String(localized: "settings_refresh_map_failed", defaultValue: "Couldn't refresh. Check your connection and try again."),
                urgent: true)
        }
    }

    private func contactSupport() {
        let subject = "WayLoo Support Request"
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        let body = "\n\n--- Device Info ---\nApp Version: \(appVersion)\nOS: iOS \(UIDevice.current.systemVersion)"
        guard let url = SupportMail.url(subject: subject, body: body) else {
            showingMailFailure = true
            return
        }
        Task {
            if await !UIApplication.shared.open(url) { showingMailFailure = true }
        }
    }

    private func saveName() {
        guard canSaveName else { return }
        isSavingName = true
        nameStatus = nil
        Task {
            let result = await store.updateDisplayName(profileName)
            isSavingName = false
            switch result {
            case .done:
                nameStatus = .saved
                // The line under the field is silent for VoiceOver.
                VoiceOverAnnouncement.post(
                    String(localized: "settings_name_updated_confirm", defaultValue: "Name updated"), urgent: true)
            case .failed(let message):
                nameStatus = .failed(message)
                VoiceOverAnnouncement.post(message, urgent: true)
            }
        }
    }

    /// The switch is already where the person put it. If the Worker does not follow, it goes
    /// back, so it never claims what the server does not do.
    private func saveAuthorPreference(_ newValue: Bool, was oldValue: Bool) {
        let snapshot = store.currentUser
        isSavingAuthorPreference = true
        Task {
            let result = await store.applyAuthorPreference(showName: newValue, userOverride: snapshot)
            isSavingAuthorPreference = false
            if case .failed(let message) = result {
                HapticManager.shared.trigger(.error)
                isRevertingAuthorPreference = true
                showAuthorName = oldValue
                show(AccountFailure(action: .authorPreference(newValue), message: message))
            }
        }
    }

    private func deleteAccount() {
        guard !isDeleting else { return }
        isDeleting = true
        // Low priority, behind whatever the tap on the alert's button read out.
        VoiceOverAnnouncement.post(String(localized: "settings_deleting_account", defaultValue: "Deleting Account…"))
        Task {
            let result = await store.deleteAccount()
            isDeleting = false
            // Done: the account is gone and this screen with it. The guest screen confirms.
            if case .failed(let message) = result {
                HapticManager.shared.trigger(.error)
                show(AccountFailure(action: .deleteAccount, message: message))
            }
        }
    }

    private func show(_ failure: AccountFailure) {
        self.failure = failure
        showingFailure = true
    }

    private func retry(_ action: AccountFailure.Action) {
        switch action {
        case .deleteAccount:
            // They confirmed it a moment ago and chose to try again.
            deleteAccount()
        case .authorPreference(let value):
            showAuthorName = value
        }
    }
}

/// The label of a row that leaves the app, for a link or the mail composer: `arrow.up.right` at
/// the trailing edge, where a row that pushes a screen has its chevron (design review N12). A
/// credit is a footnote-sized line, as it was before it became a row.
private struct ExternalRowLabel: View {
    let title: String
    let systemImage: String?
    var isCredit = false
    var detail: String?

    var body: some View {
        HStack(spacing: 12) {
            if let systemImage {
                Label {
                    titleAndDetail
                } icon: {
                    Image(systemName: systemImage)
                }
            } else {
                titleAndDetail
            }
            Spacer(minLength: 8)
            Image(systemName: "arrow.up.right")
                .font(.footnote.weight(.semibold))
                // Concrete label colors: the hierarchical styles take the teal tint inside a Button or Link.
                .foregroundStyle(Color(uiColor: .tertiaryLabel))
                .accessibilityHidden(true)
        }
        .font(isCredit ? Font.footnote : nil)
        // Contact Support is a button, not a link: VoiceOver says what it does through its detail.
        .contentShape(.rect)
    }

    private var titleAndDetail: some View {
        VStack(alignment: .leading, spacing: 2) {
            if isCredit, let detail {
                Text(detail).font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
            }
            Text(title).foregroundStyle(isCredit ? AppTheme.brandText : .primary)
            if !isCredit, let detail {
                Text(detail).font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
            }
        }
    }
}
