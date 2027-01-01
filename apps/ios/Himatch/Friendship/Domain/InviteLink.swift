import Foundation

/// Invite links shared with friends.
/// `https://<invite host>/i/<code>` opens a Worker page that hands the code to the app as `aimano://invite?code=<code>`.
/// The page never resolves the code, so the link reveals no more than the code itself (ios-friendship 2.3).
enum InviteLink {
    static let scheme = "aimano"
    private static let pathPrefix = "i"

    /// Share URL base: the invite host of this build (`INVITE_BASE_URL`), apart from the API host.
    /// `nil` when not configured (DEBUG demo, local builds without it): the message then carries only the code.
    static let shareBaseURL: URL? = (try? AppConfiguration())?.inviteBaseURL

    /// The invite code carried by an opened URL: the app scheme, or the share link itself (for a future universal link).
    static func code(from url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        switch components.scheme?.lowercased() {
        case scheme:
            guard components.host?.lowercased() == "invite",
                  let value = components.queryItems?.first(where: { $0.name == "code" })?.value else { return nil }
            return InviteCodePolicy.normalized(value)
        case "https":
            let parts = url.pathComponents.filter { $0 != "/" }
            guard parts.count == 2, parts[0] == pathPrefix else { return nil }
            return InviteCodePolicy.normalized(parts[1])
        default:
            return nil
        }
    }

    static func shareURL(code: String, base: URL? = shareBaseURL) -> URL? {
        guard let base, let normalized = InviteCodePolicy.normalized(code) else { return nil }
        return base.appending(path: pathPrefix).appending(path: normalized)
    }

    /// One message for every share entry point (home, friends tab, add-friend sheet).
    static func shareMessage(code: String, base: URL? = shareBaseURL) -> String {
        var lines = ["\(HimatchApp.displayName)で友達になろう！", "「いつ空いてる？」と聞かなくても、お互いの空いている日時が分かるアプリです。"]
        if let url = shareURL(code: code, base: base) {
            lines.append("このリンクを開くと、アプリで友達申請できます。")
            lines.append(url.absoluteString)
        }
        lines.append("招待コード：\(code)")
        return lines.joined(separator: "\n")
    }
}
