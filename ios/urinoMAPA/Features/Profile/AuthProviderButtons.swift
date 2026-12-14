import AuthenticationServices
import GoogleSignIn
import SwiftUI

/// "Sign in with Apple" and "Sign in with Google", as shown on the guest Profile and in the
/// log-in / sign-up sheet. One view for both places so the two cannot drift apart again.
struct AuthProviderButtons: View {
    @EnvironmentObject private var store: DataStore
    @Environment(\.colorScheme) private var colorScheme

    /// Called once a provider sign-in has left someone signed in. The sheet closes itself here.
    var onSignedIn: () -> Void = {}

    /// Where a failed sign-in is said. The sign-in sheet shows it under its fields and stays open;
    /// the root alert would close the sheet. The guest Profile has no sheet, so with no handler
    /// the root alert is the place.
    var onFailed: ((String) -> Void)?

    /// Apple's guidelines put the black button on light backgrounds and the white one on dark
    /// ones. Both places sit on pure black in dark mode, where the black button's edge vanishes.
    static func usesWhiteAppleButton(in colorScheme: ColorScheme) -> Bool {
        colorScheme == .dark
    }

    var body: some View {
        VStack(spacing: 16) {
            SignInWithAppleButton(.signIn) { request in
                request.requestedScopes = [.fullName, .email]
            } onCompletion: { result in
                handleApple(result)
            }
            .signInWithAppleButtonStyle(Self.usesWhiteAppleButton(in: colorScheme) ? .white : .black)
            .frame(height: 50)

            Button(action: startGoogleSignIn) {
                HStack(spacing: 8) {
                    Image(systemName: "g.circle.fill")
                        .font(.title2)
                        .foregroundColor(.black)
                    Text(String(localized: "auth_sign_in_google", defaultValue: "Sign in with Google"))
                        .font(AppTheme.buttonFont)
                        .multilineTextAlignment(.center)
                        .foregroundColor(.black)
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .center)
                .frame(minHeight: 50)
                .background(Color.white)
                .cornerRadius(8)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color(.systemGray4), lineWidth: 1)
                )
            }
            // A custom style, so inside the sheet's Form row only the button takes the tap: a
            // default-style button makes the whole row, gap and Apple button included, its target.
            .buttonStyle(CardPressStyle())
        }
    }

    private func finish(_ result: ActionResult) {
        if let message = result.failureMessage {
            if let onFailed { onFailed(message) } else { store.showSignInFailure(message) }
        } else if store.currentUser != nil {
            onSignedIn()
        }
    }

    private func handleApple(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let authResults):
            if let appleIDCredential = authResults.credential as? ASAuthorizationAppleIDCredential,
               let identityTokenData = appleIDCredential.identityToken,
               let identityToken = String(data: identityTokenData, encoding: .utf8) {

                let fullName = [
                    appleIDCredential.fullName?.givenName,
                    appleIDCredential.fullName?.familyName
                ]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: " ")

                Task {
                    let result = await store.signInWithApple(
                        identityToken: identityToken,
                        fullName: fullName.isEmpty ? nil : fullName)
                    finish(result)
                }
            }
        case .failure(let error):
            #if DEBUG
            print("Apple Sign In failed: \(error.localizedDescription)")
            #endif
        }
    }

    private func startGoogleSignIn() {
        let clientID = "203391206221-rccgtu1f06uafp7atiluaf30lrslc3nh.apps.googleusercontent.com"
        let config = GIDConfiguration(clientID: clientID)
        GIDSignIn.sharedInstance.configuration = config

        guard let windowScene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene ?? UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        guard let rootVC = (windowScene.windows.first(where: \.isKeyWindow) ?? windowScene.windows.first)?.rootViewController else { return }

        var topController = rootVC
        while let presented = topController.presentedViewController {
            topController = presented
        }

        GIDSignIn.sharedInstance.signIn(withPresenting: topController) { signInResult, error in
            if let error = error {
                #if DEBUG
                print("Google Sign In failed: \(error.localizedDescription)")
                #endif
                return
            }
            guard let token = signInResult?.user.idToken?.tokenString else { return }
            let fullName = signInResult?.user.profile?.name

            Task { @MainActor in
                finish(await store.signInWithGoogle(identityToken: token, fullName: fullName))
            }
        }
    }
}
