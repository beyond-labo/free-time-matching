import Foundation

/// Loads the signed-in user's hints and records that they read the notice about
/// free time and whether friends see theirs.
/// The backend takes the user from the access token.
struct InvitationHintRepository: Sendable {
    var load: @Sendable (_ accessToken: String) async throws -> HintSnapshot
    var acknowledge: @Sendable (_ accessToken: String) async throws -> Void
    var setVisible: @Sendable (_ visible: Bool, _ accessToken: String) async throws -> Void
}
