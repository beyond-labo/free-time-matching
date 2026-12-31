import SwiftUI

/// 「暇」 on a friend's profile: the friend's free time in the next 14 days; a time opens an invitation
/// with that friend and time chosen (invitation-hints 10.7, 10.8).
struct FriendAvailabilitySection: View {
    static let emptyText = "いま見える暇はありません"

    let friend: FriendProfile
    let snapshot: HintSnapshot?
    let now: Date
    let onInvite: (TimeIntervalRange) -> Void
    let onShare: () -> Void

    @Environment(\.calendar) private var calendar

    var body: some View {
        Section("暇") {
            if let snapshot {
                if snapshot.acknowledged {
                    let times = InvitationHintPolicy.friendTimes(snapshot, friendID: friend.id, now: now)
                    ForEach(times, id: \.start) { row($0) }
                    if times.isEmpty { EmptyRowText(Self.emptyText) }
                } else {
                    Button("友達と暇を見せ合う", action: onShare)
                }
            } else {
                EmptyRowText("暇を読み込めていません")
            }
        }
    }

    @ViewBuilder
    private func row(_ range: TimeIntervalRange) -> some View {
        let when = AvailabilityFormatting.friendlyRange(range, calendar: calendar, now: now)
        if InvitationHintPolicy.candidate(friend: friend, range: range, now: now, calendar: calendar) != nil {
            Button { onInvite(range) } label: {
                HStack {
                    Text(when).foregroundStyle(Color.primary)
                    Spacer(minLength: HimatchSpacing.xs)
                    Text("誘う")
                }
                .frame(minHeight: HimatchMetrics.minTapTarget)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("\(when)、この時間に誘う")
        } else {
            Text(when)
        }
    }
}
