import Foundation

/// The moment an account without friends gets its first one (16.1). Screen state only; never saved.
struct FirstFriendMoment: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case waitingForHints
        case ready
        /// Waits a moment so it does not collide with a sheet that is closing.
        case scheduled
        case presented
    }

    /// What the sheet offers next. It never says whether the friend registered free time (3.5).
    enum Offer: Equatable, Sendable {
        /// Both are free: the one thing that needed a question before (16.2).
        case overlap(TimeIntervalRange)
        case friendTimes([TimeIntervalRange])
        case register
        case chooseTime
    }

    static let friendTimeLimit = 3

    let friendID: UUID
    /// Hints up to this revision were asked for before the friendship.
    let hintRevision: Int
    var phase = Phase.waitingForHints

    static func offer(
        friend: FriendProfile, hints: HintSnapshot?, availability: [AvailabilitySlot], availabilityKnown: Bool,
        now: Date, calendar: Calendar
    ) -> Offer {
        func canInvite(_ range: TimeIntervalRange) -> Bool {
            InvitationHintPolicy.candidate(friend: friend, range: range, now: now, calendar: calendar) != nil
        }
        if let hint = hints?.hints.first(where: { $0.friendID == friend.id }), canInvite(hint.range) {
            return .overlap(hint.range)
        }
        let times = InvitationHintPolicy.friendTimes(hints, friendID: friend.id, now: now).filter(canInvite)
        if !times.isEmpty { return .friendTimes(Array(times.prefix(friendTimeLimit))) }
        if availabilityKnown, !availability.contains(where: { $0.interval.end > now }) { return .register }
        return .chooseTime
    }
}
