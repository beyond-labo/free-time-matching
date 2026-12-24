import Foundation
import Testing
@testable import Himatch

@Suite("公開ページ")
struct PublicPageTests {
    @Test("各ページの公開URLを開く", arguments: [
        (PublicPage.support, "https://beyond-labo.github.io/free-time-matching/support/"),
        (.terms, "https://beyond-labo.github.io/free-time-matching/terms/"),
        (.privacy, "https://beyond-labo.github.io/free-time-matching/privacy/"),
        (.rules, "https://beyond-labo.github.io/free-time-matching/rules/"),
    ])
    func url(page: PublicPage, expected: String) {
        #expect(page.url.absoluteString == expected)
    }
}
