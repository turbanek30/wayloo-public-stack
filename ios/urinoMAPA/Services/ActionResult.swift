import Foundation

/// How an action the person started ended (design review V29, V33): done, or the sentence to show
/// where they are looking. A failure is not put in `DataStore.errorAlert`: that alert belongs to
/// the root view, which lies under every sheet and says nothing at all for an offline phone.
enum ActionResult: Equatable {
    case done
    case failed(String)

    var isDone: Bool { self == .done }

    /// The sentence of a failure, for `.errorAlert(title:message:)`.
    var failureMessage: String? {
        if case .failed(let message) = self { message } else { nil }
    }
}

/// What sending a review came to (design review P6). The card shows a published review at once,
/// without waiting for a reload, so the store hands it back.
enum ReviewOutcome: Equatable {
    /// Stored and visible: the review as the card lists it.
    case published(ReviewDTO)
    /// Stored hidden, because moderation had no verdict (`pending_review`). It is not listed until
    /// an admin approves it, and the card says so.
    case pendingReview
    /// Nothing was sent. The sheet shows the sentence and keeps what was typed.
    case failed(String)

    var isDone: Bool {
        if case .failed = self { false } else { true }
    }

    var failureMessage: String? {
        if case .failed(let message) = self { message } else { nil }
    }
}

/// What an alert says (design review S39): a title that names what failed or happened, so no alert
/// is just "Error", and the sentence under it. The store keeps two for the root view, which only
/// shows what no screen of its own can: a sign-in that failed on the guest screen, a session that
/// ended, an account created.
struct AlertText: Equatable {
    let title: String
    let message: String
}

/// How the person signed in on this device (design review S53). The Worker's user record does not
/// say (`app_metadata` comes back empty), so the app remembers it with the session. A session made
/// before the app did has none, and Settings leaves the row out rather than guess.
enum SignInMethod: String {
    case email
    case apple
    case google

    /// What Settings shows. Apple and Google are names, so they stay as they are in every language.
    var label: String {
        switch self {
        case .email: String(localized: "auth_email", defaultValue: "Email")
        case .apple: "Apple"
        case .google: "Google"
        }
    }
}
