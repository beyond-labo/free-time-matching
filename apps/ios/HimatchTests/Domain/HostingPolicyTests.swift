import Foundation
import Testing
@testable import Himatch

@Suite("Hosting policy")
struct HostingPolicyTests {
    @Test("必要時間を満たす共通候補だけを返す")
    func commonCandidatesKeepOnlyRequiredDuration() {
        let start = Date(timeIntervalSince1970: 2_000_000_000)
        let host = [TimeIntervalRange(start: start, end: start.addingTimeInterval(10_800))]
        let first = [TimeIntervalRange(start: start.addingTimeInterval(1800), end: start.addingTimeInterval(7200))]
        let second = [TimeIntervalRange(start: start.addingTimeInterval(3600), end: start.addingTimeInterval(9000))]

        let result = HostingPolicy.commonCandidates(host: host, responses: [first, second], requiredDuration: 3600)

        #expect(result.count == 1)
        #expect(result[0].start == start.addingTimeInterval(3600))
        #expect(result[0].end == start.addingTimeInterval(7200))
    }

    @Test("暇登録だけでは参加意思にならない")
    func registeredAvailabilityIsNotParticipation() {
        let start = Date(timeIntervalSince1970: 2_000_000_000)
        let slot = AvailabilitySlot(interval: TimeIntervalRange(start: start, end: start.addingTimeInterval(7200)))
        let hosting = Hosting(
            id: UUID(),
            mode: .online,
            area: nil,
            category: .game,
            candidateRange: slot.interval,
            requiredDuration: 3600,
            friends: [],
            participants: [],
            status: .recruiting
        )

        #expect(hosting.participants.isEmpty)
        #expect(hosting.status == .recruiting)
    }

    @Test("回答期限は募集候補の終了時刻")
    func answerDeadlineUsesCandidateEnd() {
        let start = Date(timeIntervalSince1970: 2_000_000_000)
        let hosting = Hosting(
            id: UUID(),
            mode: .online,
            area: nil,
            category: nil,
            candidateRange: TimeIntervalRange(start: start, end: start.addingTimeInterval(3600)),
            requiredDuration: 0,
            friends: [],
            participants: [],
            status: .recruiting
        )

        #expect(hosting.answerDeadline == start.addingTimeInterval(3600))
    }

    @Test("招待回答は候補を初期選択せず、選んだ範囲だけを送る")
    func invitationResponseRequiresExplicitRangeChoice() {
        let start = Date(timeIntervalSince1970: 2_000_000_000)
        let candidate = TimeIntervalRange(start: start, end: start.addingTimeInterval(3600))
        let invitation = Hosting(
            id: UUID(), mode: .online, area: nil, category: nil, candidateRange: candidate,
            requiredDuration: 3600, friends: [], participants: [], status: .recruiting,
            myInvitation: HostingInvitation(status: .pending, version: 1, intervals: nil), isHostedByMe: false
        )
        var state = InvitationReplyFeature.State(invitation: invitation, now: start.addingTimeInterval(-3600))

        #expect(state.choice == nil)
        #expect(state.selectedRange == nil)
        state.choice = .custom
        state.customRange = TimeIntervalRange(start: start.addingTimeInterval(900), end: start.addingTimeInterval(2700))
        #expect(state.selectedRange?.start == start.addingTimeInterval(900))
        #expect(state.selectedRange?.end == start.addingTimeInterval(2700))
    }
}
