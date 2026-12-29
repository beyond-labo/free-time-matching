import Foundation

/// The public pages opened from the sign-in screen and Settings (`apps/site/`, served by Cloudflare).
/// Each raw value is the page's directory name; `scripts/verify-site.mjs` checks that it exists.
enum PublicPage: String, CaseIterable, Sendable {
    case support
    case terms
    case privacy
    case rules

    private static let baseURL = URL(string: "https://aimano.beyond-labo.com/")!

    var url: URL { Self.baseURL.appending(path: rawValue, directoryHint: .isDirectory) }

    var title: String {
        switch self {
        case .support: "問い合わせ"
        case .terms: "利用規約"
        case .privacy: "プライバシーポリシー"
        case .rules: "コミュニティルール"
        }
    }

    var systemImage: String {
        switch self {
        case .support: "envelope"
        case .terms: "doc.text"
        case .privacy: "hand.raised"
        case .rules: "person.2.badge.gearshape"
        }
    }
}
