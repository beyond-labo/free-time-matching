import ComposableArchitecture
import Foundation
import Testing
@testable import Himatch

/// A friend request goes only to the person whose profile was confirmed (ios-friendship 2.2).
@MainActor
@Suite("Confirmed friend request")
struct ConfirmedFriendRequestTests {
    private static let code = "HIMA-4PGK-Z8KY-B7YL-GHLU"
    private static let otherCode = "HIMA-AAAA-BBBB-CCCC-DDDD"
    private static let candidate = FriendProfile(id: UUID(), displayName: "QAA", icon: "sun.max.fill")

    @Test("照会中に別のコードへ変えると、古い相手を表示せず申請もできない")
    func changingCodeDiscardsLateAnswer() async {
        let lookup = AsyncStream.makeStream(of: Void.self)
        let store = Self.store(lookup: lookup.stream) { _ in
            Issue.record("確認していない相手へ申請した")
        }

        await store.send(.resolveInviteCode) { $0.isLoading = true }
        await store.send(.inviteCodeChanged(Self.otherCode)) { $0.inviteCodeInput = Self.otherCode }
        lookup.continuation.yield()
        await store.receive(\.inviteCodeResolved) { $0.isLoading = false }

        #expect(store.state.friendCandidate == nil)
        await store.send(.sendFriendRequest)
    }

    @Test("照会中にシートを閉じると、開き直しても古い相手を表示せず申請もできない")
    func closingSheetDiscardsLateAnswer() async {
        let lookup = AsyncStream.makeStream(of: Void.self)
        let store = Self.store(lookup: lookup.stream) { _ in
            Issue.record("確認していない相手へ申請した")
        }

        await store.send(.resolveInviteCode) { $0.isLoading = true }
        await store.send(.showAddFriend(false)) {
            $0.addFriendPresented = false
            $0.inviteCodeInput = ""
        }
        lookup.continuation.yield()
        await store.receive(\.inviteCodeResolved) { $0.isLoading = false }

        await store.send(.showAddFriend(true)) { $0.addFriendPresented = true }
        #expect(store.state.friendCandidate == nil)
        await store.send(.sendFriendRequest)
    }

    @Test("照会中に書き方だけを変えても同じコードなら、確認した相手へ申請できる")
    func sameCodeInAnotherSpellingIsKept() async {
        let lookup = AsyncStream.makeStream(of: Void.self)
        let requested = LockIsolated<[String]>([])
        let store = Self.store(lookup: lookup.stream) { code in
            requested.withValue { $0.append(code) }
        }
        store.exhaustivity = .off

        await store.send(.resolveInviteCode)
        await store.send(.inviteCodeChanged(Self.code.lowercased()))
        lookup.continuation.yield()
        await store.receive(\.inviteCodeResolved) {
            $0.friendCandidate = Self.candidate
            $0.isLoading = false
        }

        await store.send(.sendFriendRequest)
        await store.receive(\.friendshipMutationCompleted)
        #expect(requested.value == [Self.code])
    }

    /// The add-friend sheet with `code` typed in. The lookup answers once `lookup` yields.
    private static func store(
        lookup: AsyncStream<Void>,
        onRequest: @escaping @Sendable (String) -> Void
    ) -> TestStoreOf<AppFeature> {
        var state = AppFeature.State()
        state.route = .main
        state.authenticationSession = AuthenticationSession(userID: "user", accessToken: "access")
        state.snapshot = .empty(profileName: "QAB", profileIcon: PresetProfileIcon.sun.rawValue)
        state.addFriendPresented = true
        state.inviteCodeInput = code

        let empty = FriendshipSnapshot(inviteCode: nil, friends: [], requests: [])
        let candidate = Self.candidate
        return TestStore(initialState: state) {
            AppFeature()
        } withDependencies: {
            $0.friendshipClient = FriendshipClient(
                load: { _ in empty },
                rotateCode: { _ in empty },
                resolveCode: { _, _ in
                    for await _ in lookup { break }
                    return candidate
                },
                sendRequest: { code, _, _ in
                    onRequest(code)
                    return empty
                },
                transitionRequest: { _, _, _, _, _ in empty },
                removeFriend: { _, _, _, _ in empty }
            )
        }
    }
}
