import ActivityKit
import Foundation

// Plain data shared with the widget extension. `nonisolated` because the app target
// defaults to MainActor isolation, and ActivityKit uses these conformances off the
// main actor (activity.update / activity.end). Keep this file byte-identical in both
// targets.
nonisolated struct NavigationActivityAttributes: ActivityAttributes {
    public nonisolated struct ContentState: Codable, Hashable {
        var distanceMeters: Double
        var currentInstruction: String
        var maneuverSymbolName: String
        var hasArrived: Bool
    }

    let destinationName: String
    let destinationAddress: String
    let destinationEmoji: String
    let initialDistanceMeters: Double
}
