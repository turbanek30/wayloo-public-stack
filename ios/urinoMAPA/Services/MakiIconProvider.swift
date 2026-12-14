import UIKit

/// Renders map marker icons: an SF Symbol or a count on a colored disc with a white outline.
///
/// Every icon is drawn into a bitmap that lives in a cache, so a bitmap cannot follow a setting
/// on its own. What a drawing depends on is passed in as `traits` (the map view's) and spelled
/// into its cache key: the disc's color follows dark mode and Increase Contrast (`PinFill` has a
/// high-contrast variant), a cluster's count follows the text size. A changed setting then draws
/// anew instead of returning the bitmap drawn for the old one.
enum MakiIconProvider {

    /// The fill of toilet pins and clusters (the `PinFill` colorset): white on it is 4.51:1, and
    /// 7.56:1 with Increase Contrast. A dynamic color: a bitmap resolves it for its own traits.
    static let pinFillColor = UIColor(resource: .pinFill)
    private static let imageCache = NSCache<NSString, UIImage>()

    /// The white outline of every pin and cluster, inside its bounds. The fill alone is about 4:1
    /// against a light map; on a dark one the outline is what separates the disc from the map.
    static let outlineWidth: CGFloat = 2
    /// The smallest cluster badge, and the room kept between its count and the outline.
    private static let minimumClusterDiameter: CGFloat = 40
    private static let clusterPadding: CGFloat = 2

    // MARK: - Public API

    /// Returns a pin: a disc of `PinFill` with a white outline and a white SF Symbol, a toilet's
    /// `Toilet.symbolName`, so the pin matches the search rows and the detail.
    static func icon(named name: String, pointSize: CGFloat = 30, traits: UITraitCollection) -> UIImage? {
        let cacheKey = "pin:\(name):\(pointSize):\(colorKey(traits))" as NSString
        if let cached = imageCache.object(forKey: cacheKey) {
            return cached
        }
        guard UIImage(systemName: name) != nil else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: pointSize, height: pointSize)
        let image = UIGraphicsImageRenderer(size: bounds.size).image { ctx in
            drawDisc(ctx.cgContext, in: bounds, fill: pinFillColor, traits: traits)
            drawGlyph(name, pointSize: pointSize * 0.4, centredIn: bounds)
        }
        imageCache.setObject(image, forKey: cacheKey)
        return image
    }

    /// A cluster badge: the layer's disc (`PlaceCategory.pinUIColor`) with its white outline and
    /// the count in bold white. The count scales with Dynamic Type up to 16 pt, and the badge is
    /// sized from it (40 pt at the default size, wider for more digits or larger text). A layer
    /// other than toilets also carries its glyph above the count, so two layers are never told
    /// apart by colour alone.
    static func clusterBadge(count: Int, category: PlaceCategory = .toilet, traits: UITraitCollection) -> UIImage {
        let cacheKey = "badge:\(category.rawValue):\(count):\(colorKey(traits)):\(traits.preferredContentSizeCategory.rawValue)" as NSString
        if let cached = imageCache.object(forKey: cacheKey) {
            return cached
        }
        let font = countFont(for: traits)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
        let text = "\(count)" as NSString
        let textSize = text.size(withAttributes: attributes)
        let glyph = category == .toilet
            ? nil : glyphImage(category.symbolName, pointSize: 11 * font.pointSize / 12)
        let contentWidth = max(textSize.width, glyph?.size.width ?? 0)
        let contentHeight = textSize.height + (glyph?.size.height ?? 0)
        // The content is a box inside a circle: the circle has to reach past the box's corners.
        let diameter = max(
            minimumClusterDiameter,
            ceil(hypot(contentWidth, contentHeight) + 2 * (outlineWidth + clusterPadding)))
        let bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        let image = UIGraphicsImageRenderer(size: bounds.size).image { ctx in
            drawDisc(ctx.cgContext, in: bounds, fill: category.pinUIColor, traits: traits)
            var y = (diameter - contentHeight) / 2
            if let glyph {
                glyph.draw(at: CGPoint(x: (diameter - glyph.size.width) / 2, y: y))
                y += glyph.size.height
            }
            text.draw(at: CGPoint(x: (diameter - textSize.width) / 2, y: y), withAttributes: attributes)
        }
        imageCache.setObject(image, forKey: cacheKey)
        return image
    }

    /// The pin of a water or baby-changing place: the layer's colour disc with its white outline
    /// and the layer's white glyph (never colour alone). Toilets keep `icon(named:)`.
    static func layerIcon(_ category: PlaceCategory, pointSize: CGFloat = 30, traits: UITraitCollection) -> UIImage {
        let cacheKey = "layer:\(category.rawValue):\(pointSize):\(colorKey(traits))" as NSString
        if let cached = imageCache.object(forKey: cacheKey) {
            return cached
        }
        let bounds = CGRect(x: 0, y: 0, width: pointSize, height: pointSize)
        let image = UIGraphicsImageRenderer(size: bounds.size).image { ctx in
            drawDisc(ctx.cgContext, in: bounds, fill: category.pinUIColor, traits: traits)
            drawGlyph(category.symbolName, pointSize: pointSize * 0.4, centredIn: bounds)
        }
        imageCache.setObject(image, forKey: cacheKey)
        return image
    }

    /// How much larger a selected pin is drawn (`selectedPin`).
    static let selectedPinScale: CGFloat = 1.25
    /// The white ring around a selected pin.
    static let selectedPinRing: CGFloat = 3

    /// The pin whose card is open: `pin` (already drawn `selectedPinScale` larger) inside a
    /// 3-pt white ring, with a soft shadow that keeps the ring visible on pale map tiles. The
    /// ring comes on top of the pin's own white outline, so a selected pin differs from the
    /// others by its size, a wider white rim and the shadow, never by colour alone. `cacheKey`
    /// names the pin it wraps; `traits` are the ones `pin` was drawn for.
    static func selectedPin(_ pin: UIImage, cacheKey: String, traits: UITraitCollection) -> UIImage {
        let key = "selected:\(cacheKey):\(colorKey(traits))" as NSString
        if let cached = imageCache.object(forKey: key) {
            return cached
        }
        let ring = selectedPinRing
        let shadowRoom: CGFloat = 4
        let disc = max(pin.size.width, pin.size.height) + ring * 2
        let side = disc + shadowRoom * 2
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { ctx in
            let discRect = CGRect(x: shadowRoom, y: shadowRoom, width: disc, height: disc)
            ctx.cgContext.saveGState()
            ctx.cgContext.setShadow(
                offset: CGSize(width: 0, height: 1), blur: 3,
                color: UIColor.black.withAlphaComponent(0.35).cgColor)
            UIColor.white.setFill()
            ctx.cgContext.fillEllipse(in: discRect)
            ctx.cgContext.restoreGState()
            pin.draw(in: discRect.insetBy(dx: ring, dy: ring))
        }
        imageCache.setObject(image, forKey: key)
        return image
    }

    // MARK: - Drawing

    /// What a color-dependent bitmap is keyed on: dark mode and Increase Contrast.
    private static func colorKey(_ traits: UITraitCollection) -> String {
        "s\(traits.userInterfaceStyle.rawValue)c\(traits.accessibilityContrast.rawValue)"
    }

    /// Bold, so the count holds up on the disc, and scaled with Dynamic Type but not past 16 pt:
    /// a badge that kept growing would cover the pins around it.
    private static func countFont(for traits: UITraitCollection) -> UIFont {
        UIFontMetrics(forTextStyle: .caption1).scaledFont(
            for: .systemFont(ofSize: 12, weight: .bold), maximumPointSize: 16, compatibleWith: traits)
    }

    /// A disc of `fill` in `rect` rimmed in white. The rim is painted first and the fill sits
    /// inside it, so the rim keeps its full `outlineWidth`. `fill` is resolved for `traits`: a
    /// dynamic color would otherwise take whatever trait collection happens to be current.
    private static func drawDisc(_ context: CGContext, in rect: CGRect, fill: UIColor, traits: UITraitCollection) {
        context.setFillColor(UIColor.white.cgColor)
        context.fillEllipse(in: rect)
        context.setFillColor(fill.resolvedColor(with: traits).cgColor)
        context.fillEllipse(in: rect.insetBy(dx: outlineWidth, dy: outlineWidth))
    }

    private static func glyphImage(_ symbolName: String, pointSize: CGFloat) -> UIImage? {
        let configuration = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        return UIImage(systemName: symbolName, withConfiguration: configuration)?
            .withTintColor(.white, renderingMode: .alwaysOriginal)
    }

    private static func drawGlyph(_ symbolName: String, pointSize: CGFloat, centredIn rect: CGRect) {
        guard let symbol = glyphImage(symbolName, pointSize: pointSize) else { return }
        symbol.draw(at: CGPoint(
            x: rect.midX - symbol.size.width / 2,
            y: rect.midY - symbol.size.height / 2))
    }
}
