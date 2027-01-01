import Foundation

/// Per-account record kept on the device. Holds no names or times.
/// Older records may still contain a `guide` key from the removed 3-step guide; decoding ignores it.
struct FirstMatchRecord: Equatable, Codable, Sendable {
    /// Set when the user opened the invite-code share sheet; Home then says it is waiting for a request (3.2).
    var inviteCodeShared = false
    var lastMeeting: LastMeeting?
    var seenParticipationKeys: Set<String> = []
    /// The user declined notifications, so Home does not recommend them again (notification 6.9).
    var notificationPromptDeclined = false
    /// The sheet after signing up or signing in was shown on this device (notification 6.11).
    var notificationIntroShown = false
    /// The account was seen without a friend, so the next friend is the first one (16.1).
    var awaitingFirstFriend = false
}

extension FirstMatchRecord {
    /// Records saved by older versions lack the newer keys; a missing key keeps its default.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            inviteCodeShared: try container.decodeIfPresent(Bool.self, forKey: .inviteCodeShared) ?? false,
            lastMeeting: try container.decodeIfPresent(LastMeeting.self, forKey: .lastMeeting),
            seenParticipationKeys: try container.decodeIfPresent(Set<String>.self, forKey: .seenParticipationKeys) ?? [],
            notificationPromptDeclined: try container.decodeIfPresent(Bool.self, forKey: .notificationPromptDeclined) ?? false,
            notificationIntroShown: try container.decodeIfPresent(Bool.self, forKey: .notificationIntroShown) ?? false,
            awaitingFirstFriend: try container.decodeIfPresent(Bool.self, forKey: .awaitingFirstFriend) ?? false
        )
    }
}

struct LastMeeting: Equatable, Codable, Sendable {
    var mode: HostingMode
    var area: HostingArea?
}
