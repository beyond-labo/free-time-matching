import ComposableArchitecture
import Foundation
import Testing
@testable import Himatch

@MainActor
@Suite("Invite code input")
struct InviteCodeInputTests {
    private static let code = "HIMA-4PGK-Z8KY-B7YL-GHLU"

    @Test("入力の揺れを Backend が受け付ける書式へ直す", arguments: [
        "HIMA-4PGK-Z8KY-B7YL-GHLU",
        "hima-4pgk-z8ky-b7yl-ghlu",
        "  HIMA-4PGK-Z8KY-B7YL-GHLU\n",
        "HIMA4PGKZ8KYB7YLGHLU",
        "HIMA 4PGK Z8KY B7YL GHLU",
        "ＨＩＭＡ－４ＰＧＫ－Ｚ８ＫＹ－Ｂ７ＹＬ－ＧＨＬＵ",
        "HIMAー4PGKーZ8KYーB7YLーGHLU",
        "HIMA−4PGK–Z8KY—B7YL‐GHLU",
        "アイマノで友達になろう！ 招待コード：HIMA-4PGK-Z8KY-B7YL-GHLU",
        "招待コード：HIMA-4PGK-Z8KY-B7YL-GHLU よろしく",
        "4PGK-Z8KY-B7YL-GHLU",
    ])
    func normalizesVariants(input: String) {
        #expect(InviteCodePolicy.normalized(input) == Self.code)
    }

    @Test("コードが読み取れない入力は nil にする", arguments: [
        "",
        "ひまー4PGKーZ8KYーB7YLーGHLU",
        "HIMA-4PGK-Z8KY-B7YL",
        "HIMA-4PGK-Z8KY-B7YL-GHL0",
        "招待コード：4PGK-Z8KY-B7YL-GHLU",
        "HELLO",
    ])
    func rejectsUnreadableInput(input: String) {
        #expect(InviteCodePolicy.normalized(input) == nil)
    }

    @Test("貼り付けた文面から読み取ったコードで照会し、入力は書き換えない")
    func resolveSendsNormalizedCode() async {
        let pasted = "アイマノで友達になろう！ 招待コード：hima－4pgk－z8ky－b7yl－ghlu"
        let candidate = FriendProfile(id: UUID(), displayName: "QAA", icon: "sun.max.fill")
        let store = TestStore(initialState: Self.sheetState(input: pasted)) {
            AppFeature()
        } withDependencies: {
            $0.friendshipClient = Self.client(resolve: { code, _ in
                #expect(code == Self.code)
                return candidate
            })
        }

        await store.send(.resolveInviteCode) { $0.isLoading = true }
        await store.receive(\.inviteCodeResolved) {
            $0.friendCandidate = candidate
            $0.isLoading = false
        }
        #expect(store.state.inviteCodeInput == pasted)
    }

    @Test("書式が違えば通信せず、シートの中に理由を出す")
    func malformedCodeShowsInlineError() async {
        let store = TestStore(initialState: Self.sheetState(input: "ひまー4PGK")) {
            AppFeature()
        } withDependencies: {
            $0.friendshipClient = Self.client(resolve: { _, _ in
                Issue.record("書式が違うコードで通信した")
                throw BackendClientError.invalidResponse
            })
        }

        await store.send(.resolveInviteCode) {
            $0.inviteCodeError = AppFeature.inviteCodeFormatMessage
        }
        await store.send(.inviteCodeChanged("HIMA-")) {
            $0.inviteCodeInput = "HIMA-"
            $0.inviteCodeError = nil
        }
    }

    @Test("照会に失敗してもシートと入力を残し、エラーはシートの中に出す")
    func resolveFailureKeepsSheetAndInput() async {
        let store = TestStore(initialState: Self.sheetState(input: Self.code)) {
            AppFeature()
        } withDependencies: {
            $0.friendshipClient = Self.client(resolve: { _, _ in throw BackendClientError.invalidResponse })
        }
        store.exhaustivity = .off

        await store.send(.resolveInviteCode)
        await store.receive(\.friendshipMutationFailed)

        #expect(store.state.addFriendPresented)
        #expect(store.state.inviteCodeInput == Self.code)
        #expect(store.state.inviteCodeError != nil)
        #expect(store.state.alertMessage == nil)
        #expect(store.state.isLoading == false)
    }

    @Test("シートを閉じると入力とエラーを捨てる")
    func dismissingSheetClearsInputAndError() async {
        var state = Self.sheetState(input: "HIMA")
        state.inviteCodeError = AppFeature.inviteCodeFormatMessage
        let store = TestStore(initialState: state) { AppFeature() }

        await store.send(.showAddFriend(false)) {
            $0.addFriendPresented = false
            $0.inviteCodeInput = ""
            $0.inviteCodeError = nil
        }
    }

    private static func sheetState(input: String) -> AppFeature.State {
        var state = AppFeature.State()
        state.route = .main
        state.authenticationSession = AuthenticationSession(userID: "user", accessToken: "access")
        state.snapshot = .empty(profileName: "QAB", profileIcon: PresetProfileIcon.sun.rawValue)
        state.addFriendPresented = true
        state.inviteCodeInput = input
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
