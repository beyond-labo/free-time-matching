import ComposableArchitecture
import Foundation
import Testing
@testable import Himatch

private let tokyo: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    return calendar
}()
/// 2026-12-07 10:00 Asia/Tokyo (a Monday).
private let monday = Date(timeIntervalSince1970: 1_796_605_200)
private func friend(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))! }
private func hint(_ n: Int, startHours: Double, hours: Double = 2) -> InvitationHint {
    let start = monday.addingTimeInterval(startHours * 3600)
    return InvitationHint(friendID: friend(n), nickname: "F\(n)", iconKey: "leaf.fill",
                          range: TimeIntervalRange(start: start, end: start.addingTimeInterval(hours * 3600)))
}
private func profile(_ n: Int) -> FriendProfile { FriendProfile(id: friend(n), displayName: "F\(n)", icon: "leaf.fill") }

@Suite("InvitationHintPolicy")
struct InvitationHintPolicyTests {
    @Test("ホームには承認済みの友達のヒントを開始の早い順に3件まで出し、終わったものを除く")
    func homeHints() {
        let snapshot = HintSnapshot(acknowledged: true, hints: [
            hint(1, startHours: 30), hint(2, startHours: 5), hint(3, startHours: -3, hours: 2), // ended
            hint(4, startHours: 10), hint(5, startHours: 20), hint(6, startHours: 1),
        ])
        let friends = [1, 2, 3, 4, 5].map(profile) // 6 is no longer an approved friend
        let result = InvitationHintPolicy.homeHints(snapshot, friends: friends, now: monday)
        #expect(result.map(\.friendID) == [friend(2), friend(4), friend(5)])
        #expect(InvitationHintPolicy.homeHints(nil, friends: friends, now: monday).isEmpty)
    }

    @Test("時間の候補は選んだ友達のヒントを2件まで、既存の候補より先に置く")
    func timeCandidates() {
        let snapshot = HintSnapshot(acknowledged: true, hints: [hint(1, startHours: 30), hint(2, startHours: 4), hint(3, startHours: 6), hint(4, startHours: 2)])
        let hints = InvitationHintPolicy.timeCandidates(snapshot, selectedFriendIDs: [friend(1), friend(2), friend(3)], now: monday, calendar: tokyo)
        #expect(hints.map(\.kind) == [.hint(friendID: friend(2), nickname: "F2"), .hint(friendID: friend(3), nickname: "F3")])
        #expect(hints.first?.title == "F2さんも空いていそう")

        let all = TimeCandidatePolicy.candidates(now: monday, calendar: tokyo, availability: [], activeHostingRanges: [], hints: hints)
        let plain = TimeCandidatePolicy.candidates(now: monday, calendar: tokyo, availability: [], activeHostingRanges: [])
        // Ranges get a fresh identifier on every build, so compare what the user sees.
        let shape = { (items: [TimeCandidate]) in items.map { "\($0.id) \($0.range.start) \($0.range.end)" } }
        #expect(shape(Array(all.prefix(2))) == shape(hints))
        #expect(shape(Array(all.dropFirst(2))) == shape(plain))
        #expect(!plain.isEmpty)
    }

    @Test("ヒントと同じ区間のあなたの暇は重ねて出さず、区間の違う暇は残す")
    func availabilityMatchingHintIsNotRepeated() {
        let hints = InvitationHintPolicy.timeCandidates(HintSnapshot(acknowledged: true, hints: [hint(1, startHours: 34)]),
                                                        selectedFriendIDs: [friend(1)], now: monday, calendar: tokyo)
        let same = AvailabilitySlot(interval: .init(start: monday.addingTimeInterval(34 * 3600), end: monday.addingTimeInterval(36 * 3600)), category: .game)
        let other = AvailabilitySlot(interval: .init(start: monday.addingTimeInterval(50 * 3600), end: monday.addingTimeInterval(52 * 3600)), category: .game)
        let all = TimeCandidatePolicy.candidates(now: monday, calendar: tokyo, availability: [same, other], activeHostingRanges: [], hints: hints)
        #expect(!all.contains { $0.kind == .availability(same.id) })
        #expect(all.contains { $0.kind == .availability(other.id) })
        #expect(all.first?.isHint == true)
    }

    @Test("始まったヒントは次の15分から、残りが1時間未満なら候補にしない")
    func clamp() {
        let started = InvitationHint(friendID: friend(1), nickname: "F1", iconKey: "leaf.fill",
                                     range: TimeIntervalRange(start: monday.addingTimeInterval(-3600), end: monday.addingTimeInterval(7200)))
        let ending = InvitationHint(friendID: friend(2), nickname: "F2", iconKey: "leaf.fill",
                                    range: TimeIntervalRange(start: monday.addingTimeInterval(-3600), end: monday.addingTimeInterval(1800)))
        let now = monday.addingTimeInterval(5 * 60)
        let result = InvitationHintPolicy.timeCandidates(HintSnapshot(acknowledged: true, hints: [started, ending]),
                                                         selectedFriendIDs: [friend(1), friend(2)], now: now, calendar: tokyo)
        #expect(result.count == 1)
        #expect(result.first?.range.start == monday.addingTimeInterval(15 * 60))
    }
}

@Suite("Invitation hint HTTP", .serialized)
struct InvitationHintAdapterTests {
    @Test("本人のトークンでヒントを取得し、友達と区間だけを読む")
    func load() async throws {
        let recorded = LockIsolated<[URLRequest]>([])
        let body = #"{"acknowledged":true,"hints":[{"friend":{"id":"00000000-0000-4000-8000-000000000001","nickname":"F1","iconKey":"leaf.fill","category":"game"},"start":"2026-12-07T04:00:00.000Z","end":"2026-12-07T06:00:00Z"},{"friend":{"id":"00000000-0000-4000-8000-000000000002","nickname":"F2","iconKey":"leaf.fill"},"start":"2026-12-07T06:00:00Z","end":"2026-12-07T06:00:00Z"}]}"#
        let sharing = #"{"acknowledged":false,"visible":false,"friends":[{"friendId":"00000000-0000-4000-8000-000000000001","category":"game","intervals":[{"start":"2026-12-07T04:00:00.000Z","end":"2026-12-07T09:00:00Z"},{"start":"2026-12-07T10:00:00Z","end":"2026-12-07T10:00:00Z"}]}]}"#
        let repository = BackendInvitationHintAdapter(baseURL: URL(string: "https://api.example.com/")!, session: hintSession { request, _ in
            recorded.withValue { $0.append(request) }
            return (200, Data((request.url?.path == "/v1/friend-availability" ? sharing : body).utf8))
        }).repository()
        let snapshot = try await repository.load("access")
        #expect(Set(recorded.value.compactMap { $0.url?.path }) == ["/v1/invitation-hints", "/v1/friend-availability"])
        #expect(recorded.value.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer access" })
        #expect(snapshot.friendTimes[friend(1)]?.count == 1) // an empty range is dropped
        #expect(snapshot.friendTimes[friend(1)]?.first?.duration == 5.0 * 3600)
        let request = try #require(recorded.value.first)
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access")
        #expect(!snapshot.acknowledged) // the notice, not the hints' own flag
        #expect(!snapshot.visibleToFriends)
        #expect(snapshot.hints.count == 1) // an empty range is dropped
        #expect(snapshot.hints.first?.friendID == friend(1))
        #expect(snapshot.hints.first?.range.start == Date(timeIntervalSince1970: 1_796_616_000))
    }

    @Test("確認を送り、認証と障害を区別する")
    func acknowledgeAndErrors() async throws {
        let recorded = LockIsolated<[URLRequest]>([])
        let repository = BackendInvitationHintAdapter(baseURL: URL(string: "https://api.example.com/")!, session: hintSession { request, _ in
            recorded.withValue { $0.append(request) }
            return (200, Data(#"{"acknowledged":true}"#.utf8))
        }).repository()
        try await repository.acknowledge("access")
        #expect(recorded.value.first?.url?.path == "/v1/friend-availability/acknowledgement")
        #expect(recorded.value.first?.httpMethod == "POST")

        let visibility = BackendInvitationHintAdapter(baseURL: URL(string: "https://api.example.com/")!, session: hintSession { request, _ in
            recorded.withValue { $0.append(request) }
            return (200, Data(#"{"visible":false}"#.utf8))
        }).repository()
        try await visibility.setVisible(false, "access")
        #expect(recorded.value.last?.url?.path == "/v1/friend-availability/visibility")
        #expect(recorded.value.last?.httpMethod == "PUT")
        // The server answered with the other value: not saved.
        await #expect(throws: InvitationHintFailure.unavailable) { try await visibility.setVisible(true, "access") }

        for (status, body, expected) in [
            (401, "{}", InvitationHintFailure.unauthorized),
            (403, #"{"error":{"code":"account_deletion_in_progress"}}"#, .unavailable),
            (503, "private details", .unavailable),
            (200, #"{"hints":[]}"#, .unavailable),
        ] {
            let failing = BackendInvitationHintAdapter(baseURL: URL(string: "https://api.example.com/")!, session: hintSession { _, _ in
                (status, Data(body.utf8))
            }).repository()
            await #expect(throws: expected) { _ = try await failing.load("access") }
        }
    }
}

private final class HintURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest, Data?) throws -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let (status, data) = try Self.handler?(request, request.httpBody) ?? (500, Data())
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() { }
}

private func hintSession(_ handler: @escaping @Sendable (URLRequest, Data?) throws -> (Int, Data)) -> URLSession {
    HintURLProtocol.handler = handler
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [HintURLProtocol.self]
    return URLSession(configuration: configuration)
}

@Suite("Availability meaning")
struct AvailabilityMeaningTests {
    @Test("説明は一文と9行で、アプリの文字列に「非公開」が残らない")
    func noPrivateWording() throws {
        #expect(AvailabilityMeaning.lines.count == 9)
        #expect(!AvailabilityMeaning.line.contains("非公開"))
        // Scan the app's Swift sources: every string literal shown to people lives there.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Himatch")
        let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var offenders: [String] = []
        var scanned = 0
        for case let url as URL in files where url.pathExtension == "swift" {
            scanned += 1
            let text = try String(contentsOf: url, encoding: .utf8)
            // Only quoted text counts; comments may explain the history.
            for line in text.split(separator: "\n") where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
                if line.contains("非公開"), line.contains("\"") { offenders.append(url.lastPathComponent) }
            }
        }
        #expect(scanned > 50)
        #expect(offenders.isEmpty, "\(offenders)")
    }
}

@Suite("Home の「合いそう」")
struct HomeMatchHintTests {
    private func appSnapshot(_ friends: [Int]) -> AppSnapshot {
        var value = AppSnapshot.empty()
        value.friends = friends.map(profile)
        return value
    }

    @Test("ヒントは誘うカードに出て、お知らせの件数に数えない。選んだ友達のヒントが「いつ？」の先頭に入る")
    func dashboard() throws {
        let hints = HintSnapshot(acknowledged: true, hints: [hint(1, startHours: 30), hint(2, startHours: 4)])
        let plain = HomeDashboard.make(snapshot: appSnapshot([1, 2]), record: FirstMatchRecord(), now: monday, calendar: tokyo)
        let home = HomeDashboard.make(snapshot: appSnapshot([1, 2]), hints: hints, selectedFriendIDs: [friend(1)],
                                      record: FirstMatchRecord(), now: monday, calendar: tokyo)
        #expect(home.noticeCount == plain.noticeCount)
        guard case let .invite(matchHints, candidates) = home.sections.first(where: { $0.kind == "invite" }),
              case let .invite(noHints, plainCandidates) = plain.sections.first(where: { $0.kind == "invite" }) else {
            Issue.record("invite card missing"); return
        }
        #expect(matchHints.map(\.friendID) == [friend(2), friend(1)])
        #expect(noHints.isEmpty)
        #expect(candidates.first?.kind == .hint(friendID: friend(1), nickname: "F1"))
        #expect(candidates.count == plainCandidates.count + 1)
    }

    private func cue(_ snapshot: AppSnapshot, hints: HintSnapshot?, known: Bool = true) -> HomeDashboard.AvailabilityCue? {
        HomeDashboard.make(snapshot: snapshot, hints: hints, availabilityKnown: known,
                           record: FirstMatchRecord(), now: monday, calendar: tokyo).availabilityCue
    }

    private func slot(startHours: Double) -> AvailabilitySlot {
        AvailabilitySlot(id: UUID(), interval: hint(1, startHours: startHours).range)
    }

    @Test("友達がいて今後の暇がなければ登録へ誘い、友達0人・読み込み前・ヒントありでは出さない")
    func registerCue() {
        let none = HintSnapshot(acknowledged: true, hints: [])
        var app = appSnapshot([1])
        #expect(cue(app, hints: none) == .register)
        // Hints may fail to load; the entry depends only on the user's own free time.
        #expect(cue(app, hints: nil) == .register)
        #expect(cue(app, hints: none, known: false) == nil)
        #expect(cue(app, hints: HintSnapshot(acknowledged: true, hints: [hint(1, startHours: 4)])) == nil)
        #expect(cue(appSnapshot([]), hints: none) == nil)
        app.availability = [slot(startHours: -5)]
        #expect(cue(app, hints: none) == .register)
    }

    @Test("暇を登録済みなら、ヒントが0件と分かったときだけ「見つかると出る」と示す")
    func noMatchCue() {
        var app = appSnapshot([1])
        app.availability = [slot(startHours: 4)]
        #expect(cue(app, hints: HintSnapshot(acknowledged: true, hints: [])) == .noMatchYet)
        #expect(cue(app, hints: nil) == nil)
        #expect(cue(app, hints: HintSnapshot(acknowledged: false, hints: [])) == .noMatchYet) // the notice gates nothing
        #expect(cue(app, hints: HintSnapshot(acknowledged: true, hints: [hint(1, startHours: 4)])) == nil)
    }

    @Test("行の読み上げは名前・日時・空いていそうを1文で読む")
    func spokenLabel() {
        #expect(MatchHintSection.spokenLabel(hint(1, startHours: 4), when: "今日 14:00〜16:00") == "F1さん、今日 14:00〜16:00、空いていそう")
        #expect(MatchHintSection.infoLines.count == 2)
    }
}

@MainActor
@Suite("ヒントの状態")
struct InvitationHintFeatureTests {
    @Test("有効にすると取得し、失敗では区分を消し、古い結果と別の持ち主の結果を捨てる")
    func loadAndFailure() async {
        let first = HintSnapshot(acknowledged: true, hints: [hint(1, startHours: 4)])
        let responses = LockIsolated<[Result<HintSnapshot, InvitationHintFailure>]>([
            .success(first),
            .failure(.unavailable),
        ])
        let store = TestStore(initialState: InvitationHintFeature.State()) { InvitationHintFeature() } withDependencies: {
            $0.invitationHintEffects.load = { _ in try responses.withValue { $0.removeFirst() }.get() }
        }
        await store.send(.activate("user-1")) { $0.ownerID = "user-1"; $0.revision = 1 }
        await store.receive(\.refresh) { $0.revision = 2 }
        await store.receive(\.loaded) { $0.snapshot = first }
        await store.send(.refresh) { $0.revision = 3 }
        await store.receive(\.loaded) { $0.snapshot = nil }
        await store.send(.loaded(HintSnapshot(acknowledged: true, hints: []), owner: "user-1", revision: 2))
        await store.send(.loaded(HintSnapshot(acknowledged: true, hints: []), owner: "user-2", revision: 3))
    }

    @Test("取り直しは前の取得を取り消さず、後から届いた古い結果を捨てる")
    func refreshDoesNotCancelTheOther() async {
        // Two loads may begin in either order. If one cancelled the other, the newest could be lost for good.
        let old = HintSnapshot(acknowledged: true, hints: [])
        let new = HintSnapshot(acknowledged: true, hints: [hint(1, startHours: 4)])
        let calls = LockIsolated(0)
        let firstWasCancelled = LockIsolated<Bool?>(nil)
        let (started, startedContinuation) = AsyncStream<Void>.makeStream()
        let (gate, gateContinuation) = AsyncStream<Void>.makeStream()
        let store = TestStore(initialState: InvitationHintFeature.State(ownerID: "user-1")) {
            InvitationHintFeature()
        } withDependencies: {
            $0.invitationHintEffects.load = { _ in
                let call = calls.withValue { $0 += 1; return $0 }
                guard call == 1 else { return new }
                startedContinuation.finish()
                for await _ in gate {}
                firstWasCancelled.setValue(Task.isCancelled)
                return old
            }
        }
        await store.send(.refresh) { $0.revision = 1 }
        for await _ in started {}
        await store.send(.refresh) { $0.revision = 2 }
        await store.receive(\.loaded) { $0.snapshot = new }
        gateContinuation.finish()
        await store.receive(\.loaded)
        #expect(firstWasCancelled.value == false)
        #expect(store.state.snapshot == new)
    }
}

@MainActor
@Suite("誘うカードのヒントの選択と再取得")
struct HomeHintSelectionTests {
    private func store(hints: HintSnapshot, loads: LockIsolated<Int>) -> TestStoreOf<AppFeature> {
        var state = AppFeature.State()
        state.route = .main
        state.authenticationSession = AuthenticationSession(userID: "user-1", accessToken: "access")
        var snapshot = AppSnapshot.empty()
        snapshot.friends = [profile(1), profile(2)]
        state.snapshot = snapshot
        state.invitationHints.ownerID = "user-1"
        state.invitationHints.snapshot = hints
        let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
            $0.himatchClient = .productionPlaceholder
            $0.firstMatchLocalStore = .inMemory()
            $0.date.now = monday
            $0.calendar = tokyo
            $0.uuid = .incrementing
            $0.continuousClock = ImmediateClock()
            $0.invitationHintEffects.load = { _ in loads.withValue { $0 += 1 }; return hints }
        }
        store.exhaustivity = .off
        return store
    }

    @Test("ヒントを押すとその友達1人と時間が選ばれ、そのあと友達も時間も変えられる")
    func selectHint() async throws {
        let hints = HintSnapshot(acknowledged: true, hints: [hint(1, startHours: 4)])
        let store = store(hints: hints, loads: LockIsolated(0))
        await store.send(.inviteFriendToggled(friend(2)))
        await store.send(.inviteHintSelected(hints.hints[0]))
        #expect(store.state.homeInvite.friendIDs == [friend(1)])
        guard case let .candidate(chosen) = store.state.homeInvite.time else { Issue.record("time not chosen"); return }
        #expect(chosen.kind == .hint(friendID: friend(1), nickname: "F1"))
        #expect(chosen.range.start == monday.addingTimeInterval(4 * 3600))
        #expect(store.state.homeInvite.invitationStart != nil)

        await store.send(.inviteFriendToggled(friend(2)))
        #expect(store.state.homeInvite.friendIDs == [friend(1), friend(2)])
        #expect(store.state.homeInvite.time == .candidate(chosen)) // still offered: friend 1 is still chosen
        await store.send(.inviteTimeSelected(.custom))
        #expect(store.state.homeInvite.time == .custom)
    }

    @Test("ヒントが消えるとヒントの時間を外す")
    func hintDisappears() async {
        let hints = HintSnapshot(acknowledged: true, hints: [hint(1, startHours: 4)])
        let store = store(hints: hints, loads: LockIsolated(0))
        await store.send(.inviteHintSelected(hints.hints[0]))
        await store.send(.invitationHints(.loaded(nil, owner: "user-1", revision: store.state.invitationHints.revision)))
        #expect(store.state.homeInvite.friendIDs == [friend(1)])
        #expect(store.state.homeInvite.time == nil)
    }

    @Test("ホームの表示・引き下げ・お誘いの変更でヒントを取り直す")
    func refreshTriggers() async {
        let loads = LockIsolated(0)
        let store = store(hints: HintSnapshot(acknowledged: true, hints: []), loads: loads)
        await store.send(.homeAppeared)
        await store.receive(\.invitationHints.loaded)
        await store.send(.homeRefreshed)
        await store.receive(\.invitationHints.loaded)
        await store.send(.snapshotMutationCompleted(store.state.snapshot!))
        await store.receive(\.invitationHints.loaded)
        #expect(loads.value == 3)
    }

    @Test("アカウントの境界でヒントの状態を消す")
    func accountBoundary() async {
        let store = store(hints: HintSnapshot(acknowledged: true, hints: [hint(1, startHours: 4)]), loads: LockIsolated(0))
        await store.send(.authenticationInvalidated("x"))
        #expect(store.state.invitationHints.snapshot == nil)
        #expect(store.state.invitationHints.ownerID == nil)
    }
}

@MainActor
@Suite("ヒントからのお誘い")
struct HintInvitationOriginTests {
    private func composer(_ hint: InvitationHint) -> (InvitationComposerFeature.State, TimeCandidate) {
        let snapshot = HintSnapshot(acknowledged: true, hints: [hint])
        var app = AppSnapshot.empty()
        app.friends = [profile(1), profile(2)]
        let candidates = HomeDashboard.inviteCandidates(app, hints: snapshot, selectedFriendIDs: [friend(1)], now: monday, calendar: tokyo)
        let chosen = candidates[0]
        var state = InvitationComposerFeature.State(
            start: .home(friendIDs: [friend(1)], time: .candidate(chosen)), friends: app.friends, availability: [],
            candidates: candidates, lastMeeting: LastMeeting(mode: .online, area: nil), now: monday, operationID: UUID(9)
        )
        state.mode = .online
        return (state, chosen)
    }

    @Test("作成画面は友達と時間を選んだ状態で開き、ヒントのまま送ると hint、時間を変えると付けない")
    func origin() async {
        let (state, chosen) = composer(hint(1, startHours: 4))
        #expect(state.selectedFriendIDs == [friend(1)])
        #expect(state.selectedCandidateID == chosen.id)
        #expect(state.range?.start == chosen.range.start)
        #expect(state.sendsHintTime)

        let store = TestStore(initialState: state) { InvitationComposerFeature() }
        store.exhaustivity = .off
        await store.send(.submitTapped)
        await store.receive(\.delegate.submit, HostingDraft(
            mode: .online, area: nil, category: nil, start: chosen.range.start, duration: chosen.range.duration,
            friends: [profile(1)], availabilityMetadata: state.availabilityMetadata,
            availabilityCategory: state.availabilityMetadata.category, availabilityVisibility: state.availabilityMetadata.visibility,
            operationID: UUID(9), origin: .hint
        ))

        var changed = state
        changed.range = QuarterRange(start: chosen.range.start, end: chosen.range.end.addingTimeInterval(900))
        #expect(!changed.sendsHintTime)
        var other = state
        other.selectedCandidateID = other.candidates.first { !$0.isHint }?.id
        #expect(!other.sendsHintTime)
    }
}

@MainActor
@Suite("友達に暇を見せる")
struct AvailabilitySharingTests {
    private let unread = HintSnapshot(acknowledged: false, hints: [])

    private func state(_ snapshot: HintSnapshot? = nil) -> InvitationHintFeature.State {
        var state = InvitationHintFeature.State()
        state.ownerID = "user-1"
        state.snapshot = snapshot
        return state
    }

    @Test("お知らせは1度だけ出し、閉じると既読を送る。送れなくても閉じたままにする")
    func notice() async {
        let sent = LockIsolated<[String]>([])
        let store = TestStore(initialState: state()) { InvitationHintFeature() } withDependencies: {
            $0.invitationHintEffects.acknowledge = { owner in
                sent.withValue { $0.append(owner) }
                throw InvitationHintFailure.unavailable
            }
        }
        await store.send(.loaded(unread, owner: "user-1", revision: 0)) {
            $0.snapshot = unread
            $0.promptShown = true
            $0.promptPresented = true
        }
        await store.send(.noticeClosed) { $0.promptPresented = false }
        await store.finish()
        #expect(sent.value == ["user-1"])
        await store.send(.loaded(unread, owner: "user-1", revision: 0)) // not shown again in this launch
        await store.send(.noticeClosed)
        #expect(AvailabilityMeaningPrompt.points.count == 4)
    }

    @Test("オフを保存すると取り直し、変更前に始まった読み込みでは戻らない")
    func turnOff() async {
        let on = HintSnapshot(acknowledged: true, hints: [])
        let off = HintSnapshot(acknowledged: true, hints: [], visibleToFriends: false)
        let store = TestStore(initialState: state(on)) { InvitationHintFeature() } withDependencies: {
            $0.invitationHintEffects.setVisible = { _, _ in }
            $0.invitationHintEffects.load = { _ in off }
        }
        #expect(store.state.isVisible)
        await store.send(.visibilityToggled(false)) { $0.savingVisibility = false }
        #expect(!store.state.isVisible)
        await store.receive(\.visibilitySaved) {
            $0.savingVisibility = nil
            $0.snapshot = off
        }
        await store.receive(\.refresh) { $0.revision = 1 }
        await store.receive(\.loaded)
        await store.send(.loaded(on, owner: "user-1", revision: 0)) // stale
        #expect(!store.state.isVisible)
    }

    @Test("保存に失敗したら元に戻して知らせ、もう一度変えられる。読み込み前は変えられない")
    func turnOffFails() async {
        let on = HintSnapshot(acknowledged: true, hints: [])
        let store = TestStore(initialState: state(on)) { InvitationHintFeature() } withDependencies: {
            $0.invitationHintEffects.setVisible = { _, _ in throw InvitationHintFailure.unavailable }
            $0.invitationHintEffects.load = { _ in on }
        }
        await store.send(.visibilityToggled(false)) { $0.savingVisibility = false }
        await store.receive(\.visibilityFailed) {
            $0.savingVisibility = nil
            $0.visibilityFailed = true
        }
        await store.receive(\.refresh) { $0.revision = 1 }
        await store.receive(\.loaded)
        #expect(store.state.isVisible)
        await store.send(.visibilityToggled(false)) {
            $0.savingVisibility = false
            $0.visibilityFailed = false
        }
        await store.receive(\.visibilityFailed) {
            $0.savingVisibility = nil
            $0.visibilityFailed = true
        }
        await store.receive(\.refresh) { $0.revision = 2 }
        await store.receive(\.loaded)

        let unloaded = TestStore(initialState: state()) { InvitationHintFeature() }
        await unloaded.send(.visibilityToggled(false))
    }
}

@MainActor
@Suite("デモのヒント")
struct DemoHintTests {
    private let now = AvailabilityTestClock.date(day: 1, hour: 16, minute: 0)

    @Test("友達ありのデモは重なる友達だけをヒントにし、お誘い中の相手の時間を除く")
    func scenarioHints() async {
        let fixed = now
        let scenario = HimatchPrototypeScenario(now: now, seed: .withFriends, clock: { fixed })
        let snapshot = await scenario.hintSnapshot()
        #expect(snapshot.acknowledged)
        #expect(snapshot.hints.map(\.nickname) == ["さくら", "ゆい"]) // りく overlaps りく's own invitation
        let own = await scenario.snapshot().availability[0].interval
        #expect(snapshot.hints[0].range.start == own.start && snapshot.hints[0].range.end == own.end)
        #expect(snapshot.hints[1].range.duration == 3600)
        let none = await HimatchPrototypeScenario(now: now, seed: .noFriends, clock: { fixed }).hintSnapshot()
        #expect(none.hints.isEmpty)
    }

    @Test("ヒントからお誘いを送り、デモの友達の参加OKまで進める")
    func hintToAcceptance() async throws {
        let fixed = now
        let scenario = HimatchPrototypeScenario(now: now, seed: .withFriends, clock: { fixed })
        let store = TestStore(initialState: AppFeature.State()) { AppFeature() } withDependencies: {
            $0.demoScenarioClient = .live(scenario)
            $0.invitationHintEffects = .routingDemo(live: .unconfigured, demo: $0.demoScenarioClient.hints)
            $0.firstMatchLocalStore = .inMemory()
            $0.date.now = fixed
            $0.calendar = AvailabilityTestClock.calendar
            $0.uuid = .incrementing
            $0.continuousClock = ImmediateClock()
        }
        store.exhaustivity = .off
        await store.send(.startDemo(.withFriends))
        await store.receive(\.demoSnapshotLoaded)
        await store.send(.saveProfileTapped)
        await store.receive(\.profileSaved)
        await store.receive(\.invitationHints.loaded)
        let hint = try #require(store.state.invitationHints.snapshot?.hints.first)
        #expect(hint.nickname == "さくら")

        await store.send(.inviteHintSelected(hint))
        await store.send(.inviteTapped)
        await store.receive(\.startInvitation)
        #expect(store.state.composer?.sendsHintTime == true)
        await store.send(.composer(.presented(.modeSelected(.online))))
        await store.send(.composer(.presented(.submitTapped)))
        await store.receive(\.hostingCreated)
        let created = try #require(store.state.snapshot?.hostings.first { $0.isHostedByMe && $0.status == .recruiting })
        #expect(created.friends.map(\.displayName) == ["さくら"])
        // The invited friend's hint disappears at the next load (5.4).
        await store.receive(\.invitationHints.loaded)
        #expect(store.state.invitationHints.snapshot?.hints.map(\.nickname) == ["ゆい"])

        await store.send(.demoAcceptanceTapped(created.id))
        await store.receive(\.snapshotMutationCompleted)
        #expect(store.state.snapshot?.hostings.first { $0.id == created.id }?.participants.count == 1)
        // The accepted time is free for neither side any more (11.1, 11.2).
        let accepted = try #require(store.state.snapshot?.promisedTimes.first)
        let after = await scenario.hintSnapshot()
        #expect(!after.hints.contains { $0.range.overlaps(accepted) })
        #expect(after.friendTimes[created.friends[0].id]?.contains { $0.overlaps(accepted) } != true)
    }
}

@MainActor
@Suite("友達の暇")
struct FriendAvailabilityTests {
    private func range(_ startHours: Double, _ hours: Double) -> TimeIntervalRange {
        TimeIntervalRange(start: monday.addingTimeInterval(startHours * 3600), end: monday.addingTimeInterval((startHours + hours) * 3600))
    }

    private var snapshot: HintSnapshot {
        HintSnapshot(acknowledged: true, hints: [hint(1, startHours: 30)], friendTimes: [
            friend(1): [range(30, 3)],
            friend(2): [range(50, 40), range(-3, 2), range(5, 0.5), range(9, 3)],
        ])
    }

    @Test("終わった暇を除いて早い順に返し、ほかの友達の暇と混ぜない")
    func friendTimes() {
        let times = InvitationHintPolicy.friendTimes(snapshot, friendID: friend(2), now: monday)
        #expect(times.map(\.start) == [5, 9, 50].map { monday.addingTimeInterval($0 * 3600) })
        #expect(InvitationHintPolicy.friendTimes(snapshot, friendID: friend(3), now: monday).isEmpty)
        #expect(InvitationHintPolicy.friendTimes(nil, friendID: friend(2), now: monday).isEmpty)
    }

    @Test("1時間未満は誘う候補にせず、24時間を超える暇は24時間で切る")
    func candidate() {
        let make = { InvitationHintPolicy.candidate(friend: profile(2), range: $0, now: monday, calendar: tokyo) }
        #expect(make(range(5, 0.5)) == nil)
        #expect(make(range(50, 40))?.range.duration == 24.0 * 3600)
        #expect(make(range(9, 3))?.title == "F2さんの暇")
    }

    @Test("「いつ？」には、重なる時間のない友達の暇も固定の候補より先に出す")
    func inviteCandidates() {
        var app = AppSnapshot.empty()
        app.friends = [profile(1), profile(2)]
        let both = HomeDashboard.inviteCandidates(app, hints: snapshot, selectedFriendIDs: [friend(1), friend(2)], now: monday, calendar: tokyo)
        #expect(both.prefix(2).map(\.kind) == [
            .hint(friendID: friend(1), nickname: "F1"), .friendAvailability(friendID: friend(2), nickname: "F2"),
        ])
        #expect(both[1].range.start == monday.addingTimeInterval(9 * 3600))
        #expect(both.contains { $0.kind == .tonight })
        let none = HomeDashboard.inviteCandidates(app, hints: snapshot, selectedFriendIDs: [], now: monday, calendar: tokyo)
        #expect(!none.contains { $0.isFromFriend })
    }

    @Test("数日続く暇は終わりの日付まで出す")
    func longRange() {
        #expect(AvailabilityFormatting.friendlyRange(range(0, 24), calendar: tokyo, now: monday) == "今日 10:00〜翌10:00")
        let long = AvailabilityFormatting.friendlyRange(range(0, 72), calendar: tokyo, now: monday)
        #expect(!long.contains("翌"))
        #expect(long.hasSuffix(" 10:00"))
    }

    @Test("プロフィールの暇を押すと、その友達と時間を選んだ作成画面を開き、手動のお誘いとして送る")
    func inviteAtTime() async throws {
        var state = AppFeature.State()
        state.route = .main
        state.authenticationSession = AuthenticationSession(userID: "user-1", accessToken: "access")
        state.snapshot = .empty()
        state.snapshot?.friends = [profile(1), profile(2)]
        state.invitationHints.ownerID = "user-1"
        state.invitationHints.snapshot = snapshot
        let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
            $0.himatchClient = .productionPlaceholder
            $0.firstMatchLocalStore = .inMemory()
            $0.date.now = monday
            $0.calendar = tokyo
            $0.uuid = .incrementing
            $0.continuousClock = ImmediateClock()
        }
        store.exhaustivity = .off
        await store.send(.inviteFriendAtTime(friend(2), range(50, 40)))
        await store.receive(\.startInvitation)
        let composer = try #require(store.state.composer)
        #expect(composer.selectedFriendIDs == [friend(2)])
        #expect(composer.range?.start == monday.addingTimeInterval(50 * 3600))
        #expect(composer.candidates.first?.id == composer.selectedCandidateID)
        #expect(!composer.sendsHintTime)
    }

    @Test("デモでは友達だけの暇を返す")
    func demo() async {
        let now = AvailabilityTestClock.date(day: 1, hour: 16, minute: 0)
        let scenario = HimatchPrototypeScenario(now: now, seed: .withFriends, clock: { now })
        let friends = await scenario.snapshot().friends
        #expect(await Set(scenario.hintSnapshot().friendTimes.keys) == Set(friends.map(\.id)))
        let none = HimatchPrototypeScenario(now: now, seed: .noFriends, clock: { now })
        #expect(await none.hintSnapshot().friendTimes.isEmpty)
    }
}
