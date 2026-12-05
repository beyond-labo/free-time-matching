import Foundation

/// What the user has prepared for automatic proposals (3.4). Only the user's own settings.
struct FirstMatchReadiness: Equatable, Sendable {
    var hasAvailability: Bool
    var proposalsEnabled: Bool
    var hasPermittedFriend: Bool
    var isReady: Bool { hasAvailability && proposalsEnabled && hasPermittedFriend }
}

/// Per-account record kept on the device. Holds no names or times.
/// Older records may still contain a `guide` key from the removed 3-step guide; decoding ignores it.
struct FirstMatchRecord: Equatable, Codable, Sendable {
    /// Set when the user opened the invite-code share sheet; Home then says it is waiting for a request (3.2).
    var inviteCodeShared = false
    var lastMeeting: LastMeeting?
    var seenParticipationKeys: Set<String> = []
}

struct LastMeeting: Equatable, Codable, Sendable {
    var mode: HostingMode
    var area: HostingArea?
}

enum FirstMatchProgress {
    /// The user's own preparation for automatic proposals. `scheduling` is nil until it is loaded.
    /// Never looks at the friend's permission or free time (3.6).
    static func readiness(snapshot: AppSnapshot, scheduling: SchedulingSnapshot?, now: Date) -> FirstMatchReadiness {
        FirstMatchReadiness(
            hasAvailability: snapshot.availability.contains { $0.interval.end > now },
            proposalsEnabled: scheduling?.enabled ?? false,
            hasPermittedFriend: snapshot.friends.contains { scheduling?.permits($0.id) ?? false }
        )
    }
}
