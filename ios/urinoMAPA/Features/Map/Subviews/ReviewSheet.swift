import SwiftUI

struct ReviewSheet: View {
    @EnvironmentObject private var store: DataStore
    let toilet: Toilet
    /// The review went in: the card lists it at once, or says it is waiting for approval (design
    /// review P6). Called just before the step closes, so the card is what the person sees next.
    var onSent: (ReviewOutcome) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    /// 0 until a star is tapped. A review that started on five stars was published by one tap
    /// on Submit, with a score nobody chose, and lifted the average everyone sees (design
    /// review S30).
    @State private var rating: Int = 0
    @State private var comment: String = ""
    @State private var isSubmitting = false
    @State private var confirmingDiscard = false
    /// Why the review was not sent (design review V29). The form stays as it was, so Submit tries again.
    @State private var failure: String?

    private var hasChanges: Bool {
        rating > 0 || !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canSubmit: Bool { rating > 0 && !isSubmitting }

    private var tapAStar: String {
        String(localized: "review_tap_star", defaultValue: "Tap a star to rate.")
    }

    var body: some View {
        // A step pushed onto the toilet card's stack (MapCardSheet), so it has no stack of its own.
        Group {
            Form {
                Section {
                    HStack {
                        Spacer()
                        StarRatingInput(rating: $rating, allowsClearing: false, starFont: .largeTitle)
                        Spacer()
                    }
                    .padding(.vertical, 8)
                } header: {
                    Text(String(localized: "review_rating", defaultValue: "Rating"))
                } footer: {
                    // Also what keeps Submit grey (design review S31).
                    if rating == 0 { Text(tapAStar) }
                }

                Section {
                    // Named, unlike a bare TextEditor (design review S2).
                    TextField(
                        String(localized: "review_comment", defaultValue: "Comment (Optional)"),
                        text: $comment, axis: .vertical
                    )
                    .lineLimit(4...10)
                } header: {
                    Text(String(localized: "review_comment", defaultValue: "Comment (Optional)"))
                } footer: {
                    Text(String(localized: "ugc_eula_footer")).font(.caption)
                }
            }
            .disabled(isSubmitting)
            .navigationTitle(String(localized: "review_rate_title"))
            .navigationBarTitleDisplayMode(.inline)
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
                    .accessibilityHint(rating == 0 ? tapAStar : "")
                    .tint(AppTheme.brandFill)
                }
            }
            // Cancel is the way back: it stays off while the review is being sent, asks before
            // dropping what was typed, and no swipe from the edge skips that question.
            .navigationBarBackButtonHidden()
            .discardChangesGuard(hasChanges: hasChanges, isBusy: isSubmitting, isConfirming: $confirmingDiscard) {
                dismiss()
            }
            .errorAlert(
                title: LocalizedStringResource("review_error_title", defaultValue: "Review Not Sent"),
                message: $failure)
        }
    }

    private func cancel() {
        if hasChanges { confirmingDiscard = true } else { dismiss() }
    }

    private func submit() {
        guard canSubmit else { return }
        isSubmitting = true
        Task {
            let result = await store.submitReview(
                toiletId: toilet.id,
                rating: rating,
                comment: comment.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            await MainActor.run {
                isSubmitting = false
                // The success haptic is the card's, where the review appears; a failure's is the alert's.
                if let message = result.failureMessage {
                    failure = message
                } else {
                    onSent(result)
                    dismiss()
                }
            }
        }
    }
}
