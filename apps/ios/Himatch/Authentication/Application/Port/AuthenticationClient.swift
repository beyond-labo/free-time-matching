import Foundation

struct AuthenticationClient: Sendable {
    var restoreSession: @Sendable () async throws -> AuthenticationSession?
    var signInWithApple: @Sendable (AppleAuthorizationCredential) async throws -> AuthenticationSession
#if DEBUG
    /// DEBUG only: signs in a STG test user with email and password (ios-staging-test-accounts).
    var signInWithTestAccount: @Sendable (TestAccount) async throws -> AuthenticationSession
#endif
    var signOut: @Sendable () async throws -> Void
    var stateChanges: @Sendable () -> AsyncStream<AuthenticationStateChange>

#if DEBUG
    init(
        restoreSession: @escaping @Sendable () async throws -> AuthenticationSession?,
        signInWithApple: @escaping @Sendable (AppleAuthorizationCredential) async throws -> AuthenticationSession,
        signInWithTestAccount: @escaping @Sendable (TestAccount) async throws -> AuthenticationSession = { _ in
            throw AuthenticationFailure.invalidTestAccount
        },
        signOut: @escaping @Sendable () async throws -> Void,
        stateChanges: @escaping @Sendable () -> AsyncStream<AuthenticationStateChange>
    ) {
        self.restoreSession = restoreSession
        self.signInWithApple = signInWithApple
        self.signInWithTestAccount = signInWithTestAccount
        self.signOut = signOut
        self.stateChanges = stateChanges
    }
#endif
}

extension AuthenticationClient {
    static func unconfigured(_ message: String) -> Self {
#if DEBUG
        Self(
            restoreSession: { throw AuthenticationFailure.configuration(message) },
            signInWithApple: { _ in throw AuthenticationFailure.configuration(message) },
            signInWithTestAccount: { _ in throw AuthenticationFailure.configuration(message) },
            signOut: {},
            stateChanges: { AsyncStream { $0.finish() } }
        )
#else
        Self(
            restoreSession: { throw AuthenticationFailure.configuration(message) },
            signInWithApple: { _ in throw AuthenticationFailure.configuration(message) },
            signOut: {},
            stateChanges: { AsyncStream { $0.finish() } }
        )
#endif
    }
}
