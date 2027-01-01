import ComposableArchitecture
import Foundation
import Testing
@testable import Himatch

private let clock = AvailabilityTestClock.self
private func t(_ day: Int, _ hour: Int) -> Date { clock.date(day: day, hour: hour, minute: 0) }

@Suite("最初の友達に見せる内容")
struct FirstFriendOfferTests {
    private let now = t(1, 16)
    private let riku = friend("りく")
    private let mine = AvailabilitySlot(id: UUID(1), interval: TimeIntervalRange(start: t(3, 10), end: t(3, 20)))

    private func range(_ day: Int, _ from: Int, _ to: Int) -> TimeIntervalRange {
        TimeIntervalRange(start: t(day, from), end: t(day, to))
    }

    private func offer(_ hints: HintSnapshot?, mine: [AvailabilitySlot] = [], known: Bool = true) -> FirstFriendMoment.Offer {
        FirstFriendMoment.offer(
            friend: riku, hints: hints, availability: mine, availabilityKnown: known, now: now, calendar: clock.calendar
        )
    }

    @Test("重なる時間、友達の暇、暇の登録、時間を選ぶ、の順に1つだけ出す")
    func priority() {
        let overlap = range(3, 13, 15)
        let hint = InvitationHint(friendID: riku.id, nickname: "りく", iconKey: riku.icon, range: overlap)
        let times = [range(2, 10, 12), range(3, 13, 15), range(4, 10, 12), range(5, 10, 12)]
        #expect(offer(HintSnapshot(acknowledged: true, hints: [hint], friendTimes: [riku.id: times]), mine: [mine]) == .overlap(overlap))
        #expect(offer(HintSnapshot(acknowledged: true, hints: [], friendTimes: [riku.id: times])) == .friendTimes(Array(times.prefix(3))))
        #expect(offer(HintSnapshot(acknowledged: true, hints: [])) == .register)
        #expect(offer(HintSnapshot(acknowledged: true, hints: []), mine: [mine]) == .chooseTime)
        #expect(offer(nil, known: false) == .chooseTime)
    }

    @Test("終わった時間と、残りが1時間未満の時間は出さない")
    func skipsTimesThatCannotBeInvited() {
        let soon = TimeIntervalRange(start: t(1, 15), end: now.addingTimeInterval(30 * 60))
        let snapshot = HintSnapshot(acknowledged: true, hints: [], friendTimes: [riku.id: [range(1, 10, 12), soon]])
        #expect(offer(snapshot, mine: [mine]) == .chooseTime)
    }
}

@MainActor
@Suite("最初の友達とつながった直後のシート")
struct FirstFriendFlowTests {
    private let now = t(1, 16)
    private let riku = friend("りく")
    private let yui = friend("ゆい")

    private func store(
        friends: LockIsolated<[FriendProfile]>, records: FirstMatchLocalStore,
        hints: @escaping @Sendable () -> HintSnapshot = { HintSnapshot(acknowledged: true, hints: []) }
    ) -> TestStoreOf<AppFeature> {
        var state = AppFeature.State()
        state.route = .main
        state.authenticationSession = AuthenticationSession(userID: "user-1", accessToken: "access")
        state.snapshot = .empty()
        var client = HimatchClient.productionPlaceholder
        client.loadAvailability = { [] }
        client.loadHostings = { ([], []) }
        let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
            $0.himatchClient = client
            $0.friendshipClient.load = { _ in FriendshipSnapshot(inviteCode: nil, friends: friends.value, requests: []) }
            $0.invitationHintEffects.load = { _ in hints() }
            $0.notificationEffects.status = { _ in .on }
            $0.firstMatchLocalStore = records
            $0.date.now = now
            $0.calendar = clock.calendar
            $0.uuid = .incrementing
            $0.continuousClock = ImmediateClock()
        }
        store.timeout = .seconds(10)
        store.exhaustivity = .off
        return store
    }

    private func foreground(_ store: TestStoreOf<AppFeature>) async {
        await store.send(.systemActionsForeground)
        await store.finish()
        await store.skipReceivedActions(strict: false)
    }

    @Test("友達0人だったアカウントに友達ができると1度だけ出し、2人目では出さない")
    func shownOnceForFirstFriend() async {
        let friends = LockIsolated<[FriendProfile]>([])
        let records = FirstMatchLocalStore.inMemory()
        let first = store(friends: friends, records: records)
        await foreground(first)
        #expect(first.state.presentedFirstFriend == nil)
        #expect(records.load("user-1").awaitingFirstFriend)

        // The other side approved while the app was closed.
        friends.setValue([riku])
        let reopened = store(friends: friends, records: records)
        await foreground(reopened)
        #expect(reopened.state.presentedFirstFriend == riku)
        #expect(!records.load("user-1").awaitingFirstFriend)
        await reopened.send(.firstFriendClosed)

        friends.setValue([riku, yui])
        await foreground(reopened)
        #expect(reopened.state.firstFriend == nil)
    }

    @Test("以前から友達がいるアカウントでは出さない")
    func notShownForExistingFriends() async {
        let store = store(friends: LockIsolated([riku]), records: .inMemory())
        await foreground(store)
        #expect(store.state.firstFriend == nil)
    }

    @Test("ほかのシートを開いている間は待ち、閉じてから出す")
    func waitsForOpenSheet() async {
        let records = FirstMatchLocalStore.inMemory()
        records.save("user-1", FirstMatchRecord(awaitingFirstFriend: true))
        let store = store(friends: LockIsolated([riku]), records: records)
        await store.send(.showSettings(true))
        await foreground(store)
        #expect(store.state.presentedFirstFriend == nil)
        #expect(store.state.firstFriend?.phase == .ready)
        await store.send(.showSettings(false))
        await store.finish()
        await store.skipReceivedActions(strict: false)
        #expect(store.state.presentedFirstFriend == riku)
    }

    @Test("重なる時間を押すと、その友達と時間を選んだお誘い作成を開く")
    func inviteOpensComposer() async {
        let overlap = TimeIntervalRange(start: t(3, 13), end: t(3, 15))
        let records = FirstMatchLocalStore.inMemory()
        records.save("user-1", FirstMatchRecord(awaitingFirstFriend: true))
        let hint = InvitationHint(friendID: riku.id, nickname: "りく", iconKey: riku.icon, range: overlap)
        let store = store(friends: LockIsolated([riku]), records: records, hints: { HintSnapshot(acknowledged: true, hints: [hint]) })
        await foreground(store)
        await store.send(.firstFriendInviteTapped(overlap))
        // `finish()` would wait for the composer, which stays open.
        await store.receive(\.startInvitation)
        #expect(store.state.firstFriend == nil)
        #expect(store.state.composer?.selectedFriendIDs == [riku.id])
        #expect(store.state.composer?.range?.start == overlap.start)
        #expect(store.state.composer?.range?.end == overlap.end)
    }

    @Test("古い形式の記録も読め、友達を待っていない扱いになる")
    func oldRecordDecodes() throws {
        let record = try JSONDecoder().decode(FirstMatchRecord.self, from: Data(#"{"inviteCodeShared":true}"#.utf8))
        #expect(record.inviteCodeShared)
        #expect(!record.awaitingFirstFriend)
    }
}
