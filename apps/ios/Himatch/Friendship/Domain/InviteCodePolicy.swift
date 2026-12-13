import Foundation

/// Turns what a person typed or pasted into the canonical invite code the Backend accepts.
///
/// People paste the whole shared message, type with a Japanese keyboard (full-width letters,
/// "ー" or "－" for the hyphen) or leave out the separators. The Backend only accepts
/// `HIMA-XXXX-XXXX-XXXX-XXXX`, so the app extracts and rewrites the code before sending it.
enum InviteCodePolicy {
    static let prefix = "HIMA"
    /// The Backend's code alphabet: no I, O, 0 or 1.
    static let alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"

    private static let groupCount = 4
    private static let groupLength = 4
    private static let dashes: Set<Character> = [
        "ー", "‐", "‑", "‒", "–", "—", "―", "−",
    ]

    /// The canonical code found in `input`, or nil when there is none.
    static func normalized(_ input: String) -> String? {
        let text = unified(input)
        let body = alphabet
        let group = "[\(body)]{\(groupLength)}"
        let separator = "[- ]*"
        let groups = Array(repeating: "(\(group))", count: groupCount).joined(separator: separator)
        if let groups = match("\(prefix)\(separator)\(groups)", in: text) {
            return canonical(groups)
        }
        // The 16 characters alone, without the prefix and nothing else around them.
        let bare = text.filter { $0 != "-" && $0 != " " }
        if bare.count == groupCount * groupLength, bare.allSatisfy({ body.contains($0) }) {
            return canonical(chunks(of: bare))
        }
        return nil
    }

    /// Full-width to half-width, upper case, every dash-like character to "-" and every
    /// kind of space to " ".
    private static func unified(_ input: String) -> String {
        let compatible = input.precomposedStringWithCompatibilityMapping.uppercased()
        return String(compatible.map { character -> Character in
            if dashes.contains(character) { return "-" }
            if character.isWhitespace { return " " }
            return character
        })
    }

    private static func match(_ pattern: String, in text: String) -> [String]? {
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let result = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        else { return nil }
        return (1..<result.numberOfRanges).compactMap { index in
            Range(result.range(at: index), in: text).map { String(text[$0]) }
        }
    }

    private static func chunks(of value: String) -> [String] {
        stride(from: 0, to: value.count, by: groupLength).map { start in
            let lower = value.index(value.startIndex, offsetBy: start)
            let upper = value.index(lower, offsetBy: groupLength)
            return String(value[lower..<upper])
        }
    }

    private static func canonical(_ groups: [String]) -> String {
        ([prefix] + groups).joined(separator: "-")
    }
}
