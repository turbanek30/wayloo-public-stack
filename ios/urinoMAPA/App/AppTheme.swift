import SwiftUI
import UIKit

// MARK: - App Theme
enum AppTheme {
    // Color roles. Pick a role by what the color does, not by its hue. Each one is a colorset
    // in Assets.xcassets with light, dark and Increase Contrast variants, so it adapts like a
    // system color, and ColorContrastTests holds every variant to WCAG AA (4.5:1).
    static let brandText = Color(.brandText)  // Teal text, links, symbols, thin marks, switches. Also AccentColor.
    static let brandFill = Color(.brandFill)  // Teal behind white text or glyphs (4.51:1 with white).
    static let pinFill = Color(.pinFill)  // Toilet pins and clusters, drawn with a white outline.
    static let shareFill = Color(.shareFill)  // Indigo behind white text: the detail's Share button.
    static let statusOpen = Color(.statusOpen)  // "Open" and other good-news text.
    static let statusClosed = Color(.statusClosed)  // "Closed" text.
    static let warningText = Color(.warningText)  // Warnings in forms and notices.
    static let errorText = Color(.errorText)  // Validation and failure messages.
    static let starFill = Color(.starFill)  // Filled rating stars, everywhere. Empty stars take .secondary.

    // Bright brand colors, the same in both modes. Decoration only: low-opacity backgrounds,
    // gradients, glass tints. As text or behind white text they read 1.91:1 (accent),
    // 2.31:1 (secondary) and 2.36:1 (success), so text takes a role above instead.
    static let accent = Color(hue: 0.47, saturation: 0.72, brightness: 0.82)  // Teal #3BD1B6
    static let secondary = Color(hue: 0.08, saturation: 0.75, brightness: 0.95)  // Warm orange #F2943D
    static let success = Color(hue: 0.38, saturation: 0.65, brightness: 0.75)  // Green #43BF66
    static let background = Color(uiColor: .systemGroupedBackground)
    static let cardBg = Color(uiColor: .secondarySystemGroupedBackground)

    // Orange and green behind white text: same hue, darkened until white clears 4.5:1.
    // Liquid Glass handles legibility on its own, so these are only for opaque fills.
    static let secondaryOn = Color(hue: 0.08, saturation: 0.79, brightness: 0.67)  // #AC6525, 4.51:1
    static let successOn = Color(hue: 0.38, saturation: 0.68, brightness: 0.53)  // #2B8745, 4.50:1

    // Type scale. Roles on Dynamic Type text styles, so every size follows the reader's setting
    // and nothing in the app sets a point size. Take a role and, where the design needs it, change
    // its weight, never its size: AppTheme.captionFont.weight(.bold). Content is rounded. SF Pro
    // stays where the system draws the text (navigation bars, list and form rows, alerts) and in
    // symbols, which the design does not change. Point sizes are at the default text size.
    static let displayFont: Font = .system(.largeTitle, design: .rounded, weight: .bold)  // 34 pt. Hero titles, such as the rename intro.
    static let titleFont: Font = .system(.title, design: .rounded, weight: .bold)  // 28 pt. Screen titles and the big distance in navigation.
    static let title2Font: Font = .system(.title2, design: .rounded, weight: .bold)  // 22 pt. Compact titles and figures, such as profile stats.
    static let title3Font: Font = .system(.title3, design: .rounded, weight: .bold)  // 20 pt. Sheet and section titles, names.
    static let headlineFont: Font = .system(.headline, design: .rounded, weight: .semibold)  // 17 pt. Row titles and prominent labels.
    static let buttonFont: Font = .system(.body, design: .rounded, weight: .semibold)  // 17 pt. Button labels.
    static let bodyFont: Font = .system(.body, design: .rounded)  // 17 pt. Running text.
    static let subheadlineFont: Font = .system(.subheadline, design: .rounded)  // 15 pt. Secondary lines, notes and links.
    static let footnoteFont: Font = .system(.footnote, design: .rounded)  // 13 pt. Explanations under content.
    static let captionFont: Font = .system(.caption, design: .rounded)  // 12 pt. Small labels and captions.
    static let metaFont: Font = .system(.caption, design: .rounded, weight: .semibold)  // 12 pt. Status labels, chip text, small figures.
    static let caption2Font: Font = .system(.caption2, design: .rounded)  // 11 pt. Fine print, such as units and badges.

    // Shapes
    static let cardRadius: CGFloat = 16
    static let buttonRadius: CGFloat = 14
}

// MARK: - Motion Tokens
enum Motion {
    static let softSpring   = Animation.spring(response: 0.45, dampingFraction: 0.82)
    static let gentleSpring = Animation.spring(response: 0.60, dampingFraction: 0.90)
    static let cardLift     = Animation.spring(response: 0.35, dampingFraction: 0.75)
    static let quickFade    = Animation.easeOut(duration: 0.25)
    /// Something appearing in place: a status line, a form row that expands, an answer that
    /// replaces a spinner. No bounce, so it reads as content settling, not as an object arriving.
    static let reveal       = Animation.smooth(duration: 0.25)
    /// One page replacing another, as a push does: onboarding steps, the launch into the map.
    static let page         = Animation.smooth(duration: 0.4)

    /// `animation` for movement, a short fade under Reduce Motion: springs and slides are what
    /// the setting asks to drop, while a fade still says that something changed (design review P3).
    static func respecting(_ reduceMotion: Bool, _ animation: Animation) -> Animation {
        reduceMotion ? quickFade : animation
    }
}

// MARK: - Card Press Style (subtle scale on tap, preserves the card's own background)
// The press styles animate only their scale. Keyed on the whole label, the press spring
// also took over whatever else changed in the label in the update that released it.
struct CardPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .animation(Motion.cardLift) { $0.scaleEffect(configuration.isPressed ? 0.98 : 1.0) }
    }
}

// MARK: - Styled Card
struct StyledCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(14)
            .background(AppTheme.cardBg, in: RoundedRectangle(cornerRadius: AppTheme.cardRadius))
            .shadow(color: .black.opacity(0.06), radius: 8, x: 0, y: 2)
    }
}

// MARK: - Playful Button Style
/// A full-width call to action. What the button is for picks the look, so no caller can hand in
/// a color that fails contrast under its label.
struct PlayfulButtonStyle: ButtonStyle {
    enum Role {
        /// The action the screen is for: white on `brandFill`.
        case primary
        /// An alternative next to a primary action: `brandText` on an outline, with no fill, so it
        /// reads as a choice and not as a disabled button.
        case secondary
    }

    let role: Role
    var compact: Bool = false

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: AppTheme.buttonRadius)
        configuration.label
            .font(compact ? AppTheme.footnoteFont.weight(.semibold) : AppTheme.buttonFont)
            // A longer label wraps onto a second line at a larger text size, instead of shrinking.
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .padding(.horizontal, compact ? 10 : 16)
            .padding(.vertical, compact ? 10 : 12)
            .foregroundStyle(role == .primary ? Color.white : AppTheme.brandText)
            .background {
                if role == .primary { shape.fill(AppTheme.brandFill) }
            }
            .overlay {
                if role == .secondary { shape.strokeBorder(AppTheme.brandText, lineWidth: 1.5) }
            }
            // Without a fill the outline's inside would not take taps.
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.5)
            .animation(Motion.cardLift) { $0.scaleEffect(configuration.isPressed ? 0.96 : 1.0) }
    }
}

// MARK: - Chip Surface
extension View {
    /// The pill behind a filter or option chip, with its label color. On, it is white on `brandFill`.
    /// Off, it is a quiet fill with a hairline outline: the fill alone is the row's own color on the
    /// grouped backgrounds in dark mode (systemGray6 on #1C1C1E, 1.00:1) and the chip loses its shape.
    func chipSurface(isActive: Bool) -> some View {
        self
            .background(isActive ? AppTheme.brandFill : Color(.tertiarySystemFill), in: Capsule())
            .overlay { Capsule().strokeBorder(isActive ? Color.clear : Color(.separator), lineWidth: 1) }
            .foregroundStyle(isActive ? Color.white : Color.primary)
    }
}

// MARK: - Scaled Glyph
/// A symbol or emoji drawn at a design size that still follows Dynamic Type, growing the way
/// `style` does. For a glyph that stands beside text and has no text style at its size. One in a
/// fixed frame keeps `.font(.system(size:))`: the frame would not grow with it.
extension View {
    func scaledGlyph(
        _ size: CGFloat, weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body
    ) -> some View {
        modifier(ScaledGlyph(size: size, weight: weight, style: style))
    }
}

private struct ScaledGlyph: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight

    init(size: CGFloat, weight: Font.Weight, style: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight))
    }
}
