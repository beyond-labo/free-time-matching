import Foundation

/// Read-only projection of Home: which sections appear, in which order, and the notice count (2.1, 2.6).
/// Built only from the user's own snapshot; it never carries delivery counts, unanswered friends or declines (3.5).
/// Automatic proposals have no section here; unanswered ones only add to the notice count (2.6, 2.9).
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
        case connectFriends(codeShared: Bool)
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

    var sections: [Section]
    var noticeCount: Int

    static func make(
        snapshot: AppSnapshot, scheduling: SchedulingSnapshot? = nil, hints: HintSnapshot? = nil, selectedFriendIDs: [UUID] = [],
        record: FirstMatchRecord, now: Date, calendar: Calendar
    ) -> HomeDashboard {
        var sections: [Section] = []
        let incoming = snapshot.requests.filter { $0.direction == .incoming }
        // Answered or closed invitations live in the 予定 tab (7.8).
        let toAnswer = snapshot.invitations
            .filter { !$0.isHostedByMe && needsAnswer($0, now: now) }
            .sorted { $0.candidateRange.start < $1.candidateRange.start }
        let todo = incoming.map(TodoItem.friendRequest) + toAnswer.map(TodoItem.answer)
        if !todo.isEmpty { sections.append(.todo(todo)) }

        let ownOpen = openInvitations(snapshot)
        if snapshot.friends.isEmpty {
            sections.append(.connectFriends(codeShared: record.inviteCodeShared))
        } else {
            // Hints only show here and never add to the notice count (invitation-hints 4.1, 4.5).
            sections.append(.invite(
                matchHints: InvitationHintPolicy.homeHints(hints, friends: snapshot.friends, now: now),
                candidates: inviteCandidates(snapshot, hints: hints, selectedFriendIDs: selectedFriendIDs, now: now, calendar: calendar)
            ))
        }
        if !ownOpen.isEmpty { sections.append(.openInvitations(ownOpen)) }

        let unread = ParticipationNoticeDetector.newNotices(hostings: snapshot.hostings, seenKeys: record.seenParticipationKeys).count
        let proposals = proposalsToAnswer(scheduling, now: now).count
        return HomeDashboard(sections: sections, noticeCount: incoming.count + proposals + toAnswer.count + unread)
    }

    /// 「いつ？」: the chosen friends' hints first, then the fixed candidates (invitation-hints 4.3).
    static func inviteCandidates(
        _ snapshot: AppSnapshot, hints: HintSnapshot?, selectedFriendIDs: [UUID], now: Date, calendar: Calendar
    ) -> [TimeCandidate] {
        TimeCandidatePolicy.candidates(
            now: now, calendar: calendar,
            availability: snapshot.availability,
            activeHostingRanges: openInvitations(snapshot).map(\.candidateRange),
            hints: InvitationHintPolicy.timeCandidates(hints, selectedFriendIDs: selectedFriendIDs, now: now, calendar: calendar)
        )
    }

    /// Pending proposals the user has not answered yet and that have not started. They are answered in お知らせ.
    static func proposalsToAnswer(_ scheduling: SchedulingSnapshot?, now: Date) -> [SchedulingProposal] {
        (scheduling?.proposals ?? [])
            .filter { $0.status == .pending && $0.myResponse == .pending && $0.start > now }
            .sorted { $0.start < $1.start }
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
