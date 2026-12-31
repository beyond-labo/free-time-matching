import Foundation

/// A time when the user's and one friend's free time overlap.
struct InvitationHint: Equatable, Sendable, Identifiable {
    let friendID: UUID
    let nickname: String
    let iconKey: String
    let range: TimeIntervalRange

    var id: UUID { friendID }
}

/// The hints and friends' free time the backend returned for the signed-in user. `acknowledged == false`
/// means the user has not yet confirmed that friends see their free time; until then neither side sees
/// the other's (invitation-hints 10.3).
struct HintSnapshot: Equatable, Sendable {
    let acknowledged: Bool
    let hints: [InvitationHint]
    /// Each friend's free time in the next 14 days, earliest first. A friend without any is absent,
    /// and so is one who has not confirmed: the two are never told apart (10.5).
    var friendTimes: [UUID: [TimeIntervalRange]] = [:]
}

enum InvitationHintFailure: Error, Equatable, Sendable {
    case unauthorized
    case unavailable
}
