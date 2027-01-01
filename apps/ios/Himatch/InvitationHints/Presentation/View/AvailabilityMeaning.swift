import SwiftUI

/// Who sees registered free time (invitation-hints 6.1, 10.2).
/// The screens carry one short line; the rest sits behind the i button.
enum AvailabilityMeaning {
    static let line = "登録した暇の日時は、友達に見えます"
    static let title = "暇の伝わり方"
    static let lines = [
        "暇は予定を入れたい時間です",
        "登録した暇の日時は、友達全員に見えます",
        "お誘いを送った時間も暇に加わり、見えるようになります",
        "参加OKになった時間は、暇から外れます",
        "見せたくないときは、設定でオフにできます",
        "友達でない人と、ブロックした相手には見えません",
        "ゲームやご飯などの種類は見えません",
        "暇の登録は参加OKではありません",
        "お誘いでは、内容と参加OKした時間が相手に伝わります",
    ]
}

/// The i button that opens the meaning in a small popover.
struct AvailabilityMeaningInfoButton: View {
    var body: some View {
        InfoButton(title: AvailabilityMeaning.title, lines: AvailabilityMeaning.lines, accessibilityLabel: "暇の伝わり方の説明")
    }
}

/// The one line with its i button, placed before sign-in, on the editor and in the timeline detail.
struct AvailabilityMeaningLine: View {
    var body: some View {
        HStack(alignment: .center, spacing: HimatchSpacing.xxs) {
            Text(AvailabilityMeaning.line)
                .font(HimatchFont.supporting)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            AvailabilityMeaningInfoButton()
        }
    }
}
