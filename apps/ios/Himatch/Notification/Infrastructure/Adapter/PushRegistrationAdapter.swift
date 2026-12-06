import Foundation
import UIKit
import UserNotifications

/// Local push state: the APNs token and the app's own notification setting. The owner of a
/// registration is decided in `NotificationEffects`, never here.
struct PushPreferenceStore: @unchecked Sendable {
    static let tokenKey = "notification.apnsToken"
    static let enabledKey = "notification.enabled"
    /// Keys written by the automatic scheduling module before notifications became their own module.
    static let legacyTokenKey = "automaticScheduling.apnsToken"
    static let legacyEnabledKey = "automaticScheduling.notificationsEnabled"

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        migrateLegacyKeys()
    }

    var token: String? { defaults.string(forKey: Self.tokenKey) }
    var enabled: Bool { defaults.bool(forKey: Self.enabledKey) }
    func setToken(_ token: String) { defaults.set(token, forKey: Self.tokenKey) }
    func setEnabled(_ enabled: Bool) { defaults.set(enabled, forKey: Self.enabledKey) }

    /// Moves the old values once. A value already under the new key wins.
    private func migrateLegacyKeys() {
        if defaults.object(forKey: Self.tokenKey) == nil, let token = defaults.string(forKey: Self.legacyTokenKey) {
            defaults.set(token, forKey: Self.tokenKey)
        }
        if defaults.object(forKey: Self.enabledKey) == nil, defaults.object(forKey: Self.legacyEnabledKey) != nil {
            defaults.set(defaults.bool(forKey: Self.legacyEnabledKey), forKey: Self.enabledKey)
        }
        defaults.removeObject(forKey: Self.legacyTokenKey)
        defaults.removeObject(forKey: Self.legacyEnabledKey)
    }

    /// APNs tokens are 32 bytes; anything else is not registered.
    static func hexToken(_ data: Data) -> String? {
        guard data.count == 32 else { return nil }
        return data.map { String(format: "%02x", $0) }.joined()
    }
}

/// The system side of push: permission and the APNs token callbacks.
@MainActor
final class PushRegistrationAdapter {
    static let shared = PushRegistrationAdapter()
    private var waiters: [UUID: CheckedContinuation<String, Error>] = [:]
    let preferences = PushPreferenceStore()

    func authorization() async -> PushAuthorization {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: .allowed
        case .denied: .denied
        case .notDetermined: .notDetermined
        @unknown default: .denied
        }
    }

    func requestAuthorization() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
    }

    func register() async throws -> String {
        let id = UUID()
        return try await withCheckedThrowingContinuation { continuation in
            waiters[id] = continuation
            UIApplication.shared.registerForRemoteNotifications()
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(15))
                self?.waiters.removeValue(forKey: id)?.resume(throwing: NotificationFailure.unavailable)
            }
        }
    }

    func registered(_ data: Data) {
        guard let token = PushPreferenceStore.hexToken(data) else { failed(); return }
        preferences.setToken(token)
        let pending = Array(waiters.values)
        waiters.removeAll()
        for continuation in pending { continuation.resume(returning: token) }
    }

    func failed() {
        let pending = Array(waiters.values)
        waiters.removeAll()
        for continuation in pending { continuation.resume(throwing: NotificationFailure.unavailable) }
    }

    nonisolated var client: PushRegistrationClient {
        PushRegistrationClient(
            authorization: { await PushRegistrationAdapter.shared.authorization() },
            requestAuthorization: { try await PushRegistrationAdapter.shared.requestAuthorization() },
            register: { try await PushRegistrationAdapter.shared.register() },
            storedToken: { await PushRegistrationAdapter.shared.preferences.token },
            isEnabled: { await PushRegistrationAdapter.shared.preferences.enabled },
            setEnabled: { value in await PushRegistrationAdapter.shared.preferences.setEnabled(value) }
        )
    }
}

/// Value interface over `PushRegistrationAdapter` so the registration rules can be tested.
struct PushRegistrationClient: Sendable {
    var authorization: @Sendable () async -> PushAuthorization
    var requestAuthorization: @Sendable () async throws -> Bool
    var register: @Sendable () async throws -> String
    var storedToken: @Sendable () async -> String?
    var isEnabled: @Sendable () async -> Bool
    var setEnabled: @Sendable (Bool) async -> Void
}

/// Delivers opened notifications to the app. An open that arrives before anyone listens, such as
/// a cold launch from the notification, is kept until the app subscribes.
@MainActor
final class OpenedNotificationCenter {
    static let shared = OpenedNotificationCenter()
    private var pending: [OpenedNotification] = []
    private var continuations: [UUID: AsyncStream<OpenedNotification>.Continuation] = [:]

    func post(_ notification: OpenedNotification) {
        guard !continuations.isEmpty else { pending.append(notification); return }
        for continuation in continuations.values { continuation.yield(notification) }
    }

    func stream() -> AsyncStream<OpenedNotification> {
        AsyncStream { continuation in
            let id = UUID()
            continuations[id] = continuation
            for notification in pending { continuation.yield(notification) }
            pending.removeAll()
            continuation.onTermination = { _ in
                Task { @MainActor in OpenedNotificationCenter.shared.continuations.removeValue(forKey: id) }
            }
        }
    }
}

final class NotificationAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushRegistrationAdapter.shared.registered(deviceToken)
    }
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        PushRegistrationAdapter.shared.failed()
    }
    /// The async variant resumes UIKit's completion off the main thread and aborts on open, so complete on main.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping @Sendable () -> Void
    ) {
        let opened = OpenedNotification(userInfo: response.notification.request.content.userInfo)
        Task { @MainActor in
            if let opened { OpenedNotificationCenter.shared.post(opened) }
            completionHandler()
        }
    }
}

/// Preserves registration order across enable, sign-out and account switches.
actor NotificationDeviceWriter {
    private var tail: Task<Void, Never>?
    func write(_ operation: @escaping @Sendable () async throws -> Void) async throws {
        let predecessor = tail
        let task = Task {
            await predecessor?.value
            try await operation()
        }
        tail = Task { _ = try? await task.value }
        try await task.value
    }
}
