import Foundation

/// Calls backend-safety's `/v1/safety` with the user's access token (ios-safety-settings task 7).
final class BackendSafetyAdapter: @unchecked Sendable {
    private let baseURL: URL
    private let session: URLSession

    init(baseURL: URL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    func repository() -> SafetyRepository {
        SafetyRepository(
            execute: { [self] command, operationID, accessToken in
                try await execute(command, operationID: operationID, accessToken: accessToken)
            },
            listBlocked: { [self] accessToken in try await listBlocked(accessToken: accessToken) }
        )
    }

    private struct BlockedBody: Decodable {
        struct Person: Decodable { let userId: UUID; let nickname: String; let iconKey: String }
        let blocks: [Person]
    }

    private struct ErrorBody: Decodable {
        struct Detail: Decodable { let code: String }
        let error: Detail
    }

    private func execute(_ command: SafetyCommand, operationID: UUID, accessToken: String) async throws {
        let operation = operationID.uuidString.lowercased()
        switch command {
        case let .block(userID, _):
            _ = try await send("v1/safety/blocks", method: "POST", accessToken: accessToken,
                               body: ["userId": userID.uuidString.lowercased(), "operationId": operation])
        case let .unblock(userID, _):
            _ = try await send("v1/safety/blocks/\(userID.uuidString.lowercased())", method: "DELETE", accessToken: accessToken,
                               body: ["operationId": operation])
        case let .report(target, reason):
            var body = ["userId": target.userID.uuidString.lowercased(), "reason": reason.rawValue, "operationId": operation]
            if let hostingID = target.hostingID { body["hostingId"] = hostingID.uuidString.lowercased() }
            _ = try await send("v1/safety/reports", method: "POST", accessToken: accessToken, body: body)
        }
    }

    private func listBlocked(accessToken: String) async throws -> [BlockedPerson] {
        let data = try await send("v1/safety/blocks", method: "GET", accessToken: accessToken, body: nil)
        guard let body = try? JSONDecoder().decode(BlockedBody.self, from: data) else { throw SafetyFailure.ambiguous }
        return body.blocks.map { BlockedPerson(id: $0.userId, nickname: $0.nickname, iconKey: $0.iconKey) }
    }

    private func send(_ path: String, method: String, accessToken: String, body: [String: String]?) async throws -> Data {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        }
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch is CancellationError { throw CancellationError() }
        catch { throw SafetyFailure.ambiguous }
        guard let http = response as? HTTPURLResponse else { throw SafetyFailure.ambiguous }
        if (200..<300).contains(http.statusCode) { return data }
        let code = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error.code
        switch (http.statusCode, code) {
        case (401, _): throw SafetyFailure.unauthorized
        case (403, "account_deletion_in_progress"): throw SafetyFailure.deletionInProgress
        case (400, _), (404, "safety_unavailable"): throw SafetyFailure.unavailable
        case (409, "safety_conflict"): throw SafetyFailure.conflict
        default: throw SafetyFailure.ambiguous
        }
    }
}
