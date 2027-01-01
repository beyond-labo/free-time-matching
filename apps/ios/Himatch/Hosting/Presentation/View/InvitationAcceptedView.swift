import SwiftUI

/// Who and when, right after the user sent 参加OK, with the plan ready to take along (7.12, 17.2).
struct InvitationAcceptedView: View {
    let invitation: Hosting
    let now: Date
    let onDone: () -> Void

    @Environment(\.calendar) private var calendar

    private var hostName: String { invitation.host?.displayName ?? "主催者" }

    /// The times the user chose, as the server returned them.
    private var when: String {
        (invitation.myInvitation?.intervals ?? [])
            .map { AvailabilityFormatting.friendlyRange($0, calendar: calendar, now: now) }
            .joined(separator: "、")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: HimatchSpacing.l) {
                    VStack(spacing: HimatchSpacing.s) {
                        ProfileAvatar(iconKey: invitation.host?.icon, size: 72)
                        Text("\(hostName)さんに\n参加OKを送りました")
                            .font(HimatchFont.hero)
                            .multilineTextAlignment(.center)
                            .accessibilityAddTraits(.isHeader)
                    }
                    .padding(.top, HimatchSpacing.l)

                    VStack(alignment: .leading, spacing: HimatchSpacing.xs) {
                        if !when.isEmpty { LabeledContent("いつ", value: when) }
                        LabeledContent("会い方", value: invitation.meetingDescription)
                        if let activity = invitation.activityTitle {
                            LabeledContent("なにする", value: activity)
                        }
                    }
                    .himatchCard()

                    if let plan = PlanHandoff(invitation, now: now) {
                        PlanHandoffSection(plan: plan)
                    }

                    InfoRow(
                        icon: "calendar.badge.checkmark",
                        title: "この時間は暇から外れます",
                        detail: "ほかの友達から、空いているように見えません。時間の変更と取り消しは、予定タブの「返事したお誘い」からできます。",
                        tint: HimatchColor.plan
                    )
                    .himatchCard()
                }
                .padding(HimatchSpacing.m)
            }
            .background(HimatchColor.background)
            .safeAreaInset(edge: .bottom) {
                Button("閉じる", action: onDone)
                    .buttonStyle(.himatchPrimary)
                    .padding(HimatchSpacing.m)
                    .background(.bar)
            }
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
