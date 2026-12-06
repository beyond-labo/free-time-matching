import Foundation

/// The reasons backend-safety accepts. The labels group the fixed reasons people pick from (Requirement 1.2).
enum SafetyReportReason: String, CaseIterable, Equatable, Sendable {
    case spam
    case harassment
    case other

    var title: String {
        switch self {
        case .spam: "迷惑な申請・お誘い"
        case .harassment: "嫌がらせ"
        case .other: "表示名・なりすまし・その他"
        }
    }
}

/// Who is reported, and the invitation when the report was opened from one (Requirement 1.1).
struct ReportTarget: Equatable, Sendable {
    var userID: UUID
    var name: String
    var hostingID: UUID?
}

enum SafetyCommand: Equatable, Sendable {
    case block(userID: UUID, name: String)
    case unblock(userID: UUID, name: String)
    case report(ReportTarget, SafetyReportReason)

    var userID: UUID {
        switch self {
        case let .block(id, _), let .unblock(id, _): id
        case let .report(target, _): target.userID
        }
    }

    var name: String {
        switch self {
        case let .block(_, name), let .unblock(_, name): name
        case let .report(target, _): target.name
        }
    }
}

/// Only what the blocker needs to recognise the person; never when the block was made.
struct BlockedPerson: Equatable, Identifiable, Sendable {
    var id: UUID
    var nickname: String
    var iconKey: String
}

enum SafetyFailure: Error, Equatable, Sendable {
    case unauthorized
    case deletionInProgress
    /// Self, no contact, an unknown person or nothing to unblock: the server refuses alike.
    case unavailable
    /// The same operation ID was already used with different content.
    case conflict
    /// No answer or an unknown answer: the operation may have been applied, so it is retried with the same ID.
    case ambiguous
}

enum AccountDeletionStatus: Equatable, Sendable {
    case idle
    case accepted(reference: String)
    case processing(reference: String)
    case completed
    case actionRequired(reference: String, message: String)
}
