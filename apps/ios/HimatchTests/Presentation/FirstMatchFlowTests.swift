import ComposableArchitecture
import Foundation
import Testing
@testable import Himatch

@MainActor
@Suite("はじめてのお誘い：デモ")
struct FirstMatchDemoTests {
    private let now = AvailabilityTestClock.date(day: 1, hour: 16, minute: 0)

    private func makeStore(seed: HimatchPrototypeScenario.Seed = .noFriends) -> TestStoreOf<AppFeature> {
        let scenario = HimatchPrototypeScenario(now: now, seed: seed)
        let store = TestStore(initialState: AppFeature.State()) { AppFeature() } withDependencies: {
            $0.demoScenarioClient = .live(scenario)
            $0.firstMatchLocalStore = .inMemory()
            $0.date.now = now
            $0.calendar = AvailabilityTestClock.calendar
        }
        store.exhaustivity = .off
        return store
    }

    @Test("デモではプロフィール保存が成功してホームへ進む")
    func demoProfileSaveReachesHome() async {
        let store = makeStore()
        await store.send(.startDemo(.noFriends)) {
            $0.isDemo = true
            $0.route = .profile
        }
        await store.receive(\.demoSnapshotLoaded) {
            $0.profileName = "ひまり"
            $0.isLoading = false
        }
        await store.send(.saveProfileTapped)
        await store.receive(\.profileSaved) {
            $0.route = .main
            $0.snapshot?.profileName = "ひまり"
        }
        #expect(store.state.alertMessage == nil)
        #expect(store.state.snapshot?.friends.isEmpty == true)
    }

    @Test("友達ありで始めると友達と未回答のお誘いがある")
    func withFriendsSeed() async {
        let store = makeStore()
        await store.send(.startDemo(.withFriends))
        await store.receive(\.demoSnapshotLoaded)
        #expect(store.state.snapshot?.friends.count == 3)
        #expect(store.state.snapshot?.invitations.first?.myInvitation?.status == .pending)
        #expect(store.state.snapshot?.invitations.first?.isHostedByMe == false)
    }

    @Test("デモ友達の申請を承認すると申請した1人だけとつながる")
    func demoFriendRequestConnects() async {
        let store = makeStore()
        await store.send(.startDemo(.noFriends))
        await store.receive(\.demoSnapshotLoaded)
        await store.send(.demoFriendRequestTapped)
        await store.receive(\.snapshotMutationCompleted)
        let requestID = try! #require(store.state.snapshot?.requests.first?.id)
        await store.send(.acceptRequest(requestID))
        await store.receive(\.snapshotMutationCompleted)
        #expect(store.state.snapshot?.friends.map(\.displayName) == ["りく"])
        #expect(store.state.snapshot?.requests.isEmpty == true)
    }
}

private let clock = AvailabilityTestClock.self
private func t(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { clock.date(day: day, hour: hour, minute: minute) }

@MainActor
@Suite("お誘い作成")
struct InvitationComposerFeatureTests {
    let now = t(1, 16)
    let tanaka = friend("田中")
    let sato = friend("佐藤")

    private func candidates(_ availability: [AvailabilitySlot] = []) -> [TimeCandidate] {
        TimeCandidatePolicy.candidates(now: now, calendar: clock.calendar, availability: availability, activeHostingRanges: [])
    }

    private func state(_ start: InvitationStart, availability: [AvailabilitySlot] = [], lastMeeting: LastMeeting? = nil) -> InvitationComposerFeature.State {
        InvitationComposerFeature.State(
            start: start, friends: [tanaka, sato], availability: availability,
            candidates: candidates(availability), lastMeeting: lastMeeting, now: now, operationID: UUID(0)
        )
    }

    private func store(_ initial: InvitationComposerFeature.State) -> TestStoreOf<InvitationComposerFeature> {
        TestStore(initialState: initial) { InvitationComposerFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.calendar = clock.calendar
        }
    }

    @Test("候補から開くと時間が選択済みで、初回の会い方は未選択")
    func candidateStart() {
        let tonight = candidates()[0]
        let value = state(.candidate(tonight))
        #expect(value.range?.start == t(1, 19))
        #expect(value.selectedCandidateID == tonight.id)
        #expect(value.mode == nil)
        #expect(value.missingItem == .friends)
    }

    @Test("友達から開くとその友達が選択済み、前回の会い方を初期値にする")
    func friendStartWithLastMeeting() {
        let value = state(.friend(sato.id), lastMeeting: LastMeeting(mode: .offline, area: .shibuya))
        #expect(value.selectedFriendIDs == [sato.id])
        #expect(value.mode == .offline)
        #expect(value.area == .shibuya)
        #expect(value.missingItem == .time)
    }

    @Test("不足項目は友達・時間・会い方の順で解消される")
    func missingItemsInOrder() async {
        let store = store(state(.blank))
        #expect(store.state.missingItem == .friends)
        await store.send(.friendToggled(tanaka.id)) {
            $0.selectedFriendIDs = [tanaka.id]
            $0.operationID = UUID(0)
        }
        #expect(store.state.missingItem == .time)
        await store.send(.candidateSelected("tonight")) {
            $0.selectedCandidateID = "tonight"
            $0.range = QuarterRange(start: t(1, 19), end: t(1, 22))
            $0.operationID = UUID(1)
        }
        #expect(store.state.missingItem == .mode)
        await store.send(.modeSelected(.offline)) {
            $0.mode = .offline
            $0.area = .discussLater
            $0.operationID = UUID(2)
        }
        #expect(store.state.missingItem == nil)
        await store.send(.areaSelected(.shibuya)) {
            $0.area = .shibuya
            $0.operationID = UUID(3)
        }
        #expect(store.state.missingItem == nil)
    }

    @Test("なにするに書いた言葉をそのまま送る")
    func freeTextActivity() async throws {
        var initial = state(.home(friendIDs: [tanaka.id], time: .candidate(candidates()[0])))
        initial.mode = .online
        let store = store(initial)
        store.exhaustivity = .off
        await store.send(.activityChanged(" 新しいボドゲ\nとご飯 ")) { $0.operationID = UUID(0) }
        await store.send(.activityChanged(" 新しいボドゲ\nとご飯 "))
        #expect(store.state.operationID == UUID(0))
        #expect(store.state.category == nil)
        await store.send(.submitTapped)
        await store.receive({ action in
            guard case let .delegate(.submit(draft)) = action else { return false }
            return draft.activity == "新しいボドゲ とご飯" && draft.category == nil
        })
    }

    @Test("定型の選択肢は言葉を入れ、続けて書き足せる。そのままなら定型として送る")
    func presetFillsActivity() async {
        var initial = state(.home(friendIDs: [tanaka.id], time: .candidate(candidates()[0])))
        initial.mode = .online
        let store = store(initial)
        store.exhaustivity = .off
        await store.send(.categoryToggled(.game)) { $0.activityText = "ゲーム" }
        #expect(store.state.category == .game)
        await store.send(.activityChanged("ゲーム大会"))
        #expect(store.state.category == nil)
        await store.send(.categoryToggled(.meal)) { $0.activityText = "ご飯" }
        await store.send(.categoryToggled(.meal)) { $0.activityText = "" }
        await store.send(.categoryToggled(.meal))
        await store.send(.submitTapped)
        await store.receive({ action in
            guard case let .delegate(.submit(draft)) = action else { return false }
            return draft.activity == nil && draft.category == .meal
        })
    }

    @Test("なにするが40文字を超えると送れない")
    func activityLimit() async {
        var initial = state(.home(friendIDs: [tanaka.id], time: .candidate(candidates()[0])))
        initial.mode = .online
        initial.activityText = String(repeating: "👨‍👩‍👧", count: 40)
        #expect(initial.missingItem == nil)
        initial.activityText += "あ"
        #expect(initial.missingItem == .activityTooLong)
    }

    @Test("誘うカードから開くと友達と時間を要約し、残りは会い方だけ")
    func homeStartSummarizes() {
        let tonight = candidates()[0]
        let value = state(.home(friendIDs: [sato.id, tanaka.id], time: .candidate(tonight)))
        #expect(value.selectedFriendIDs == [sato.id, tanaka.id])
        #expect(value.range == QuarterRange(start: t(1, 19), end: t(1, 22)))
        #expect(value.selectedCandidateID == tonight.id)
        #expect(value.summary == .init(showsWho: true, showsWhen: true))
        #expect(value.missingItem == .mode)
    }

    @Test("誘うカードで「ほかの日時」を選ぶと日時の選択欄を開いて始める")
    func homeCustomOpensPickers() async {
        let start = InvitationStart.home(friendIDs: [tanaka.id], time: .custom)
        #expect(start.opensCustomTime)
        #expect(!InvitationStart.home(friendIDs: [tanaka.id], time: .candidate(candidates()[0])).opensCustomTime)
        let value = state(start)
        #expect(value.summary == .init(showsWho: true, showsWhen: false))
        #expect(value.range == nil)
        let store = store(value)
        await store.send(.customTimeSelected) {
            $0.isCustomTime = true
            $0.range = QuarterRange(start: t(1, 16, 15), end: t(1, 18, 15))
            $0.operationID = UUID(0)
        }
        #expect(store.state.missingItem == .mode)
    }

    @Test("「変える」で要約を解き、両方解くと要約を消す。外れた友達は選ばない")
    func editSummary() async {
        let value = state(.home(friendIDs: [tanaka.id, UUID(77)], time: .candidate(candidates()[0])))
        #expect(value.selectedFriendIDs == [tanaka.id])
        let store = store(value)
        await store.send(.editWhenTapped) { $0.summary = .init(showsWho: true, showsWhen: false) }
        await store.send(.editWhoTapped) { $0.summary = nil }
        #expect(store.state.selectedFriendIDs == [tanaka.id])
        #expect(store.state.range != nil)
    }

    @Test("送信すると新規範囲を未選択・非公開の暇として下書きを返す")
    func submitBuildsPrivateDraft() async {
        var initial = state(.candidate(candidates()[0]))
        initial.selectedFriendIDs = [tanaka.id]
        initial.mode = .online
        let store = store(initial)
        await store.send(.submitTapped) { $0.isSubmitting = true }
        await store.receive(\.delegate.submit)
        let expected = HostingAvailabilityMetadata(category: nil, visibility: .privateUntilAccepted)
        #expect(store.state.availabilityMetadata == expected)
        await store.send(.submissionFailed("通信に失敗しました")) {
            $0.isSubmitting = false
            $0.errorMessage = "通信に失敗しました"
        }
        #expect(store.state.range?.start == t(1, 19))
    }

    @Test("属性の異なる既存暇と重なると、選ぶまで送信できない")
    func conflictBlocksSubmit() async {
        let shared = AvailabilitySlot(interval: TimeIntervalRange(start: t(1, 21), end: t(1, 23)), category: .game, visibility: .shareOnHosting)
        var initial = state(.candidate(candidates([shared])[0]), availability: [shared])
        initial.selectedFriendIDs = [tanaka.id]
        initial.mode = .online
        #expect(initial.missingItem == .availabilityMetadata)
        let store = store(initial)
        await store.send(.submitTapped)
        await store.send(.availabilityMetadataChosen(nil, .privateUntilAccepted)) {
            $0.availabilityConflict?.chosen = HostingAvailabilityMetadata(category: nil, visibility: .privateUntilAccepted)
            $0.operationID = UUID(0)
        }
        #expect(store.state.missingItem == nil)
    }

    @Test("既存暇の内側から誘うときはその暇の設定を引き継ぐ")
    func insideExistingSlotKeepsAttributes() {
        let slot = AvailabilitySlot(interval: TimeIntervalRange(start: t(2, 10), end: t(2, 14)), category: .meal, visibility: .shareOnHosting)
        let value = state(.range(QuarterRange(start: t(2, 11), end: t(2, 13))), availability: [slot])
        #expect(value.availabilityConflict == nil)
        #expect(value.availabilityMetadata == HostingAvailabilityMetadata(category: .meal, visibility: .shareOnHosting))
        #expect(value.isCustomTime)
    }
}

@MainActor
@Suite("返事")
struct InvitationReplyFeatureTests {
    let now = t(1, 16)

    private func invitation(status: HostingStatus = .recruiting, mine: HostingInvitation? = HostingInvitation(status: .pending, version: 1, intervals: nil)) -> Hosting {
        makeHosting(range: TimeIntervalRange(start: t(1, 19), end: t(1, 22)), status: status, hostedByMe: false, myInvitation: mine)
    }

    @Test("初期状態では何も選択せず送信できない")
    func nothingPreselected() {
        let state = InvitationReplyFeature.State(invitation: invitation(), now: now)
        #expect(state.choice == nil)
        #expect(!state.canAccept)
        #expect(state.presets.map(\.choice) == [.whole, .firstHalf, .secondHalf])
    }

    @Test("選択肢を選ぶと1回の操作で参加OKを返す")
    func acceptInOneTap() async {
        let store = TestStore(initialState: InvitationReplyFeature.State(invitation: invitation(), now: now)) { InvitationReplyFeature() }
        await store.send(.choiceSelected(.firstHalf)) { $0.choice = .firstHalf }
        await store.send(.acceptTapped) { $0.isSubmitting = true }
        await store.receive(\.delegate.respond)
        await store.send(.submissionFailed("失敗")) {
            $0.isSubmitting = false
            $0.errorMessage = "失敗"
        }
        #expect(store.state.choice == .firstHalf)
        #expect(store.state.selectedRange?.end == t(1, 20, 30))
    }

    @Test("参加OK済みは現在の時間を復元し、取消は辞退として送る")
    func acceptedRestoresAndWithdraws() async {
        let accepted = invitation(mine: HostingInvitation(status: .accepted, version: 2, intervals: [TimeIntervalRange(start: t(1, 19, 30), end: t(1, 20, 15))]))
        let initial = InvitationReplyFeature.State(invitation: accepted, now: now)
        #expect(initial.choice == .custom)
        #expect(initial.selectedRange?.start == t(1, 19, 30))
        let store = TestStore(initialState: initial) { InvitationReplyFeature() }
        await store.send(.withdrawTapped) { $0.isSubmitting = true }
        await store.receive(.delegate(.respond(.declined, [])))
    }

    @Test("始まった後も終了までは、残りの時間で返事できる")
    func startedInvitationOffersTheRest() {
        var state = InvitationReplyFeature.State(invitation: invitation(), now: t(1, 20, 20))
        #expect(state.canRespond)
        #expect(state.presets.map(\.choice) == [.whole])
        state.choice = .whole
        #expect(state.selectedRange?.start == t(1, 20, 15))
        #expect(state.selectedRange?.end == t(1, 22))
        #expect(state.canAccept)
    }

    @Test("始まった後に開くと、送った返事の残りの時間を復元する")
    func startedInvitationRestoresTheRest() {
        let whole = invitation(mine: HostingInvitation(status: .accepted, version: 2, intervals: [TimeIntervalRange(start: t(1, 19), end: t(1, 22))]))
        let state = InvitationReplyFeature.State(invitation: whole, now: t(1, 20, 20))
        #expect(state.choice == .whole)
        #expect(state.customRange.start == t(1, 20, 15))
        let over = invitation(mine: HostingInvitation(status: .accepted, version: 2, intervals: [TimeIntervalRange(start: t(1, 19), end: t(1, 20))]))
        let ended = InvitationReplyFeature.State(invitation: over, now: t(1, 20, 20))
        #expect(ended.choice == nil)
        #expect(ended.hasAccepted)
        #expect(ended.canRespond)
    }

    @Test("取消済みや期限後は返事できない")
    func closedCannotRespond() async {
        var state = InvitationReplyFeature.State(invitation: invitation(status: .cancelled), now: now)
        state.choice = .whole
        #expect(!state.canAccept)
        let late = InvitationReplyFeature.State(invitation: invitation(), now: t(1, 22))
        #expect(!late.canRespond)
        let store = TestStore(initialState: state) { InvitationReplyFeature() }
        await store.send(.acceptTapped)
        await store.send(.declineTapped)
    }
}

@Suite("ホーム投影")
struct HomeDashboardTests {
    let now = t(1, 16)

    private func make(_ snapshot: AppSnapshot, record: FirstMatchRecord = FirstMatchRecord()) -> HomeDashboard {
        HomeDashboard.make(snapshot: snapshot, record: record, now: now, calendar: clock.calendar)
    }

    private func snapshot(friends: Int) -> AppSnapshot {
        var value = AppSnapshot.empty()
        value.friends = (0..<friends).map { friend("友達\($0)") }
        return value
    }

    @Test("友達0人は友達をつなげる案内だけで、共有後は待ち状態になる")
    func noFriends() {
        let home = make(snapshot(friends: 0))
        #expect(home.sections == [.connectFriends(codeShared: false)])
        #expect(home.noticeCount == 0)
        var record = FirstMatchRecord()
        record.inviteCodeShared = true
        #expect(make(snapshot(friends: 0), record: record).sections == [.connectFriends(codeShared: true)])

        var requested = snapshot(friends: 0)
        requested.requests = [FriendRequest(id: UUID(1), person: friend("ゆい"), direction: .incoming)]
        #expect(make(requested, record: record).sections.last == .connectFriends(codeShared: false))
    }

    @Test("最初の友達を待つ間だけ、承認待ちの相手と暇の登録の入口を出す")
    func waitingForFirstFriend() {
        var record = FirstMatchRecord()
        #expect(make(snapshot(friends: 0)).availabilityCue == nil)
        record.inviteCodeShared = true
        #expect(make(snapshot(friends: 0), record: record).availabilityCue == .registerWhileWaiting)

        let yui = friend("ゆい")
        var value = snapshot(friends: 0)
        value.requests = [FriendRequest(id: UUID(1), person: yui, direction: .outgoing)]
        #expect(make(value).sections == [.connectFriends(codeShared: false, requested: [yui])])
        #expect(make(value).availabilityCue == .registerWhileWaiting)
        value.availability = [AvailabilitySlot(id: UUID(5), interval: TimeIntervalRange(start: t(1, 10), end: t(1, 12)))]
        #expect(make(value).availabilityCue == .registerWhileWaiting) // only a past time
        value.availability = [AvailabilitySlot(id: UUID(5), interval: TimeIntervalRange(start: t(3, 10), end: t(3, 12)))]
        #expect(make(value).availabilityCue == .readyWhileWaiting)
    }

    @Test("友達がいると誘うカードに時間候補を載せ、暇や候補だけの区分は出さない")
    func friendsShowInviteCard() {
        var value = snapshot(friends: 2)
        value.availability = [AvailabilitySlot(id: UUID(5), interval: TimeIntervalRange(start: t(3, 10), end: t(3, 12)))]
        let home = make(value)
        #expect(home.sections.map(\.kind) == ["invite"])
        if case let .invite(_, candidates) = home.sections[0] {
            #expect(candidates.map(\.id).contains("tonight"))
            #expect(candidates.contains { $0.kind == .availability(UUID(5)) })
        } else { Issue.record("invite card missing") }
    }

    @Test("区分はやること・誘うカード・お誘い中の順、やることは申請 → 返事の開始順")
    func sectionOrder() {
        var value = snapshot(friends: 1)
        let request = FriendRequest(id: UUID(1), person: friend("ゆい"), direction: .incoming)
        value.requests = [request, FriendRequest(id: UUID(2), person: friend("けん"), direction: .outgoing)]
        let later = makeHosting(id: UUID(3), range: TimeIntervalRange(start: t(3, 19), end: t(3, 22)), hostedByMe: false,
                                myInvitation: HostingInvitation(status: .pending, version: 1, intervals: nil))
        let sooner = makeHosting(id: UUID(4), range: TimeIntervalRange(start: t(2, 19), end: t(2, 22)), hostedByMe: false,
                                 myInvitation: HostingInvitation(status: .pending, version: 1, intervals: nil))
        value.invitations = [later, sooner]
        let ownLater = makeHosting(id: UUID(6), range: TimeIntervalRange(start: t(4, 19), end: t(4, 22)))
        let ownSooner = makeHosting(id: UUID(7), range: TimeIntervalRange(start: t(1, 19), end: t(1, 22)))
        value.hostings = [ownLater, ownSooner]
        let home = make(value)
        #expect(home.sections.map(\.kind) == ["todo", "invite", "openInvitations"])
        #expect(home.sections[0] == .todo([.friendRequest(request), .answer(sooner), .answer(later)]))
        #expect(home.sections[2] == .openInvitations([ownSooner, ownLater]))
        #expect(home.noticeCount == 3)
    }

    @Test("未読の参加OKを件数に数え、既読にすると数えない")
    func unreadParticipation() {
        var value = snapshot(friends: 1)
        value.hostings = [makeHosting(
            range: TimeIntervalRange(start: t(1, 19), end: t(1, 22)),
            participants: [Participation(id: UUID(), friend: friend("田中"), approvedIntervals: [TimeIntervalRange(start: t(1, 19), end: t(1, 20))])]
        )]
        #expect(make(value).noticeCount == 1)
        var record = FirstMatchRecord()
        record.seenParticipationKeys = ParticipationNoticeDetector.activeKeys(hostings: value.hostings)
        #expect(make(value, record: record).noticeCount == 0)
    }

    @Test("回答済みのお誘いはホームに出さず、件数にも数えない")
    func answeredStaysOffHome() {
        var value = snapshot(friends: 1)
        value.invitations = [makeHosting(range: TimeIntervalRange(start: t(2, 19), end: t(2, 22)), hostedByMe: false,
                                         myInvitation: HostingInvitation(status: .accepted, version: 2, intervals: [TimeIntervalRange(start: t(2, 19), end: t(2, 20))]))]
        let home = make(value)
        #expect(home.noticeCount == 0)
        #expect(home.sections.map(\.kind) == ["invite"])
    }
}

@Suite("予定タブ投影")
struct PlansDashboardTests {
    let now = t(1, 16)

    @Test("空でも3区分を順に持つ")
    func alwaysThreeSections() {
        let plans = PlansDashboard.make(snapshot: .empty(), now: now)
        #expect(plans.sections == [.openInvitations([]), .answeredInvitations([]), .availability([], busyIDs: [])])
    }

    @Test("返事したお誘いは参加OKと見送りの終了前だけ、暇は今後を開始順にお誘い中と重なるものを示す")
    func contents() {
        var value = AppSnapshot.empty()
        let accepted = makeHosting(id: UUID(1), range: TimeIntervalRange(start: t(3, 19), end: t(3, 22)), hostedByMe: false,
                                   myInvitation: HostingInvitation(status: .accepted, version: 2, intervals: [TimeIntervalRange(start: t(3, 19), end: t(3, 20))]))
        let declined = makeHosting(id: UUID(2), range: TimeIntervalRange(start: t(2, 19), end: t(2, 22)), hostedByMe: false,
                                   myInvitation: HostingInvitation(status: .declined, version: 2, intervals: nil))
        let pending = makeHosting(id: UUID(3), range: TimeIntervalRange(start: t(2, 10), end: t(2, 12)), hostedByMe: false,
                                  myInvitation: HostingInvitation(status: .pending, version: 1, intervals: nil))
        let ended = makeHosting(id: UUID(4), range: TimeIntervalRange(start: t(1, 10), end: t(1, 12)), hostedByMe: false,
                                myInvitation: HostingInvitation(status: .accepted, version: 2, intervals: [TimeIntervalRange(start: t(1, 10), end: t(1, 11))]))
        value.invitations = [accepted, declined, pending, ended]
        let own = makeHosting(id: UUID(5), range: TimeIntervalRange(start: t(1, 19), end: t(1, 22)))
        value.hostings = [own]
        let busy = AvailabilitySlot(id: UUID(6), interval: TimeIntervalRange(start: t(1, 18), end: t(1, 23)))
        let free = AvailabilitySlot(id: UUID(7), interval: TimeIntervalRange(start: t(2, 13), end: t(2, 15)))
        let past = AvailabilitySlot(id: UUID(8), interval: TimeIntervalRange(start: t(1, 9), end: t(1, 11)))
        value.availability = [free, past, busy]
        let plans = PlansDashboard.make(snapshot: value, now: now)
        #expect(plans.sections == [
            .openInvitations([own]),
            .answeredInvitations([declined, accepted]),
            .availability([busy, free], busyIDs: [busy.id]),
        ])
    }
}

@Suite("誘うカードの選択")
struct HomeInviteSelectionTests {
    let now = t(1, 16)
    let tanaka = friend("田中")
    let sato = friend("佐藤")

    private var candidates: [TimeCandidate] {
        TimeCandidatePolicy.candidates(now: now, calendar: clock.calendar, availability: [], activeHostingRanges: [])
    }

    @Test("不足項目は友達 → 時間の順で、そろうと選んだ順のまま作成画面の開始値になる")
    func missingAndStart() {
        let candidates = candidates
        var selection = HomeInviteSelection()
        #expect(selection.missingItem == .friends)
        #expect(selection.invitationStart == nil)
        selection.toggle(sato.id)
        selection.toggle(tanaka.id)
        #expect(selection.missingItem == .time)
        selection.time = .candidate(candidates[0])
        #expect(selection.missingItem == nil)
        #expect(selection.invitationStart == .home(friendIDs: [sato.id, tanaka.id], time: .candidate(candidates[0])))
    }

    @Test("友達を全員外すと時間も外れる")
    func clearingFriendsClearsTime() {
        var selection = HomeInviteSelection(friendIDs: [tanaka.id], time: .custom)
        selection.toggle(tanaka.id)
        #expect(selection == HomeInviteSelection())
    }

    @Test("外れた友達と消えた候補を除き、作り直した同じ候補は選んだままにする")
    func reconcile() {
        let candidates = candidates
        var selection = HomeInviteSelection(friendIDs: [tanaka.id, sato.id], time: .candidate(candidates[0]))
        let rebuilt = self.candidates
        selection.reconcile(friends: [sato], candidates: rebuilt)
        #expect(selection.friendIDs == [sato.id])
        #expect(selection.isSelected(candidates[0]))
        #expect(selection.time == .candidate(rebuilt[0]))
        selection.reconcile(friends: [sato], candidates: Array(candidates.dropFirst()))
        #expect(selection.time == nil)
        selection.time = .custom
        selection.reconcile(friends: [], candidates: candidates)
        #expect(selection == HomeInviteSelection())
    }
}

@MainActor
@Suite("参加OKの受け取りと案内の記録")
struct FirstMatchRootTests {
    let now = t(1, 16)
    let tanaka = friend("田中")

    private func hosting(participants: [Participation] = []) -> Hosting {
        makeHosting(id: UUID(90), range: TimeIntervalRange(start: t(1, 19), end: t(1, 22)), participants: participants, friends: [tanaka])
    }

    private func store(_ snapshot: AppSnapshot, records: FirstMatchLocalStore, client: HimatchClient = .productionPlaceholder) -> TestStoreOf<AppFeature> {
        var state = AppFeature.State()
        state.route = .main
        state.authenticationSession = AuthenticationSession(userID: "user-1", accessToken: "access")
        state.snapshot = snapshot
        let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
            $0.himatchClient = client
            $0.firstMatchLocalStore = records
            $0.date.now = now
            $0.calendar = clock.calendar
            $0.uuid = .incrementing
            $0.continuousClock = ImmediateClock()
        }
        store.exhaustivity = .off
        return store
    }

    @Test("新しい参加OKでバナーと件数を出し、お知らせを開くと既読にする")
    func participationBannerAndSeen() async {
        var snapshot = AppSnapshot.empty()
        snapshot.friends = [tanaka]
        snapshot.hostings = [hosting()]
        let records = FirstMatchLocalStore.inMemory()
        let accepted = hosting(participants: [Participation(id: UUID(91), friend: tanaka, approvedIntervals: [TimeIntervalRange(start: t(1, 19), end: t(1, 20, 30))])])
        var client = HimatchClient.productionPlaceholder
        client.loadHostings = { ([accepted], []) }
        let store = store(snapshot, records: records, client: client)

        await store.send(.hostingLoadCompleted([accepted], [], revision: 0, userID: "user-1"))
        #expect(store.state.participationBanner?.title == "田中さんが参加OK")
        #expect(HomeDashboard.make(snapshot: store.state.snapshot!, record: store.state.firstMatchRecord, now: now, calendar: clock.calendar).noticeCount == 1)

        await store.send(.participationBannerDismissed)
        await store.send(.homeAppeared)
        await store.receive(\.hostingLoadCompleted)
        #expect(store.state.participationBanner == nil)

        await store.send(.showInbox(true))
        await store.receive(\.hostingLoadCompleted)
        #expect(!records.load("user-1").seenParticipationKeys.isEmpty)
        #expect(HomeDashboard.make(snapshot: store.state.snapshot!, record: store.state.firstMatchRecord, now: now, calendar: clock.calendar).noticeCount == 0)
    }

    @Test("時間の変更は改めて通知する")
    func changedTimeNotifiesAgain() async {
        let first = hosting(participants: [Participation(id: UUID(91), friend: tanaka, approvedIntervals: [TimeIntervalRange(start: t(1, 19), end: t(1, 20))])])
        var snapshot = AppSnapshot.empty()
        snapshot.friends = [tanaka]
        snapshot.hostings = [first]
        let records = FirstMatchLocalStore.inMemory()
        var record = FirstMatchRecord()
        record.seenParticipationKeys = ParticipationNoticeDetector.activeKeys(hostings: [first])
        records.save("user-1", record)
        let store = store(snapshot, records: records)
        let changed = hosting(participants: [Participation(id: UUID(91), friend: tanaka, approvedIntervals: [TimeIntervalRange(start: t(1, 19), end: t(1, 21))])])
        await store.send(.hostingLoadCompleted([changed], [], revision: 0, userID: "user-1"))
        #expect(store.state.participationBanner?.title == "田中さんが時間を変えました")
    }

    @Test("コード共有を記録して案内を待ち状態にし、アカウント削除で記録と設定シートを閉じる")
    func codeShareRecordLifecycle() async {
        var snapshot = AppSnapshot.empty()
        snapshot.inviteCode = InviteCode(value: "HIMA-TEST", expiresAt: t(8, 0))
        let records = FirstMatchLocalStore.inMemory()
        let store = store(snapshot, records: records)
        await store.send(.inviteCodeShared)
        #expect(records.load("user-1").inviteCodeShared)
        let home = HomeDashboard.make(snapshot: store.state.snapshot!, record: store.state.firstMatchRecord, now: now, calendar: clock.calendar)
        #expect(home.sections == [.connectFriends(codeShared: true)])
        await store.send(.showSettings(true)) { $0.settingsPresented = true }
        await store.send(.deletionSubmitted(AccountDeletionReceipt(reference: "DEL-1", status: .accepted, statusToken: "token", message: nil)))
        #expect(records.load("user-1") == FirstMatchRecord())
        #expect(!store.state.settingsPresented)
    }

    @Test("ホームの「暇を登録」は1回で登録画面を開き、タブを変えない")
    func registerFromHomeOpensEditor() async {
        var snapshot = AppSnapshot.empty()
        snapshot.friends = [tanaka]
        let store = store(snapshot, records: .inMemory())
        await store.send(.registerAvailabilityTapped)
        await store.receive(\.homeTimeline.newAvailabilityTapped)
        await store.receive(\.homeTimeline.delegate.startAvailability)
        #expect(store.state.availabilityEditor != nil)
        #expect(store.state.selectedTab == .home)
    }

    @Test("新規登録の直後にも自分の暇とヒントを読み、友達ができたら登録へ誘える")
    func newAccountLoadsAvailability() async {
        var client = HimatchClient.productionPlaceholder
        client.loadAvailability = { [] }
        let store = store(.empty(), records: .inMemory(), client: client)
        await store.send(.profileSaved(.empty()))
        await store.receive(\.availabilityLoaded)
        #expect(store.state.hasLoadedAvailability)
        #expect(store.state.invitationHints.ownerID == "user-1")
    }

    @Test("暇を一度読み込むと再取得中も失敗後も読み込み済みとし、アカウントの境界で戻す")
    func availabilityKnownUntilAccountBoundary() async {
        let store = store(.empty(), records: .inMemory())
        #expect(!store.state.hasLoadedAvailability)
        let revision = store.state.availabilityRevision
        await store.send(.availabilityLoaded([], revision: revision, userID: "user-1"))
        #expect(store.state.hasLoadedAvailability)
        await store.send(.reloadAvailability) { $0.isAvailabilityLoading = true }
        await store.receive(\.availabilityLoadFailed)
        #expect(store.state.hasLoadedAvailability)
        await store.send(.authenticationInvalidated("サインインし直してください。"))
        #expect(!store.state.hasLoadedAvailability)
    }

    @Test("誘うカードで選ぶと、タブを変えずに要約付きの作成画面を開く")
    func inviteCardOpensComposer() async {
        var snapshot = AppSnapshot.empty()
        snapshot.friends = [tanaka]
        let store = store(snapshot, records: .inMemory())
        await store.send(.selectTab(.plans)) { $0.selectedTab = .plans }
        await store.send(.inviteTapped)
        #expect(store.state.composer == nil)
        await store.send(.inviteTimeSelected(.custom))
        #expect(store.state.homeInvite.time == nil)
        await store.send(.inviteFriendToggled(tanaka.id)) { $0.homeInvite.friendIDs = [tanaka.id] }
        await store.send(.inviteTimeSelected(.custom)) { $0.homeInvite.time = .custom }
        await store.send(.inviteTapped)
        await store.receive(\.startInvitation)
        await store.receive(\.composer.presented.customTimeSelected)
        #expect(store.state.selectedTab == .plans)
        #expect(store.state.composer?.selectedFriendIDs == [tanaka.id])
        #expect(store.state.composer?.summary == .init(showsWho: true, showsWhen: false))
        #expect(store.state.composer?.isCustomTime == true)
        // Closing keeps the choice; only a successful send clears it.
        await store.send(.composer(.presented(.closeTapped)))
        await store.receive(\.composer.presented.delegate.close)
        #expect(store.state.homeInvite.friendIDs == [tanaka.id])
    }

    @Test("作成に成功すると誘うカードの選択を空に戻し、失敗では残す")
    func creationResetsSelection() async {
        var snapshot = AppSnapshot.empty()
        snapshot.friends = [tanaka]
        let created = makeHosting(id: UUID(80), range: TimeIntervalRange(start: t(1, 19), end: t(1, 22)), friends: [tanaka])
        var response = AppSnapshot.empty()
        response.friends = [tanaka]
        response.hostings = [created]
        let responseSnapshot = response
        let attempts = LockIsolated(0)
        var client = HimatchClient.productionPlaceholder
        client.createHosting = { _ in
            attempts.withValue { $0 += 1 }
            if attempts.value == 1 { throw BackendClientError.response(503, "混雑") }
            return responseSnapshot
        }
        let store = store(snapshot, records: .inMemory(), client: client)
        let tonight = TimeCandidatePolicy.candidates(now: now, calendar: clock.calendar, availability: [], activeHostingRanges: [])[0]
        await store.send(.inviteFriendToggled(tanaka.id))
        await store.send(.inviteTimeSelected(.candidate(tonight)))
        await store.send(.inviteTapped)
        await store.receive(\.startInvitation)
        await store.send(.composer(.presented(.modeSelected(.online))))
        await store.send(.composer(.presented(.submitTapped)))
        await store.receive(\.composer.presented.delegate.submit)
        await store.receive(\.hostingCreationFailed)
        #expect(store.state.composer != nil)
        #expect(store.state.homeInvite.friendIDs == [tanaka.id])
        await store.send(.composer(.presented(.submitTapped)))
        await store.receive(\.composer.presented.delegate.submit)
        await store.receive(\.hostingCreated)
        #expect(store.state.composer == nil)
        #expect(store.state.sentInvitation?.id == created.id)
        #expect(store.state.homeInvite == HomeInviteSelection())
    }

    @Test("友達が外れると誘うカードの選択から外れ、時間も外れる")
    func removedFriendLeavesSelection() async {
        var snapshot = AppSnapshot.empty()
        snapshot.friends = [tanaka]
        var state = AppFeature.State()
        state.route = .main
        state.isDemo = true
        state.snapshot = snapshot
        let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
            $0.firstMatchLocalStore = .inMemory()
            $0.date.now = now
            $0.calendar = clock.calendar
            $0.uuid = .incrementing
        }
        store.exhaustivity = .off
        await store.send(.inviteFriendToggled(tanaka.id))
        await store.send(.inviteTimeSelected(.custom))
        #expect(store.state.homeInvite.missingItem == nil)
        await store.send(.snapshotMutationCompleted(AppSnapshot.empty()))
        #expect(store.state.homeInvite == HomeInviteSelection())
    }

    @Test("設定シートはログアウトで閉じ、既定のタブはホーム")
    func settingsClosesOnLogout() async {
        var state = AppFeature.State()
        state.route = .main
        state.isDemo = true
        state.snapshot = .empty()
        let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
            $0.firstMatchLocalStore = .inMemory()
            $0.date.now = now
            $0.calendar = clock.calendar
        }
        store.exhaustivity = .off
        #expect(store.state.selectedTab == .home)
        await store.send(.showSettings(true)) { $0.settingsPresented = true }
        await store.send(.logoutTapped)
        await store.receive(\.logoutCompleted)
        #expect(!store.state.settingsPresented)
        #expect(store.state.route == .onboarding)
    }

    @Test("お誘いの詳細は取消の成功とタブの切り替えで閉じる")
    func hostingDetailCloses() async {
        let own = hosting()
        var snapshot = AppSnapshot.empty()
        snapshot.friends = [tanaka]
        snapshot.hostings = [own]
        var cancelled = own
        cancelled.status = .cancelled
        var response = AppSnapshot.empty()
        response.hostings = [cancelled]
        let responseSnapshot = response
        var client = HimatchClient.productionPlaceholder
        client.cancelHosting = { _, _, _ in responseSnapshot }
        let store = store(snapshot, records: .inMemory(), client: client)
        await store.send(.showHostingDetail(own.id)) { $0.hostingDetailID = own.id }
        await store.send(.cancelHosting(own.id))
        await store.receive(\.hostingMutationCompleted)
        #expect(store.state.hostingDetailID == nil)
        await store.send(.showHostingDetail(own.id)) { $0.hostingDetailID = own.id }
        await store.send(.selectTab(.plans)) {
            $0.selectedTab = .plans
            $0.hostingDetailID = nil
        }
    }

    @Test("返事の delegate は既存の回答操作に変換し、成功で画面を閉じる")
    func replyDelegateUsesExistingResponse() async {
        let pending = makeHosting(
            id: UUID(95), range: TimeIntervalRange(start: t(2, 19), end: t(2, 22)), hostedByMe: false,
            myInvitation: HostingInvitation(status: .pending, version: 3, intervals: nil)
        )
        var accepted = pending
        accepted.myInvitation = HostingInvitation(status: .accepted, version: 4, intervals: [TimeIntervalRange(start: t(2, 19), end: t(2, 22))])
        var response = AppSnapshot.empty()
        response.invitations = [accepted]
        let responseSnapshot = response
        let captured = LockIsolated<(HostingInvitation.Status, Int)?>(nil)
        var client = HimatchClient.productionPlaceholder
        client.respondInvitation = { _, status, _, _, version in
            captured.setValue((status, version))
            return responseSnapshot
        }
        var snapshot = AppSnapshot.empty()
        snapshot.friends = [tanaka]
        snapshot.invitations = [pending]
        let store = store(snapshot, records: .inMemory(), client: client)
        await store.send(.openReply(pending.id))
        #expect(store.state.reply?.choice == nil)
        await store.send(.reply(.presented(.choiceSelected(.whole))))
        await store.send(.reply(.presented(.acceptTapped)))
        await store.receive(\.reply.presented.delegate.respond)
        await store.receive(\.respondToInvitation)
        await store.receive(\.hostingMutationCompleted)
        #expect(captured.value?.0 == .accepted)
        #expect(captured.value?.1 == 3)
        #expect(store.state.reply == nil)
        #expect(store.state.inboxPresented == false)
    }

    @Test("返事の送信失敗は返事画面に残して選択を保持する")
    func replyFailureStaysOnSheet() async {
        let pending = makeHosting(
            id: UUID(96), range: TimeIntervalRange(start: t(2, 19), end: t(2, 22)), hostedByMe: false,
            myInvitation: HostingInvitation(status: .pending, version: 1, intervals: nil)
        )
        var client = HimatchClient.productionPlaceholder
        client.respondInvitation = { _, _, _, _, _ in throw BackendClientError.response(503, "混雑") }
        var snapshot = AppSnapshot.empty()
        snapshot.invitations = [pending]
        let store = store(snapshot, records: .inMemory(), client: client)
        await store.send(.openReply(pending.id))
        await store.send(.reply(.presented(.choiceSelected(.secondHalf))))
        await store.send(.reply(.presented(.acceptTapped)))
        await store.receive(\.responseFailed)
        await store.receive(\.reply.presented.submissionFailed)
        #expect(store.state.reply?.choice == .secondHalf)
        #expect(store.state.reply?.errorMessage?.contains("混雑") == true)
        #expect(store.state.alertMessage == nil)
    }
}

@MainActor
@Suite("デモの主要経路")
struct FirstMatchDemoPathTests {
    let now = t(1, 16)

    private func store(seed: HimatchPrototypeScenario.Seed) -> TestStoreOf<AppFeature> {
        let scenario = HimatchPrototypeScenario(now: now, seed: seed)
        let store = TestStore(initialState: AppFeature.State()) { AppFeature() } withDependencies: {
            $0.demoScenarioClient = .live(scenario)
            $0.firstMatchLocalStore = .inMemory()
            $0.date.now = now
            $0.calendar = clock.calendar
            $0.uuid = .incrementing
            $0.continuousClock = ImmediateClock()
        }
        store.exhaustivity = .off
        return store
    }

    @Test("友達なしから参加OKの受け取りまで進める")
    func noFriendsToFirstAcceptance() async {
        let store = store(seed: .noFriends)
        await store.send(.startDemo(.noFriends))
        await store.receive(\.demoSnapshotLoaded)
        await store.send(.saveProfileTapped)
        await store.receive(\.profileSaved)
        #expect(store.state.route == .main)

        #expect(HomeDashboard.make(snapshot: store.state.snapshot!, record: store.state.firstMatchRecord, now: now, calendar: clock.calendar)
            .sections == [.connectFriends(codeShared: false)])
        await store.send(.showAddFriend(true))
        #expect(store.state.addFriendPresented)
        await store.send(.inviteCodeShared)
        await store.send(.showAddFriend(false))
        await store.send(.demoFriendRequestTapped)
        await store.receive(\.snapshotMutationCompleted)
        let request = store.state.snapshot!.requests[0]
        await store.send(.acceptRequest(request.id))
        await store.receive(\.snapshotMutationCompleted)
        #expect(store.state.snapshot?.friends.map(\.displayName) == ["りく"])
        await store.receive(\.firstFriendDue)
        #expect(store.state.presentedFirstFriend?.displayName == "りく")
        await store.send(.firstFriendClosed)
        #expect(store.state.firstFriend == nil)

        let dashboard = HomeDashboard.make(snapshot: store.state.snapshot!, record: store.state.firstMatchRecord, now: now, calendar: clock.calendar)
        guard case let .invite(_, candidates) = dashboard.sections.first(where: { $0.kind == "invite" }) else {
            Issue.record("the invite card should replace the guide"); return
        }
        let riku = store.state.snapshot!.friends[0]
        await store.send(.inviteFriendToggled(riku.id))
        await store.send(.inviteTimeSelected(.candidate(candidates[0])))
        await store.send(.inviteTapped)
        await store.receive(\.startInvitation)
        #expect(store.state.composer?.missingItem == .mode)
        await store.send(.composer(.presented(.modeSelected(.online))))
        await store.send(.composer(.presented(.submitTapped)))
        await store.receive(\.composer.presented.delegate.submit)
        await store.receive(\.hostingCreated)
        let hostingID = try! #require(store.state.sentInvitation?.id)
        await store.send(.sentInvitationDismissed)

        await store.send(.demoAcceptanceTapped(hostingID))
        await store.receive(\.snapshotMutationCompleted)
        #expect(store.state.participationBanner != nil)
        #expect(store.state.snapshot?.hostings.first { $0.id == hostingID }?.participants.count == 1)
        let home = HomeDashboard.make(snapshot: store.state.snapshot!, record: store.state.firstMatchRecord, now: now, calendar: clock.calendar)
        #expect(home.sections.map(\.kind) == ["invite", "openInvitations"])
        await store.send(.showHostingDetail(hostingID))
        #expect(store.state.hostingDetailID == hostingID)
    }

    @Test("友達ありから届いたお誘いに返事できる")
    func withFriendsReplies() async {
        let store = store(seed: .withFriends)
        await store.send(.startDemo(.withFriends))
        await store.receive(\.demoSnapshotLoaded)
        await store.send(.saveProfileTapped)
        await store.receive(\.profileSaved)
        // An own open invitation must not hide the reply result (demo returns the whole projection).
        await store.send(.startInvitation(.blank))
        await store.send(.composer(.presented(.candidateSelected("tomorrowNight"))))
        await store.send(.composer(.presented(.allFriendsToggled)))
        await store.send(.composer(.presented(.modeSelected(.online))))
        await store.send(.composer(.presented(.submitTapped)))
        await store.receive(\.composer.presented.delegate.submit)
        await store.receive(\.hostingCreated)
        await store.send(.sentInvitationDismissed)
        let invitation = try! #require(store.state.snapshot?.invitations.first)
        await store.send(.openReply(invitation.id))
        await store.send(.reply(.presented(.choiceSelected(.firstHalf))))
        await store.send(.reply(.presented(.acceptTapped)))
        await store.receive(\.reply.presented.delegate.respond)
        await store.receive(\.respondToInvitation)
        await store.receive(\.hostingMutationCompleted)
        #expect(store.state.snapshot?.invitations.first?.myInvitation?.status == .accepted)
        #expect(store.state.snapshot?.hostings.count == 1)
        #expect(store.state.reply == nil)
        #expect(store.state.acceptedInvitation?.id == invitation.id)
        #expect(store.state.acceptedInvitation?.myInvitation?.intervals?.count == 1)
        await store.send(.acceptedInvitationDismissed)
        #expect(store.state.acceptedInvitation == nil)
        await store.send(.respondToInvitation(invitation.id, .declined, []))
        await store.receive(\.hostingMutationCompleted)
        #expect(store.state.acceptedInvitation == nil)
        await store.send(.respondToInvitation(invitation.id, .accepted, [invitation.candidateRange]))
        await store.receive(\.hostingMutationCompleted)
        await store.send(.acceptedInvitationDismissed)
        let home = HomeDashboard.make(snapshot: store.state.snapshot!, record: store.state.firstMatchRecord, now: now, calendar: clock.calendar)
        #expect(home.noticeCount == 0)
        #expect(!home.sections.map(\.kind).contains("todo"))
        let plans = PlansDashboard.make(snapshot: store.state.snapshot!, now: now)
        #expect(plans.sections.contains { if case let .answeredInvitations(items) = $0 { items.map(\.id) == [invitation.id] } else { false } })
    }
}

@MainActor
@Suite("アカウント境界と再送")
struct FirstMatchBoundaryTests {
    let now = t(1, 16)
    let tanaka = friend("田中")

    private func signedInState(user: String = "user-1") -> AppFeature.State {
        var state = AppFeature.State()
        state.route = .main
        state.authenticationSession = AuthenticationSession(userID: user, accessToken: "access-\(user)")
        state.snapshot = .empty()
        state.snapshot?.friends = [tanaka]
        return state
    }

    private func makeStore(_ state: AppFeature.State, client: HimatchClient = .productionPlaceholder,
                           configure: (inout DependencyValues) -> Void = { _ in }) -> TestStoreOf<AppFeature> {
        let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
            $0.himatchClient = client
            $0.firstMatchLocalStore = .inMemory()
            $0.date.now = now
            $0.calendar = clock.calendar
            $0.uuid = .incrementing
            $0.continuousClock = ImmediateClock()
            configure(&$0)
        }
        store.exhaustivity = .off
        return store
    }

    @Test("別アカウントへ切り替えると作成・返事・送信結果・バナーを破棄する")
    func ownerChangeClearsInvitationState() async {
        var state = signedInState()
        state.composer = InvitationComposerFeature.State(
            start: .blank, friends: [tanaka], availability: [], candidates: [], lastMeeting: nil, now: now, operationID: UUID(1)
        )
        state.sentInvitation = makeHosting(range: TimeIntervalRange(start: t(1, 19), end: t(1, 22)))
        state.acceptedInvitation = state.sentInvitation
        state.firstFriend = FirstFriendMoment(friendID: tanaka.id, hintRevision: 0)
        state.participationBanner = ParticipationBanner(title: "田中さんが参加OK", detail: "今夜")
        state.shownParticipationKeys = ["key"]
        state.firstMatchRecord.inviteCodeShared = true
        state.calendarPresented = true
        let store = makeStore(state)
        await store.send(.authenticationStateChanged(.authenticated(AuthenticationSession(userID: "user-2", accessToken: "access-2"))))
        #expect(store.state.composer == nil)
        #expect(store.state.reply == nil)
        #expect(store.state.sentInvitation == nil)
        #expect(store.state.acceptedInvitation == nil)
        #expect(store.state.firstFriend == nil)
        #expect(store.state.participationBanner == nil)
        #expect(store.state.shownParticipationKeys.isEmpty)
        #expect(store.state.firstMatchRecord == FirstMatchRecord())
        #expect(!store.state.calendarPresented)
    }

    @Test("切り替え前のアカウントの送信結果は反映しない")
    func lateResultIgnored() async {
        let store = makeStore(signedInState(user: "user-2"))
        var created = AppSnapshot.empty()
        created.hostings = [makeHosting(range: TimeIntervalRange(start: t(1, 19), end: t(1, 22)))]
        await store.send(.hostingCreated(created, owner: "user-1"))
        #expect(store.state.sentInvitation == nil)
        #expect(store.state.snapshot?.hostings.isEmpty == true)
        await store.send(.responseFailed("失敗", owner: "user-1"))
        #expect(store.state.alertMessage == nil)
        await store.send(.hostingMutationCompleted(UUID(5), true, created, owner: "user-1"))
        #expect(store.state.snapshot?.hostings.isEmpty == true)
    }

    @Test("送信中はお誘い作成を閉じられず、再試行で同じ操作IDを使う")
    func closeWhileSubmittingIsIgnored() async {
        var composer = InvitationComposerFeature.State(
            start: .blank, friends: [tanaka], availability: [], candidates: [], lastMeeting: nil, now: now, operationID: UUID(7)
        )
        composer.isSubmitting = true
        var state = signedInState()
        state.composer = composer
        let store = makeStore(state)
        await store.send(.composer(.presented(.closeTapped)))
        await store.send(.composer(.presented(.delegate(.close))))
        #expect(store.state.composer?.operationID == UUID(7))
    }

    @Test("引き下げ更新は友達・暇・お誘いをまとめて再読み込みする")
    func pullToRefreshReloadsFriendships() async {
        var client = HimatchClient.productionPlaceholder
        client.loadAvailability = { [] }
        client.loadHostings = { ([], []) }
        let friendship = FriendshipSnapshot(inviteCode: nil, friends: [tanaka], requests: [])
        let store = makeStore(signedInState(), client: client) {
            $0.friendshipClient.load = { _ in friendship }
        }
        await store.send(.homeRefreshed)
        await store.receive(\.reloadFriendships)
        await store.receive(\.reloadAvailability)
        await store.receive(\.reloadHostings)
        await store.receive(\.friendshipsLoaded)
        #expect(store.state.snapshot?.friends == [tanaka])
    }
}

@MainActor
@Suite("お誘いの通知を開く")
struct InvitationNotificationOpenTests {
    let now = t(1, 16)
    let tanaka = friend("田中")

    private func invitation(id: UUID, status: HostingStatus = .recruiting) -> Hosting {
        makeHosting(
            id: id, range: TimeIntervalRange(start: t(2, 19), end: t(2, 21)), status: status, hostedByMe: false,
            myInvitation: HostingInvitation(status: .pending, version: 1, intervals: nil), friends: [tanaka]
        )
    }

    private func store(_ snapshot: AppSnapshot, client: HimatchClient, route: AppFeature.State.Route = .main) -> TestStoreOf<AppFeature> {
        var state = AppFeature.State()
        state.route = route
        state.authenticationSession = AuthenticationSession(userID: "user-1", accessToken: "access")
        state.snapshot = snapshot
        let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
            $0.himatchClient = client
            $0.firstMatchLocalStore = .inMemory()
            $0.date.now = now
            $0.calendar = clock.calendar
            $0.uuid = .incrementing
            $0.continuousClock = ImmediateClock()
        }
        store.exhaustivity = .off
        return store
    }

    private func toAnswer(_ store: TestStoreOf<AppFeature>) -> [UUID] {
        (store.state.snapshot?.invitations ?? []).filter { !$0.isHostedByMe && HomeDashboard.needsAnswer($0, now: now) }.map(\.id)
    }

    @Test("通知を開くと最新のお誘いを取り直してお知らせを開き、届いたお誘いを要対応に出す")
    func openingShowsNewInvitation() async {
        var snapshot = AppSnapshot.empty()
        snapshot.friends = [tanaka]
        let received = invitation(id: UUID(120))
        var client = HimatchClient.productionPlaceholder
        client.loadHostings = { ([], [received]) }
        let store = store(snapshot, client: client)

        await store.send(.notificationOpened(.init(kind: "hosting_invitation", recipientID: "user-1")))
        await store.receive(\.systemActionsForeground)
        await store.receive(\.showInbox)
        await store.receive(\.hostingLoadCompleted)
        #expect(store.state.inboxPresented)
        #expect(toAnswer(store) == [UUID(120)])
        #expect(HomeDashboard.make(snapshot: store.state.snapshot!, record: store.state.firstMatchRecord, now: now, calendar: clock.calendar).noticeCount == 1)
    }

    @Test("通知を開いたときに取り消されていたお誘いは返事の対象に出さない")
    func cancelledInvitationOffersNoReply() async {
        var snapshot = AppSnapshot.empty()
        snapshot.friends = [tanaka]
        snapshot.invitations = [invitation(id: UUID(121))]
        let cancelled = invitation(id: UUID(121), status: .cancelled)
        var client = HimatchClient.productionPlaceholder
        client.loadHostings = { ([], [cancelled]) }
        let store = store(snapshot, client: client)
        #expect(toAnswer(store) == [UUID(121)])

        await store.send(.notificationOpened(.init(kind: "hosting_invitation", recipientID: "user-1")))
        await store.receive(\.showInbox)
        await store.receive(\.hostingLoadCompleted)
        #expect(store.state.inboxPresented)
        #expect(toAnswer(store).isEmpty)
    }

    @Test("ログイン前に通知を開いてもお知らせは開かず、本人の画面が整うまで待つ")
    func openingBeforeMainDoesNotPresentInbox() async {
        let store = store(AppSnapshot.empty(), client: .productionPlaceholder, route: .profile)
        let opened = OpenedNotification(kind: "hosting_invitation", recipientID: "user-1")
        await store.send(.notificationOpened(opened))
        #expect(!store.state.inboxPresented)
        #expect(store.state.pendingOpenedNotification == opened)
    }

    @Test("通知の説明はお誘いの通知だけを示し、名前と内容が出ることを伝える")
    func settingsInfoNamesInvitationsOnly() {
        let lines = NotificationSettingsSection.infoLines.joined()
        #expect(lines.contains("お誘い"))
        #expect(!lines.contains("自動提案"))
        #expect(lines.contains("相手の名前と遊ぶ内容が出ます"))
        #expect(NotificationSettingsSection.infoLines.count <= 3)
    }
}

