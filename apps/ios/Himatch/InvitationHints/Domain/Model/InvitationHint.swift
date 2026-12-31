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
/// means the user has not yet read the notice that friends see their free time. It hides nothing: free
/// time is visible to friends from the start (invitation-hints 10.3).
struct HintSnapshot: Equatable, Sendable {
    let acknowledged: Bool
    let hints: [InvitationHint]
    /// Each friend's free time in the next 14 days, earliest first. A friend without any is absent,
    /// and so is one who turned it off: the two are never told apart (10.5).
    var friendTimes: [UUID: [TimeIntervalRange]] = [:]
    /// Whether friends see the user's own free time (10.4).
    var visibleToFriends = true
}

enum InvitationHintFailure: Error, Equatable, Sendable {
    case unauthorized
    case unavailable
}
