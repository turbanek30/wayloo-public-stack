import SwiftUI

struct InlineSpinner: View {
    var body: some View {
        // The small control size, not a scale: scaling shrinks the drawing but not its frame.
        ProgressView()
            .controlSize(.small)
            // A button that shows only this has no other name.
            .accessibilityLabel(String(localized: "a11y_loading", defaultValue: "Loading"))
    }
}
