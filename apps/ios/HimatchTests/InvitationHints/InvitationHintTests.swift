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
        let repository = BackendInvitationHintAdapter(baseURL: URL(string: "https://api.example.com/")!, session: hintSession { request, _ in
            recorded.withValue { $0.append(request) }
            return (200, Data(body.utf8))
        }).repository()
        let snapshot = try await repository.load("access")
        let request = try #require(recorded.value.first)
        #expect(request.url?.path == "/v1/invitation-hints")
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access")
        #expect(snapshot.acknowledged)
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
        #expect(recorded.value.first?.url?.path == "/v1/invitation-hints/acknowledgement")
        #expect(recorded.value.first?.httpMethod == "POST")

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
    @Test("説明は一文と5行で、アプリの文字列に「非公開」が残らない")
    func noPrivateWording() throws {
        #expect(AvailabilityMeaning.lines.count == 5)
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
