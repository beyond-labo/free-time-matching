import Foundation

final class BackendInvitationHintAdapter: @unchecked Sendable {
    private let baseURL: URL
    private let session: URLSession

    init(baseURL: URL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    func repository() -> InvitationHintRepository {
        InvitationHintRepository(
            load: { [self] accessToken in try await load(accessToken: accessToken) },
            acknowledge: { [self] accessToken in try await acknowledge(accessToken: accessToken) },
            setVisible: { [self] visible, accessToken in try await setVisible(visible, accessToken: accessToken) }
        )
    }

    private struct SnapshotBody: Decodable {
        struct Hint: Decodable {
            struct Friend: Decodable { let id: UUID; let nickname: String; let iconKey: String }
            let friend: Friend
            let start: Date
            let end: Date
        }
        let acknowledged: Bool
        let hints: [Hint]
    }

    private struct SharingBody: Decodable {
        struct Friend: Decodable {
            struct Interval: Decodable { let start: Date; let end: Date }
            let friendId: UUID
            let intervals: [Interval]
        }
        let acknowledged: Bool
        let visible: Bool
        let friends: [Friend]
    }

    private struct AcknowledgementBody: Decodable { let acknowledged: Bool }
    private struct VisibilityBody: Codable { let visible: Bool }

    private func load(accessToken: String) async throws -> HintSnapshot {
        async let hintData = send("v1/invitation-hints", method: "GET", accessToken: accessToken)
        async let sharingData = send("v1/friend-availability", method: "GET", accessToken: accessToken)
        let (data, sharingBody) = try await (hintData, sharingData)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom(Self.decodeDate)
        guard let body = try? decoder.decode(SnapshotBody.self, from: data),
              let sharing = try? decoder.decode(SharingBody.self, from: sharingBody) else { throw InvitationHintFailure.unavailable }
        let hints = body.hints.compactMap { hint -> InvitationHint? in
            guard hint.start < hint.end else { return nil }
            return InvitationHint(
                friendID: hint.friend.id, nickname: hint.friend.nickname, iconKey: hint.friend.iconKey,
                range: TimeIntervalRange(start: hint.start, end: hint.end)
            )
        }
        let friendTimes = Dictionary(
            sharing.friends.map { friend in
                (friend.friendId, friend.intervals.filter { $0.start < $0.end }.map { TimeIntervalRange(start: $0.start, end: $0.end) })
            },
            uniquingKeysWith: { first, _ in first }
        )
        return HintSnapshot(
            acknowledged: sharing.acknowledged, hints: hints, friendTimes: friendTimes, visibleToFriends: sharing.visible
        )
    }

    private func acknowledge(accessToken: String) async throws {
        let data = try await send("v1/friend-availability/acknowledgement", method: "POST", accessToken: accessToken, body: Data("{}".utf8))
        guard (try? JSONDecoder().decode(AcknowledgementBody.self, from: data))?.acknowledged == true else {
            throw InvitationHintFailure.unavailable
        }
    }

    private func setVisible(_ visible: Bool, accessToken: String) async throws {
        let body = try JSONEncoder().encode(VisibilityBody(visible: visible))
        let data = try await send("v1/friend-availability/visibility", method: "PUT", accessToken: accessToken, body: body)
        guard (try? JSONDecoder().decode(VisibilityBody.self, from: data))?.visible == visible else {
            throw InvitationHintFailure.unavailable
        }
    }

    private func send(_ path: String, method: String, accessToken: String, body: Data? = nil) async throws -> Data {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch is CancellationError { throw CancellationError() }
        catch { throw InvitationHintFailure.unavailable }
        guard let http = response as? HTTPURLResponse else { throw InvitationHintFailure.unavailable }
        switch http.statusCode {
        case 200..<300: return data
        case 401: throw InvitationHintFailure.unauthorized
        default: throw InvitationHintFailure.unavailable
        }
    }

    private static func decodeDate(_ decoder: Decoder) throws -> Date {
        let value = try decoder.singleValueContainer().decode(String.self)
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value) { return date }
        throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid date"))
    }
}
