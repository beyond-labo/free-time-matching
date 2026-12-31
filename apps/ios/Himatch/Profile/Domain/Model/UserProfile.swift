import Foundation

struct UserProfile: Equatable, Sendable {
    let userID: String
    var nickname: String
    var icon: ProfileIcon
}

enum ProfileValidationError: LocalizedError, Equatable, Sendable {
    case invalidNickname

    var errorDescription: String? {
        switch self {
        case .invalidNickname:
            "表示名は1〜20文字で入力してください。"
        }
    }
}

enum ProfilePolicy {
    static func validatedNickname(_ value: String) throws -> String {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...20).contains(normalized.count) else {
            throw ProfileValidationError.invalidNickname
        }
        return normalized
    }
}
