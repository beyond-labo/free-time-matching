import Foundation

/// Read-only projection of the 予定 tab (2.3, 7.8, 12.2). Every section is always present; the view says when one is empty.
struct PlansDashboard: Equatable {
    enum Section: Equatable {
        case openInvitations([Hosting])
        case answeredInvitations([Hosting])
        case availability([AvailabilitySlot], busyIDs: Set<UUID>)

        var kind: String {
            switch self {
            case .openInvitations: "openInvitations"
            case .answeredInvitations: "answeredInvitations"
            case .availability: "availability"
            }
        }
    }

    var sections: [Section]

    static func make(snapshot: AppSnapshot, now: Date) -> PlansDashboard {
        let ownOpen = HomeDashboard.openInvitations(snapshot)
        let answered = snapshot.invitations
            .filter { invitation in
                guard !invitation.isHostedByMe, invitation.candidateRange.end > now,
                      let status = invitation.myInvitation?.status else { return false }
                return status == .accepted || status == .declined
            }
            .sorted { $0.candidateRange.start < $1.candidateRange.start }
        // Time with a 参加OK stands in the sections above, not here (invitation-hints 11.3).
        let upcoming = snapshot.freeAvailability
            .filter { $0.interval.end > now }
            .sorted { $0.interval.start < $1.interval.start }
        let busy = Set(upcoming.filter { slot in ownOpen.contains { $0.candidateRange.overlaps(slot.interval) } }.map(\.id))
        return PlansDashboard(sections: [
            .openInvitations(ownOpen),
            .answeredInvitations(answered),
            .availability(upcoming, busyIDs: busy),
        ])
    }
}
