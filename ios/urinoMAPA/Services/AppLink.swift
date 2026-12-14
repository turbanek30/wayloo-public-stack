import Foundation

/// The app's own links, the ones the system opens it with from outside (design review N9: a tap on
/// the Live Activity). Google sign-in's callback arrives through the same `onOpenURL` under a
/// scheme of its own, so a URL that is not ours gives nil here and goes on to the sign-in SDK.
nonisolated enum AppLink: Equatable {
    /// The running walk: the map tab, with its navigation panel.
    case navigation

    /// Declared in `Info.plist` (`CFBundleURLTypes`) next to Google's. A name of its own rather than
    /// the module's: the target is still called LooCation, and the scheme must not change with it.
    static let scheme = "wayloo"

    var url: URL {
        switch self {
        // A literal that parses; the Live Activity's `widgetURL` spells the same string.
        case .navigation: URL(string: "\(Self.scheme)://navigation")!
        }
    }

    /// Any app or web page can open a custom scheme, so the match is exact (scheme and host) and the
    /// only thing a link can do is bring a screen forward.
    init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme else { return nil }
        switch url.host(percentEncoded: false)?.lowercased() {
        case "navigation": self = .navigation
        default: return nil
        }
    }
}

extension Notification.Name {
    /// Posted when a link asks for the running navigation. `MapScreen` closes the sheets over its
    /// panel; the tab switch itself is `DataStore.selectedTab`.
    static let showRunningNavigation = Notification.Name("showRunningNavigation")
}
