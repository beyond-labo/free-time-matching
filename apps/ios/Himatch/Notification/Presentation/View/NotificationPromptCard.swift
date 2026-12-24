import ComposableArchitecture
import SwiftUI

enum NotificationPrompt: Equatable {
    case recommend
    /// iOS refuses the permission, so only its settings can allow it (6.3).
    case openSystemSettings
}

/// Home's inline recommendation. It never covers the screen, so everything else stays usable (6.6, 6.8).
struct NotificationPromptCard: View {
    let prompt: NotificationPrompt
    let store: StoreOf<NotificationSettingsFeature>
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: HimatchSpacing.s) {
            Label(title, systemImage: "bell.badge")
                .font(HimatchFont.cardTitle)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(HimatchFont.supporting)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if store.failedOperation == .enable {
                Label("通知をオンにできませんでした。もう一度お試しください。", systemImage: "exclamationmark.circle.fill")
                    .font(HimatchFont.supporting)
                    .foregroundStyle(HimatchColor.danger)
            }
            switch prompt {
            case .recommend:
                Button { store.send(.toggled(true)) } label: {
                    if store.isWorking { ProgressView().accessibilityLabel("設定中") } else { Text("通知をオンにする") }
                }
                .buttonStyle(.himatchSecondary)
                .disabled(store.isWorking)
            case .openSystemSettings:
                Button("iPhoneの設定を開く") { store.send(.openSystemSettingsTapped) }
                    .buttonStyle(.himatchSecondary)
            }
            Button(prompt == .recommend ? "今はしない" : "閉じる", action: onDismiss)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: HimatchMetrics.minTapTarget)
                .disabled(store.isWorking)
        }
        .himatchCard()
    }

    private var title: String {
        switch prompt {
        case .recommend: "お誘いが届いたら通知を受け取る"
        case .openSystemSettings: "iPhoneの設定で通知がオフです"
        }
    }

    private var detail: String {
        switch prompt {
        case .recommend: "友達からのお誘いにすぐ気づけます。相手の名前や日時は通知に出ません。設定からいつでも変えられます。"
        case .openSystemSettings: "通知を受け取るには、iPhoneの設定で許可してください。オフのままでも、お誘いはホームで確認できます。"
        }
    }
}
