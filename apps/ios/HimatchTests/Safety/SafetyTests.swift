import ComposableArchitecture
import Foundation
import Testing
@testable import Himatch

private func person(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))! }
private let base = URL(string: "https://api.example.com/")!

@Suite("Safety HTTP", .serialized)
struct SafetyAdapterTests {
    @Test("ブロック・解除・通報・一覧を本人のトークンと操作IDで送る")
    func requests() async throws {
        let recorded = LockIsolated<[(URLRequest, [String: String]?)]>([])
        let repository = BackendSafetyAdapter(baseURL: base, session: safetySession { request, body in
            let json = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] }
            recorded.withValue { $0.append((request, json)) }
            if request.httpMethod == "GET" {
                return (200, Data(#"{"blocks":[{"userId":"00000000-0000-4000-8000-000000000002","nickname":"B","iconKey":"leaf.fill","blockedAt":"x"}]}"#.utf8))
            }
            return (200, Data("{}".utf8))
        }).repository()
        let operation = UUID(uuidString: "AAAAAAAA-0000-4000-8000-000000000001")!

        try await repository.execute(.block(userID: person(1), name: "A"), operation, "access")
        try await repository.execute(.unblock(userID: person(1), name: "A"), operation, "access")
        try await repository.execute(.report(ReportTarget(userID: person(1), name: "A"), .harassment), operation, "access")
        try await repository.execute(.report(ReportTarget(userID: person(1), name: "A", hostingID: person(9)), .spam), operation, "access")
        let blocked = try await repository.listBlocked("access")

        let requests = recorded.value
        #expect(requests.map { $0.0.httpMethod } == ["POST", "DELETE", "POST", "POST", "GET"])
        #expect(requests.map { $0.0.url?.path } == [
            "/v1/safety/blocks", "/v1/safety/blocks/00000000-0000-4000-8000-000000000001",
            "/v1/safety/reports", "/v1/safety/reports", "/v1/safety/blocks",
        ])
        #expect(requests.allSatisfy { $0.0.value(forHTTPHeaderField: "Authorization") == "Bearer access" })
        #expect(requests[0].1 == ["userId": person(1).uuidString.lowercased(), "operationId": "aaaaaaaa-0000-4000-8000-000000000001"])
        #expect(requests[1].1 == ["operationId": "aaaaaaaa-0000-4000-8000-000000000001"])
        #expect(requests[2].1?["reason"] == "harassment")
        #expect(requests[2].1?["hostingId"] == nil)
        #expect(requests[3].1?["hostingId"] == person(9).uuidString.lowercased())
        #expect(blocked == [BlockedPerson(id: person(2), nickname: "B", iconKey: "leaf.fill")])
    }

    @Test("応答を、認証・削除中・できない・食い違い・結果不明に分ける")
    func errors() async {
        for (status, body, expected) in [
            (401, "{}", SafetyFailure.unauthorized),
            (403, #"{"error":{"code":"account_deletion_in_progress"}}"#, .deletionInProgress),
            (404, #"{"error":{"code":"safety_unavailable"}}"#, .unavailable),
            (400, #"{"error":{"code":"safety_invalid"}}"#, .unavailable),
            (409, #"{"error":{"code":"safety_conflict"}}"#, .conflict),
            (503, "down", .ambiguous),
            (404, "not json", .ambiguous),
        ] {
            let repository = BackendSafetyAdapter(baseURL: base, session: safetySession { _, _ in (status, Data(body.utf8)) }).repository()
            await #expect(throws: expected) { try await repository.execute(.block(userID: person(1), name: "A"), UUID(), "access") }
        }
        let broken = BackendSafetyAdapter(baseURL: base, session: safetySession { _, _ in (200, Data("{}".utf8)) }).repository()
        await #expect(throws: SafetyFailure.ambiguous) { _ = try await broken.listBlocked("access") }
    }
}

private final class SafetyURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest, Data?) throws -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var body = request.httpBody
        if body == nil, let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let read = stream.read(&buffer, maxLength: buffer.count)
                if read <= 0 { break }
                data.append(buffer, count: read)
            }
            stream.close()
            body = data
        }
        do {
            let (status, data) = try Self.handler?(request, body) ?? (500, Data())
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() { }
}

private func safetySession(_ handler: @escaping @Sendable (URLRequest, Data?) throws -> (Int, Data)) -> URLSession {
    SafetyURLProtocol.handler = handler
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [SafetyURLProtocol.self]
    return URLSession(configuration: configuration)
}

@MainActor
@Suite("通報とブロックの状態")
struct SafetyFeatureTests {
    private func store(_ execute: @escaping @Sendable (SafetyCommand, UUID, String) async throws -> Void) -> TestStoreOf<SafetyFeature> {
        TestStore(initialState: SafetyFeature.State(ownerID: "user-1")) { SafetyFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.safetyEffects.execute = execute
        }
    }

    @Test("通報が受理されると受付番号を出し、ブロックは別の操作として選べる")
    func reportAccepted() async {
        let sent = LockIsolated<[SafetyCommand]>([])
        let store = store { command, _, _ in sent.withValue { $0.append(command) } }
        let target = ReportTarget(userID: person(1), name: "A", hostingID: person(9))
        let pending = SafetyFeature.Pending(command: .report(target, .spam), operationID: UUID(0))
        await store.send(.reportTapped(target, .spam, .main)) { $0.pending = pending; $0.isSending = true }
        await store.receive(\.completed) {
            $0.pending = nil
            $0.isSending = false
            $0.notice = .reported(receipt: "00000000", userID: person(1), name: "A")
        }
        #expect(sent.value == [.report(target, .spam)]) // reporting does not block (2.1)
        await store.send(.noticeDismissed) { $0.notice = nil }
        await store.send(.blockTapped(userID: person(1), name: "A", .main)) {
            $0.blockConfirmation = .init(userID: person(1), name: "A")
        }
        await store.send(.blockCancelled) { $0.blockConfirmation = nil }
    }

    @Test("結果が不明なら受付済みにせず、再送は同じ操作IDを使う")
    func ambiguousRetry() async {
        let ids = LockIsolated<[UUID]>([])
        let fail = LockIsolated(true)
        let store = store { _, id, _ in
            ids.withValue { $0.append(id) }
            if fail.value { throw SafetyFailure.ambiguous }
        }
        let target = ReportTarget(userID: person(1), name: "A")
        let pending = SafetyFeature.Pending(command: .report(target, .other), operationID: UUID(0))
        await store.send(.reportTapped(target, .other, .main)) { $0.pending = pending; $0.isSending = true }
        await store.receive(\.failed) { $0.isSending = false; $0.notice = .failed("通信を確認できませんでした。", retryable: true) }
        fail.setValue(false)
        await store.send(.retryTapped) { $0.notice = nil; $0.isSending = true }
        await store.receive(\.completed) {
            $0.pending = nil
            $0.isSending = false
            $0.notice = .reported(receipt: "00000000", userID: person(1), name: "A")
        }
        #expect(ids.value == [UUID(0), UUID(0)])
    }

    @Test("ブロックは固定効果を確認してから送り、完了で所有機能へ再取得を伝える")
    func blockConfirmed() async {
        let store = store { _, _, _ in }
        await store.send(.blockTapped(userID: person(1), name: "A", .main)) { $0.blockConfirmation = .init(userID: person(1), name: "A") }
        let pending = SafetyFeature.Pending(command: .block(userID: person(1), name: "A"), operationID: UUID(0))
        await store.send(.blockConfirmed) { $0.blockConfirmation = nil; $0.pending = pending; $0.isSending = true }
        await store.receive(\.completed) { $0.pending = nil; $0.isSending = false; $0.notice = .blocked(name: "A") }
        await store.receive(\.delegate.relationshipsChanged)
    }

    @Test("解除すると一覧から外し、再取得を伝える。できない操作は再送させない")
    func unblockAndRefusal() async {
        var state = SafetyFeature.State(ownerID: "user-1")
        let blocked = BlockedPerson(id: person(1), nickname: "A", iconKey: "leaf.fill")
        state.blocked = [blocked]
        let refuse = LockIsolated(false)
        let store = TestStore(initialState: state) { SafetyFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.safetyEffects.execute = { _, _, _ in if refuse.value { throw SafetyFailure.unavailable } }
        }
        await store.send(.unblockTapped(blocked)) { $0.surface = .settings; $0.unblockConfirmation = blocked }
        let pending = SafetyFeature.Pending(command: .unblock(userID: person(1), name: "A"), operationID: UUID(0))
        await store.send(.unblockConfirmed) { $0.unblockConfirmation = nil; $0.pending = pending; $0.isSending = true }
        await store.receive(\.completed) { $0.pending = nil; $0.isSending = false; $0.notice = .unblocked(name: "A"); $0.blocked = [] }
        await store.receive(\.delegate.relationshipsChanged)

        refuse.setValue(true)
        await store.send(.noticeDismissed) { $0.notice = nil }
        let report = SafetyFeature.Pending(command: .report(ReportTarget(userID: person(2), name: "B"), .spam), operationID: UUID(1))
        await store.send(.reportTapped(ReportTarget(userID: person(2), name: "B"), .spam, .main)) {
            $0.surface = .main; $0.pending = report; $0.isSending = true
        }
        await store.receive(\.failed) { $0.pending = nil; $0.isSending = false; $0.notice = .failed("この操作はできません。", retryable: false) }
    }

    @Test("認証が切れたら上位へ伝え、別の持ち主の結果は捨てる")
    func authenticationAndOwner() async {
        let store = store { _, _, _ in throw SafetyFailure.unauthorized }
        await store.send(.blockTapped(userID: person(1), name: "A", .main)) { $0.blockConfirmation = .init(userID: person(1), name: "A") }
        let pending = SafetyFeature.Pending(command: .block(userID: person(1), name: "A"), operationID: UUID(0))
        await store.send(.blockConfirmed) { $0.blockConfirmation = nil; $0.pending = pending; $0.isSending = true }
        await store.receive(\.failed) { $0.pending = nil; $0.isSending = false }
        await store.receive(\.delegate.authenticationInvalidated)
        await store.send(.completed(pending, owner: "user-2"))
    }
}

@MainActor
@Suite("通報・ブロックとアプリ")
struct SafetyAppTests {
    private func appStore(loads: LockIsolated<Int>, invitations: [Hosting] = []) -> TestStoreOf<AppFeature> {
        var state = AppFeature.State()
        state.route = .main
        state.authenticationSession = AuthenticationSession(userID: "user-1", accessToken: "access")
        var snapshot = AppSnapshot.empty()
        snapshot.friends = [FriendProfile(id: person(1), displayName: "A", icon: "leaf.fill")]
        snapshot.invitations = invitations
        state.snapshot = snapshot
        state.invitationHints.ownerID = "user-1"
        state.safety.ownerID = "user-1"
        let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
            $0.himatchClient = .productionPlaceholder
            $0.firstMatchLocalStore = .inMemory()
            $0.uuid = .incrementing
            $0.continuousClock = ImmediateClock()
            $0.date.now = Date(timeIntervalSince1970: 1_796_605_200)
            $0.safetyEffects.execute = { _, _, _ in }
            $0.invitationHintEffects.load = { _ in loads.withValue { $0 += 1 }; return HintSnapshot(acknowledged: true, hints: []) }
        }
        store.exhaustivity = .off
        return store
    }

    @Test("ブロックの完了で友達・お誘い・ヒントを取り直す")
    func blockReloads() async {
        let loads = LockIsolated(0)
        let store = appStore(loads: loads)
        await store.send(.safety(.blockTapped(userID: person(1), name: "A", .main)))
        await store.send(.safety(.blockConfirmed))
        await store.receive(\.safety.delegate.relationshipsChanged)
        await store.receive(\.reloadFriendships)
        await store.receive(\.reloadHostings)
        await store.receive(\.invitationHints.loaded)
        #expect(loads.value == 1)
    }

    @Test("ブロックで友達から外れた相手のプロフィールを閉じる")
    func blockClosesProfile() async throws {
        let store = appStore(loads: LockIsolated(0))
        let friend = try #require(store.state.snapshot?.friends.first)
        let other = FriendProfile(id: person(2), displayName: "B", icon: "leaf.fill")
        await store.send(.friendshipsLoaded(FriendshipSnapshot(inviteCode: nil, friends: [friend, other], requests: []), userID: "user-1"))

        await store.send(.friendsPathChanged([friend]))
        // Losing someone else keeps the open profile.
        await store.send(.friendshipsLoaded(FriendshipSnapshot(inviteCode: nil, friends: [friend], requests: []), userID: "user-1"))
        #expect(store.state.friendsPath == [friend])

        await store.send(.friendshipsLoaded(FriendshipSnapshot(inviteCode: nil, friends: [], requests: []), userID: "user-1"))
        #expect(store.state.friendsPath.isEmpty)
    }

    @Test("届いたお誘いからの通報は返事の画面を閉じ、主催者とお誘いを対象にする")
    func reportFromInvitation() async {
        let host = FriendProfile(id: person(1), displayName: "A", icon: "leaf.fill")
        let start = Date(timeIntervalSince1970: 1_796_605_200 + 7200)
        let invitation = Hosting(
            id: person(9), mode: .online, area: nil, category: nil,
            candidateRange: TimeIntervalRange(start: start, end: start.addingTimeInterval(7200)),
            requiredDuration: 3600, friends: [], participants: [], status: .recruiting, isHostedByMe: false, host: host
        )
        let store = appStore(loads: LockIsolated(0), invitations: [invitation])
        await store.send(.openReply(invitation.id))
        await store.send(.reply(.presented(.reportTapped(.spam))))
        await store.receive(\.reply.presented.delegate)
        #expect(store.state.reply == nil)
        await store.receive(\.safety.reportTapped)
        #expect(store.state.safety.pending?.command == .report(ReportTarget(userID: person(1), name: "A", hostingID: person(9)), .spam))
    }

    @Test("アカウントの境界で通報・ブロックの状態を消す")
    func accountBoundary() async {
        let store = appStore(loads: LockIsolated(0))
        await store.send(.safety(.blockTapped(userID: person(1), name: "A", .main)))
        await store.send(.authenticationInvalidated("x"))
        #expect(store.state.safety == SafetyFeature.State())
    }
}
