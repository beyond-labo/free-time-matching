import ComposableArchitecture
import SwiftUI

/// 「友達に暇を見せる」 in Settings: on from the start (invitation-hints 10.4).
struct AvailabilityVisibilitySection: View {
    static let infoLines = [
        "オンの間、登録した暇の日時が友達全員に見えます。",
        "オフにすると、友達の画面に暇も「空いていそう」も出ません。",
        "オフでも、友達の暇は見られます。",
        "お誘いを送った相手には、その日時が伝わります。",
    ]
    let store: StoreOf<InvitationHintFeature>

    var body: some View {
        Section {
            if store.snapshot == nil {
                // Never shows a guessed value: a person who turned it off must not see it as on.
                HStack {
                    Text("設定を読み込めていません").font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button("再読み込み") { store.send(.refresh) }
                        .frame(minHeight: HimatchMetrics.minTapTarget)
                }
            } else {
                HStack(spacing: HimatchSpacing.s) {
                    Toggle("友達に暇を見せる", isOn: Binding(
                        get: { store.isVisible },
                        set: { store.send(.visibilityToggled($0)) }
                    ))
                    .disabled(store.savingVisibility != nil)
                    InfoButton(title: "友達に暇を見せる", lines: Self.infoLines, accessibilityLabel: "友達に暇を見せる設定の説明")
                }
            }
            if store.visibilityFailed {
                Text("保存できませんでした。もう一度お試しください。").font(.footnote).foregroundStyle(HimatchColor.danger)
            }
        } header: {
            Text("暇")
        }
    }
}
