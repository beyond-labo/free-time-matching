import ComposableArchitecture
import Foundation
import Testing
@testable import Himatch

@MainActor
@Suite("Profile editor")
struct ProfileEditorTests {
    private let session = AuthenticationSession(userID: "owner", accessToken: "access")

    @Test("設定から名前とアイコンを変えると、ホームの表示も変わる")
    func editingUpdatesTheSnapshot() async {
        let sent = LockIsolated<[ProfileIconChoice]>([])
        let store = makeStore { nickname, icon, _ in
            sent.withValue { $0.append(icon) }
            return UserProfile(userID: "owner", nickname: nickname, icon: .template(.leaf, .green))
        }

        await store.send(.editProfileTapped)
        #expect(store.state.profileEditor?.nickname == "ひまり")
        #expect(store.state.profileEditor?.icon == .icon(.standard))
        await store.send(.profileEditor(.presented(.nicknameChanged(" りく "))))
        await store.send(.profileEditor(.presented(.iconChosen(.icon(.template(.leaf, .green))))))
        await store.send(.profileEditor(.presented(.saveTapped)))
        await store.receive(\.profileEditor.presented.delegate)

        #expect(sent.value == [.icon(.template(.leaf, .green))])
        #expect(store.state.profileEditor == nil)
        #expect(store.state.snapshot?.profileName == "りく")
        #expect(store.state.snapshot?.profileIcon == "leaf.fill#green")
        #expect(store.state.profileIcon == "leaf.fill#green")
        // Editing is not signing up: the one-time notification sheet is not asked for again.
        #expect(store.state.notificationIntro == nil)
        #expect(store.state.settingsPresented)
    }

    @Test("保存に失敗したら、入力と選んだ写真を残して理由を表示する")
    func failureKeepsInput() async {
        let photo = Data([0xff, 0xd8, 0xff])
        let store = makeStore { _, _, _ in throw BackendClientError.response(400, "この画像は使えません。別の画像を選んでください。") }

        await store.send(.editProfileTapped)
        await store.send(.profileEditor(.presented(.iconChosen(.newImage(photo)))))
        await store.send(.profileEditor(.presented(.saveTapped)))
        await store.receive(\.profileEditor.presented.saveFailed)

        #expect(store.state.profileEditor?.icon == .newImage(photo))
        #expect(store.state.profileEditor?.message == "この画像は使えません。別の画像を選んでください。")
        #expect(store.state.profileEditor?.isSaving == false)
        #expect(store.state.snapshot?.profileIcon == ProfileIcon.standard.key)
    }

    @Test("空の表示名は送らない")
    func emptyNicknameIsNotSent() async {
        let store = makeStore { _, _, _ in
            Issue.record("送ってはいけない")
            throw BackendClientError.invalidResponse
        }
        await store.send(.editProfileTapped)
        await store.send(.profileEditor(.presented(.nicknameChanged("  "))))
        await store.send(.profileEditor(.presented(.saveTapped)))
        #expect(store.state.profileEditor?.message != nil)
        #expect(store.state.profileEditor?.isSaving == false)
    }

    @Test("別のアカウントに変わっていたら保存しない")
    func anotherAccountIsNotOverwritten() async {
        let store = makeStore { _, _, _ in
            Issue.record("送ってはいけない")
            throw BackendClientError.invalidResponse
        }
        store.dependencies.authenticationClient.restoreSession = { AuthenticationSession(userID: "other", accessToken: "x") }
        await store.send(.editProfileTapped)
        await store.send(.profileEditor(.presented(.saveTapped)))
        await store.receive(\.profileEditor.presented.saveFailed)
    }

    @Test("新規登録で選んだ写真を送り、テンプレートに戻すと写真を捨てる")
    func signUpSendsTheChosenPhoto() async {
        let photo = Data([0xff, 0xd8, 0xff])
        let sent = LockIsolated<[ProfileIconChoice]>([])
        let store = makeStore(route: .profile) { nickname, icon, _ in
            sent.withValue { $0.append(icon) }
            return UserProfile(userID: "owner", nickname: nickname, icon: .image(UUID()))
        }
        await store.send(.profileIconChosen(.newImage(photo)))
        await store.send(.profileIconChosen(.icon(.template(.game, .red))))
        #expect(store.state.profileIconChoice == .icon(.template(.game, .red)))
        await store.send(.profileIconChosen(.newImage(photo)))
        await store.send(.saveProfileTapped)
        await store.receive(\.profileSaved)

        #expect(sent.value == [.newImage(photo)])
        #expect(store.state.newProfileImage == nil)
        #expect(store.state.profileIcon.hasPrefix("image:"))
        await store.skipInFlightEffects(strict: false)
    }

    private func makeStore(
        route: AppFeature.State.Route = .main,
        put: @escaping @Sendable (String, ProfileIconChoice, String) async throws -> UserProfile
    ) -> TestStoreOf<AppFeature> {
        var state = AppFeature.State()
        state.route = route
        state.settingsPresented = route == .main
        state.authenticationSession = session
        state.profileName = "ひまり"
        state.snapshot = .empty(profileName: "ひまり")
        let session = session
        let store = TestStore(initialState: state) {
            AppFeature()
        } withDependencies: {
            $0.date.now = Date(timeIntervalSince1970: 1_800_000_000)
            $0.calendar = Calendar(identifier: .gregorian)
            $0.profileClient.put = put
            $0.authenticationClient.restoreSession = { session }
        }
        store.exhaustivity = .off
        return store
    }
}
