#if DEBUG
import Foundation

/// Reads the DEBUG-only STG test users from the generated Info.plist.
/// Missing, unexpanded or partial values hide the entry instead of failing configuration.
enum TestAccountConfiguration {
    static let emailsKey = "HIMATCH_TEST_ACCOUNT_EMAILS"
    static let passwordKey = "HIMATCH_TEST_ACCOUNT_PASSWORD"
    private static let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")

    static func accounts(bundle: Bundle = .main) -> [TestAccount] {
        accounts(values: bundle.infoDictionary ?? [:])
    }

    static func accounts(values: [String: Any]) -> [TestAccount] {
        guard
            let emails = value(emailsKey, values),
            let password = value(passwordKey, values)
        else { return [] }
        return emails
            .split(whereSeparator: \.isWhitespace)
            .prefix(letters.count)
            .enumerated()
            .map { index, email in
                TestAccount(label: "テストユーザー \(letters[index])", email: String(email), password: password)
            }
    }

    private static func value(_ key: String, _ values: [String: Any]) -> String? {
        guard let raw = values[key] as? String else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("$(") else { return nil }
        return trimmed
    }
}
#endif
