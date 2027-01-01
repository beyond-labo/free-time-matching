import Foundation

/// Read-only projection of Home: which sections appear, in which order, and the notice count (2.1, 2.6).
/// Built only from the user's own snapshot; it never carries delivery counts, unanswered friends or declines (3.5).
struct HomeDashboard: Equatable {
    /// One row of 「やること」: something only the user can move forward (2.2).
    enum TodoItem: Equatable, Identifiable {
        case friendRequest(FriendRequest)
        case answer(Hosting)

        var id: String {
            switch self {
            case let .friendRequest(request): "request-\(request.id.uuidString)"
            case let .answer(invitation): "answer-\(invitation.id.uuidString)"
            }
        }
    }

    enum Section: Equatable {
        case todo([TodoItem])
        case invite(matchHints: [InvitationHint], candidates: [TimeCandidate])
        /// `requested`: whose approval the user is waiting for (3.6).
        case connectFriends(codeShared: Bool, requested: [FriendProfile] = [])
        case openInvitations([Hosting])

        var kind: String {
            switch self {
            case .todo: "todo"
            case .invite: "invite"
            case .connectFriends: "connectFriends"
            case .openInvitations: "openInvitations"
            }
        }
    }

    /// What stands where 「合いそう」 would be while there is no hint (4.10, 4.11).
    /// It speaks only of the user's own free time, never of whether friends registered theirs (3.5).
    enum AvailabilityCue: Equatable {
        case register
        case noMatchYet
        /// Waiting for the first friend: registering now pays off as soon as they connect (3.7).
        case registerWhileWaiting
        case readyWhileWaiting
    }

    var sections: [Section]
    var noticeCount: Int
    var availabilityCue: AvailabilityCue?

    static func make(
        snapshot: AppSnapshot, hints: HintSnapshot? = nil, selectedFriendIDs: [UUID] = [],
        availabilityKnown: Bool = true, record: FirstMatchRecord, now: Date, calendar: Calendar
    ) -> HomeDashboard {
        var sections: [Section] = []
        let incoming = snapshot.requests.filter { $0.direction == .incoming }
        let outgoing = snapshot.requests.filter { $0.direction == .outgoing }
        // Answered or closed invitations live in the 予定 tab (7.8).
        let toAnswer = snapshot.invitations
            .filter { !$0.isHostedByMe && needsAnswer($0, now: now) }
            .sorted { $0.candidateRange.start < $1.candidateRange.start }
        let todo = incoming.map(TodoItem.friendRequest) + toAnswer.map(TodoItem.answer)
        if !todo.isEmpty { sections.append(.todo(todo)) }

        let ownOpen = openInvitations(snapshot)
        if snapshot.friends.isEmpty {
            // An arrived request already stands in 「やること」, so there is nothing left to wait for (3.2).
            sections.append(.connectFriends(
                codeShared: record.inviteCodeShared && incoming.isEmpty,
                requested: outgoing.map(\.person)
            ))
        } else {
            // Hints only show here and never add to the notice count (invitation-hints 4.1, 4.5).
            sections.append(.invite(
                matchHints: InvitationHintPolicy.homeHints(hints, friends: snapshot.friends, now: now),
                candidates: inviteCandidates(snapshot, hints: hints, selectedFriendIDs: selectedFriendIDs, now: now, calendar: calendar)
            ))
        }
        if !ownOpen.isEmpty { sections.append(.openInvitations(ownOpen)) }

        let unread = ParticipationNoticeDetector.newNotices(hostings: snapshot.hostings, seenKeys: record.seenParticipationKeys).count
        return HomeDashboard(
            sections: sections, noticeCount: incoming.count + toAnswer.count + unread,
            availabilityCue: availabilityKnown
                ? availabilityCue(
                    snapshot, hints: hints,
                    isWaiting: !outgoing.isEmpty || (record.inviteCodeShared && incoming.isEmpty), now: now
                )
                : nil
        )
    }

    /// `hints` is nil until they load and after a failure; only an empty answer means "no match yet".
    private static func availabilityCue(
        _ snapshot: AppSnapshot, hints: HintSnapshot?, isWaiting: Bool, now: Date
    ) -> AvailabilityCue? {
        let hasUpcoming = snapshot.freeAvailability.contains { $0.interval.end > now }
        guard !snapshot.friends.isEmpty else {
            guard isWaiting else { return nil }
            return hasUpcoming ? .readyWhileWaiting : .registerWhileWaiting
        }
        guard InvitationHintPolicy.homeHints(hints, friends: snapshot.friends, now: now).isEmpty else { return nil }
        guard hasUpcoming else { return .register }
        return hints != nil ? .noMatchYet : nil
    }

    /// 「いつ？」: the chosen friends' hints and free time first, then the fixed candidates (invitation-hints 4.3, 10.9).
    static func inviteCandidates(
        _ snapshot: AppSnapshot, hints: HintSnapshot?, selectedFriendIDs: [UUID], now: Date, calendar: Calendar
    ) -> [TimeCandidate] {
        TimeCandidatePolicy.candidates(
            now: now, calendar: calendar,
            availability: snapshot.freeAvailability,
            activeHostingRanges: openInvitations(snapshot).map(\.candidateRange),
            hints: Array((
                InvitationHintPolicy.timeCandidates(hints, selectedFriendIDs: selectedFriendIDs, now: now, calendar: calendar)
                    + InvitationHintPolicy.friendCandidates(
                        hints, friends: snapshot.friends, selectedFriendIDs: selectedFriendIDs, now: now, calendar: calendar
                    )
            ).prefix(InvitationHintPolicy.timeCandidateLimit))
        )
    }

    /// The user's own recruiting invitations, nearest first (2.5).
    static func openInvitations(_ snapshot: AppSnapshot) -> [Hosting] {
        snapshot.hostings
            .filter { $0.isHostedByMe && $0.status == .recruiting }
            .sorted { $0.candidateRange.start < $1.candidateRange.start }
    }

    static func needsAnswer(_ invitation: Hosting, now: Date) -> Bool {
        invitation.status == .recruiting && now < invitation.answerDeadline
            && (invitation.myInvitation?.status ?? .pending) == .pending
    }
}
