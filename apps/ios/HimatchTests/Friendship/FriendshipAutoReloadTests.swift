import ComposableArchitecture
import Foundation
import Testing
@testable import Himatch

@MainActor
@Suite("友達関係の自動の再取得")
struct FriendshipAutoReloadTests {
    private struct Offline: LocalizedError {
        var errorDescription: String? { "通信できません" }
    }

    private let sato = FriendProfile(id: UUID(), displayName: "佐藤", icon: "sun.max.fill")

    private var incoming: FriendRequest {
        FriendRequest(id: UUID(), person: sato, direction: .incoming)
    }

    private func makeStore(
        _ configure: (inout AppFeature.State) -> Void = { _ in },
        load: @escaping @Sendable (String) async throws -> FriendshipSnapshot,
        client: HimatchClient? = nil
    ) -> TestStoreOf<AppFeature> {
        var state = AppFeature.State()
        state.route = .main
        state.authenticationSession = AuthenticationSession(userID: "user", accessToken: "access")
        state.snapshot = .empty()
        configure(&state)
        var business = HimatchClient.productionPlaceholder
        business.loadAvailability = { [] }
        business.loadHostings = { ([], []) }
        let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
            $0.himatchClient = client ?? business
            $0.friendshipClient.load = load
            $0.firstMatchLocalStore = .inMemory()
            $0.date.now = Date(timeIntervalSince1970: 1_800_000_000)
            $0.calendar = AvailabilityTestClock.calendar
        }
        store.exhaustivity = .off
        return store
    }

    @Test("前面に戻る・ホームを開く・友達タブを開くと、届いた申請が手動の更新なしで出る")
    func triggersShowIncomingRequest() async {
        let request = incoming
        let friendship = FriendshipSnapshot(inviteCode: nil, friends: [], requests: [request])
        for action in [AppFeature.Action.systemActionsForeground, .homeAppeared, .selectTab(.friends)] {
            let store = makeStore(load: { _ in friendship })
            await store.send(action)
            await store.receive(\.friendshipsLoaded)
            #expect(store.state.snapshot?.requests == [request])
            #expect(!store.state.isFriendshipLoading)
        }
    }

    @Test("前面に戻ると、承認された申請が友達に変わる")
    func foregroundShowsAcceptedFriend() async {
        let friendship = FriendshipSnapshot(inviteCode: nil, friends: [sato], requests: [])
        let sent = FriendRequest(id: UUID(), person: sato, direction: .outgoing)
        let store = makeStore({ $0.snapshot?.requests = [sent] }, load: { _ in friendship })
        await store.send(.systemActionsForeground)
        await store.receive(\.friendshipsLoaded)
        #expect(store.state.snapshot?.friends == [sato])
        #expect(store.state.snapshot?.requests.isEmpty == true)
    }

    @Test("開いている友達タブを選び直しても取り直さない")
    func reselectingFriendsTabDoesNotReload() async {
        let loads = LockIsolated(0)
        let store = makeStore({ $0.selectedTab = .friends }, load: { _ in
            loads.withValue { $0 += 1 }
            throw Offline()
        })
        await store.send(.selectTab(.friends))
        await store.finish()
        #expect(loads.value == 0)
    }

    @Test("自動の再取得が失敗してもアラートを出さず、表示中の一覧を残す")
    func automaticFailureIsQuiet() async {
        var client = HimatchClient.productionPlaceholder
        client.loadAvailability = { throw Offline() }
        client.loadHostings = { throw Offline() }
        let store = makeStore({ $0.snapshot?.friends = [sato] }, load: { _ in throw Offline() }, client: client)
        await store.send(.autoReloadFriendships)
        await store.receive(\.friendshipLoadFailed)
        await store.send(.autoReloadAvailability)
        await store.receive(\.availabilityLoadFailed)
        #expect(store.state.friendshipLoadError)
        #expect(store.state.availabilityLoadError)
        #expect(store.state.alertMessage == nil)
        #expect(store.state.snapshot?.friends == [sato])
    }

    @Test("前面に戻ったときの再取得は、アラートを出さない自動の取得を使う")
    func foregroundUsesAutomaticReloads() async {
        let store = makeStore(load: { _ in FriendshipSnapshot(inviteCode: nil, friends: [], requests: []) })
        await store.send(.systemActionsForeground)
        await store.receive(\.autoReloadFriendships)
        await store.receive(\.autoReloadAvailability)
    }

    @Test("手動の再取得が失敗したらアラートを出す")
    func manualFailureAlerts() async {
        let store = makeStore(load: { _ in throw Offline() })
        await store.send(.autoReloadFriendships)
        await store.receive(\.friendshipLoadFailed)
        #expect(store.state.alertMessage == nil)
        await store.send(.reloadFriendships)
        await store.receive(\.friendshipLoadFailed)
        #expect(store.state.alertMessage == "通信できません")
    }

    @Test("手動の再取得中に自動の再取得が重なっても、失敗を知らせる")
    func automaticReloadKeepsManualAlert() async {
        let loads = LockIsolated(0)
        let store = makeStore(load: { _ in
            let count = loads.withValue { $0 += 1; return $0 }
            if count == 1 { try await Task.sleep(for: .seconds(60)) }
            throw Offline()
        })
        await store.send(.reloadFriendships)
        await store.send(.autoReloadFriendships)
        await store.receive(\.friendshipLoadFailed)
        #expect(store.state.alertMessage == "通信できません")
    }

    @Test("承認の送信中に前面へ戻っても、送信を取り消さない")
    func automaticReloadDoesNotInterruptMutation() async {
        let request = incoming
        let accepted = FriendshipSnapshot(inviteCode: nil, friends: [sato], requests: [])
        let loads = LockIsolated(0)
        let (gate, release) = AsyncStream<Void>.makeStream()
        let store = makeStore({ $0.snapshot?.requests = [request] }, load: { _ in
            loads.withValue { $0 += 1 }
            throw Offline()
        })
        store.dependencies.friendshipClient.transitionRequest = { _, _, _, _, _ in
            for await _ in gate { break }
            return accepted
        }
        await store.send(.acceptRequest(request.id))
        await store.send(.autoReloadFriendships)
        release.yield()
        await store.receive(\.friendshipMutationCompleted)
        #expect(loads.value == 0)
        #expect(store.state.snapshot?.friends == [sato])
        #expect(!store.state.isLoading)
    }

    @Test("再取得中に承認すると、再取得の読み込み中の表示を残さない")
    func mutationEndsReplacedLoad() async {
        let request = incoming
        let accepted = FriendshipSnapshot(inviteCode: nil, friends: [sato], requests: [])
        let store = makeStore({ $0.snapshot?.requests = [request] }, load: { _ in
            try await Task.sleep(for: .seconds(60))
            throw Offline()
        })
        store.dependencies.friendshipClient.transitionRequest = { _, _, _, _, _ in accepted }
        await store.send(.selectTab(.friends))
        await store.receive(\.autoReloadFriendships)
        #expect(store.state.isFriendshipLoading)
        await store.send(.acceptRequest(request.id))
        await store.receive(\.friendshipMutationCompleted)
        #expect(!store.state.isFriendshipLoading)
        #expect(!store.state.isLoading)
        #expect(store.state.snapshot?.friends == [sato])
    }
}
