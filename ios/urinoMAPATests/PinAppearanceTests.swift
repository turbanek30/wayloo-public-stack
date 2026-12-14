import MapKit
import SwiftUI
import Testing
import UIKit
@testable import LooCation

// Toilet pins and clusters (design review K3). The fill is `PinFill` (white on it is 4.51:1, the
// bright teal it replaced was 2.33:1), every disc has a white outline, and a cluster's count is
// bold and grows with Dynamic Type. Bitmaps are cached, so what a drawing depends on is part of
// its cache key: each test draws a second look *after* the first, which a key without the
// setting would answer with the first one's bitmap.

private func traits(
    style: UIUserInterfaceStyle = .light,
    contrast: UIAccessibilityContrast = .normal,
    size: UIContentSizeCategory = .large
) -> UITraitCollection {
    UITraitCollection {
        $0.userInterfaceStyle = style
        $0.accessibilityContrast = contrast
        $0.preferredContentSizeCategory = size
    }
}

/// One pixel of an image, as 8-bit sRGB.
private struct Pixel: CustomStringConvertible {
    let red, green, blue, alpha: Int

    init(red: Int, green: Int, blue: Int, alpha: Int = 255) {
        (self.red, self.green, self.blue, self.alpha) = (red, green, blue, alpha)
    }

    init(_ color: UIColor) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(red: Int((r * 255).rounded()), green: Int((g * 255).rounded()),
                  blue: Int((b * 255).rounded()), alpha: Int((a * 255).rounded()))
    }

    static let white = Pixel(red: 255, green: 255, blue: 255)

    /// Within a few steps: the bitmap is anti-aliased and converted between color spaces.
    func isClose(to other: Pixel, tolerance: Int = 3) -> Bool {
        abs(red - other.red) <= tolerance && abs(green - other.green) <= tolerance
            && abs(blue - other.blue) <= tolerance && abs(alpha - other.alpha) <= tolerance
    }

    var description: String { "rgba(\(red), \(green), \(blue), \(alpha))" }
}

/// The pixel at `point` (in points, from the top left).
private func pixel(in image: UIImage, at point: CGPoint) throws -> Pixel {
    let cgImage = try #require(image.cgImage)
    let x = Int(point.x * image.scale)
    let y = Int(point.y * image.scale)
    try #require(x >= 0 && y >= 0 && x < cgImage.width && y < cgImage.height, "\(point) is outside the image")
    var bytes = [UInt8](repeating: 0, count: 4)
    bytes.withUnsafeMutableBytes { buffer in
        let context = CGContext(
            data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        // The context's origin is its bottom left: shift the image so pixel (x, y) lands on it.
        context?.draw(cgImage, in: CGRect(x: -x, y: -(cgImage.height - 1 - y), width: cgImage.width, height: cgImage.height))
    }
    return Pixel(red: Int(bytes[0]), green: Int(bytes[1]), blue: Int(bytes[2]), alpha: Int(bytes[3]))
}

private func pinFill(_ traits: UITraitCollection) -> Pixel {
    Pixel(MakiIconProvider.pinFillColor.resolvedColor(with: traits))
}

/// A point of the disc's fill: above the center, clear of the glyph and inside the outline.
private func fillPoint(of image: UIImage) -> CGPoint {
    CGPoint(x: image.size.width / 2, y: image.size.height / 2 - 0.3 * image.size.height)
}

/// A point on the outline at the top of the disc.
private func rimPoint(of image: UIImage) -> CGPoint {
    CGPoint(x: image.size.width / 2, y: MakiIconProvider.outlineWidth / 2)
}

@Suite @MainActor
struct PinAppearanceTests {
    // MARK: Pins

    @Test func aToiletPinIsPinFillWithAWhiteOutline() throws {
        let light = traits()
        let pin = try #require(MakiIconProvider.icon(named: "toilet.fill", pointSize: 30, traits: light))
        #expect(pin.size == CGSize(width: 30, height: 30))
        #expect(try pixel(in: pin, at: fillPoint(of: pin)).isClose(to: pinFill(light)))
        #expect(try pixel(in: pin, at: rimPoint(of: pin)).isClose(to: .white))
        // The disc is round: its corner is clear.
        #expect(try pixel(in: pin, at: CGPoint(x: 0.5, y: 0.5)).alpha == 0)
    }

    @Test func waterAndChangingPinsKeepTheirFillAndGetTheOutline() throws {
        let light = traits()
        let expected: [PlaceCategory: Pixel] = [
            .water: Pixel(red: 0x43, green: 0x38, blue: 0xCA),
            .changing: Pixel(red: 0xD6, green: 0x33, blue: 0x6C),
        ]
        for (category, fill) in expected {
            let pin = MakiIconProvider.layerIcon(category, pointSize: 30, traits: light)
            #expect(try pixel(in: pin, at: fillPoint(of: pin)).isClose(to: fill), "\(category) fill")
            #expect(try pixel(in: pin, at: rimPoint(of: pin)).isClose(to: .white), "\(category) outline")
        }
    }

    @Test func increaseContrastDrawsADarkerPinAndDoesNotReuseTheOrdinaryOne() throws {
        let normal = traits()
        let high = traits(contrast: .high)
        let ordinary = try #require(MakiIconProvider.icon(named: "toilet.fill", traits: normal))
        let strong = try #require(MakiIconProvider.icon(named: "toilet.fill", traits: high))

        #expect(pinFill(high).isClose(to: Pixel(red: 0x0F, green: 0x5F, blue: 0x52), tolerance: 1))
        #expect(try pixel(in: strong, at: fillPoint(of: strong)).isClose(to: pinFill(high)))
        #expect(!(try pixel(in: ordinary, at: fillPoint(of: ordinary)).isClose(to: pinFill(high))))
        // The order is not what makes the difference.
        let again = try #require(MakiIconProvider.icon(named: "toilet.fill", traits: normal))
        #expect(try pixel(in: again, at: fillPoint(of: again)).isClose(to: pinFill(normal)))
    }

    // MARK: Clusters

    @Test func aToiletClusterIsPinFillWithAWhiteOutlineAndKeepsItsSize() throws {
        let light = traits()
        let badge = MakiIconProvider.clusterBadge(count: 12, traits: light)
        #expect(badge.size == CGSize(width: 40, height: 40))
        let side = CGPoint(x: badge.size.width * 0.2, y: badge.size.height / 2)
        #expect(try pixel(in: badge, at: side).isClose(to: pinFill(light)))
        #expect(try pixel(in: badge, at: rimPoint(of: badge)).isClose(to: .white))
    }

    @Test func otherLayersKeepTheirColorOnTheirClusters() throws {
        let light = traits()
        let badge = MakiIconProvider.clusterBadge(count: 12, category: .water, traits: light)
        let side = CGPoint(x: badge.size.width * 0.2, y: badge.size.height / 2)
        #expect(try pixel(in: badge, at: side).isClose(to: Pixel(red: 0x43, green: 0x38, blue: 0xCA)))
        #expect(try pixel(in: badge, at: rimPoint(of: badge)).isClose(to: .white))
    }

    @Test func theBadgeIsSizedFromItsCount() {
        let light = traits()
        let few = MakiIconProvider.clusterBadge(count: 12, traits: light)
        let many = MakiIconProvider.clusterBadge(count: 123_456, traits: light)
        #expect(many.size.width > few.size.width)
        #expect(many.size.width == many.size.height)
    }

    @Test func theCountGrowsWithTheTextSizeButNotWithoutLimit() {
        let count = 1234
        let normal = MakiIconProvider.clusterBadge(count: count, traits: traits(size: .large))
        let large = MakiIconProvider.clusterBadge(count: count, traits: traits(size: .accessibilityExtraLarge))
        let largest = MakiIconProvider.clusterBadge(count: count, traits: traits(size: .accessibilityExtraExtraExtraLarge))
        let small = MakiIconProvider.clusterBadge(count: count, traits: traits(size: .extraSmall))

        #expect(large.size.width > normal.size.width)
        // Both are past the 16 pt cap, so the font stops there and the badge with it.
        #expect(largest.size.width == large.size.width)
        #expect(small.size.width <= normal.size.width)
        // A count at the default size is not drawn again for the same size.
        let again = MakiIconProvider.clusterBadge(count: count, traits: traits(size: .large))
        #expect(again.size == normal.size)
    }

    @Test func aLayerBadgeWithItsGlyphStillFitsLargeText() {
        let large = traits(size: .accessibilityExtraLarge)
        let badge = MakiIconProvider.clusterBadge(count: 12, category: .changing, traits: large)
        // Glyph above the count: taller content than a toilet badge's lone count.
        let toilet = MakiIconProvider.clusterBadge(count: 12, category: .toilet, traits: large)
        #expect(badge.size.width >= toilet.size.width)
        #expect(badge.size.width == badge.size.height)
    }

    @Test func increaseContrastDrawsADarkerClusterAndDoesNotReuseTheOrdinaryOne() throws {
        let normal = traits()
        let high = traits(contrast: .high)
        let ordinary = MakiIconProvider.clusterBadge(count: 12, traits: normal)
        let strong = MakiIconProvider.clusterBadge(count: 12, traits: high)
        let side = CGPoint(x: ordinary.size.width * 0.2, y: ordinary.size.height / 2)
        #expect(try pixel(in: strong, at: side).isClose(to: pinFill(high)))
        #expect(!(try pixel(in: ordinary, at: side).isClose(to: pinFill(high))))
    }

    // MARK: Selected pin

    @Test func theSelectedPinSitsOnTheNewFillInsideItsRing() throws {
        let light = traits()
        let size = 30 * MakiIconProvider.selectedPinScale
        let pin = try #require(MakiIconProvider.icon(named: "toilet.fill", pointSize: size, traits: light))
        let selected = MakiIconProvider.selectedPin(pin, cacheKey: "test:\(size)", traits: light)

        // The ring and the soft shadow's room around the pin.
        let room = (selected.size.width - pin.size.width) / 2
        #expect(selected.size.width > pin.size.width + 2 * MakiIconProvider.selectedPinRing)
        let fill = CGPoint(x: selected.size.width / 2, y: room + pin.size.height / 2 - 0.3 * pin.size.height)
        #expect(try pixel(in: selected, at: fill).isClose(to: pinFill(light)))
        let ring = CGPoint(x: selected.size.width / 2, y: room - MakiIconProvider.selectedPinRing / 2)
        #expect(try pixel(in: selected, at: ring).isClose(to: .white))
    }

    @Test func theSelectedPinFollowsIncreaseContrastToo() throws {
        let size = 30 * MakiIconProvider.selectedPinScale
        let key = "test-contrast:\(size)"
        let normal = traits()
        let high = traits(contrast: .high)
        let ordinaryPin = try #require(MakiIconProvider.icon(named: "toilet.fill", pointSize: size, traits: normal))
        let ordinary = MakiIconProvider.selectedPin(ordinaryPin, cacheKey: key, traits: normal)
        let strongPin = try #require(MakiIconProvider.icon(named: "toilet.fill", pointSize: size, traits: high))
        let strong = MakiIconProvider.selectedPin(strongPin, cacheKey: key, traits: high)

        let room = (strong.size.width - strongPin.size.width) / 2
        let fill = CGPoint(x: strong.size.width / 2, y: room + strongPin.size.height / 2 - 0.3 * strongPin.size.height)
        #expect(try pixel(in: strong, at: fill).isClose(to: pinFill(high)))
        #expect(try pixel(in: ordinary, at: fill).isClose(to: pinFill(normal)))
    }
}

// MARK: - On the map

/// The coordinator hands the map's own settings to the icons, so a pin and a badge are drawn
/// for them and not for whatever trait collection happens to be current.
@Suite @MainActor
struct PinsOnTheMapTests {
    private func makeCoordinator() -> AppleMapViewRepresentable.Coordinator {
        AppleMapViewRepresentable(
            cameraRequest: nil, selectedToiletID: nil, onSelectToilet: { _ in }, features: [],
            routeID: nil, routeCoordinates: [], colorScheme: .light, showUserLocation: false
        ).makeCoordinator()
    }

    private func toilet(_ id: String) -> Toilet {
        Toilet(id: id, name: "Fixture \(id)", type: .public, rating: 4, note: "", priceValue: 0,
               latitude: 50, longitude: 14, createdAt: Date(timeIntervalSince1970: 1_700_000_000),
               createdBy: "test-user", avgRating: 4, reviewCount: 0)
    }

    /// A map in a window with `contrast` forced on: a view takes its traits from its window,
    /// and a map outside one has the defaults. The window has to outlive the map's use.
    private func map(contrast: UIAccessibilityContrast) throws -> (map: MKMapView, window: UIWindow) {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.traitOverrides.accessibilityContrast = contrast
        let mapView = MKMapView(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.addSubview(mapView)
        return (mapView, window)
    }

    @Test func pinsAndBadgesAreDrawnForTheMapsContrast() throws {
        let coordinator = makeCoordinator()
        let high = traits(contrast: .high)
        let ordinary = traits()
        let cluster = ServerClusterAnnotation(cluster: MapCluster(id: "c", latitude: 50, longitude: 14, count: 12))

        for (contrast, expected) in [(UIAccessibilityContrast.high, pinFill(high)), (.normal, pinFill(ordinary))] {
            let (mapView, window) = try map(contrast: contrast)
            defer { withExtendedLifetime(window) {} }
            let pin = try #require(coordinator.mapView(mapView, viewFor: ToiletAnnotation(toilet: toilet("a"))))
            let pinImage = try #require(pin.image)
            #expect(try pixel(in: pinImage, at: fillPoint(of: pinImage)).isClose(to: expected), "pin, \(contrast)")

            let badge = try #require(coordinator.mapView(mapView, viewFor: cluster))
            let badgeImage = try #require(badge.image)
            let side = CGPoint(x: badgeImage.size.width * 0.2, y: badgeImage.size.height / 2)
            #expect(try pixel(in: badgeImage, at: side).isClose(to: expected), "cluster, \(contrast)")
        }
    }

    @Test func theSelectedLookSitsOnTheFillOfTheMapsContrast() throws {
        let coordinator = makeCoordinator()
        let (mapView, window) = try map(contrast: .high)
        defer { withExtendedLifetime(window) {} }
        coordinator.updateSelection(to: "a", on: mapView)
        let view = try #require(coordinator.mapView(mapView, viewFor: ToiletAnnotation(toilet: toilet("a"))))
        let image = try #require(view.image)

        let side = image.size.width
        let pin = 30 * MakiIconProvider.selectedPinScale
        let room = (side - pin) / 2
        let fill = CGPoint(x: side / 2, y: room + pin / 2 - 0.3 * pin)
        #expect(try pixel(in: image, at: fill).isClose(to: pinFill(traits(contrast: .high))))
        #expect(view.accessibilityTraits.contains(.selected))
    }
}
