import Foundation

/// Decides which hints Home and the time candidates show (invitation-hints 4.1, 4.3).
enum InvitationHintPolicy {
    static let homeLimit = 3
    static let timeCandidateLimit = 2

    /// Hints for approved friends only, earliest first, at most three. Hints that have ended are dropped.
    static func homeHints(_ snapshot: HintSnapshot?, friends: [FriendProfile], now: Date) -> [InvitationHint] {
        let known = Set(friends.map(\.id))
        return Array(current(snapshot, now: now).filter { known.contains($0.friendID) }.prefix(homeLimit))
    }

    static let candidateMaximum: TimeInterval = 24 * 60 * 60

    /// The friend's free time that has not ended, earliest first (10.6, 10.7).
    static func friendTimes(_ snapshot: HintSnapshot?, friendID: UUID, now: Date) -> [TimeIntervalRange] {
        (snapshot?.friendTimes[friendID] ?? []).filter { $0.end > now }.sorted { $0.start < $1.start }
    }

    /// One friend's free time as an invitation time. nil when less than an hour is left (10.8).
    static func candidate(friend: FriendProfile, range: TimeIntervalRange, now: Date, calendar: Calendar) -> TimeCandidate? {
        TimeCandidatePolicy.clamp(range, now: now, calendar: calendar).map {
            TimeCandidate(
                kind: .friendAvailability(friendID: friend.id, nickname: friend.displayName),
                range: TimeIntervalRange(start: $0.start, end: min($0.end, $0.start.addingTimeInterval(candidateMaximum)))
            )
        }
    }

    /// The first free time of each chosen friend who has no hint, earliest first (10.9).
    static func friendCandidates(
        _ snapshot: HintSnapshot?, friends: [FriendProfile], selectedFriendIDs: [UUID], now: Date, calendar: Calendar
    ) -> [TimeCandidate] {
        let hinted = Set(current(snapshot, now: now).map(\.friendID))
        return friends
            .filter { selectedFriendIDs.contains($0.id) && !hinted.contains($0.id) }
            .compactMap { friend in
                friendTimes(snapshot, friendID: friend.id, now: now)
                    .lazy.compactMap { candidate(friend: friend, range: $0, now: now, calendar: calendar) }.first
            }
            .sorted { $0.range.start < $1.range.start }
    }

    /// The chosen friends' hints as time candidates, earliest first, at most two. They go before the
    /// fixed candidates, which stay (4.3).
    static func timeCandidates(
        _ snapshot: HintSnapshot?, selectedFriendIDs: [UUID], now: Date, calendar: Calendar
    ) -> [TimeCandidate] {
        let chosen = Set(selectedFriendIDs)
        let candidates = current(snapshot, now: now)
            .filter { chosen.contains($0.friendID) }
            .compactMap { hint -> TimeCandidate? in
                TimeCandidatePolicy.clamp(hint.range, now: now, calendar: calendar).map {
                    TimeCandidate(kind: .hint(friendID: hint.friendID, nickname: hint.nickname), range: $0)
                }
            }
        return Array(candidates.prefix(timeCandidateLimit))
    }

    private static func current(_ snapshot: HintSnapshot?, now: Date) -> [InvitationHint] {
        (snapshot?.hints ?? [])
            .filter { $0.range.end > now }
            .sorted { ($0.range.start, $0.friendID.uuidString) < ($1.range.start, $1.friendID.uuidString) }
    }
}
