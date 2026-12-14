import Foundation

/// Tip Jar supporter tier. Raw values match the backend `supporters.tier` column
/// (CHECK constraint: 'coffee' | 'lunch' | 'champion').
enum SupporterTier: String, CaseIterable, Hashable, Codable {
    case coffee
    case lunch
    case champion

    /// App Store Connect product identifier (Non-Consumable IAP).
    var productIdentifier: String {
        switch self {
        case .coffee:   return "com.loocation.tipjar.coffee"
        case .lunch:    return "com.loocation.tipjar.lunch"
        case .champion: return "com.loocation.tipjar.champion"
        }
    }

    /// Package identifier inside the RevenueCat offering. Must match the package
    /// identifier configured in the RevenueCat dashboard for the tip jar offering.
    var packageIdentifier: String { rawValue }
}

extension SupporterTier: Comparable {
    private var sortOrder: Int {
        switch self {
        case .coffee:   return 0
        case .lunch:    return 1
        case .champion: return 2
        }
    }

    static func < (lhs: SupporterTier, rhs: SupporterTier) -> Bool {
        lhs.sortOrder < rhs.sortOrder
    }
}
