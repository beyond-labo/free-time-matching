import ComposableArchitecture
import Foundation

/// Safety operations bound to an expected owner: the token is used only while the current session
/// still belongs to that owner.
struct SafetyEffects: Sendable {
    var execute: @Sendable (_ command: SafetyCommand, _ operationID: UUID, _ owner: String) async throws -> Void
    var listBlocked: @Sendable (_ owner: String) async throws -> [BlockedPerson]

    static let unconfigured = Self(
        execute: { _, _, _ in throw SafetyFailure.ambiguous },
        listBlocked: { _ in throw SafetyFailure.ambiguous }
    )

    static func live(
        repository: SafetyRepository,
        accessToken: @escaping @Sendable (_ owner: String) async throws -> String
    ) -> Self {
        Self(
            execute: { command, operationID, owner in try await repository.execute(command, operationID, accessToken(owner)) },
            listBlocked: { owner in try await repository.listBlocked(accessToken(owner)) }
        )
    }
}

private enum SafetyEffectsKey: DependencyKey {
    static let liveValue = SafetyEffects.unconfigured
    static let testValue = SafetyEffects.unconfigured
}

extension DependencyValues {
    var safetyEffects: SafetyEffects {
        get { self[SafetyEffectsKey.self] }
        set { self[SafetyEffectsKey.self] = newValue }
    }
}
