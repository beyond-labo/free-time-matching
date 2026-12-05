import Foundation

/// Read-only projection of the 予定 tab (13.2). Every section is always present; the view says when one is empty.
struct PlansDashboard: Equatable {
    /// Something the user has already answered and that has not ended (7.8, 7.9).
    enum AnsweredItem: Equatable, Identifiable {
        case proposal(SchedulingProposal)
        case invitation(Hosting)

        var id: String {
            switch self {
            case let .proposal(proposal): "proposal-\(proposal.id.uuidString)"
            case let .invitation(invitation): "invitation-\(invitation.id.uuidString)"
            }
        }

        var start: Date {
            switch self {
            case let .proposal(proposal): proposal.start
            case let .invitation(invitation): invitation.candidateRange.start
            }
        }
    }

    enum Section: Equatable {
        case confirmedPlans([SchedulingProposal])
        case openInvitations([Hosting])
        case answered([AnsweredItem])
        case availability([AvailabilitySlot], busyIDs: Set<UUID>)

        var kind: String {
            switch self {
            case .confirmedPlans: "confirmedPlans"
            case .openInvitations: "openInvitations"
            case .answered: "answered"
            case .availability: "availability"
            }
        }
    }

    var sections: [Section]

    static func make(snapshot: AppSnapshot, scheduling: SchedulingSnapshot? = nil, now: Date) -> PlansDashboard {
        let ownOpen = HomeDashboard.openInvitations(snapshot)
        let answeredProposals = (scheduling?.proposals ?? [])
            .filter { $0.status == .pending && $0.myResponse != .pending && $0.end > now }
            .map(AnsweredItem.proposal)
        let answeredInvitations = snapshot.invitations
            .filter { invitation in
                guard !invitation.isHostedByMe, invitation.candidateRange.end > now,
                      let status = invitation.myInvitation?.status else { return false }
                return status == .accepted || status == .declined
            }
            .map(AnsweredItem.invitation)
        let answered = (answeredProposals + answeredInvitations).sorted { $0.start < $1.start }
        let upcoming = snapshot.availability
            .filter { $0.interval.end > now }
            .sorted { $0.interval.start < $1.interval.start }
        let busy = Set(upcoming.filter { slot in ownOpen.contains { $0.candidateRange.overlaps(slot.interval) } }.map(\.id))
        return PlansDashboard(sections: [
            .confirmedPlans(HomeDashboard.confirmedPlans(scheduling, now: now)),
            .openInvitations(ownOpen),
            .answered(answered),
            .availability(upcoming, busyIDs: busy),
        ])
    }
}
