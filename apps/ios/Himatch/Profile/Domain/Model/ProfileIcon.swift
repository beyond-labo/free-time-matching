import Foundation

enum PresetProfileIcon: String, CaseIterable, Codable, Equatable, Sendable {
    case sun = "sun.max.fill"
    case leaf = "leaf.fill"
    case game = "gamecontroller.fill"
    case running = "figure.run"

    var label: String {
        switch self {
        case .sun: "太陽"
        case .leaf: "葉っぱ"
        case .game: "ゲーム"
        case .running: "ランニング"
        }
    }
}

enum ProfileIconColor: String, CaseIterable, Equatable, Sendable {
    /// The default. It has no suffix in the key, like the icons saved before colors existed.
    case indigo
    case blue, teal, green, orange, red, pink, brown

    var label: String {
        switch self {
        case .indigo: "あい色"
        case .blue: "青"
        case .teal: "青緑"
        case .green: "緑"
        case .orange: "オレンジ"
        case .red: "赤"
        case .pink: "ピンク"
        case .brown: "茶色"
        }
    }
}

/// How a person is shown: a template in a color, or an image they uploaded.
/// `key` is the single string the API passes around: `leaf.fill`, `leaf.fill#green` or `image:<uuid>`.
enum ProfileIcon: Hashable, Sendable {
    case template(PresetProfileIcon, ProfileIconColor)
    case image(UUID)

    static let standard = ProfileIcon.template(.sun, .indigo)
    private static let imagePrefix = "image:"

    init?(key: String) {
        if key.hasPrefix(Self.imagePrefix) {
            guard let id = UUID(uuidString: String(key.dropFirst(Self.imagePrefix.count))) else { return nil }
            self = .image(id)
            return
        }
        let parts = key.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard let template = PresetProfileIcon(rawValue: parts[0]) else { return nil }
        guard parts.count == 2 else {
            self = .template(template, .indigo)
            return
        }
        guard let color = ProfileIconColor(rawValue: parts[1]), color != .indigo else { return nil }
        self = .template(template, color)
    }

    var key: String {
        switch self {
        case let .template(template, .indigo): template.rawValue
        case let .template(template, color): "\(template.rawValue)#\(color.rawValue)"
        case let .image(id): Self.imagePrefix + id.uuidString.lowercased()
        }
    }
}

/// What is chosen in a profile form: an icon the server knows, or a prepared JPEG to upload on saving.
enum ProfileIconChoice: Equatable, Sendable {
    case icon(ProfileIcon)
    case newImage(Data)
}
