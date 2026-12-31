import SwiftUI
import UIKit

/// Uploaded icons by ID. An ID never changes its image, so a loaded one stays valid; a failed load is
/// tried again the next time the icon appears.
@MainActor
final class ProfileImageStore {
    private let load: @Sendable (UUID) async throws -> Data?
    private let cache = NSCache<NSUUID, UIImage>()
    private var running: [UUID: Task<UIImage?, Never>] = [:]

    init(load: @escaping @Sendable (UUID) async throws -> Data?) {
        self.load = load
        cache.countLimit = 200
    }

    func cached(_ id: UUID) -> UIImage? { cache.object(forKey: id as NSUUID) }

    /// Rows showing the same person share one request.
    func image(_ id: UUID) async -> UIImage? {
        if let image = cached(id) { return image }
        if let task = running[id] { return await task.value }
        let load = load
        let task = Task { () -> UIImage? in
            guard let data = try? await load(id) else { return nil }
            return ProfileImageCodec.decode(data)
        }
        running[id] = task
        let image = await task.value
        running[id] = nil
        if let image { cache.setObject(image, forKey: id as NSUUID) }
        return image
    }
}

private struct ProfileImageStoreKey: EnvironmentKey {
    static let defaultValue: ProfileImageStore? = nil
}

extension EnvironmentValues {
    var profileImages: ProfileImageStore? {
        get { self[ProfileImageStoreKey.self] }
        set { self[ProfileImageStoreKey.self] = newValue }
    }
}
