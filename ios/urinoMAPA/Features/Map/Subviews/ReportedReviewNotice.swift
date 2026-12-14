import SwiftUI

/// A review the person has just reported. The report also hides it on this iPhone, and a review
/// that only vanished from the list left them wondering where it went (design review S29, as for a
/// reported toilet, `HiddenPinNotice`).
struct ReportedReviewNotice: Identifiable, Equatable {
    let id = UUID()
    let review: ReviewDTO
    /// Where the review stood in the list, so that Undo puts it back there.
    let index: Int
}

/// The line in the reviews of a card that says so, with the way back. It stands where the review
/// was, and it goes by itself after a while.
struct ReportedReviewNoticeRow: View {
    let notice: ReportedReviewNotice
    let onUndo: () -> Void
    let onExpire: () -> Void

    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    var body: some View {
        AdaptiveStack(spacing: 12) {
            Label {
                Text(String(
                    localized: "report_review_sent",
                    defaultValue: "Reported. The review is hidden for you."))
                    .font(AppTheme.subheadlineFont)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "eye.slash")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(String(localized: "action_undo", defaultValue: "Undo"), action: onUndo)
                .font(AppTheme.subheadlineFont.weight(.bold))
                .foregroundStyle(AppTheme.brandText)
                // The word is small; the target is 44 pt.
                .frame(minHeight: 44)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .background(AppTheme.cardBg, in: RoundedRectangle(cornerRadius: 12))
        // The sheet that sent the report announces it: this line is already on screen by then.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("card.reportedReviewNotice")
        .task(id: notice.id) {
            // Long enough to read and tap; longer with VoiceOver, which needs a swipe to reach it.
            try? await Task.sleep(for: voiceOverEnabled ? .seconds(30) : .seconds(10))
            guard !Task.isCancelled else { return }
            onExpire()
        }
    }
}
