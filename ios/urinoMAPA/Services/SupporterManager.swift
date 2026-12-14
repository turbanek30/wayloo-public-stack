import Foundation
import Combine
import SwiftUI
import RevenueCat

/// Owns the Tip Jar state: the RevenueCat "tipjar" offering and the supporter tier derived
/// from the customer's purchases. Tips are non-consumable IAPs and unlock nothing in the app.
@MainActor
final class SupporterManager: ObservableObject {
    static let shared = SupporterManager()

    /// True while a `refresh()` is in flight; the Tip Jar shows its loading state from it.
    @Published private(set) var isFetching: Bool = false
    /// False when the device cannot pay at all (Screen Time restrictions, a managed device), so the
    /// Tip Jar can say so instead of offering prices it cannot honor (design review S15). Read
    /// again whenever the app becomes active: the person may have just changed it in Settings.
    @Published private(set) var canMakePayments = Purchases.canMakePayments()

    @Published var tipJarOffering: Offering?
    @Published var supporterTier: SupporterTier?

    /// RevenueCat offering identifier for the Tip Jar.
    /// Must match the identifier configured in RevenueCat dashboard → Offerings.
    private static let tipJarOfferingId = "tipjar"

    /// Counts overlapping `refresh()` calls (launch, sign-in and the Tip Jar can all start one),
    /// so `isFetching` stays true until the last of them finishes.
    private var refreshesInFlight = 0 {
        didSet { isFetching = refreshesInFlight > 0 }
    }

    /// Single long-lived consumer of `Purchases.customerInfoStream`, created on the first refresh.
    private var customerInfoListener: Task<Void, Never>?

    private init() {}

    /// Highest tip tier among the purchased product identifiers, or nil when there is none.
    static func tier(forPurchased productIdentifiers: Set<String>) -> SupporterTier? {
        for tier in [SupporterTier.champion, .lunch, .coffee] where productIdentifiers.contains(tier.productIdentifier) {
            return tier
        }
        return nil
    }

    private func deriveSupporterTier(_ customerInfo: CustomerInfo) -> SupporterTier? {
        Self.tier(forPurchased: Set(customerInfo.allPurchasedProductIdentifiers))
    }

    /// True when RevenueCat must be logged in as the signed-in user. Without it the customer is
    /// `$RCAnonymousID` and the backend webhook, which credits tips by user id, ignores the tip.
    static func needsLogIn(as userID: String?, currentAppUserID: String) -> Bool {
        guard let userID, !userID.isEmpty else { return false }
        return userID != currentAppUserID
    }

    /// True when `error` is the user dismissing the payment sheet rather than a failure.
    static func isCancellation(_ error: Error) -> Bool {
        if let code = error as? ErrorCode {
            return code == .purchaseCancelledError
        }
        let nsError = error as NSError
        return nsError.domain == ErrorCode.errorDomain && nsError.code == ErrorCode.purchaseCancelledError.rawValue
    }

    /// True when `error` is a request that never reached the server: RevenueCat's own network
    /// errors, or the system's.
    static func isOffline(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == ErrorCode.errorDomain {
            return nsError.code == ErrorCode.networkError.rawValue
                || nsError.code == ErrorCode.offlineConnectionError.rawValue
        }
        guard nsError.domain == NSURLErrorDomain else { return false }
        return [
            NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorTimedOut,
            NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed,
            NSURLErrorDataNotAllowed,
        ].contains(nsError.code)
    }

    /// RevenueCat's own code of `error`, whether it arrives as the enum or bridged to NSError.
    private static func revenueCatCode(of error: Error) -> ErrorCode? {
        if let code = error as? ErrorCode { return code }
        let nsError = error as NSError
        guard nsError.domain == ErrorCode.errorDomain else { return nil }
        return ErrorCode(rawValue: nsError.code)
    }

    /// What went wrong with a purchase or a restore, from RevenueCat's `ErrorCode` (design review
    /// V39). Its `localizedDescription` is a fixed English sentence for developers, so the Tip Jar
    /// says its own words in the person's language and ignores it.
    static func failure(for error: Error) -> TipFailure {
        if isCancellation(error) { return .cancelled }
        switch revenueCatCode(of: error) {
        case .paymentPendingError: return .pending
        case .purchaseNotAllowedError: return .notAllowed
        default: return isOffline(error) ? .offline : .failed
        }
    }

    /// True when `error` says the customer already owns the product, which is a success for a tip
    /// the screen did not know they had (a purchase made on another device and not yet synced).
    static func isAlreadyPurchased(_ error: Error) -> Bool {
        revenueCatCode(of: error) == .productAlreadyPurchasedError
    }

    /// Logs RevenueCat in as `userID` when it is not already. The Keychain restores the session
    /// at launch without telling RevenueCat, so after a reinstall a signed-in user is still anonymous.
    func syncIdentity(userID: String?) async throws {
        guard let userID,
              Self.needsLogIn(as: userID, currentAppUserID: Purchases.shared.appUserID) else { return }
        _ = try await Purchases.shared.logIn(userID)
    }

    /// Keeps `supporterTier` in step with RevenueCat for the whole session: a tip restored on
    /// another device, a refund, a sign-in and a sign-out all change the customer without any
    /// call from here. Started once, on the first `refresh()`, because `Purchases.configure`
    /// must have run before the stream is touched. The stream delivers in order and `logOut`
    /// emits the anonymous customer, so after a sign-out the last value it applies is nil.
    private func startCustomerInfoListener() {
        guard customerInfoListener == nil else { return }
        customerInfoListener = Task {
            for await customerInfo in Purchases.shared.customerInfoStream {
                self.supporterTier = self.deriveSupporterTier(customerInfo)
            }
        }
    }

    /// Fetches the customer's purchases (for the supporter tier) and the Tip Jar offering.
    /// The two requests are independent, so one failing does not discard the other.
    func refresh() async {
        startCustomerInfoListener()
        refreshesInFlight += 1
        defer { refreshesInFlight -= 1 }
        let userAtStart = Purchases.shared.appUserID
        do {
            let customerInfo = try await Purchases.shared.customerInfo()
            // A sign-out (or account switch) while the request was in flight makes this answer
            // belong to the previous user. Applying it would hand that user's tier back after
            // DataStore cleared it; the stream delivers the current customer instead.
            if Purchases.shared.appUserID == userAtStart {
                self.supporterTier = deriveSupporterTier(customerInfo)
            }
        } catch {
            #if DEBUG
            print("[SupporterManager] customerInfo error: \(error.localizedDescription)")
            #endif
        }
        do {
            let offerings = try await Purchases.shared.offerings()
            self.tipJarOffering = offerings.offering(identifier: Self.tipJarOfferingId)
        } catch {
            #if DEBUG
            print("[SupporterManager] offerings error: \(error.localizedDescription)")
            #endif
        }
    }

    /// Reads whether this device can pay. Cheap and synchronous, so it is asked again each time the
    /// Tip Jar appears or the app returns to the foreground.
    func refreshPaymentCapability() {
        canMakePayments = Purchases.canMakePayments()
    }

    /// Restores earlier purchases. Returns true when the customer owns at least one tip tier.
    /// A failure is thrown for the caller to show; classify it with `failure(for:)`.
    func restorePurchases() async throws -> Bool {
        let customerInfo = try await Purchases.shared.restorePurchases()
        self.supporterTier = deriveSupporterTier(customerInfo)
        return self.supporterTier != nil
    }

    /// Purchases a Tip Jar tier (non-consumable IAP) for the signed-in user `userID`. The result
    /// says what happened, so the Tip Jar can show it where the person is looking: bought, or why
    /// not. A cancelled payment sheet is `.notCompleted(.cancelled)` and is not worth a word.
    func purchaseTip(tier: SupporterTier, userID: String?) async -> TipPurchaseResult {
        do {
            try await syncIdentity(userID: userID)
        } catch {
            // Buying now would go to the anonymous customer and the tip would never be credited.
            return .notCompleted(.accountUnverified)
        }
        let pkg = tipJarOffering.flatMap { offering in
            offering.package(identifier: tier.packageIdentifier)
                ?? offering.availablePackages.first(where: { $0.storeProduct.productIdentifier == tier.productIdentifier })
        }
        guard let package = pkg else { return .notCompleted(.unavailable) }
        do {
            let result = try await Purchases.shared.purchase(package: package)
            if result.userCancelled { return .notCompleted(.cancelled) }
            self.supporterTier = deriveSupporterTier(result.customerInfo)
            // Paid but not yet in the customer info: the stream delivers the tier when it is, so
            // there is nothing to report and nothing to retry.
            return (self.supporterTier.map { $0 >= tier } ?? false) ? .purchased : .notCompleted(.cancelled)
        } catch {
            if Self.isAlreadyPurchased(error), let owned = try? await Purchases.shared.customerInfo() {
                self.supporterTier = deriveSupporterTier(owned)
                if let current = self.supporterTier, current >= tier { return .purchased }
            }
            return .notCompleted(Self.failure(for: error))
        }
    }
}

/// How a tip purchase or restore did not complete (design review V39). Only `pending` and
/// `cancelled` are not failures: an Ask to Buy request waits for a parent and may still go through
/// (the customer stream then grants the tier), and a dismissed payment sheet is the person's choice.
enum TipFailure: Equatable {
    /// Deferred by Ask to Buy or Strong Customer Authentication.
    case pending
    case offline
    /// The device may not make purchases (Screen Time, a managed device).
    case notAllowed
    case cancelled
    /// The account could not be logged in to RevenueCat, so a tip would not be credited to it.
    case accountUnverified
    /// The offering or the tier's package is not loaded.
    case unavailable
    case failed

    /// A failure is shown in the error style and gets the error haptic; `pending` and `cancelled`
    /// are not one.
    var isError: Bool { self != .pending && self != .cancelled }

    /// The sentence for the row under the cards, or nil for a dismissed payment sheet. A failed
    /// restore says so in its own words: a "tip" did not fail there.
    func message(restoring: Bool = false) -> String? {
        switch self {
        case .cancelled:
            return nil
        case .pending:
            return String(
                localized: "tipjar.pending",
                defaultValue: "Waiting for approval. Your tip will count once it's approved.")
        case .offline:
            return String(
                localized: "error_offline",
                defaultValue: "No internet connection. Check your signal and try again.")
        case .notAllowed:
            return TipFailure.notAllowedMessage
        case .accountUnverified:
            return String(
                localized: "tipjar.error_account",
                defaultValue: "Couldn't verify your account. Check your connection and try again.")
        case .unavailable:
            return String(
                localized: "tipjar.error_unavailable",
                defaultValue: "Tips aren't available right now. Please try again later.")
        case .failed:
            return restoring
                ? String(localized: "tipjar.restore_failed",
                         defaultValue: "Purchases couldn't be restored. Try again.")
                : String(localized: "tipjar.error_failed", defaultValue: "The tip didn't go through. Try again.")
        }
    }

    /// Also what the cards say when the device cannot pay at all.
    static var notAllowedMessage: String {
        String(
            localized: "tipjar.error_not_allowed",
            defaultValue: "In-app purchases are turned off on this device. Check Screen Time in Settings.")
    }
}

/// What `SupporterManager.purchaseTip` ended with.
enum TipPurchaseResult: Equatable {
    case purchased
    case notCompleted(TipFailure)
}
