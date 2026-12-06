import SwiftUI

/// What registering free time means since invitation hints (invitation-hints 6.1).
/// The screens carry one short line; the rest sits behind the i button.
enum AvailabilityMeaning {
    static let line = "暇は、重なる時間だけ友達に伝わります"
    static let title = "暇の伝わり方"
    static let lines = [
        "暇は予定を入れたい時間です",
        "友達の暇と重なる時間だけが、友達のホームに「空いていそう」と出ます",
        "暇の一覧やカテゴリは見えません",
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
