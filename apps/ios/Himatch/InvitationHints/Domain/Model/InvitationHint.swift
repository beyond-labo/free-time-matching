import Foundation

/// A time when the user's and one friend's free time overlap. Only the overlap is known, never the
/// friend's other free time (invitation-hints 3.1–3.3).
struct InvitationHint: Equatable, Sendable, Identifiable {
    let friendID: UUID
    let nickname: String
    let iconKey: String
    let range: TimeIntervalRange

    var id: UUID { friendID }
}

/// The hints the backend returned for the signed-in user. `acknowledged == false` means the user has not
/// yet confirmed the new meaning of free time, and the backend returns no hints (6.3, 6.5).
struct HintSnapshot: Equatable, Sendable {
    let acknowledged: Bool
    let hints: [InvitationHint]
}

enum InvitationHintFailure: Error, Equatable, Sendable {
    case unauthorized
    case unavailable
}
