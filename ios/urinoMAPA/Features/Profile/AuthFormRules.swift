import Foundation

/// What the e-mail form of `AuthSheetView` requires before its button enables, and how it
/// explains it (design review S31). The terms are not a requirement here: the form says that
/// continuing, by any method, accepts them (design review S36).
enum AuthFormRules {
    /// The Worker's sign-up minimum (`password: z.string().min(6)` in routes/auth.ts). Login has
    /// none, so an older, shorter password must still be able to log in.
    static let minimumPasswordLength = 6

    static func isValid(isSignUp: Bool, email: String, password: String) -> Bool {
        guard isSignUp else { return !email.isEmpty && !password.isEmpty }
        return signUpRequirements(email: email, password: password).allSatisfy(\.isMet)
    }

    static var passwordRule: String {
        String(localized: "auth_password_rule", defaultValue: "At least 6 characters.")
    }

    static var signUpChecklistTitle: String {
        String(localized: "auth_requirements_title", defaultValue: "To create an account:")
    }

    static func signUpRequirements(email: String, password: String) -> [RequirementChecklist.Item] {
        [
            .init(
                label: String(localized: "auth_requirement_email", defaultValue: "Enter your email"),
                isMet: !email.isEmpty),
            .init(
                label: String(localized: "auth_requirement_password", defaultValue: "Choose a password of 6 or more characters"),
                isMet: password.count >= minimumPasswordLength),
        ]
    }
}
