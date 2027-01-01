import ComposableArchitecture
import SwiftUI

enum NotificationIntro: Equatable {
    case waitingForHints
    case ready
    /// Waits a moment so it does not collide with a sheet that is closing.
    case scheduled
    case presented
}

/// Asks once, right after signing up or signing in, whether to receive notifications (6.11).
/// iOS asks for permission only after the user taps the button (6.2).
struct NotificationIntroSheet: View {
    let store: StoreOf<NotificationSettingsFeature>
    let onDismiss: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let isDenied = store.status == .deniedBySystem
        ScrollView {
            VStack(spacing: HimatchSpacing.m) {
                // Large text needs the room more than the decoration does.
                if !dynamicTypeSize.isAccessibilitySize { IconAvatar(systemImage: "bell.badge.fill", size: 72) }
                Text(isDenied ? "iPhoneの設定で通知がオフです" : "お誘いが届いたら通知を受け取る")
                    .font(HimatchFont.sectionTitle)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text(isDenied
                    ? "オフのままでも、お誘いはホームで確認できます。"
                    : "通知には、相手の名前と遊ぶ内容が出ます。設定からいつでも変えられます。")
                    .font(HimatchFont.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                if store.failedOperation == .enable {
                    Label("通知をオンにできませんでした。もう一度お試しください。", systemImage: "exclamationmark.circle.fill")
                        .font(HimatchFont.supporting)
                        .foregroundStyle(HimatchColor.danger)
                }
                buttons(isDenied: isDenied)
            }
            .frame(maxWidth: .infinity)
            .padding(HimatchSpacing.l)
        }
        .scrollBounceBehavior(.basedOnSize)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .interactiveDismissDisabled(store.isWorking)
    }

    private func buttons(isDenied: Bool) -> some View {
        VStack(spacing: HimatchSpacing.xs) {
            if isDenied {
                Button("iPhoneの設定を開く") { store.send(.openSystemSettingsTapped) }
                    .buttonStyle(.himatchPrimary)
            } else {
                Button { store.send(.toggled(true)) } label: {
                    if store.isWorking { ProgressView().tint(.white).accessibilityLabel("設定中") } else { Text("通知をオンにする") }
                }
                .buttonStyle(.himatchPrimary)
            }
            Button(isDenied ? "閉じる" : "今はしない", action: onDismiss)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: HimatchMetrics.minTapTarget)
        }
        .disabled(store.isWorking)
        .padding(.top, HimatchSpacing.s)
    }
}
