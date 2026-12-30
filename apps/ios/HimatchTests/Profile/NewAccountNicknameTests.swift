import ComposableArchitecture
import Foundation
import Testing
@testable import Himatch

@MainActor
@Suite("New account nickname")
struct NewAccountNicknameTests {
    @Test("別々の新規登録には異なる仮名が最初から入る")
    func differentAccountsStartWithDifferentNicknames() async {
        let first = await initialNickname(seed: 1)
        let second = await initialNickname(seed: 2)

        #expect(!first.isEmpty)
        #expect(!second.isEmpty)
        #expect(first != second)
    }

    @Test("入力中にプロフィールを読み直しても表示名を置き換えない")
    func reloadKeepsTypedNickname() async {
        let store = makeStore(seed: 1)

        await store.send(.profileLoaded(nil))
        await store.send(.profileNameChanged("自分の名前"))
        await store.send(.profileLoaded(nil))

        #expect(store.state.profileName == "自分の名前")
    }

    @Test("前のアカウントの表示名を次の新規登録へ引き継がない")
    func signingOutDropsPreviousNickname() async {
        let store = makeStore(seed: 1)

        await store.send(.profileNameChanged("前の人"))
        await store.send(.authenticationInvalidated("サインインし直してください。"))
        #expect(store.state.profileName.isEmpty)

        await store.send(.profileLoaded(nil))
        #expect(!store.state.profileName.isEmpty)
        #expect(store.state.profileName != "前の人")
    }

    @Test("プロフィールの読込に失敗したときは仮名を入れない")
    func failedLoadOffersNoNickname() async {
        let store = makeStore(seed: 1)

        // The account may already have a nickname, so a generated one must not be ready to overwrite it.
        await store.send(.profileLoadFailed("通信できませんでした。"))

        #expect(store.state.route == .profile)
        #expect(store.state.profileName.isEmpty)
    }

    @Test("サーバーに拒否された表示名は、入力を残して理由を表示する")
    func rejectedNicknameKeepsInputAndShowsReason() async {
        var state = AppFeature.State()
        state.route = .profile
        state.profileName = "アイマノ運営"
        state.authenticationSession = AuthenticationSession(userID: "user", accessToken: "access")
        let store = TestStore(initialState: state) {
            AppFeature()
        } withDependencies: {
            $0.profileClient.put = { _, _, _ in throw BackendClientError.response(400, "この表示名は使えません。") }
        }
        store.exhaustivity = .off

        await store.send(.saveProfileTapped)
        await store.receive(\.profileSaveFailed)

        #expect(store.state.route == .profile)
        #expect(store.state.profileName == "アイマノ運営")
        #expect(store.state.profileValidationMessage == "この表示名は使えません。")
        #expect(!store.state.isLoading)

        // The same text (a focus change) keeps the reason; editing the name clears it.
        await store.send(.profileNameChanged("アイマノ運営"))
        #expect(store.state.profileValidationMessage == "この表示名は使えません。")
        await store.send(.profileNameChanged("アイマノ"))
        #expect(store.state.profileValidationMessage == nil)
    }

    private func initialNickname(seed: UInt64) async -> String {
        let store = makeStore(seed: seed)
        await store.send(.profileLoaded(nil))
        #expect(store.state.route == .profile)
        return store.state.profileName
    }

    private func makeStore(seed: UInt64) -> TestStoreOf<AppFeature> {
        var state = AppFeature.State()
        state.route = .onboarding
        let store = TestStore(initialState: state) {
            AppFeature()
        } withDependencies: {
            $0.withRandomNumberGenerator = WithRandomNumberGenerator(SplitMix64(state: seed))
        }
        store.exhaustivity = .off
        return store
    }
}

private struct SplitMix64: RandomNumberGenerator, Sendable {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
