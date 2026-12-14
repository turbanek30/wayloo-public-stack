import SwiftUI

/// A row that becomes a leading-aligned column at accessibility text sizes. Side by side, a name
/// and its stars, a title and its status, or a distance and its caption each squeeze the other into
/// a one-word column there; stacked, every part gets the full width. The same pattern as the
/// address row of the detail card, for the rows that had no such switch.
///
/// There is no `Spacer`: to push the last part to the trailing edge in the row, give the first part
/// `.frame(maxWidth: .infinity, alignment: .leading)`, which is harmless in the column.
struct AdaptiveStack<Content: View>: View {
    private let alignment: VerticalAlignment
    private let spacing: CGFloat
    private let stackedSpacing: CGFloat
    private let content: Content

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(
        alignment: VerticalAlignment = .center,
        spacing: CGFloat = 8,
        stackedSpacing: CGFloat = 4,
        @ViewBuilder content: () -> Content
    ) {
        self.alignment = alignment
        self.spacing = spacing
        self.stackedSpacing = stackedSpacing
        self.content = content()
    }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: stackedSpacing))
            : AnyLayout(HStackLayout(alignment: alignment, spacing: spacing))
        layout { content }
    }
}
