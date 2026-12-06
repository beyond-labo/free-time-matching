import ComposableArchitecture
import Foundation

/// Notification operations bound to an expected owner. Every write checks, right before it is sent,
/// that the current session still belongs to that owner (Requirement 6.4).
struct NotificationEffects: Sendable {
    var status: @Sendable (_ owner: String) async -> NotificationSettingStatus
    /// Only called from the user's own action; the only place that asks for system permission (6.2).
    var enable: @Sendable (_ owner: String) async throws -> NotificationSettingStatus
    var disable: @Sendable (_ owner: String) async throws -> Void
    /// Called on launch, sign-in and foreground. Never asks for permission (6.5).
    var synchronize: @Sendable (_ owner: String) async -> Void
    var openedNotifications: @Sendable () -> AsyncStream<OpenedNotification>

    static let unconfigured = Self(
        status: { _ in .off },
        enable: { _ in throw NotificationFailure.unavailable },
        disable: { _ in },
        synchronize: { _ in },
        openedNotifications: { AsyncStream { $0.finish() } }
    )

    /// - Parameters:
    ///   - accessToken: Returns the current session's token only when it belongs to `owner`;
    ///     otherwise throws `NotificationFailure.unauthorized`.
    ///   - environment: The APNs environment, or `nil` when this build cannot register.
    static func live(
        push: PushRegistrationClient,
        repository: NotificationDeviceRepository,
        environment: String?,
        accessToken: @escaping @Sendable (_ owner: String) async throws -> String,
        writer: NotificationDeviceWriter,
        openedNotifications: @escaping @Sendable () -> AsyncStream<OpenedNotification>
    ) -> Self {
        let write: @Sendable (String, Bool, String) async throws -> Void = { deviceToken, enabled, owner in
            guard let environment else { throw NotificationFailure.rejected }
            try await writer.write {
                let token = try await accessToken(owner)
                _ = try await repository.put(deviceToken, environment, enabled, token)
            }
        }
        return Self(
            status: { _ in
                guard await push.isEnabled() else { return .off }
                return await push.authorization() == .denied ? .deniedBySystem : .on
            },
            enable: { owner in
                _ = try await accessToken(owner)
                await push.setEnabled(true)
                switch await push.authorization() {
                case .denied: return .deniedBySystem
                case .notDetermined:
                    guard (try? await push.requestAuthorization()) == true else { return .deniedBySystem }
                case .allowed: break
                }
                guard environment != nil else { throw NotificationFailure.rejected }
                let deviceToken: String
                do { deviceToken = try await push.register() } catch { throw NotificationFailure.unavailable }
                try await write(deviceToken, true, owner)
                return .on
            },
            disable: { owner in
                await push.setEnabled(false)
                guard environment != nil, let deviceToken = await push.storedToken() else { return }
                do { try await write(deviceToken, false, owner) }
                catch NotificationFailure.unauthorized {
                    // The session already ended or belongs to someone else: only the local setting is
                    // cleared. The next owner's registration stops the old queue on the server (3.2).
                }
            },
            synchronize: { owner in
                guard environment != nil else { return }
                guard await push.isEnabled() else {
                    // A new account also reclaims a disabled token after an offline sign-out.
                    if let deviceToken = await push.storedToken() { try? await write(deviceToken, false, owner) }
                    return
                }
                if await push.authorization() == .allowed {
                    if let deviceToken = try? await push.register() { try? await write(deviceToken, true, owner) }
                } else if let deviceToken = await push.storedToken() {
                    try? await write(deviceToken, false, owner)
                }
            },
            openedNotifications: openedNotifications
        )
    }
}

private enum NotificationEffectsKey: DependencyKey {
    static let liveValue = NotificationEffects.unconfigured
    static let testValue = NotificationEffects.unconfigured
}

extension DependencyValues {
    var notificationEffects: NotificationEffects {
        get { self[NotificationEffectsKey.self] }
        set { self[NotificationEffectsKey.self] = newValue }
    }
}
