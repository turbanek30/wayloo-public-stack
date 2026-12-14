import SwiftUI

/// What the sign-in sheet and the guest Profile say about the terms, right under the Apple and Google
/// buttons (design review S36): continuing with Apple, Google or an e-mail address accepts them.
/// A switch only the e-mail form had left the other two buttons to create an account with no word
/// about them, and a notice at the foot of the sheet was below the fold for whoever tapped one.
///
/// The documents are links of their own, side by side below the sentence (design review V40):
/// inline links are hard to reach with VoiceOver, and a `Toggle` is one element, so links in its
/// label never were. In a `Form` it goes in a section footer, which is not a row, so each link
/// takes only its own tap.
struct TermsConsentFootnote: View {
    var body: some View {
        VStack(spacing: 6) {
            TermsConsentSentence()
                .multilineTextAlignment(.center)
            FlowLayout(spacing: 16, lineSpacing: 4) {
                Link(String(localized: "Terms of Service"), destination: TermsConsentSentence.termsURL)
                Link(String(localized: "Privacy Policy"), destination: TermsConsentSentence.privacyURL)
            }
            .font(AppTheme.footnoteFont)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct TermsConsentSentence: View {
    // Localized so Czech users get the Czech pages under /cs/.
    static let termsURL = URL(string: String(localized: "legal_terms_url", defaultValue: "https://urinomapa.com/terms"))!
    static let privacyURL = URL(string: String(localized: "legal_privacy_url", defaultValue: "https://urinomapa.com/privacy"))!

    var body: some View {
        Text(String(
            localized: "auth_terms_notice",
            defaultValue: "By continuing, you confirm you are at least 16 and agree to the Terms of Service and Privacy Policy."))
            .font(AppTheme.footnoteFont)
            .foregroundStyle(.secondary)
    }
}
