import Foundation

/// The APNs environment registered with the backend, read from the app's entitlement.
enum PushEnvironment {
    static func apiValue(_ entitlement: String?) throws(NotificationFailure) -> String {
        switch entitlement {
        case "development": "sandbox"
        case "production": "production"
        default: throw .rejected
        }
    }
}

/// A delivered notification the user opened. `kind` names a backend notification kind such as
/// `hosting_invitation`; `recipientID` is the account the notification was sent to.
struct OpenedNotification: Equatable, Sendable {
    let kind: String
    let recipientID: String

    init(kind: String, recipientID: String) {
        self.kind = kind
        self.recipientID = recipientID
    }

    /// Reads the custom keys of the APNs payload. Anything else in the payload is ignored.
    init?(userInfo: [AnyHashable: Any]) {
        guard let kind = userInfo["kind"] as? String, !kind.isEmpty,
              let recipientID = userInfo["recipientId"] as? String, UUID(uuidString: recipientID) != nil else { return nil }
        self.init(kind: kind, recipientID: recipientID)
    }

    func isAddressed(to userID: String) -> Bool {
        guard let recipient = UUID(uuidString: recipientID), let user = UUID(uuidString: userID) else {
            return recipientID == userID
        }
        return recipient == user
    }
}

/// The app's own setting combined with the system permission. They are kept apart so a failed
/// registration is never shown as a system refusal (Requirement 6.7).
enum NotificationSettingStatus: Equatable, Sendable {
    case off
    case on
    case deniedBySystem
}

enum PushAuthorization: Equatable, Sendable {
    case notDetermined
    case allowed
    case denied
}

enum NotificationFailure: Error, LocalizedError, Equatable, Sendable {
    case unauthorized
    case unavailable
    case rejected

    var errorDescription: String? {
        switch self {
        case .unauthorized: "サインインし直してください。"
        case .unavailable: "通知の設定を保存できませんでした。"
        case .rejected: "この端末では通知を設定できません。"
        }
    }
}
