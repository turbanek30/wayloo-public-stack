import SwiftUI

extension View {
    /// A form sheet that does not lose typed text by accident (design review S26): while there is
    /// something to lose, a swipe down does nothing, and the sheet's Cancel sets `isConfirming`
    /// instead of closing, so the person chooses between discarding and carrying on. `isBusy`
    /// (a request is out) also holds the sheet, which a swipe used to close mid-send.
    ///
    /// The sheet's own Cancel decides what to do: `hasChanges ? isConfirming = true : dismiss()`.
    /// Nothing here assumes how the view is presented, so it works in a sheet and when pushed.
    func discardChangesGuard(
        hasChanges: Bool,
        isBusy: Bool = false,
        isConfirming: Binding<Bool>,
        onDiscard: @escaping () -> Void
    ) -> some View {
        interactiveDismissDisabled(hasChanges || isBusy)
            .confirmationDialog(
                String(localized: "discard_changes_title", defaultValue: "Discard Changes?"),
                isPresented: isConfirming,
                titleVisibility: .visible
            ) {
                Button(String(localized: "discard_changes_action", defaultValue: "Discard"), role: .destructive, action: onDiscard)
                Button(String(localized: "discard_changes_keep", defaultValue: "Keep Editing"), role: .cancel) {}
            }
    }
}
