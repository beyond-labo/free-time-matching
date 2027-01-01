import ComposableArchitecture
import SwiftUI

/// One switch and an i button. The system-settings row appears only when iOS refuses (6.3).
struct NotificationSettingsSection: View {
    static let infoLines = [
        "友達からのお誘いが届いたときに知らせます。",
        "通知には、相手の名前と遊ぶ内容が出ます。",
        "オフでも、お知らせからいつでも確認できます。",
    ]
    let store: StoreOf<NotificationSettingsFeature>

    var body: some View {
        Section {
            HStack(spacing: HimatchSpacing.s) {
                Toggle("お誘いの通知", isOn: Binding(
                    get: { store.isOn },
                    set: { store.send(.toggled($0)) }
                ))
                .disabled(store.owner == nil || store.isWorking || store.status == nil)
                InfoButton(title: "通知", lines: Self.infoLines, accessibilityLabel: "通知の説明")
            }
            if store.status == .deniedBySystem {
                Button("iPhoneの設定で許可") { store.send(.openSystemSettingsTapped) }
                    .frame(minHeight: HimatchMetrics.minTapTarget)
            }
            if store.failedOperation != nil {
                HStack {
                    Text("保存できませんでした").font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Button("再試行") { store.send(.retryTapped) }
                        .frame(minHeight: HimatchMetrics.minTapTarget)
                }
            }
        } header: {
            Text("通知")
        }
    }
}
