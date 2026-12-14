import SwiftUI

// The parts of a map card that the toilet card (`ToiletDetailView`) and the drinking-water and
// baby-changing card (`PlaceDetailSheet`) share, so the three look alike. The look is the toilet
// card's as WayLoo 2.x shipped it: one opaque card with everything known about the place, then a
// grid of capsule buttons, two to a row.

/// The address, then the walking time and distance. The distance shows on its own until reverse
/// geocoding answers, and stays when it fails.
struct CardAddressRow: View {
    let address: String?
    let walkingLabel: String?
    let distanceLabel: String?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if address != nil || distanceLabel != nil {
            // At accessibility text sizes a side-by-side address and distance each collapse into
            // an unreadable one-word column, so stack them. The walking time always gets its own
            // line: it is the number people decide on, and squeezed beside the address it wrapped
            // mid-phrase.
            let layout = dynamicTypeSize.isAccessibilitySize || walkingLabel != nil
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 6))

            layout {
                if let address {
                    HStack(spacing: 6) {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(address)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let walkingLabel, let distanceLabel {
                    HStack(spacing: 6) {
                        Image(systemName: "figure.walk")
                            .font(.caption)
                            .foregroundStyle(AppTheme.brandText)
                        // The walking time and the distance are figures, not links: weight, not teal.
                        Text(walkingLabel)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(verbatim: "· \(distanceLabel)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else if let distanceLabel {
                    HStack(spacing: 6) {
                        if address != nil, !dynamicTypeSize.isAccessibilitySize {
                            Text(verbatim: "·").foregroundStyle(.tertiary)
                        }
                        Text(distanceLabel)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                }
            }
            .textSelection(.enabled)
        }
    }
}

struct CardPriceRow: View {
    let price: String

    var body: some View {
        HStack {
            Image(systemName: "banknote")
                .foregroundStyle(.primary)
            Text(price)
                .font(.headline)
        }
    }
}

/// "Opening hours" with whether it is open now on the right; the hours themselves go under it.
struct CardHoursHeader: View {
    let schedule: OpeningHoursSchedule

    var body: some View {
        AdaptiveStack {
            Label("detail_opening_hours", systemImage: "clock")
                .font(.subheadline.bold())
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
            OpeningStatusLabel(schedule: schedule)
        }
    }
}

/// A neutral tag. Green and red mean open and closed here, orange means stars, so a hue per
/// amenity only muddles them, and a bold 12 pt word on a 15% tint of any of them is under 3:1.
struct CardFeatureBadge: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
            Text(text)
                .font(.caption.bold())
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color(.tertiarySystemFill), in: Capsule())
        .foregroundStyle(.primary)
    }
}

struct CardNoteSection: View {
    let note: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(String(localized: "Note"))
                .font(.caption.bold())
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            Text(note)
                .font(.subheadline)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 4)
    }
}

/// The card's buttons, two to a row. One column at accessibility sizes: in two (about 175 pt
/// each) "Navigate", "Review" and "Too far" broke in the middle of a word.
struct CardButtonGrid<Content: View>: View {
    @ViewBuilder let content: Content

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        LazyVGrid(
            columns: dynamicTypeSize.isAccessibilitySize
                ? [GridItem(.flexible())] : [GridItem(.flexible()), GridItem(.flexible())],
            spacing: 10
        ) {
            content
        }
    }
}

/// The indigo Share capsule, beside Navigate.
struct CardShareButtonLabel: View {
    var body: some View {
        Label(String(localized: "Share"), systemImage: "square.and.arrow.up")
            .font(.subheadline.bold())
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(AppTheme.shareFill)
            .foregroundStyle(.white)
            .clipShape(Capsule())
    }
}

/// A light capsule with a colored glyph, a wash of its color and an outline: Suggest an Edit and
/// Report on a toilet's card, the feedback answers on a place's. The word stays in the primary
/// color so it reads on the wash.
struct CardTintedCapsuleLabel: View {
    let title: String
    let symbol: String
    let symbolColor: Color
    let fill: Color
    let stroke: Color

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(symbolColor)
        }
        .font(.subheadline.bold())
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(fill)
        .foregroundStyle(Color.primary)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(stroke, lineWidth: 1))
    }
}
