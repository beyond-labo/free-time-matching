import Foundation

/// Registers or stops this device's push token for the signed-in user. The backend takes the
/// owner from the access token; the app never sends an owner ID.
struct NotificationDeviceRepository: Sendable {
    /// Returns whether the device is enabled after the write.
    var put: @Sendable (_ token: String, _ environment: String, _ enabled: Bool, _ accessToken: String) async throws -> Bool
}
