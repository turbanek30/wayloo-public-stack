import SwiftUI

extension View {
    func errorAlert(title: LocalizedStringResource, message: Binding<String?>) -> some View {
        alert(
            String(localized: title),
            isPresented: Binding(
                get: { message.wrappedValue != nil },
                set: { if !$0 { message.wrappedValue = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
        // The error haptic goes with the alert that says what failed, so it is never felt for a
        // failure the screen does not show (design review P4). The message is cleared when the
        // alert closes, so the next failure is a change again.
        .sensoryFeedback(.error, trigger: message.wrappedValue) { _, new in new != nil }
    }
}
