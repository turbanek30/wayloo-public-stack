import SwiftUI

/// A toilet the person has just reported. The report also hides it on this iPhone, and an alert
/// that only said "Report Sent" left them wondering where the pin went (design review S29).
struct HiddenPinNotice: Identifiable, Equatable {
    let id = UUID()
    let toiletId: String
}

/// The line over the map that says so, with the way back. It stands in for the alert: nothing to
/// dismiss, and the answer to "where did it go" is on the map the person is looking at.
struct HiddenPinNoticeBanner: View {
    @EnvironmentObject private var store: DataStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    var body: some View {
        VStack(spacing: 0) {
            if let notice = store.hiddenPinNotice {
                banner(for: notice)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(reduceMotion ? Motion.quickFade : Motion.softSpring, value: store.hiddenPinNotice)
        // The report's success is felt as this line appears, the answer the person sees once the
        // card has closed (design review P4).
        .sensoryFeedback(.success, trigger: store.hiddenPinNotice) { _, new in new != nil }
    }

    private func banner(for notice: HiddenPinNotice) -> some View {
        let message = String(
            localized: "report_hidden_notice", defaultValue: "Reported. This toilet is now hidden for you.")
        return AdaptiveStack(spacing: 12) {
            Label {
                Text(message)
                    .font(AppTheme.subheadlineFont)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "eye.slash")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(String(localized: "action_undo", defaultValue: "Undo")) {
                store.undoHiddenPin(notice)
                VoiceOverAnnouncement.post(
                    String(localized: "report_undone", defaultValue: "The toilet is shown again."), urgent: true)
            }
            .font(AppTheme.subheadlineFont.weight(.bold))
            .foregroundStyle(AppTheme.brandText)
            // The word is small; the target is 44 pt.
            .frame(minHeight: 44)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .glassEffect(.regular, in: .rect(cornerRadius: 14))
        .padding(.horizontal)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("map.hiddenPinNotice")
        .task(id: notice.id) {
            VoiceOverAnnouncement.post(message, urgent: true)
            // Long enough to read and tap; longer with VoiceOver, which needs a swipe to reach it.
            try? await Task.sleep(for: voiceOverEnabled ? .seconds(30) : .seconds(10))
            guard !Task.isCancelled, store.hiddenPinNotice == notice else { return }
            store.hiddenPinNotice = nil
        }
    }
}
