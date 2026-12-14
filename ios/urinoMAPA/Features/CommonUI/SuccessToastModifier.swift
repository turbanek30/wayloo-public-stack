import SwiftUI

extension View {
    /// A confirmation that lives on screen for as long as `isPresented` is true. Whoever sets it
    /// keeps it up for at least `SuccessToast.minimumDuration`: VoiceOver reads it as an
    /// announcement, but a person who is reading it with their eyes needs the time too.
    func successToast(text: LocalizedStringResource, isPresented: Binding<Bool>) -> some View {
        modifier(SuccessToastModifier(text: text, isPresented: isPresented))
    }
}

enum SuccessToast {
    static let minimumDuration: Duration = .seconds(3)
}

private struct SuccessToastModifier: ViewModifier {
    let text: LocalizedStringResource
    @Binding var isPresented: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if isPresented {
                    Text(String(localized: text))
                        .font(AppTheme.subheadlineFont.weight(.bold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .glassEffect(.regular, in: .capsule)
                        .padding(.top, 8)
                        // No slide with Reduce Motion: it fades in place.
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                        .accessibilityAddTraits(.isStaticText)
                }
            }
            .animation(reduceMotion ? Motion.quickFade : Motion.gentleSpring, value: isPresented)
            .sensoryFeedback(.success, trigger: isPresented) { _, new in new }
            // A static text posts no notification when it appears, so the toast would be silent.
            .onChange(of: isPresented) { _, presented in
                if presented { VoiceOverAnnouncement.post(String(localized: text), urgent: true) }
            }
    }
}
