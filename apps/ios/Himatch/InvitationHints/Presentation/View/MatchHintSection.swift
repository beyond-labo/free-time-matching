import SwiftUI

/// 「合いそう」 on Home's invite card: friends whose free time overlaps the user's, earliest first
/// (invitation-hints 4.1, 4.6, 4.7). Not shown when there is no hint.
struct MatchHintSection: View {
    static let infoLines = ["暇が重なっている友達です", "相手の参加OKではありません"]

    let hints: [InvitationHint]
    let now: Date
    let onSelect: (InvitationHint) -> Void

    @Environment(\.calendar) private var calendar

    var body: some View {
        VStack(alignment: .leading, spacing: HimatchSpacing.xxs) {
            HStack(spacing: HimatchSpacing.xxs) {
                Text("合いそう").font(HimatchFont.sectionTitle).accessibilityAddTraits(.isHeader)
                InfoButton(title: "合いそう", lines: Self.infoLines, accessibilityLabel: "合いそうの説明")
                Spacer(minLength: 0)
            }
            ForEach(hints) { hint in
                let when = AvailabilityFormatting.friendlyRange(hint.range, calendar: calendar, now: now)
                Button { onSelect(hint) } label: {
                    HStack(spacing: HimatchSpacing.s) {
                        IconAvatar(systemImage: hint.iconKey, size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(hint.nickname).font(HimatchFont.cardTitle).foregroundStyle(Color.primary).lineLimit(1)
                            Text(when).font(HimatchFont.supporting).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: HimatchSpacing.xs)
                        Text("空いていそう")
                            .font(HimatchFont.caption.weight(.semibold))
                            .foregroundStyle(HimatchColor.accent)
                    }
                    .frame(maxWidth: .infinity, minHeight: HimatchMetrics.minTapTarget, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Self.spokenLabel(hint, when: when))
                .accessibilityAddTraits(.isButton)
            }
        }
    }

    static func spokenLabel(_ hint: InvitationHint, when: String) -> String {
        "\(hint.nickname)さん、\(when)、空いていそう"
    }
}
