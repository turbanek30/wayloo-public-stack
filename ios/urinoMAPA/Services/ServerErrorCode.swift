import Foundation

/// The reason a Worker error response carries in its `code` field, next to the English sentence in
/// `error` (`backend/src/types.ts › ErrorCode`, design review V38). The app words each of them
/// itself (`DataStore.explain`), so a Worker that rewords a sentence changes nothing a person
/// reads, and the text is in their language. The raw values are the Worker's strings and shipped
/// builds depend on them: add cases, never rename one.
enum ServerErrorCode: String {
    case userExists = "USER_EXISTS"
    case invalidCredentials = "INVALID_CREDENTIALS"
    case rateLimited = "RATE_LIMITED"
    case moderationRejected = "MODERATION_REJECTED"
    case validation = "VALIDATION"
    case notFound = "NOT_FOUND"
    case forbidden = "FORBIDDEN"
    case unauthorized = "UNAUTHORIZED"
    case oauthFailed = "OAUTH_FAILED"
    case accountConflict = "ACCOUNT_CONFLICT"
    case emailNotVerified = "EMAIL_NOT_VERIFIED"
    case unavailable = "UNAVAILABLE"
    case `internal` = "INTERNAL"

    /// What a Worker from before the field meant by its English sentence: the answers this app
    /// has always told apart. Anything else has no code, and the caller says what the action
    /// itself failed to do.
    init?(legacySentence: String) {
        let sentence = legacySentence.lowercased()
        if sentence.contains("user already exists") {
            self = .userExists
        } else if sentence.contains("invalid login credentials") {
            self = .invalidCredentials
        } else if sentence.contains("too many requests") {
            self = .rateLimited
        } else if sentence.contains("moderation") {
            // "(MODERATION_FAILED)" on a toilet or an edit, "rejected by moderation" on a review or a name.
            self = .moderationRejected
        } else if sentence.contains("unauthorized") || sentence.contains("token revoked") {
            self = .unauthorized
        } else {
            return nil
        }
    }
}
