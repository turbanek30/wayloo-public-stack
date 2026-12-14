import SwiftUI

struct ReportReviewSheet: View {
    @EnvironmentObject private var store: DataStore
    @Environment(\.dismiss) private var dismiss
    let review: ReviewDTO
    let onReported: () -> Void
    @State private var reason: ReportReason?
    @State private var details = ""
    @State private var isSubmitting = false
    @State private var failure: String?
    @State private var confirmingDiscard = false

    private var hasChanges: Bool {
        reason != nil || !details.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canSubmit: Bool { reason != nil && !isSubmitting }

    var body: some View {
        // A step pushed onto the toilet card's stack (MapCardSheet), so it has no stack of its own.
        Group {
            Form {
                Section(String(localized: "report_review_content", defaultValue: "Review")) {
                    Text(review.comment ?? String(localized: "report_review_no_comment", defaultValue: "Rating without a comment"))
                }
                ReportReasonSections(
                    reasons: ReportReason.review, selection: $reason, details: $details,
                    detailsLimit: ReportReason.reviewDetailsLimit)
            }
            .disabled(isSubmitting)
            .navigationTitle(String(localized: "action_report_review", defaultValue: "Report Review"))
            .navigationBarTitleDisplayMode(.inline)
            // Cancel is the way back: it stays off while the report is being sent, asks before
            // dropping a chosen reason or details, and no swipe from the edge skips that question.
            .navigationBarBackButtonHidden()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) { cancel() }
                        .disabled(isSubmitting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) {
                        submit()
                    } label: {
                        if isSubmitting {
                            InlineSpinner()
                        } else {
                            Text(String(localized: "action_submit", defaultValue: "Submit"))
                        }
                    }
                    .disabled(!canSubmit)
                    .accessibilityHint(
                        reason == nil
                            ? String(localized: "report_choose_reason", defaultValue: "Choose a reason to send the report.") : "")
                    .tint(AppTheme.brandFill)
                }
            }
            .discardChangesGuard(hasChanges: hasChanges, isBusy: isSubmitting, isConfirming: $confirmingDiscard) {
                dismiss()
            }
            .errorAlert(
                title: LocalizedStringResource("report_error_title", defaultValue: "Report Not Sent"),
                message: $failure)
        }
    }

    private func cancel() {
        if hasChanges { confirmingDiscard = true } else { dismiss() }
    }

    private func submit() {
        guard canSubmit, let reason else { return }
        isSubmitting = true
        // What is sent is this text and nothing else (design review S28).
        let text = reason.payload(details: details, limit: ReportReason.reviewPayloadLimit)
        Task {
            defer { isSubmitting = false }
            switch await store.reportReview(reviewId: review.id, reason: text) {
            case .done:
                onReported()
                dismiss()
                // The review leaves the list behind this sheet, which nobody hears.
                VoiceOverAnnouncement.post(
                    String(localized: "report_review_sent", defaultValue: "Reported. The review is hidden for you."),
                    urgent: true)
            case .failed(let message):
                failure = message
            }
        }
    }
}
