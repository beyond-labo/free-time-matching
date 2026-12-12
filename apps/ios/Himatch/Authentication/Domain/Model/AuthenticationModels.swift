import Foundation

struct AppleAuthorizationCredential: Equatable, Sendable {
    let identityToken: String
    let authorizationCode: String
    let rawNonce: String
}

struct AuthenticationSession: Equatable, Sendable {
    let userID: String
    let accessToken: String
}

#if DEBUG
/// A STG test user for the DEBUG sign-in screen. Never printed with its password.
struct TestAccount: Equatable, Identifiable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    let id: String
    let label: String
    let email: String
    let password: String

    init(label: String, email: String, password: String) {
        self.id = email
        self.label = label
        self.email = email
        self.password = password
    }

    /// The part of the email before "@", short enough for one line on the sign-in screen.
    var shortName: String { email.split(separator: "@", maxSplits: 1).first.map(String.init) ?? email }

    var description: String { "\(label) (\(email))" }
    var debugDescription: String { description }
}
#endif

enum AuthenticationStateChange: Equatable, Sendable {
    case authenticated(AuthenticationSession)
    case signedOut
}

enum AuthenticationFailure: LocalizedError, Equatable, Sendable {
    case cancelled
    case invalidAppleCredential
    case configuration(String)
    case unavailable(String)
#if DEBUG
    case invalidTestAccount
#endif

    var errorDescription: String? {
        switch self {
        case .cancelled:
            "Appleでサインインをキャンセルしました。"
        case .invalidAppleCredential:
            "Appleの認証情報を確認できませんでした。もう一度お試しください。"
        case let .configuration(message), let .unavailable(message):
            message
#if DEBUG
        case .invalidTestAccount:
            "テストユーザーでサインインできませんでした。STG の設定と資格情報を確認してください。"
#endif
        }
    }
}
