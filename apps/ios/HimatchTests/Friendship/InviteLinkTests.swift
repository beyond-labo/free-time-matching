import ComposableArchitecture
import Foundation
import Testing
@testable import Himatch

@MainActor
@Suite("Invite link")
struct InviteLinkTests {
    private static let code = "HIMA-4PGK-Z8KY-B7YL-GHLU"
    private static let base = URL(string: "https://api-staging.example.com")!

    @Test("開いたURLからコードを読み取る", arguments: [
        "aimano://invite?code=HIMA-4PGK-Z8KY-B7YL-GHLU",
        "aimano://invite?code=hima-4pgk-z8ky-b7yl-ghlu",
        "AIMANO://INVITE?code=HIMA-4PGK-Z8KY-B7YL-GHLU",
        "https://api-staging.example.com/i/HIMA-4PGK-Z8KY-B7YL-GHLU",
        "https://api-staging.example.com/i/hima-4pgk-z8ky-b7yl-ghlu",
    ])
    func readsCode(from raw: String) throws {
        #expect(InviteLink.code(from: try #require(URL(string: raw))) == Self.code)
    }

    @Test("招待ではないURLは無視する", arguments: [
        "aimano://invite",
        "aimano://invite?code=HIMA-4PGK",
        "aimano://other?code=HIMA-4PGK-Z8KY-B7YL-GHLU",
        "https://api-staging.example.com/v1/friendships",
        "https://api-staging.example.com/i/HIMA-4PGK-Z8KY-B7YL-GHLU/extra",
        "http://api-staging.example.com/i/HIMA-4PGK-Z8KY-B7YL-GHLU",
    ])
    func ignoresOtherURLs(_ raw: String) throws {
        #expect(InviteLink.code(from: try #require(URL(string: raw))) == nil)
    }

    @Test("共有文はどの入口でも同じで、リンクとコードを含む")
    func shareMessageCarriesLinkAndCode() {
        let message = InviteLink.shareMessage(code: Self.code, base: Self.base)
        #expect(message.contains("https://api-staging.example.com/i/\(Self.code)"))
        #expect(message.contains("招待コード：\(Self.code)"))
        #expect(message.contains("お互いの空いている日時が分かる"))
        // The shared link still opens the app when it comes back to this device.
        let url = InviteLink.shareURL(code: Self.code, base: Self.base)
        #expect(url.flatMap(InviteLink.code(from:)) == Self.code)
        // And the whole message pasted into the input still resolves (F1).
        #expect(InviteCodePolicy.normalized(message) == Self.code)
    }

    @Test("バックエンドがないビルドではコードだけを共有する")
    func shareMessageWithoutBackend() {
        let message = InviteLink.shareMessage(code: Self.code, base: nil)
        #expect(!message.contains("https://"))
        #expect(message.contains(Self.code))
    }

    @Test("メイン画面でリンクを開くと、コード入りのシートを開いて照会する")
    func openingLinkOnMainResolves() async throws {
        let candidate = FriendProfile(id: UUID(), displayName: "QAA", icon: "sun.max.fill")
        let store = TestStore(initialState: Self.mainState()) {
            AppFeature()
        } withDependencies: {
            $0.friendshipClient = Self.client(resolve: { code, _ in
                #expect(code == Self.code)
                return candidate
            })
        }

        await store.send(.inviteLinkOpened(try #require(URL(string: "aimano://invite?code=\(Self.code)")))) {
            $0.addFriendPresented = true
            $0.inviteCodeInput = Self.code
        }
        await store.receive(\.resolveInviteCode) { $0.isLoading = true }
        await store.receive(\.inviteCodeResolved) {
            $0.friendCandidate = candidate
            $0.isLoading = false
        }
    }

    @Test("サインイン前に開いたリンクは覚えておき、プロフィール登録の後に開く")
    func linkBeforeSignUpWaitsForMain() async throws {
        var state = AppFeature.State()
        state.route = .onboarding
        let store = TestStore(initialState: state) { AppFeature() }
        store.exhaustivity = .off

        await store.send(.inviteLinkOpened(try #require(URL(string: "https://api-staging.example.com/i/\(Self.code)")))) {
            $0.pendingInviteCode = Self.code
        }
        #expect(store.state.addFriendPresented == false)
    }

    @Test("覚えておいたリンクは、プロフィール登録でメイン画面に入ったときに開く")
    func pendingLinkOpensAfterProfileSaved() async {
        var state = AppFeature.State()
        state.route = .profile
        state.authenticationSession = AuthenticationSession(userID: "user", accessToken: "access")
        state.pendingInviteCode = Self.code
        let store = TestStore(initialState: state) {
            AppFeature()
        } withDependencies: {
            $0.friendshipClient = Self.client(resolve: { _, _ in
                FriendProfile(id: UUID(), displayName: "QAA", icon: "sun.max.fill")
            })
        }
        store.exhaustivity = .off

        await store.send(.profileSaved(.empty(profileName: "QAB", profileIcon: PresetProfileIcon.sun.rawValue)))
        await store.receive(\.inviteCodeResolved)

        #expect(store.state.route == .main)
        #expect(store.state.addFriendPresented)
        #expect(store.state.inviteCodeInput == Self.code)
        #expect(store.state.pendingInviteCode == nil)
        #expect(store.state.friendCandidate?.displayName == "QAA")
    }

    @Test("関係のないURLでは何もしない")
    func unrelatedURLDoesNothing() async throws {
        let store = TestStore(initialState: Self.mainState()) { AppFeature() }
        await store.send(.inviteLinkOpened(try #require(URL(string: "aimano://settings"))))
    }

    private static func mainState() -> AppFeature.State {
        var state = AppFeature.State()
        state.route = .main
        state.authenticationSession = AuthenticationSession(userID: "user", accessToken: "access")
        state.snapshot = .empty(profileName: "QAB", profileIcon: PresetProfileIcon.sun.rawValue)
        return state
    }

    private static func client(
        resolve: @escaping @Sendable (String, String) async throws -> FriendProfile
    ) -> FriendshipClient {
        let empty = FriendshipSnapshot(inviteCode: nil, friends: [], requests: [])
        return FriendshipClient(
            load: { _ in empty },
            rotateCode: { _ in empty },
            resolveCode: resolve,
            sendRequest: { _, _, _ in empty },
            transitionRequest: { _, _, _, _, _ in empty },
            removeFriend: { _, _, _, _ in empty }
        )
    }
}
