import Foundation
import Testing
@testable import Himatch

@Suite("公開ページ")
struct PublicPageTests {
    @Test("各ページの公開URLを開く", arguments: [
        (PublicPage.support, "https://aimano.beyond-labo.com/support/"),
        (.terms, "https://aimano.beyond-labo.com/terms/"),
        (.privacy, "https://aimano.beyond-labo.com/privacy/"),
        (.rules, "https://aimano.beyond-labo.com/rules/"),
    ])
    func url(page: PublicPage, expected: String) {
        #expect(page.url.absoluteString == expected)
    }
}
