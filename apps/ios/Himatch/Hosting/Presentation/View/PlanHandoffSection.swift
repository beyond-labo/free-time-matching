import SwiftUI

/// After a 参加OK: put the plan in a calendar, or send it to the chat app the friends already use (Requirement 17).
struct PlanHandoffSection: View {
    let plan: PlanHandoff

    @Environment(\.calendar) private var calendar
    @Environment(\.openURL) private var openURL
    @State private var editorPresented = false
    @State private var savedPlan: PlanHandoff?

    var body: some View {
        VStack(alignment: .leading, spacing: HimatchSpacing.s) {
            SectionHeader("予定を忘れない・伝える")
            if plan.isTimeSettled {
                Menu {
                    Button { editorPresented = true } label: { Label("iPhone のカレンダー", systemImage: "calendar") }
                    if let url = plan.googleCalendarURL {
                        Button { openURL(url) } label: { Label("Google カレンダー", systemImage: "arrow.up.right.square") }
                    }
                    ShareLink(item: PlanCalendarFile(plan: plan), preview: SharePreview(plan.title)) {
                        Label("ほかのカレンダーアプリ", systemImage: "square.and.arrow.up")
                    }
                } label: {
                    Label("カレンダーを開く", systemImage: "calendar.badge.plus")
                }
                .menuStyle(.button)
                .buttonStyle(.himatchSecondary(tint: HimatchColor.plan))
                if savedPlan == plan {
                    Label("カレンダーに追加しました", systemImage: "checkmark.circle.fill")
                        .font(HimatchFont.supporting).foregroundStyle(HimatchColor.plan)
                }
            }
            ShareLink(item: plan.shareMessage(calendar: calendar)) {
                Label("送る", systemImage: "square.and.arrow.up")
            }
            .accessibilityLabel("予定を送る")
            .buttonStyle(.himatchSecondary(tint: HimatchColor.plan))
            Text(hint)
                .font(HimatchFont.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .himatchCard()
        .sheet(isPresented: $editorPresented) {
            CalendarEventEditor(plan: plan) { saved in
                editorPresented = false
                if saved { savedPlan = plan }
            }
            .ignoresSafeArea()
        }
    }

    private var hint: String {
        plan.isTimeSettled
            ? "友達の名前は入りません。あとで変更や取り消しをしても、追加した予定は変わりません。"
            : "全員そろう時間がまだありません。候補の時間を送って相談できます。"
    }
}
