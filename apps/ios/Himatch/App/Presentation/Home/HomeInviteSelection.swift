import Foundation

/// Friends and time chosen on Home's invite card (4.1, 4.2, 4.5, 4.6). Screen state only; never saved.
struct HomeInviteSelection: Equatable, Sendable {
    typealias Time = HomeInviteTime

    enum MissingItem: Equatable, Sendable {
        case friends
        case time

        var message: String {
            switch self {
            case .friends: "誘う友達を選んでください"
            case .time: "いつにするか選んでください"
            }
        }
    }

    /// Keeps the order the friends were picked in.
    var friendIDs: [UUID] = []
    var time: Time?

    var missingItem: MissingItem? {
        if friendIDs.isEmpty { return .friends }
        if time == nil { return .time }
        return nil
    }

    var invitationStart: InvitationStart? {
        guard missingItem == nil, let time else { return nil }
        return .home(friendIDs: friendIDs, time: time)
    }

    mutating func toggle(_ friendID: UUID) {
        if let index = friendIDs.firstIndex(of: friendID) { friendIDs.remove(at: index) } else { friendIDs.append(friendID) }
        // 「いつ？」 only shows while a friend is chosen (4.2).
        if friendIDs.isEmpty { time = nil }
    }

    /// A hint picks that friend alone and its time; both can still be changed (invitation-hints 4.2).
    mutating func selectHint(friendID: UUID, candidate: TimeCandidate) {
        friendIDs = [friendID]
        time = .candidate(candidate)
    }

    /// Drops friends that were removed or blocked, and a candidate that is no longer offered.
    mutating func reconcile(friends: [FriendProfile], candidates: [TimeCandidate]) {
        let known = Set(friends.map(\.id))
        friendIDs.removeAll { !known.contains($0) }
        if friendIDs.isEmpty { time = nil }
        // Candidates are rebuilt on every render, so match by kind and range rather than by value.
        if case let .candidate(chosen) = time {
            time = candidates.first { HomeInviteSelection.isSame($0, chosen) }.map(Time.candidate)
        }
    }

    func isSelected(_ candidate: TimeCandidate) -> Bool {
        if case let .candidate(chosen) = time { return Self.isSame(candidate, chosen) }
        return false
    }

    static func isSame(_ lhs: TimeCandidate, _ rhs: TimeCandidate) -> Bool {
        lhs.id == rhs.id && lhs.range.start == rhs.range.start && lhs.range.end == rhs.range.end
    }
}
