import SwiftUI
import UIKit

extension PlaceCategory {
    /// Fill of the layer's chip icon and of its map pin and cluster. A white glyph sits on it,
    /// so every colour needs at least 3:1 against white (WCAG 1.4.11). The toilet colour is
    /// dynamic: a bitmap resolves it for the traits it is drawn for.
    ///
    /// - toilets: `PinFill`, #208572 (4.51:1), #0F5F52 with Increase Contrast (7.56:1). The
    ///   bright #00BFA5 this replaced was 2.33:1.
    /// - drinking water: indigo blue #4338CA, 7.9:1. Kept clear of `systemBlue`, the colour
    ///   of the navigation route line (CIE76 distance about 32 in light mode, 39 in dark).
    /// - baby changing: pink #D6336C, 4.6:1.
    var pinUIColor: UIColor {
        switch self {
        case .toilet: return MakiIconProvider.pinFillColor
        case .water: return UIColor(red: 0x43 / 255, green: 0x38 / 255, blue: 0xCA / 255, alpha: 1)
        case .changing: return UIColor(red: 0xD6 / 255, green: 0x33 / 255, blue: 0x6C / 255, alpha: 1)
        }
    }

    var pinColor: Color { Color(uiColor: pinUIColor) }
}


/// The map's layer chips: its own horizontally scrolling row under the top bar, so the
/// 50-pt button row keeps its room. Single choice: the map shows one layer at a time, and
/// tapping a chip makes its layer that one (`DataStore.selectLayer`; tapping the active chip
/// changes nothing). This view only draws what it is given.
struct LayerChipRow: View {
    let activeLayer: PlaceCategory
    let onSelect: (PlaceCategory) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        ForEach(PlaceCategory.allCases) { layer in
                            LayerChip(layer: layer, isSelected: layer == activeLayer) {
                                onSelect(layer)
                            }
                            .id(layer)
                        }
                    }
                    .padding(.horizontal, 10)
                }
            }
            .scrollClipDisabled()
            // The row is wider than the screen in English and at larger text sizes: bring the
            // chosen chip in, or its checkmark unfolds off screen. On the row's spring, so the
            // scroll and the chips move as one. At launch too, for a restored layer at the end.
            .onAppear {
                Task { @MainActor in proxy.scrollTo(activeLayer, anchor: Self.scrollAnchor(for: activeLayer)) }
            }
            .onChange(of: activeLayer) { _, layer in
                withAnimation(reduceMotion ? nil : Motion.softSpring) {
                    proxy.scrollTo(layer, anchor: Self.scrollAnchor(for: layer))
                }
            }
        }
        // One transaction for the whole row: the old chip drops its checkmark while the new
        // one gains it and the chips between them slide, instead of the old chip snapping
        // and the tapped one catching up a moment later. Under Reduce Motion the row changes
        // in one frame (the chips would otherwise slide).
        .animation(reduceMotion ? nil : Motion.softSpring, value: activeLayer)
        // Only on a real change: not for a tap on the active chip, nor the restore at launch.
        .sensoryFeedback(.selection, trigger: activeLayer)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "a11y_layer_row", defaultValue: "Map layers"))
    }

    /// An end chip brings the row's end padding with it (`.center` stops at the content's
    /// edge). Any other chip scrolls only as far as it must, so one already in view moves
    /// nothing.
    private static func scrollAnchor(for layer: PlaceCategory) -> UnitPoint? {
        layer == PlaceCategory.allCases.first || layer == PlaceCategory.allCases.last ? .center : nil
    }
}

private struct LayerChip: View {
    let layer: PlaceCategory
    let isSelected: Bool
    let action: () -> Void

    /// The row scrolls, so a larger Dynamic Type size grows the chip instead of clipping it.
    @ScaledMetric(relativeTo: .subheadline) private var iconSize: CGFloat = 24
    /// Bumped by every tap (`tapDip`).
    @State private var taps = 0
    /// Holds the press look for a moment after a tap. In a scroll view the press only begins
    /// once the scroll view knows the touch is not a drag, which a quick tap never lets it
    /// show: the tap gets its own short dip instead (also on the active chip, where nothing
    /// else would answer it).
    @State private var tapDip = false

    var body: some View {
        Button {
            taps += 1
            action()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: layer.symbolName)
                    .font(.system(size: iconSize * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: iconSize, height: iconSize)
                    .background(layer.pinColor, in: Circle())

                Text(layer.label)
                    .font(AppTheme.subheadlineFont.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                // State is never colour alone: the selected chip also carries a checkmark, a
                // tinted fill and a heavier ring; the others are outlined.
                // Always in the layout, folded to zero width when not selected: it then
                // shrinks with the chip. Removed with `if`, it faded where the chip used to
                // end, over the neighbouring chip sliding into that space.
                Image(systemName: "checkmark")
                    .font(.system(.caption, weight: .bold))
                    .foregroundStyle(.primary)
                    // Shrinks into its leading point as the frame folds, so the clip never
                    // cuts it into a "∨" or a "\" on the way. Not 0: the spring overshoots,
                    // which would briefly flip it.
                    .scaleEffect(isSelected ? 1 : 0.05, anchor: .leading)
                    .frame(width: isSelected ? nil : 0, alignment: .leading)
                    .clipped()
                    .opacity(isSelected ? 1 : 0)
            }
            .padding(.leading, 6)
            // The folded checkmark still gets the HStack's 6-pt spacing; this takes it back.
            .padding(.trailing, isSelected ? 12 : 6)
            .padding(.vertical, 6)
            .fixedSize()
            .contentShape(.capsule)
        }
        .buttonStyle(LayerChipStyle(tint: layer.pinColor, isSelected: isSelected, holdsPress: tapDip))
        .task(id: taps) {
            guard taps > 0 else { return }
            tapDip = true
            try? await Task.sleep(for: .milliseconds(100))
            // A newer tap has taken over the dip.
            if !Task.isCancelled { tapDip = false }
        }
        .accessibilityLabel(layer.label)
        // Single choice, like a segmented control: VoiceOver reads "Selected" on the active
        // chip, and only the others say what a tap does (on the active one it does nothing).
        .accessibilityHint(
            isSelected
                ? ""
                : String(localized: "a11y_layer_hint_select", defaultValue: "Shows only this layer on the map.")
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("map.layerChip.\(layer.rawValue)")
    }
}

/// The chip's glass, its ring and the press feedback.
///
/// The press shrinks the chip's content inside a capsule that keeps its size: the glass comes
/// after the scale. A scale outside `.glassEffect` shrank only the capsule (the container draws
/// the glass and took the transform; the icon and label stayed full size), and a capsule that
/// changes size mid-switch put the tapped chip out of step with the rest of the row. Not
/// `.interactive()` either: on press it grew the chip into the 8-pt gap, so the container
/// melted it into its neighbours, and it held the tapped chip's new state back until the
/// press animation ended. Unlike `.plain`, nothing dims the label.
private struct LayerChipStyle: ButtonStyle {
    let tint: Color
    let isSelected: Bool
    /// Shows the press although the finger is up (`LayerChip.tapDip`).
    let holdsPress: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // Only the scale uses the press spring. Keyed on the whole label, the spring also
            // took over the checkmark, padding and tint whenever the release and the
            // selection landed in one update.
            .animation(Motion.cardLift) {
                $0.scaleEffect(configuration.isPressed || holdsPress ? 0.94 : 1)
            }
            // Before `.glassEffect`, so it is drawn as the glass's content: attached after it,
            // inside the GlassEffectContainer, the ring was not drawn at all.
            .overlay {
                Capsule().strokeBorder(
                    isSelected ? tint : Color.primary.opacity(0.25),
                    lineWidth: isSelected ? 2 : 1
                )
            }
            .glassEffect(isSelected ? .regular.tint(tint.opacity(0.3)) : .regular, in: .capsule)
            // The chip is 36 pt tall: the 4 pt above and below it (the row used to pad them
            // itself) take taps too, for a 44-pt target without a bigger chip.
            .padding(.vertical, 4)
            .contentShape(.rect)
    }
}
