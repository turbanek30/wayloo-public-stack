import SwiftUI

/// Read-only star rating.
///
/// Rendered as a single accessibility element. Five separate `Image` views make
/// VoiceOver read "star fill, star fill, star fill, star, star", which tells a
/// blind user almost nothing; this collapses them into one spoken summary.
struct StarRatingDisplay: View {
    let rating: Double
    var reviewCount: Int? = nil
    var starSize: Font = .caption2
    var showsValue: Bool = false
    /// One star and the number, for a row with no room for five stars. Five stars alone also
    /// round 4.5 up to five, which the number does not.
    var isCompact: Bool = false
    var maxRating = 5

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var filledCount: Int {
        min(maxRating, max(0, Int(rating.rounded())))
    }

    /// Five scaled-up stars plus a number overflow the row at accessibility sizes and the
    /// number gets clipped, so collapse to a single star and lean on the value instead.
    private var showsOneStar: Bool {
        isCompact || (dynamicTypeSize.isAccessibilitySize && showsValue)
    }

    var body: some View {
        HStack(spacing: showsValue || isCompact ? 4 : 1) {
            if showsOneStar {
                // An unrated place gets an empty star and no number.
                Image(systemName: rating > 0 ? "star.fill" : "star")
                    .font(starSize)
                    .foregroundStyle(rating > 0 ? AppTheme.starFill : Color.secondary)
            } else {
                ForEach(1...maxRating, id: \.self) { index in
                    Image(systemName: index <= filledCount ? "star.fill" : "star")
                        .font(starSize)
                        .foregroundStyle(index <= filledCount ? AppTheme.starFill : Color.secondary)
                }
            }

            if isCompact {
                if rating > 0 {
                    Text(LocaleFormat.rating(rating))
                        .font(AppTheme.metaFont)
                }
            } else if showsValue {
                Text(LocaleFormat.rating(rating))
                    .font(AppTheme.bodyFont.weight(.bold))
                    .padding(.leading, 4)
                if let reviewCount {
                    Text("(\(reviewCount))")
                        .font(AppTheme.bodyFont)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityDescription)
    }

    private var accessibilityDescription: String {
        let value = LocaleFormat.rating(rating)
        if let reviewCount {
            // The count has its own plural forms ("1 recenze", "2 recenze", "5 recenzí").
            let reviews = String(localized: "a11y_review_count", defaultValue: "\(reviewCount) reviews")
            return String(
                localized: "a11y_rating_with_reviews",
                defaultValue: "Rated \(value) out of \(maxRating), \(reviews)")
        }
        return String(
            localized: "a11y_rating",
            defaultValue: "Rated \(value) out of \(maxRating)")
    }
}

#Preview {
    VStack(alignment: .leading, spacing: 12) {
        StarRatingDisplay(rating: 3.0, reviewCount: 1, starSize: .body, showsValue: true)
        StarRatingDisplay(rating: 4.6)
        StarRatingDisplay(rating: 4.6, isCompact: true)
        StarRatingDisplay(rating: 0)
    }
    .padding()
}
