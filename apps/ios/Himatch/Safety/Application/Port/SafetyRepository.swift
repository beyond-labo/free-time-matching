import Foundation

/// backend-safety's `/v1/safety`. The backend takes the actor from the access token.
struct SafetyRepository: Sendable {
    var execute: @Sendable (_ command: SafetyCommand, _ operationID: UUID, _ accessToken: String) async throws -> Void
    var listBlocked: @Sendable (_ accessToken: String) async throws -> [BlockedPerson]
}
