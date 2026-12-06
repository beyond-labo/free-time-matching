import Foundation

/// Loads the signed-in user's hints and records that they confirmed the meaning of free time.
/// The backend takes the user from the access token.
struct InvitationHintRepository: Sendable {
    var load: @Sendable (_ accessToken: String) async throws -> HintSnapshot
    var acknowledge: @Sendable (_ accessToken: String) async throws -> Void
}
