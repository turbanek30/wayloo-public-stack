import Foundation
import Testing
@testable import LooCation

// The link behind a tap on the navigation Live Activity (design review N9). It is a custom URL
// scheme, so anything can open it: the match is exact, and a URL that is not ours must reach
// Google sign-in's handler untouched.

@MainActor
struct AppLinkTests {
    @Test func theNavigationLinkRoundTrips() {
        #expect(AppLink.navigation.url.absoluteString == "wayloo://navigation")
        #expect(AppLink(url: AppLink.navigation.url) == .navigation)
    }

    @Test func schemeAndHostIgnoreCase() throws {
        let url = try #require(URL(string: "WayLoo://Navigation"))
        #expect(AppLink(url: url) == .navigation)
    }

    @Test func otherURLsAreNotOurs() throws {
        let others = [
            // Google sign-in's callback: its own scheme, which is the other thing onOpenURL receives.
            "com.googleusercontent.apps.203391206221-rccgtu1f06uafp7atiluaf30lrslc3nh:/oauth2callback?code=x",
            "https://urinomapa.com/toilet/abc",
            "wayloo://elsewhere",
            "wayloo:",
            "loocation://navigation",
        ]
        for string in others {
            let url = try #require(URL(string: string))
            #expect(AppLink(url: url) == nil, "\(string) is not an app link")
        }
    }

    /// iOS only hands the app a custom URL it has declared. The merged Info.plist of the built app is
    /// what ships, so it is read from there rather than from the source file.
    @Test func theSchemeIsDeclaredNextToGoogles() throws {
        let types = try #require(Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]])
        let schemes = types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        #expect(schemes.contains(AppLink.scheme))
        #expect(schemes.contains { $0.hasPrefix("com.googleusercontent.apps.") }, "Google sign-in lost its scheme")
    }

    /// The widget target cannot import `AppLink`, so it spells the URL itself. Its source reaches the
    /// test bundle through a symbolic link in `Fixtures/` (see LocalizationCatalogTests).
    @Test func theLiveActivityOpensTheSameLink() throws {
        let url = try #require(Bundle(for: BundleToken.self).url(forResource: "LiveActivityWidget", withExtension: "txt"))
        let source = try String(contentsOf: url, encoding: .utf8)
        #expect(source.contains("URL(string: \"\(AppLink.navigation.url.absoluteString)\")"))
        // On the card and on the island: the island's tap is a separate modifier.
        #expect(source.components(separatedBy: ".widgetURL(").count - 1 == 2)
    }
}

private final class BundleToken {}
