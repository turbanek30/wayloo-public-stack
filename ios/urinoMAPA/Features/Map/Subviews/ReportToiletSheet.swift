import SwiftUI

struct ReportToiletSheet: View {
    @EnvironmentObject private var store: DataStore
    let toilet: Toilet
    /// Runs once the report went through and the toilet is hidden on this iPhone, so whatever
    /// showed the toilet can close. The sheet closes itself, and the map says what happened
    /// (`HiddenPinNoticeBanner`): there is no alert to confirm.
    var onReported: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var reason: ReportReason?
    @State private var details = ""
    @State private var isSubmitting = false
    @State private var confirmingDiscard = false
    /// Why the report was not sent (design review V29). The reason stays chosen, so Submit tries again.
    @State private var failure: String?

    private var hasChanges: Bool {
        reason != nil || !details.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canSubmit: Bool { reason != nil && !isSubmitting }

    var body: some View {
        // A step pushed onto the toilet card's stack (MapCardSheet), so it has no stack of its own.
        Group {
            Form {
                ReportReasonSections(
                    reasons: ReportReason.toilet, selection: $reason, details: $details,
                    detailsLimit: ReportReason.toiletDetailsLimit)
            }
            .disabled(isSubmitting)
            .navigationTitle(String(localized: "report_title", defaultValue: "Report Toilet"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) { cancel() }
                        .disabled(isSubmitting)
                }
                ToolbarItem(placement: .confirmationAction) {
                    // Not .destructive: the report is the helpful thing to do, and the red
                    // belonged to the hiding it brings with it (design review S29).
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
            // Cancel is the way back: it stays off while the report is being sent, asks before
            // dropping a chosen reason or details, and no swipe from the edge skips that question.
            .navigationBarBackButtonHidden()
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
        let text = reason.payload(details: details, limit: ReportReason.toiletPayloadLimit)
        Task {
            let result = await store.report(toiletId: toilet.id, reason: text)
            await MainActor.run {
                isSubmitting = false
                switch result {
                case .done:
                    onReported()
                    dismiss()
                case .failed(let message):
                    failure = message
                }
            }
        }
    }
}
