import Testing
import UIKit
@testable import LooCation

// Color roles (design review K1): every role colorset keeps WCAG AA (4.5:1) in light, dark and
// Increase Contrast, so a changed value cannot quietly bring back the 1.9:1 teal. Text roles are
// measured on the backgrounds text sits on, fill roles under white text. The colors come from
// the app's asset catalog, resolved for each appearance the way UIKit resolves them for a view.

// A role colorset added to the catalog is checked only once it is listed below. Listing the catalog's
// directory from the test instead hung the run in the simulator, so the lists stay by hand.

// StarFill is a mark, not text, which needs only 3:1. It is held to the text bar so the one star
// color also reads under the smallest rating row.
private let textRoles = ["BrandText", "StatusOpen", "StatusClosed", "WarningText", "ErrorText", "StarFill", "AccentColor"]
private let fillRoles = ["BrandFill", "PinFill", "ShareFill"]
private let minimumRatio: CGFloat = 4.5

/// An sRGB color with its WCAG 2 relative luminance.
private struct RGB: CustomStringConvertible {
    let red, green, blue: CGFloat

    init(_ hex: UInt32) {
        red = CGFloat((hex >> 16) & 0xFF) / 255
        green = CGFloat((hex >> 8) & 0xFF) / 255
        blue = CGFloat(hex & 0xFF) / 255
    }

    init(_ color: UIColor) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &alpha)
        red = r
        green = g
        blue = b
    }

    var luminance: CGFloat {
        func linear(_ c: CGFloat) -> CGFloat { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    func contrast(with other: RGB) -> CGFloat {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    var description: String {
        "#" + [red, green, blue].map { String(format: "%02X", Int32(($0 * 255).rounded())) }.joined()
    }
}

private let white = RGB(0xFFFFFF)

private struct Appearance: CustomStringConvertible {
    let style: UIUserInterfaceStyle
    let contrast: UIAccessibilityContrast

    static let all: [Appearance] = [
        Appearance(style: .light, contrast: .normal),
        Appearance(style: .dark, contrast: .normal),
        Appearance(style: .light, contrast: .high),
        Appearance(style: .dark, contrast: .high),
    ]

    var traits: UITraitCollection {
        UITraitCollection {
            $0.userInterfaceStyle = style
            $0.accessibilityContrast = contrast
        }
    }

    /// Where text sits: the plain and grouped backgrounds in light mode, sheets and the cards
    /// on them in dark mode (black is darker than both, so it passes whenever these do).
    var backgrounds: [RGB] {
        style == .dark ? [RGB(0x1C1C1E), RGB(0x2C2C2E)] : [RGB(0xFFFFFF), RGB(0xF2F2F7)]
    }

    var description: String {
        (style == .dark ? "dark" : "light") + (contrast == .high ? " + Increase Contrast" : "")
    }
}

private func resolve(_ name: String, _ appearance: Appearance) throws -> RGB {
    let color = try #require(
        UIColor(named: name, in: Bundle(for: DataStore.self), compatibleWith: appearance.traits),
        "No colorset named \(name) in the app's asset catalog")
    return RGB(color.resolvedColor(with: appearance.traits))
}

struct ColorContrastTests {
    @Test(arguments: textRoles)
    func textRoleIsReadableOnEveryBackground(_ name: String) throws {
        for appearance in Appearance.all {
            let color = try resolve(name, appearance)
            for background in appearance.backgrounds {
                let ratio = color.contrast(with: background)
                #expect(ratio >= minimumRatio, "\(name) \(color) on \(background), \(appearance): \(ratio):1")
            }
        }
    }

    @Test(arguments: fillRoles)
    func whiteTextIsReadableOnFillRole(_ name: String) throws {
        for appearance in Appearance.all {
            let color = try resolve(name, appearance)
            let ratio = color.contrast(with: white)
            #expect(ratio >= minimumRatio, "white on \(name) \(color), \(appearance): \(ratio):1")
        }
    }

    @Test(arguments: textRoles + fillRoles)
    func increaseContrastRaisesTheContrast(_ name: String) throws {
        // A missing high-contrast variant falls back to the plain one, which this catches.
        for style in [UIUserInterfaceStyle.light, .dark] {
            let normal = Appearance(style: style, contrast: .normal)
            let reference = fillRoles.contains(name) ? white : normal.backgrounds[0]
            let plain = try resolve(name, normal)
            let high = try resolve(name, Appearance(style: style, contrast: .high))
            #expect(
                high.contrast(with: reference) > plain.contrast(with: reference),
                "\(name) in \(normal): \(high) is not stronger than \(plain)")
        }
    }

    @Test func accentColorMatchesBrandText() throws {
        // Links and system controls draw in AccentColor, so it is the text role in every variant.
        for appearance in Appearance.all {
            let accent = try resolve("AccentColor", appearance)
            let brandText = try resolve("BrandText", appearance)
            #expect(accent.description == brandText.description, "\(appearance)")
        }
    }
}
