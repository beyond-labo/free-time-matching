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
            // Side by side keeps the invite card below within reach; large text stacks them.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: HimatchSpacing.s) {
                    actionButton(fullWidth: false)
                    Spacer(minLength: 0)
                    dismissButton
                }
                VStack(spacing: HimatchSpacing.xs) {
                    actionButton(fullWidth: true)
                    dismissButton
                }
            }
        }
        .himatchCard()
    }

    @ViewBuilder
    private func actionButton(fullWidth: Bool) -> some View {
        switch prompt {
        case .recommend:
            Button { store.send(.toggled(true)) } label: {
                if store.isWorking { ProgressView().accessibilityLabel("設定中") } else { Text("通知をオンにする") }
            }
            .buttonStyle(.himatchSecondary(tint: HimatchColor.accent, fullWidth: fullWidth))
            .disabled(store.isWorking)
        case .openSystemSettings:
            Button("iPhoneの設定を開く") { store.send(.openSystemSettingsTapped) }
                .buttonStyle(.himatchSecondary(tint: HimatchColor.accent, fullWidth: fullWidth))
        }
    }

    private var dismissButton: some View {
        Button(prompt == .recommend ? "今はしない" : "閉じる", action: onDismiss)
            .font(.subheadline.weight(.semibold))
            .frame(minWidth: HimatchMetrics.minTapTarget, minHeight: HimatchMetrics.minTapTarget)
            .disabled(store.isWorking)
    }

    private var title: String {
        switch prompt {
        case .recommend: "お誘いが届いたら通知を受け取る"
        case .openSystemSettings: "iPhoneの設定で通知がオフです"
        }
    }

    private var detail: String {
        switch prompt {
        case .recommend: "通知には、相手の名前と遊ぶ内容が出ます。"
        case .openSystemSettings: "オフのままでも、お誘いはホームで確認できます。"
        }
    }
}
