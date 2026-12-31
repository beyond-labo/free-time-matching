import Foundation

struct ProfileClient: Sendable {
    var get: @Sendable (_ accessToken: String) async throws -> UserProfile?
    var put: @Sendable (_ nickname: String, _ icon: ProfileIconChoice, _ accessToken: String) async throws -> UserProfile
    /// The JPEG behind an `image` icon, the user's own or a friend's.
    var image: @Sendable (_ id: UUID, _ accessToken: String) async throws -> Data
}

extension ProfileClient {
    static func unconfigured(_ message: String) -> Self {
        Self(
            get: { _ in throw AuthenticationFailure.configuration(message) },
            put: { _, _, _ in throw AuthenticationFailure.configuration(message) },
            image: { _, _ in throw AuthenticationFailure.configuration(message) }
        )
    }
}
