import ComposableArchitecture
import Foundation
import Testing
@testable import Himatch

private let clock = AvailabilityTestClock.self
private func t(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { clock.date(day: day, hour: hour, minute: minute) }
private func range(_ start: Date, _ end: Date) -> TimeIntervalRange { TimeIntervalRange(start: start, end: end) }
private func spans(_ slots: [AvailabilitySlot]) -> [[Date]] { slots.map { [$0.interval.start, $0.interval.end] } }

@Suite("参加OKした時間と暇")
struct PromisedTimeTests {
    private let slot = AvailabilitySlot(interval: range(t(3, 10), t(3, 14)), category: .game)

    private func received(_ status: HostingInvitation.Status, _ intervals: [TimeIntervalRange]?, hosting: HostingStatus = .recruiting) -> Hosting {
        makeHosting(range: range(t(3, 10), t(3, 14)), status: hosting, hostedByMe: false,
                    myInvitation: HostingInvitation(status: status, version: 2, intervals: intervals))
    }

    private func snapshot(hostings: [Hosting] = [], invitations: [Hosting] = []) -> AppSnapshot {
        var value = AppSnapshot.empty(availability: [slot])
        value.hostings = hostings
        value.invitations = invitations
        return value
    }

    @Test("自分が参加OKした時間だけを外し、残りは種類と最初のIDを保つ")
    func invitee() {
        let value = snapshot(invitations: [received(.accepted, [range(t(3, 11), t(3, 12))])])
        let free = value.freeAvailability
        #expect(spans(free) == [[t(3, 10), t(3, 11)], [t(3, 12), t(3, 14)]])
        #expect(free.allSatisfy { $0.category == .game })
        #expect(free[0].id == slot.id)
        #expect(free[1].id != slot.id)
        #expect(free == value.freeAvailability) // the same IDs every time
        #expect(value.availability == [slot])
    }

    @Test("主催したお誘いは、友達が参加OKした時間をすべて外す")
    func host() {
        let hosting = makeHosting(range: range(t(3, 10), t(3, 14)), participants: [
            Participation(id: UUID(), friend: friend("田中"), approvedIntervals: [range(t(3, 13), t(3, 14))]),
            Participation(id: UUID(), friend: friend("佐藤"), approvedIntervals: [range(t(3, 10), t(3, 12)), range(t(3, 11), t(3, 12))]),
        ])
        #expect(spans(snapshot(hostings: [hosting]).freeAvailability) == [[t(3, 12), t(3, 13)]])
    }

    @Test("返事待ち・見送り・取消のお誘いでは外さない")
    func notPromised() {
        let accepted = [range(t(3, 11), t(3, 12))]
        let value = snapshot(
            hostings: [makeHosting(range: range(t(3, 10), t(3, 14)))],
            invitations: [received(.pending, nil), received(.declined, nil), received(.accepted, accepted, hosting: .cancelled)]
        )
        #expect(value.freeAvailability == [slot])
    }

    @MainActor
    @Test("すべて埋まった暇は、予定タブとカレンダーの暇と時間候補に出ない")
    func fullyPromised() {
        let invitation = received(.accepted, [range(t(3, 10), t(3, 14))])
        let value = snapshot(invitations: [invitation])
        let plans = PlansDashboard.make(snapshot: value, now: t(1, 16))
        #expect(plans.sections.last == .availability([], busyIDs: []))
        #expect(HomeView.scheduleItems(value).map(\.id) == [.accepted(invitation.id)])
        let candidates = HomeDashboard.inviteCandidates(value, hints: nil, selectedFriendIDs: [], now: t(1, 16), calendar: clock.calendar)
        #expect(!candidates.contains { $0.kind == .availability(slot.id) })
    }

    @MainActor
    @Test("分かれた暇の削除は、見えている部分だけを消す")
    func deletingPiece() async throws {
        let subtracted = LockIsolated<[[Date]]>([])
        var state = AppFeature.State()
        state.route = .main
        state.snapshot = snapshot(invitations: [received(.accepted, [range(t(3, 11), t(3, 12))])])
        let pieces = try #require(state.snapshot?.freeAvailability)
        var client = HimatchClient.productionPlaceholder
        client.removeAvailability = { _ in
            Issue.record("暇全体の削除は呼ばれない想定")
            return .empty()
        }
        client.subtractAvailability = { interval, _ in
            subtracted.withValue { $0.append([interval.start, interval.end]) }
            return .empty()
        }
        let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
            $0.date.now = AvailabilityTestClock.now
            $0.calendar = AvailabilityTestClock.calendar
            $0.himatchClient = client
            $0.uuid = .incrementing
        }
        store.exhaustivity = .off
        for piece in pieces {
            await store.send(.removeAvailability(piece.id))
            await store.receive(\.snapshotMutationCompleted)
            await store.send(.snapshotMutationCompleted(state.snapshot!))
        }
        #expect(subtracted.value == [[t(3, 10), t(3, 11)], [t(3, 12), t(3, 14)]])
    }
}
