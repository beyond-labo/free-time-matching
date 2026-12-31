import Foundation

/// Explicit metadata for the host's own availability, independent of the event category.
struct HostingAvailabilityMetadata: Equatable, Codable, Sendable {
    var category: ActivityCategory?
    var visibility: AvailabilityVisibility
}

enum HostingMode: String, CaseIterable, Codable, Equatable, Sendable {
    case online = "オンライン"
    case offline = "オフライン"

    /// User-facing name (「会い方」). The raw value stays stable for persistence and adapters.
    var displayName: String {
        switch self {
        case .online: "オンライン"
        case .offline: "会う"
        }
    }
}

enum HostingArea: String, CaseIterable, Codable, Equatable, Sendable {
    case shinjuku = "新宿"
    case shibuya = "渋谷"
    case discussLater = "あとで相談"
}

enum HostingStatus: String, Codable, Equatable, Sendable {
    case recruiting
    case confirmed
    case cancelled
    case expired
}

struct Participation: Equatable, Codable, Identifiable, Sendable {
    let id: UUID
    var friend: FriendProfile
    var approvedIntervals: [TimeIntervalRange]
}

struct Hosting: Equatable, Codable, Identifiable, Sendable {
    let id: UUID
    var mode: HostingMode
    var area: HostingArea?
    var category: ActivityCategory?
    var candidateRange: TimeIntervalRange
    var requiredDuration: TimeInterval
    var friends: [FriendProfile]
    var participants: [Participation]
    var status: HostingStatus
    /// Optimistic concurrency version returned by the hosting API.
    var version: Int = 1
    /// Present only in the invitee projection; declined and pending details are never exposed to a host.
    var myInvitation: HostingInvitation? = nil
    var isHostedByMe: Bool = true
    var host: FriendProfile? = nil
    /// What to do in the host's own words. Never set together with `category`.
    var activity: String? = nil

    /// What to do, as shown to the host and the invitees.
    var activityTitle: String? { activity ?? category?.rawValue }

    /// Invitees can answer until the candidate interval ends, so the rest of a started one stays open.
    var answerDeadline: Date { candidateRange.end }
}

struct HostingInvitation: Equatable, Codable, Sendable {
    enum Status: String, Codable, Sendable { case pending, accepted, declined }
    var status: Status
    var version: Int
    var intervals: [TimeIntervalRange]?
}

struct ConfirmedPlan: Equatable, Codable, Identifiable, Sendable {
    let id: UUID
    var hostingID: UUID
    var interval: TimeIntervalRange
    var category: ActivityCategory?
    var mode: HostingMode
    var participants: [FriendProfile]
}

/// 「なにする」 is one line of text; the preset categories are shortcuts that fill it in.
enum ActivityText {
    /// Counted in characters as people see them, like the backend.
    static let limit = 40

    /// Trims and joins pasted lines, so that the text always fits on one line.
    static func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func category(_ text: String) -> ActivityCategory? { ActivityCategory(rawValue: normalized(text)) }

    /// The text to send when it is not just a preset category.
    static func custom(_ text: String) -> String? {
        let value = normalized(text)
        return value.isEmpty || category(value) != nil ? nil : value
    }

    static func isTooLong(_ text: String) -> Bool { normalized(text).count > limit }
}

enum HostingPolicy {
    static func commonCandidates(
        host: [TimeIntervalRange],
        responses: [[TimeIntervalRange]],
        requiredDuration: TimeInterval
    ) -> [TimeIntervalRange] {
        responses.reduce(host) { partial, response in
            partial.flatMap { base in response.compactMap { base.intersection($0) } }
        }
        .filter { $0.duration >= requiredDuration }
        .sorted { $0.start < $1.start }
    }

    /// With two or more 参加OK, the first window where the candidate and every participant overlap (requirement 8.3).
    static func everyoneAvailable(candidate: TimeIntervalRange, participants: [Participation]) -> TimeIntervalRange? {
        guard participants.count >= 2 else { return nil }
        return commonCandidates(
            host: [candidate],
            responses: participants.map(\.approvedIntervals),
            requiredDuration: AvailabilityPolicy.quarterHour
        ).first
    }
}
