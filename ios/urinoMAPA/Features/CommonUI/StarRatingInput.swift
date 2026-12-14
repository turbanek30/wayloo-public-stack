import SwiftUI

/// Interactive star rating: the review sheet and the Add and Edit forms.
///
/// One adjustable accessibility element ("Rating, 3 out of 5"), so VoiceOver sets it with a
/// swipe up or down instead of hunting for five identical images. Every star is a 44 pt target
/// with no gap between them, a tap anywhere on the row picks the star under the finger, and a
/// sideways drag sweeps across them. The selection haptic plays only when the value changes.
struct StarRatingInput: View {
    @Binding var rating: Int
    /// A toilet may stay unrated (0, the "unrated" sentinel the map filter ignores), so Add and
    /// Edit let a second tap on the current star clear it. A review always carries a score once
    /// one is chosen: it starts at 0 and cannot return there.
    var allowsClearing = true
    var starFont: Font = .title3
    var maxRating = 5
    /// Replaces "Rating" as the spoken name, e.g. Edit's "Rating, changed".
    var accessibilityName: String? = nil

    @State private var rowWidth: CGFloat = 0

    private var lowest: Int { allowsClearing ? 0 : 1 }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(1...maxRating, id: \.self) { index in
                Image(systemName: index <= rating ? "star.fill" : "star")
                    .font(starFont)
                    .foregroundStyle(index <= rating ? AppTheme.starFill : Color.secondary)
                    .frame(minWidth: 44, minHeight: 44)
            }
        }
        // Five stars at accessibility sizes would push the row off a phone screen; the 44 pt
        // frames keep them easy to hit without growing further.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .contentShape(.rect)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowWidth = $0 }
        .onTapGesture { location in
            let star = star(at: location.x)
            set(allowsClearing && star == rating ? 0 : star)
        }
        // Simultaneous, so a vertical swipe that starts on the stars still scrolls the form;
        // only a mostly sideways drag rates.
        .simultaneousGesture(
            DragGesture(minimumDistance: 10)
                .onChanged { drag in
                    guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
                    set(star(at: drag.location.x))
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityName ?? String(localized: "a11y_rating_label", defaultValue: "Rating"))
        .accessibilityValue(accessibilityValue)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: set(min(rating + 1, maxRating))
            case .decrement: set(Self.lowered(rating, lowest: lowest))
            @unknown default: break
            }
        }
    }

    /// One step down for VoiceOver. From "not rated" it stays there: `lowest` is 1 for a review,
    /// which would read as one step up.
    static func lowered(_ rating: Int, lowest: Int) -> Int {
        rating == 0 ? 0 : max(rating - 1, lowest)
    }

    private var accessibilityValue: String {
        if rating == 0 {
            return String(localized: "a11y_rating_none", defaultValue: "Not rated")
        }
        return String(
            localized: "a11y_rating_selected",
            defaultValue: "\(rating) out of \(maxRating)")
    }

    /// The star under `x`, clamped to the row so a drag past either end holds the first or last.
    private func star(at x: CGFloat) -> Int {
        guard rowWidth > 0 else { return rating }
        let index = Int((x / rowWidth * CGFloat(maxRating)).rounded(.down)) + 1
        return min(max(index, 1), maxRating)
    }

    private func set(_ value: Int) {
        guard value != rating else { return }
        withAnimation(Motion.quickFade) { rating = value }
        HapticManager.shared.trigger(.selection)
    }
}

#Preview {
    @Previewable @State var rating = 3
    @Previewable @State var review = 5
    Form {
        StarRatingInput(rating: $rating)
        StarRatingInput(rating: $review, allowsClearing: false, starFont: .largeTitle)
    }
}
