import Foundation

final class BackendNotificationDeviceAdapter: @unchecked Sendable {
    private let baseURL: URL
    private let session: URLSession

    init(baseURL: URL, session: URLSession = .shared) {
        self.baseURL = baseURL
        self.session = session
    }

    func repository() -> NotificationDeviceRepository {
        NotificationDeviceRepository(put: { [self] token, environment, enabled, accessToken in
            try await put(token: token, environment: environment, enabled: enabled, accessToken: accessToken)
        })
    }

    private struct Response: Decodable {
        struct Device: Decodable { let enabled: Bool }
        let device: Device
    }

    private func put(token: String, environment: String, enabled: Bool, accessToken: String) async throws -> Bool {
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/notifications/device"))
        request.httpMethod = "PUT"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(
            withJSONObject: ["token": token, "environment": environment, "enabled": enabled],
            options: [.sortedKeys]
        )
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch is CancellationError { throw CancellationError() }
        catch { throw NotificationFailure.unavailable }
        guard let http = response as? HTTPURLResponse else { throw NotificationFailure.unavailable }
        switch http.statusCode {
        case 200..<300: break
        case 401: throw NotificationFailure.unauthorized
        case 400, 403: throw NotificationFailure.rejected
        default: throw NotificationFailure.unavailable
        }
        guard let value = try? JSONDecoder().decode(Response.self, from: data) else { throw NotificationFailure.unavailable }
        return value.device.enabled
    }
}
