import ComposableArchitecture
import SwiftUI

/// Select the friends automatic proposals may pair you with, then save once (14.3–14.6, 14.8, 14.9).
struct ProposalPermissionPickerView: View {
    let store: StoreOf<ProposalPermissionPickerFeature>
    /// Whether the global setting is on; read from the parent so it updates after 「オンにする」.
    let proposalsEnabled: Bool

    var body: some View {
        List {
            if !proposalsEnabled {
                Section {
                    VStack(alignment: .leading, spacing: HimatchSpacing.xs) {
                        Label("自動提案はオフです", systemImage: "pause.circle")
                            .font(.body.weight(.semibold))
                        Text("友達を選んでおけますが、自動提案をオンにするまで提案は届きません。")
                            .font(HimatchFont.supporting).foregroundStyle(.secondary)
                        Button("自動提案をオンにする") { store.send(.enableTapped) }
                            .buttonStyle(.himatchSecondary(tint: HimatchColor.accent, fullWidth: false))
                            .disabled(store.isSaving)
                    }
                    .padding(.vertical, HimatchSpacing.xxs)
                }
            }
            Section {
                if store.friends.isEmpty {
                    Text("友達とつながると、ここで選べます。")
                        .font(HimatchFont.supporting).foregroundStyle(.secondary)
                }
                ForEach(store.friends) { friend in
                    row(friend)
                }
            } header: {
                HStack {
                    Text("\(store.friends.count)人中\(store.selected.count)人を選択中")
                    Spacer()
                    if !store.friends.isEmpty {
                        Button(store.allSelected ? "全員を外す" : "全員を選ぶ") { store.send(.allToggled) }
                            .font(.subheadline.weight(.semibold))
                            .textCase(nil)
                            .disabled(store.isSaving)
                            .frame(minHeight: HimatchMetrics.minTapTarget)
                    }
                }
            } footer: {
                Text("あなたと相手の両方が選んだときだけ、共通の暇から遊ぶ時間が提案されます。相手が選んでいるかは表示しません。提案された日時から、共通の暇があると推測される可能性があります。")
            }
            if !store.failedIDs.isEmpty, !store.isSaving {
                Section {
                    Label("保存できなかった友達があります。もう一度保存してください。", systemImage: "exclamationmark.triangle")
                        .font(HimatchFont.supporting)
                        .foregroundStyle(HimatchColor.attention)
                }
            }
        }
        .navigationTitle("提案してよい友達")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(store.isSaving)
        .safeAreaInset(edge: .bottom) {
            Button {
                store.send(.saveTapped)
            } label: {
                if store.isSaving { ProgressView() } else { Text(store.failedIDs.isEmpty ? "保存" : "もう一度保存") }
            }
            .buttonStyle(.himatchPrimary)
            .disabled(!store.hasChanges || store.isSaving)
            .padding(.horizontal, HimatchSpacing.m)
            .padding(.vertical, HimatchSpacing.s)
            .background(.bar)
        }
    }

    private func row(_ friend: FriendProfile) -> some View {
        let isSelected = store.selected.contains(friend.id)
        return Button {
            store.send(.toggled(friend.id))
        } label: {
            HStack(spacing: HimatchSpacing.s) {
                IconAvatar(systemImage: friend.icon, size: 36, tint: isSelected ? HimatchColor.accent : HimatchColor.secondaryText)
                Text(friend.displayName).font(.body).foregroundStyle(Color.primary)
                Spacer()
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? HimatchColor.accent : HimatchColor.secondaryText)
            }
            .frame(minHeight: HimatchMetrics.minTapTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(store.isSaving)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(friend.displayName)
        .accessibilityValue(isSelected ? "選択中" : "未選択")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
