import Foundation
import Testing
@testable import Himatch

@Suite("Plan handoff")
struct PlanHandoffTests {
    /// 2027-01-02 (土) 20:00 JST
    private let start = Date(timeIntervalSince1970: 1_798_887_600)
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return calendar
    }

    private func range(_ from: Double, _ to: Double) -> TimeIntervalRange {
        TimeIntervalRange(start: start.addingTimeInterval(from * 3600), end: start.addingTimeInterval(to * 3600))
    }

    private func hosting(
        accepted: [TimeIntervalRange], mode: HostingMode = .online, area: HostingArea? = nil,
        status: HostingStatus = .recruiting, activity: String? = "ボドゲ"
    ) -> Hosting {
        Hosting(
            id: UUID(), mode: mode, area: area, category: nil, candidateRange: range(0, 4), requiredDuration: 0, friends: [],
            participants: accepted.enumerated().map { index, interval in
                Participation(id: UUID(), friend: FriendProfile(id: UUID(), displayName: "友達\(index)", icon: "leaf.fill"), approvedIntervals: [interval])
            },
            status: status, activity: activity
        )
    }

    private func received(_ status: HostingInvitation.Status, _ intervals: [TimeIntervalRange]?) -> Hosting {
        var value = hosting(accepted: [])
        value.isHostedByMe = false
        value.myInvitation = HostingInvitation(status: status, version: 1, intervals: intervals)
        return value
    }

    @Test("主催者は、参加OKした友達の時間を持ち出す")
    func hostTakesTheAcceptedTime() throws {
        let plan = try #require(PlanHandoff(hosting(accepted: [range(1, 3)]), now: start))
        #expect(plan.start == range(1, 3).start)
        #expect(plan.end == range(1, 3).end)
        #expect(plan.isTimeSettled)
    }

    @Test("2人以上なら全員そろう時間を使い、重ならなければ候補の共有だけにする")
    func severalAnswersUseTheCommonTime() throws {
        let common = try #require(PlanHandoff(hosting(accepted: [range(0, 3), range(1, 4)]), now: start))
        #expect(common.start == range(1, 3).start && common.end == range(1, 3).end)
        #expect(common.isTimeSettled)

        let apart = try #require(PlanHandoff(hosting(accepted: [range(0, 1), range(2, 4)]), now: start))
        #expect(apart.start == range(0, 4).start && apart.end == range(0, 4).end)
        #expect(!apart.isTimeSettled)
        #expect(apart.googleCalendarURL == nil)
        #expect(apart.shareMessage(calendar: calendar).contains("候補：1月2日(土) 20:00〜翌0:00（時間はこれから相談）"))
    }

    @Test("招待された側は、自分が参加OKした時間だけを持ち出す")
    func inviteeTakesTheirOwnAnswer() throws {
        let plan = try #require(PlanHandoff(received(.accepted, [range(1, 2)]), now: start))
        #expect(plan.start == range(1, 2).start && plan.end == range(1, 2).end)
        #expect(PlanHandoff(received(.pending, nil), now: start) == nil)
        #expect(PlanHandoff(received(.declined, nil), now: start) == nil)
    }

    @Test("参加OKがない、取り消し済み、終わった予定は持ち出せない")
    func nothingToTake() {
        #expect(PlanHandoff(hosting(accepted: []), now: start) == nil)
        #expect(PlanHandoff(hosting(accepted: [range(0, 1)], status: .cancelled), now: start) == nil)
        #expect(PlanHandoff(hosting(accepted: [range(0, 1)]), now: range(0, 1).end) == nil)
    }

    @Test("共有の文は日付を書き、友達の名前を入れない")
    func shareMessage() throws {
        let plan = try #require(PlanHandoff(hosting(accepted: [range(0, 2)], mode: .offline, area: .shibuya), now: start))
        #expect(plan.shareMessage(calendar: calendar) == "ボドゲ\n日時：1月2日(土) 20:00〜22:00\n会い方：会う（渋谷）")
        #expect(!plan.calendarNotes.contains("友達0"))
    }

    @Test("内容と場所が決まっていなくても、分かる言葉で出す")
    func undecidedDetails() throws {
        let plan = try #require(PlanHandoff(hosting(accepted: [range(0, 2)], mode: .offline, area: .discussLater, activity: nil), now: start))
        #expect(plan.title == "友達と遊ぶ")
        #expect(plan.area == nil)
        #expect(plan.meeting == "会う（場所はあとで相談）")
    }

    @Test("Google カレンダーの URL は時刻を UTC で渡し、記号を崩さない")
    func googleCalendarURL() throws {
        let plan = try #require(PlanHandoff(hosting(accepted: [range(0, 2)], activity: "A+B & C"), now: start))
        let url = try #require(plan.googleCalendarURL)
        let query = try #require(url.query(percentEncoded: true))
        #expect(url.host() == "calendar.google.com")
        #expect(query.contains("dates=20270102T110000Z/20270102T130000Z"))
        #expect(query.contains("text=A%2BB%20%26%20C"))
        #expect(!query.contains("location="))
    }

    @Test("ほかのカレンダー用のファイルは、時刻を UTC で書き、記号を崩さず、長い行を折り返す")
    func calendarFile() throws {
        let long = String(repeating: "あ", count: 40)
        let plan = try #require(PlanHandoff(hosting(accepted: [range(0, 2)], mode: .offline, area: .shibuya, activity: "A,B;C\\" + long), now: start))
        let file = plan.calendarFile(createdAt: start)
        let lines = file.components(separatedBy: "\r\n")
        #expect(lines.first == "BEGIN:VCALENDAR")
        #expect(lines.suffix(3) == ["END:VEVENT", "END:VCALENDAR", ""])
        #expect(lines.contains("DTSTART:20270102T110000Z"))
        #expect(lines.contains("DTEND:20270102T130000Z"))
        #expect(lines.contains("LOCATION:渋谷"))
        #expect(lines.allSatisfy { $0.utf8.count <= 75 })
        let unfolded = file.replacingOccurrences(of: "\r\n ", with: "")
        #expect(unfolded.contains("SUMMARY:A\\,B\\;C\\\\" + long + "\r\n"))
        #expect(unfolded.contains("\\n\(HimatchApp.displayName)で決めた予定"))
        #expect(!file.contains("友達0"))
        #expect(plan.calendarFile(createdAt: start) == file)
    }
}
