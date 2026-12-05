import Foundation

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
