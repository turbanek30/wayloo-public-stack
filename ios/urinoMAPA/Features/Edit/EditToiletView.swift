import SwiftUI

struct EditToiletView: View {
    @EnvironmentObject private var store: DataStore
    @Environment(\.dismiss) private var dismiss

    let toilet: Toilet

    @State private var input: NewToiletInput
    @State private var isSubmitting: Bool = false
    @State private var alertMessage: String?
    @State private var showSuccessToast: Bool = false
    @State private var confirmingDiscard = false

    init(toilet: Toilet) {
        self.toilet = toilet
        self._input = State(initialValue: ToiletEditProposal.input(from: toilet))
    }

    private var titleMissing: Bool { ToiletEditProposal.trimmedTitle(input).isEmpty }

    private var proposal: ToiletEditProposal.ChangeSet {
        ToiletEditProposal.changes(from: toilet, to: input)
    }

    private var canSubmit: Bool { blockedReason == nil }

    /// Edits worth asking about before they are thrown away. Once the proposal is sent they are
    /// not: the toast is up and the sheet is about to close.
    private var hasUnsavedChanges: Bool { !proposal.isEmpty && !showSuccessToast }

    /// Why Submit is disabled, shown under the title or the details and read as the button's
    /// hint (design review S31). nil while it can be submitted.
    private var blockedReason: String? {
        if titleMissing { return String(localized: "edit_validation_title_required") }
        if proposal.isEmpty {
            return String(localized: "edit_no_changes_footer", defaultValue: "Change something to submit it for review.")
        }
        return nil
    }

    var body: some View {
        // A step pushed onto the toilet card's stack (MapCardSheet), so it has no stack of its own.
        Group {
            Form {
                ToiletFormSections(
                    input: $input,
                    changed: proposal.changedFields,
                    titleError: titleMissing ? blockedReason : nil,
                    detailsFooter: titleMissing ? nil : blockedReason)
            }
            .disabled(isSubmitting || showSuccessToast)
            .navigationTitle(String(localized: "edit_toilet_title", defaultValue: "Edit Toilet"))
            .navigationBarTitleDisplayMode(.inline)
            // Cancel is the way back: it stays off while the edit is being sent, and no swipe from
            // the edge drops what was typed.
            .navigationBarBackButtonHidden()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(role: .confirm) {
                        Task { await submit() }
                    } label: {
                        if isSubmitting {
                            InlineSpinner()
                        } else {
                            Text(String(localized: "action_submit", defaultValue: "Submit"))
                        }
                    }
                    // Sent: nothing left to submit while the toast is up.
                    .disabled(!canSubmit || isSubmitting || showSuccessToast)
                    .accessibilityHint(blockedReason ?? "")
                    .tint(AppTheme.brandFill)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(role: .cancel) {
                        if hasUnsavedChanges { confirmingDiscard = true } else { dismiss() }
                    }
                    .disabled(isSubmitting && !showSuccessToast)
                }
            }
            // Up to twenty fields went with a stray tap on Cancel or a swipe (design review S26).
            .discardChangesGuard(
                hasChanges: hasUnsavedChanges, isBusy: isSubmitting && !showSuccessToast,
                isConfirming: $confirmingDiscard
            ) { dismiss() }
            .errorAlert(title: LocalizedStringResource("edit_error_title", defaultValue: "Couldn't Send Edit"), message: $alertMessage)
            .successToast(text: LocalizedStringResource("edit_pending_toast", defaultValue: "Sent for review"), isPresented: $showSuccessToast)
        }
    }

    // MARK: - Submit

    private func submit() async {
        let changes = proposal
        guard !changes.isEmpty, !isSubmitting else { return }
        isSubmitting = true
        let result = await store.proposeEdit(toiletId: toilet.id, changes: changes.encoded())
        // Done before the toast: a spinner still turning beside "Sent for review" said the opposite
        // (design review P4). The toast plays the success haptic, the alert the error one.
        isSubmitting = false
        switch result {
        case .done:
            showSuccessToast = true
            // The toast goes away with the sheet, so the sheet stays until it has been readable for
            // long enough. It is not locked meanwhile: the toast is already announced.
            try? await Task.sleep(for: SuccessToast.minimumDuration)
            dismiss()
        case .failed(let message):
            alertMessage = message
        }
    }
}
