import SwiftUI

/// What the Add tab shows to someone who is not signed in. Its button opens the sign-in sheet
/// here and does not send the person to the Profile tab: once they are signed in the tab turns
/// into the form by itself, so nothing is lost on the way (design review V27).
struct GuestAddView: View {
    @EnvironmentObject private var store: DataStore
    @State private var showingAuthSheet = false

    private var reason: String {
        String(localized: "guest_add_title", defaultValue: "Sign in to add toilets.")
    }

    var body: some View {
        VStack(spacing: 32) {
            Spacer()

            // Icon & Illustration
            ZStack {
                Circle()
                    .fill(AppTheme.accent.opacity(0.1))
                    .frame(width: 120, height: 120)

                Image(systemName: "person.badge.plus")
                    // Fixed: it sits in the 120-pt circle, which does not grow.
                    .font(.system(size: 60))
                    .foregroundStyle(AppTheme.brandText)
            }

            VStack(spacing: 12) {
                Text(reason)
                    .font(AppTheme.title3Font)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }

            // No haptic: it only opens a sheet, and .selection is for a value that changes (design
            // review P4).
            Button {
                showingAuthSheet = true
            } label: {
                Text(String(localized: "auth_sign_in", defaultValue: "Sign In"))
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 50)
            }
            .buttonStyle(PlayfulButtonStyle(role: .primary))
            // On an iPad the button would stretch across the whole screen.
            .frame(maxWidth: 400)
            .padding(.horizontal, 40)

            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .background(Color(.systemGroupedBackground))
        .sheet(isPresented: $showingAuthSheet) {
            AuthSheetView(mode: .login, reason: reason) {
                showingAuthSheet = false
            }
            .environmentObject(store)
        }
    }
}
