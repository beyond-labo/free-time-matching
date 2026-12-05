import Foundation

/// Read-only projection of Home: which sections appear, in which order, and the notice count (2.1, 2.6).
/// Automatic proposals are the main path, so unanswered proposals lead 「やること」; inviting by hand is the invite card.
/// Built only from the user's own state; it never carries delivery counts, unanswered friends, declines
/// or the friend's permission (3.6).
struct HomeDashboard: Equatable {
    /// A step of the automatic-proposal preparation that is not done yet (3.4).
    enum PrepareItem: Equatable {
        case registerAvailability
        case enableProposals
        case permitFriends
    }

    /// One row of 「やること」: something only the user can move forward (2.2).
    enum TodoItem: Equatable, Identifiable {
        case proposal(SchedulingProposal)
        case friendRequest(FriendRequest)
        case answer(Hosting)
        case prepare(PrepareItem)

        var id: String {
            switch self {
            case let .proposal(proposal): "proposal-\(proposal.id.uuidString)"
            case let .friendRequest(request): "request-\(request.id.uuidString)"
            case let .answer(invitation): "answer-\(invitation.id.uuidString)"
            case let .prepare(item): "prepare-\(item)"
            }
        }
    }

    enum Section: Equatable {
        case todo([TodoItem])
        case confirmedPlans([SchedulingProposal])
        case invite(candidates: [TimeCandidate])
        case connectFriends(codeShared: Bool)
        case openInvitations([Hosting])

        var kind: String {
            switch self {
            case .todo: "todo"
            case .confirmedPlans: "confirmedPlans"
            case .invite: "invite"
            case .connectFriends: "connectFriends"
            case .openInvitations: "openInvitations"
            }
        }
    }

    /// Home shows only the nearest decided plans; the 予定 tab lists all of them (8.6).
    static let confirmedPlanLimit = 3

    var sections: [Section]
    var noticeCount: Int

    static func make(
        snapshot: AppSnapshot, scheduling: SchedulingSnapshot? = nil, record: FirstMatchRecord, now: Date, calendar: Calendar
    ) -> HomeDashboard {
        var sections: [Section] = []
        let proposals = proposalsToAnswer(scheduling, now: now)
        let incoming = snapshot.requests.filter { $0.direction == .incoming }
        // Answered or closed invitations live in the 予定 tab (7.8).
        let toAnswer = snapshot.invitations
            .filter { !$0.isHostedByMe && needsAnswer($0, now: now) }
            .sorted { $0.candidateRange.start < $1.candidateRange.start }
        let prepare = snapshot.friends.isEmpty ? [] : prepareItems(snapshot: snapshot, scheduling: scheduling, now: now)
        let todo = proposals.map(TodoItem.proposal) + incoming.map(TodoItem.friendRequest)
            + toAnswer.map(TodoItem.answer) + prepare.map(TodoItem.prepare)
        if !todo.isEmpty { sections.append(.todo(todo)) }

        let confirmed = confirmedPlans(scheduling, now: now)
        if !confirmed.isEmpty { sections.append(.confirmedPlans(Array(confirmed.prefix(confirmedPlanLimit)))) }

        let ownOpen = openInvitations(snapshot)
        if snapshot.friends.isEmpty {
            sections.append(.connectFriends(codeShared: record.inviteCodeShared))
        } else {
            sections.append(.invite(candidates: TimeCandidatePolicy.candidates(
                now: now, calendar: calendar,
                availability: snapshot.availability,
                activeHostingRanges: ownOpen.map(\.candidateRange)
            )))
        }
        if !ownOpen.isEmpty { sections.append(.openInvitations(ownOpen)) }

        let unread = ParticipationNoticeDetector.newNotices(hostings: snapshot.hostings, seenKeys: record.seenParticipationKeys).count
        return HomeDashboard(sections: sections, noticeCount: incoming.count + proposals.count + toAnswer.count + unread)
    }

    /// Pending proposals the user has not answered yet and that have not started, nearest first.
    static func proposalsToAnswer(_ scheduling: SchedulingSnapshot?, now: Date) -> [SchedulingProposal] {
        (scheduling?.proposals ?? [])
            .filter { $0.status == .pending && $0.myResponse == .pending && $0.start > now }
            .sorted { $0.start < $1.start }
    }

    /// Upcoming plans decided from proposals, nearest first.
    static func confirmedPlans(_ scheduling: SchedulingSnapshot?, now: Date) -> [SchedulingProposal] {
        (scheduling?.proposals ?? [])
            .filter { $0.status == .confirmed && $0.end > now }
            .sorted { $0.start < $1.start }
    }

    /// The unfinished preparation steps. Until the proposal state is loaded, the setting and the permission
    /// are not offered, so 「オンにする」 is never shown for a state that may already be on (3.4).
    static func prepareItems(snapshot: AppSnapshot, scheduling: SchedulingSnapshot?, now: Date) -> [PrepareItem] {
        let readiness = FirstMatchProgress.readiness(snapshot: snapshot, scheduling: scheduling, now: now)
        var items: [PrepareItem] = []
        if !readiness.hasAvailability { items.append(.registerAvailability) }
        guard scheduling != nil else { return items }
        if !readiness.proposalsEnabled { items.append(.enableProposals) }
        if !readiness.hasPermittedFriend { items.append(.permitFriends) }
        return items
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
