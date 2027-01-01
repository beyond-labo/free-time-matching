import ComposableArchitecture
import Foundation

/// Hint operations bound to an expected owner: the token is used only while the current session
/// still belongs to that owner.
struct InvitationHintEffects: Sendable {
    var load: @Sendable (_ owner: String) async throws -> HintSnapshot
    var acknowledge: @Sendable (_ owner: String) async throws -> Void
    var setVisible: @Sendable (_ visible: Bool, _ owner: String) async throws -> Void

    static let unconfigured = Self(
        load: { _ in throw InvitationHintFailure.unavailable },
        acknowledge: { _ in throw InvitationHintFailure.unavailable },
        setVisible: { _, _ in throw InvitationHintFailure.unavailable }
    )

    static func live(
        repository: InvitationHintRepository,
        accessToken: @escaping @Sendable (_ owner: String) async throws -> String
    ) -> Self {
        Self(
            load: { owner in try await repository.load(accessToken(owner)) },
            acknowledge: { owner in try await repository.acknowledge(accessToken(owner)) },
            setVisible: { visible, owner in try await repository.setVisible(visible, accessToken(owner)) }
        )
    }
}

private enum InvitationHintEffectsKey: DependencyKey {
    static let liveValue = InvitationHintEffects.unconfigured
    static let testValue = InvitationHintEffects.unconfigured
}

extension DependencyValues {
    var invitationHintEffects: InvitationHintEffects {
        get { self[InvitationHintEffectsKey.self] }
        set { self[InvitationHintEffectsKey.self] = newValue }
    }
}
