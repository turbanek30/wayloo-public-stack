import CoreLocation
import SwiftUI

/// One stack for the signed-in profile and the guest screen, with Settings pushed on it. Only the
/// root swaps: a guest who signs in from the Tip Jar (Profile > Settings > Tip Jar) would otherwise
/// lose the stack, the Tip Jar and its sign-in sheet together with the guest screen, and the
/// purchase that was waiting for the sign-in would never resume (design review S16).
struct ProfileScreen: View {
    @EnvironmentObject private var store: DataStore
    @State private var showingSettings = false

    var body: some View {
        NavigationStack {
            Group {
                if store.currentUser != nil {
                    SignedInProfileView(showingSettings: $showingSettings)
                } else {
                    GuestLoginScreen(showingSettings: $showingSettings)
                }
            }
            // Pushed, not a sheet: the sign-in sheets that Settings and its Tip Jar open would
            // have stacked on it (design review S7).
            .navigationDestination(isPresented: $showingSettings) {
                SettingsScreen()
            }
        }
        // Only when the account ends, not when it begins: a sign-out or a deleted account must not
        // leave the flag on, or the next sign-in would open straight on Settings, but a sign-in
        // from inside Settings has to stay there.
        .onChange(of: store.currentUser?.id) { _, new in
            if new == nil { showingSettings = false }
        }
    }
}

/// The profile of someone who is signed in. The root of the stack in `ProfileScreen`, which owns
/// the Settings flag.
private struct SignedInProfileView: View {
    @EnvironmentObject private var store: DataStore
    @Binding var showingSettings: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [AppTheme.brandFill, AppTheme.secondaryOn],
                                    startPoint: .topLeading, endPoint: .bottomTrailing)
                            )
                            .frame(width: 80, height: 80)
                            .shadow(color: AppTheme.accent.opacity(0.3), radius: 10, y: 5)

                        // Fixed sizes: the letter and the glyph sit in the 80-pt circle, which does not grow.
                        Group {
                            if let avatarLetter {
                                Text(avatarLetter)
                            } else {
                                // No name to take a letter from (Sign in with Apple can withhold it).
                                Image(systemName: "person.fill")
                            }
                        }
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        // The name is right below: a lone letter is not worth a stop.
                        .accessibilityHidden(true)
                    }

                    VStack(spacing: 4) {
                        Text(displayName)
                            .font(AppTheme.title3Font)

                        if let email = store.currentUser?.email {
                            Text(email)
                                .font(AppTheme.subheadlineFont)
                                .foregroundStyle(.secondary)
                        }

                        statsLine
                    }
                }
                .padding(.vertical, 8)

                // My Needs quick access
                NavigationLink {
                    MyNeedsView()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "heart.text.clipboard")
                            .font(.title2)
                            .foregroundStyle(AppTheme.brandText)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(localized: "needs_nav_title", defaultValue: "My Needs"))
                                .font(AppTheme.subheadlineFont.weight(.bold))
                                .foregroundStyle(.primary)
                            Text(String(localized: "needs_profile_hint", defaultValue: "Personalize the map for your condition"))
                                .font(AppTheme.captionFont)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .padding()
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )
                }
                .buttonStyle(.plain)

                // Recent Activity
                VStack(alignment: .leading, spacing: 16) {
                    Text(String(localized: "my_submissions_title", defaultValue: "My Submissions"))
                        .font(AppTheme.headlineFont)

                    StyledCard {
                        if store.ownToilets.isEmpty {
                            VStack(spacing: 12) {
                                Text(String(localized: "No submissions yet. Start mapping!"))
                                    .font(AppTheme.subheadlineFont)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                AddToiletButton()
                            }
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 8)
                        } else {
                            VStack(spacing: 0) {
                                ForEach(store.ownToilets.prefix(3)) { toilet in
                                    ContributionRowButton(toilet: toilet, verticalPadding: 12)

                                    if toilet.id != store.ownToilets.prefix(3).last?.id {
                                        Divider()
                                    }
                                }

                                NavigationLink {
                                    MySubmissionsView()
                                } label: {
                                    Text(
                                        String(
                                            localized: "View All (%lld)",
                                            defaultValue: "View All (\(store.ownToilets.count))"
                                        )
                                    )
                                    .font(AppTheme.footnoteFont.weight(.bold))
                                    .foregroundStyle(AppTheme.brandText)
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, 12)
                                }
                            }
                        }
                    }
                }
            }
            // The edges of the screen, and on an iPad a column instead of tiles 500 pt wide
            // (design review S25).
            .padding(.horizontal)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 30)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(String(localized: "Profile"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                SettingsToolbarButton(isPresented: $showingSettings)
            }
        }
    }

    /// The name this account chose, or a neutral title: the name is not the e-mail address and
    /// not "Guest", which is what a signed-in account with no name used to be called (design review S53).
    private var displayName: String {
        store.currentUser?.publicDisplayName
            ?? String(localized: "profile_title_unnamed", defaultValue: "Your Profile")
    }

    private var avatarLetter: String? {
        store.currentUser?.publicDisplayName.map { String($0.prefix(1)).uppercased() }
    }

    /// "12 toilets added · 4 reviews", one quiet line under the e-mail address instead of two big
    /// numbers over their labels (design review N18). Until the figures arrive it holds its place
    /// at zero and is invisible, so what is under it does not move down when they land, and it
    /// stays empty, not redacted for good, when they never do (offline).
    private var statsLine: some View {
        let stats = store.userStats
        let added = String(
            localized: "profile_stat_toilets_added", defaultValue: "\(stats?.toilets_added ?? 0) toilets added")
        let reviews = String(
            localized: "profile_stat_reviews_written", defaultValue: "\(stats?.reviews_written ?? 0) reviews")
        return Text("\(added) · \(reviews)")
            .font(AppTheme.subheadlineFont)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .opacity(stats == nil ? 0 : 1)
            .accessibilityHidden(stats == nil)
    }

}

struct GuestLoginScreen: View {
    @EnvironmentObject private var store: DataStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingAuthSheet = false
    @State private var authMode: AuthSheetMode = .login
    @Binding var showingSettings: Bool
    
    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 32) {
                    Spacer()
            
                    Image(systemName: "person.crop.circle.badge.plus")
                        .resizable()
                        .scaledToFit()
                        .frame(height: 80)
                        .foregroundStyle(AppTheme.brandText)
            
                    Text(String(localized: "guest_login_subtitle", defaultValue: "Sign in to track your contributions."))
                        .font(AppTheme.headlineFont)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 32)
            
                    VStack(spacing: 16) {
                        AuthProviderButtons()
                
                        HStack {
                            VStack { Divider() }
                            Text(String(localized: "label_or", defaultValue: "or")).font(AppTheme.captionFont).foregroundStyle(.secondary)
                            VStack { Divider() }
                        }
                
                        Button {
                            authMode = .login
                            showingAuthSheet = true
                        } label: {
                            Text(String(localized: "auth_sign_in_email", defaultValue: "Sign In with Email"))
                                .frame(maxWidth: .infinity)
                        }
                        // An outline, not systemGray6: that fill is 1.12:1 against this page and the button
                        // lost its edge. The label and outline are brandText.
                        .buttonStyle(PlayfulButtonStyle(role: .secondary))
                
                        Button {
                            authMode = .signup
                            showingAuthSheet = true
                        } label: {
                            Text(String(localized: "auth_create_account", defaultValue: "Create Account"))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(PlayfulButtonStyle(role: .secondary))

                        // Apple and Google make an account with one tap, so the terms are said here too.
                        TermsConsentFootnote()
                            .padding(.top, 8)
                    }
                    .padding(.horizontal, 24)
            
                    Spacer()
                }
                // Fills the screen at the default text size, so the content stays centred as it was;
                // a larger text size makes it taller and it scrolls instead of being cut off.
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        // Over the content, not in it: the sign-in prompt below stays where it was centred.
        .safeAreaInset(edge: .top) {
            if store.accountDeletedNotice {
                AccountDeletedNotice { store.dismissAccountDeletedNotice() }
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(Motion.respecting(reduceMotion, Motion.softSpring), value: store.accountDeletedNotice)
        .navigationTitle(String(localized: "Profile"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                SettingsToolbarButton(isPresented: $showingSettings)
            }
        }
        .sheet(isPresented: $showingAuthSheet) {
            AuthSheetView(mode: authMode) {
                showingAuthSheet = false
            }
            .environmentObject(store)
        }
    }
}

/// What the guest screen says right after the account was deleted: the answer to the delete
/// button, which could not be shown where it was pressed, because that screen went with the
/// account (design review V33). It stays until it is closed or someone signs in.
private struct AccountDeletedNotice: View {
    let onClose: () -> Void

    private var message: String {
        String(
            localized: "account_deleted_notice",
            defaultValue: "Your account, reviews and verifications were deleted. Toilets you added stay on the map without your name.")
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(AppTheme.statusOpen)
                .accessibilityHidden(true)
            Text(message)
                .font(AppTheme.subheadlineFont)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel(String(localized: "action_close", defaultValue: "Close"))
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .background(AppTheme.cardBg, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
        .padding(.horizontal)
        .padding(.top, 8)
        .onAppear {
            // A line that only appears is not read by VoiceOver.
            VoiceOverAnnouncement.post(message, urgent: true)
            HapticManager.shared.trigger(.success)
        }
    }
}

/// The gear in the Profile toolbar, the same for a signed-in person and a guest. A `Label`, so
/// the toolbar draws the symbol in its own size and tint and VoiceOver and Voice Control get the name.
private struct SettingsToolbarButton: View {
    @Binding var isPresented: Bool

    var body: some View {
        // No haptic: it opens a screen, which says it itself (design review P4).
        Button {
            isPresented = true
        } label: {
            Label(String(localized: "Settings"), systemImage: "gearshape")
        }
    }
}

/// What a row of "My Submissions" shows and does: the toilet's name over its kind and street, and a
/// tap shows it on the map, the way a Search result does. Before, the first three rows carried a
/// chevron and did nothing, and the list showed coordinates (design review V19).
private struct ContributionRowButton: View {
    @EnvironmentObject private var store: DataStore
    let toilet: Toilet
    var verticalPadding: CGFloat = 0
    @State private var address: String?

    var body: some View {
        Button {
            store.selectedTab = 0
            store.highlightedToilet = toilet
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(toilet.displayName)
                        .font(AppTheme.subheadlineFont.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("\(toilet.type.label) · \(address ?? toilet.createdAt.formatted(.relative(presentation: .named)))")
                        .font(AppTheme.captionFont)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, verticalPadding)
            .contentShape(.rect)
        }
        .buttonStyle(CardPressStyle())
        .accessibilityHint(String(localized: "contribution_open_hint", defaultValue: "Shows it on the map"))
        // The street arrives into a line that already shows the kind and when it was added.
        .task(id: toilet.id) {
            address = await ContributionAddress.lookup(for: toilet)
        }
    }
}

/// Streets of the person's own toilets, looked up once per toilet and kept, so that scrolling the
/// list does not ask Apple Maps again for every row that comes back into view.
@MainActor
private enum ContributionAddress {
    private static var found: [String: String] = [:]

    static func lookup(for toilet: Toilet) async -> String? {
        if let known = found[toilet.id] { return known }
        let coordinate = CLLocationCoordinate2D(latitude: toilet.latitude, longitude: toilet.longitude)
        guard let address = await ShortAddress.lookup(coordinate) else { return nil }
        found[toilet.id] = address
        return address
    }
}

/// The way on from an empty list: the Add tab (design review V19).
private struct AddToiletButton: View {
    @EnvironmentObject private var store: DataStore

    var body: some View {
        Button {
            store.selectedTab = 2
        } label: {
            Label(String(localized: "add_toilet_title", defaultValue: "Add Toilet"), systemImage: "plus")
        }
        .buttonStyle(PlayfulButtonStyle(role: .secondary, compact: true))
    }
}

enum AuthSheetMode {
    case login
    case signup
}

/// The one sign-in sheet: the guest Profile, Settings, the Tip Jar, the Add tab and the toilet
/// card all open it. Apple and Google come first with the terms right under them, since one tap
/// there makes an account, then the e-mail form with its button (design review S36). `reason` is
/// the sentence that says what the person was about to do, for a sheet opened because an action
/// needs an account (design review V27).
///
/// A failed attempt is said under the fields and the sheet stays, with what was typed. It is not
/// the root alert: that one lies under this sheet, and presenting it closes the sheet and the card
/// behind it.
struct AuthSheetView: View {
    @EnvironmentObject var store: DataStore
    let reason: String?
    let onClose: () -> Void

    @State private var mode: AuthSheetMode
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    /// "Forgot Password?" says how to get back in: the Worker cannot send a reset link yet
    /// (`/auth/recover` answers 200 and sends nothing, for the builds that still call it).
    @State private var showingResetHelp = false
    /// Why the last attempt failed, said under the fields until the next attempt.
    @State private var failure: String?

    init(mode: AuthSheetMode, reason: String? = nil, onClose: @escaping () -> Void) {
        _mode = State(initialValue: mode)
        self.reason = reason
        self.onClose = onClose
    }

    private var formIsValid: Bool {
        AuthFormRules.isValid(isSignUp: mode == .signup, email: email, password: password)
    }

    private var signUpRequirements: [RequirementChecklist.Item] {
        AuthFormRules.signUpRequirements(email: email, password: password)
    }

    /// Why "Create Account" is still disabled; nil at login, where the two empty fields say it.
    private var signUpChecklistSummary: String? {
        guard mode == .signup else { return nil }
        return RequirementChecklist.accessibilitySummary(
            title: AuthFormRules.signUpChecklistTitle, items: signUpRequirements)
    }

    private var title: String {
        mode == .login
            ? String(localized: "auth_sign_in", defaultValue: "Sign In")
            : String(localized: "auth_create_account", defaultValue: "Create Account")
    }

    private var buttonLabel: String {
        title
    }

    private var hint: String? {
        guard !store.isAuthenticating else { return nil }
        return failure
    }

    /// One attempt of the e-mail form: the sheet closes on success and keeps the form on failure.
    private func submit() {
        failure = nil
        // Autofill and the keyboard's suggestions leave a space after the address, which the
        // Worker's e-mail check rejects. Letter case is the Worker's to match.
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let result = mode == .login
                ? await store.signIn(email: email, password: password)
                : await store.signUp(name: name, email: email, password: password)
            if let message = result.failureMessage {
                failure = message
            } else if store.currentUser != nil {
                onClose()
            }
        }
    }

    /// A new e-mail to support, with the address typed in the form, if any, so support can find
    /// the account.
    private func emailSupportAboutPassword() {
        failure = nil
        let account = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = account.isEmpty ? "" : "\n\nAccount email: \(account)"
        guard let url = SupportMail.url(subject: "WayLoo Password Reset", body: body) else { return }
        Task {
            if await !UIApplication.shared.open(url) {
                failure = String(
                    localized: "settings_mail_failed_message",
                    defaultValue: "Write to \(SupportMail.address) from any email app.")
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if let reason {
                    Section {
                        Text(reason)
                            .font(AppTheme.headlineFont)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                    }
                    .listRowBackground(Color.clear)
                }

                // One tap and nothing to type, so they come first. Both make an account for
                // someone who has none, so the terms are said right under them, where a person who
                // taps either of them still sees them.
                Section {
                    AuthProviderButtons(onSignedIn: onClose, onFailed: { failure = $0 })
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 12, leading: 20, bottom: 0, trailing: 20))
                } footer: {
                    TermsConsentFootnote()
                        .padding(.top, 4)
                }

                Section {
                    if mode == .signup {
                        TextField(String(localized: "person_name", defaultValue: "Name"), text: $name)
                            .textContentType(.name)
                    }
                    TextField(String(localized: "auth_email", defaultValue: "Email"), text: $email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField(String(localized: "auth_password_field", defaultValue: "Password"), text: $password)
                        // .newPassword lets iOS suggest a strong password and save it.
                        .textContentType(mode == .signup ? .newPassword : .password)

                    if mode == .login {
                        Button {
                            showingResetHelp = true
                        } label: {
                            Text(String(localized: "auth_forgot_password", defaultValue: "Forgot Password?"))
                                .font(.caption)
                                .foregroundStyle(AppTheme.brandText)
                        }
                        .disabled(store.isAuthenticating)
                    }
                } header: {
                    orDivider
                } footer: {
                    if mode == .signup {
                        Text(AuthFormRules.passwordRule)
                    }
                }

                if let hint {
                    Section {
                        Text(hint)
                            .font(.caption)
                            .foregroundStyle(AppTheme.errorText)
                    }
                }

                Section {
                    Button {
                        submit()
                    } label: {
                        if store.isAuthenticating {
                            ProgressView()
                        } else {
                            Text(buttonLabel)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .disabled(!formIsValid || store.isAuthenticating)
                    .accessibilityHint(signUpChecklistSummary ?? "")
                } footer: {
                    if mode == .signup && !formIsValid {
                        RequirementChecklist(title: AuthFormRules.signUpChecklistTitle, items: signUpRequirements)
                    }
                }

                // Sign-in is the default, so a new person on the sheet that a card opened
                // can still make an account without leaving it.
                Section {
                    VStack(spacing: 4) {
                        Text(mode == .login
                             ? String(localized: "auth_prompt_no_account", defaultValue: "No account yet?")
                             : String(localized: "auth_prompt_have_account", defaultValue: "Already have an account?"))
                            .font(AppTheme.footnoteFont)
                            .foregroundStyle(.secondary)
                        Button(mode == .login
                               ? String(localized: "auth_create_account", defaultValue: "Create Account")
                               : String(localized: "auth_sign_in", defaultValue: "Sign In")) {
                            failure = nil
                            mode = mode == .login ? .signup : .login
                        }
                        .buttonStyle(.borderless)
                        .font(AppTheme.subheadlineFont.weight(.semibold))
                        .foregroundStyle(AppTheme.brandText)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                }
            }
            .alert(String(localized: "auth_forgot_password", defaultValue: "Forgot Password?"), isPresented: $showingResetHelp) {
                Button(String(localized: "Contact Support")) {
                    emailSupportAboutPassword()
                }
                Button(String(localized: "settings_mail_copy", defaultValue: "Copy Address")) {
                    UIPasteboard.general.string = SupportMail.address
                    HapticManager.shared.trigger(.success)
                }
                Button(String(localized: "action_cancel", defaultValue: "Cancel"), role: .cancel) {}
            } message: {
                Text(String(
                    localized: "auth_reset_help_message",
                    defaultValue: "We can't email password reset links yet. Write to \(SupportMail.address) from your account's email address and we'll help you sign in."))
            }
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .close) {
                        onClose()
                    }
                }
            }
            // A line that only appears is not read by VoiceOver.
            .onChange(of: failure) { _, message in
                if let message { VoiceOverAnnouncement.post(message, urgent: true) }
            }
            // Felt as the line appears (design review P4). Success is the root view's: the sheet
            // closes on it.
            .sensoryFeedback(.error, trigger: failure) { _, new in new != nil }
        }
    }

    /// The word between the one-tap buttons and the e-mail form, as the head of the form's section.
    private var orDivider: some View {
        HStack {
            VStack { Divider() }
            Text(String(localized: "label_or", defaultValue: "or")).font(AppTheme.captionFont).foregroundStyle(.secondary)
            VStack { Divider() }
        }
        // A section head is upper-cased by default.
        .textCase(nil)
        .padding(.vertical, 4)
        .accessibilityHidden(true)
    }
}

struct MySubmissionsView: View {
    @EnvironmentObject private var store: DataStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDelete = false
    /// The toilet the person swiped to delete. Kept after the dialog closes, so its title does not
    /// change while it animates away.
    @State private var toiletToDelete: Toilet?
    @State private var failedDeletion: Toilet?
    @State private var deletionError: String?

    var body: some View {
        List {
            ForEach(store.ownToilets) { toilet in
                ContributionRowButton(toilet: toilet)
                // A full swipe would delete a place from the shared map, and from everyone else's,
                // with no question asked (design review S27). Not `role: .destructive`: that role
                // takes the row out as the button is tapped, and the delete can still fail.
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button {
                        toiletToDelete = toilet
                        confirmingDelete = true
                    } label: {
                        Label(String(localized: "Delete"), systemImage: "trash")
                    }
                    .tint(.red)
                }
            }
        }
        .navigationTitle(String(localized: "my_submissions_title", defaultValue: "My Submissions"))
        .overlay {
            // The last one was just deleted: say so, and offer the way on.
            if store.ownToilets.isEmpty {
                ContentUnavailableView {
                    Label(String(localized: "my_submissions_title", defaultValue: "My Submissions"), systemImage: "mappin.and.ellipse")
                } description: {
                    Text(String(localized: "No submissions yet. Start mapping!"))
                } actions: {
                    AddToiletButton()
                }
            }
        }
        .confirmationDialog(
            deleteDialogTitle,
            isPresented: $confirmingDelete,
            titleVisibility: .visible,
            presenting: toiletToDelete
        ) { toilet in
            Button(String(localized: "Delete"), role: .destructive) {
                delete(toilet)
            }
            Button(String(localized: "action_cancel", defaultValue: "Cancel"), role: .cancel) {}
        } message: { _ in
            Text(String(
                localized: "delete_toilet_confirm_message",
                defaultValue: "It disappears from the map for everyone, together with the reviews other people wrote. This can't be undone."))
        }
        .alert(String(localized: "delete_toilet_error_title", defaultValue: "Couldn't Delete Toilet"), isPresented: Binding(
            get: { deletionError != nil },
            set: { if !$0 { deletionError = nil } }
        )) {
            Button(String(localized: "delete_toilet_retry", defaultValue: "Try Again")) {
                if let failedDeletion { delete(failedDeletion) }
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text(deletionError ?? "")
        }
    }

    private var deleteDialogTitle: String {
        String(
            localized: "delete_toilet_confirm_title",
            defaultValue: "Delete \u{201C}\(toiletToDelete?.displayName ?? "")\u{201D}?")
    }

    private func delete(_ toilet: Toilet) {
        Task {
            if case .failed(let message) = await store.delete(toilet) {
                failedDeletion = toilet
                deletionError = message
            }
        }
    }
}

#Preview {
    ProfileScreen()
        .environmentObject(DataStore())
}
