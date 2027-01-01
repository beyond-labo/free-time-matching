import Foundation

/// What the user takes to a calendar or a chat app once there is a 参加OK (ios-first-match-flow Requirement 17).
/// It never carries friends' names: calendars and chats are often shared with other people.
struct PlanHandoff: Equatable, Sendable {
    /// The hosting the plan comes from, so that a calendar can tell the same plan when it is added again.
    var hostingID: UUID
    var activity: String?
    var mode: HostingMode
    /// A decided meeting area. `nil` when online or still to be discussed.
    var area: HostingArea?
    var start: Date
    var end: Date
    /// False while two or more 参加OK share no common time. The time is then still to be discussed, so it
    /// can be shared but not added to a calendar.
    var isTimeSettled: Bool

    /// `nil` unless the plan has a 参加OK, is still open and is not over.
    init?(_ hosting: Hosting, now: Date) {
        guard hosting.status == .recruiting || hosting.status == .confirmed,
              let (range, isSettled) = Self.time(of: hosting), range.end > now else { return nil }
        hostingID = hosting.id
        activity = hosting.activityTitle
        mode = hosting.mode
        area = hosting.mode == .offline && hosting.area != .discussLater ? hosting.area : nil
        start = range.start
        end = range.end
        isTimeSettled = isSettled
    }

    private static func time(of hosting: Hosting) -> (TimeIntervalRange, isSettled: Bool)? {
        guard hosting.isHostedByMe else {
            guard let invitation = hosting.myInvitation, invitation.status == .accepted,
                  let range = invitation.intervals?.first else { return nil }
            return (range, true)
        }
        switch hosting.participants.count {
        case 0:
            return nil
        case 1:
            guard let range = hosting.participants[0].approvedIntervals.first else { return nil }
            return (range, true)
        default:
            guard let everyone = HostingPolicy.everyoneAvailable(candidate: hosting.candidateRange, participants: hosting.participants) else {
                return (hosting.candidateRange, false)
            }
            return (everyone, true)
        }
    }
}

extension PlanHandoff {
    var title: String { activity ?? "友達と遊ぶ" }

    /// "オンライン" / "会う（渋谷）" / "会う（場所はあとで相談）"
    var meeting: String {
        switch mode {
        case .online: mode.displayName
        case .offline: "\(mode.displayName)（\(area?.rawValue ?? "場所はあとで相談")）"
        }
    }

    var calendarNotes: String { "会い方：\(meeting)\n\(HimatchApp.displayName)で決めた予定" }

    /// The date is written out because the message is read later, when 「今夜」 may mean another day.
    func shareMessage(calendar: Calendar) -> String {
        let range = AvailabilityFormatting.range(TimeIntervalRange(start: start, end: end), calendar: calendar)
        return [
            title,
            isTimeSettled ? "日時：\(range)" : "候補：\(range)（時間はこれから相談）",
            "会い方：\(meeting)",
        ].joined(separator: "\n")
    }

    /// Google Calendar's prefilled「予定を作成」page, for people whose Google account is not in the iPhone's calendar.
    var googleCalendarURL: URL? {
        guard isTimeSettled else { return nil }
        var components = URLComponents(string: "https://calendar.google.com/calendar/render")
        components?.queryItems = [
            URLQueryItem(name: "action", value: "TEMPLATE"),
            URLQueryItem(name: "text", value: title),
            URLQueryItem(name: "dates", value: "\(Self.utcStamp(start))/\(Self.utcStamp(end))"),
            URLQueryItem(name: "details", value: calendarNotes),
        ] + (area.map { [URLQueryItem(name: "location", value: $0.rawValue)] } ?? [])
        // URLComponents leaves "+" as it is, and the receiving page would read it as a space.
        let query = components?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        components?.percentEncodedQuery = query
        return components?.url
    }

    /// One event in the iCalendar format (RFC 5545), for any other calendar app.
    func calendarFile(createdAt: Date) -> String {
        ([
            "BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Beyond Labo//Aimano//JA",
            "BEGIN:VEVENT",
            "UID:\(hostingID.uuidString.lowercased())@aimano.beyond-labo.com",
            "DTSTAMP:\(Self.utcStamp(createdAt))",
            "DTSTART:\(Self.utcStamp(start))",
            "DTEND:\(Self.utcStamp(end))",
            "SUMMARY:\(Self.escaped(title))",
            "DESCRIPTION:\(Self.escaped(calendarNotes))",
        ] + (area.map { ["LOCATION:\(Self.escaped($0.rawValue))"] } ?? []) + ["END:VEVENT", "END:VCALENDAR"])
            .map { Self.folded($0) + "\r\n" }.joined()
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    /// A line holds at most 75 bytes; the rest continues on lines that begin with a space.
    private static func folded(_ line: String) -> String {
        var result = ""
        var bytes = 0
        for scalar in line.unicodeScalars {
            let size = String(scalar).utf8.count
            if bytes + size > 75 {
                result += "\r\n "
                bytes = 1
            }
            result.unicodeScalars.append(scalar)
            bytes += size
        }
        return result
    }

    /// "20270102T110000Z"
    private static func utcStamp(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(dateSeparator: .omitted, timeSeparator: .omitted, timeZone: .gmt))
    }
}
