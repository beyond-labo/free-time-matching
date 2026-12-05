import ComposableArchitecture
import SwiftUI

/// The 自動提案 part of the settings sheet: the global switch and the row to 「提案してよい友達」 (14.2).
struct ProposalSettingsSection: View {
    let store: StoreOf<AppFeature>

    var body: some View {
        let scheduling = store.automaticScheduling
        let friends = store.snapshot?.friends ?? []
        let permitted = friends.filter { scheduling.snapshot?.permits($0.id) ?? false }.count
        Section {
            Toggle("友達との自動提案", isOn: Binding(
                get: { scheduling.snapshot?.enabled ?? false },
                set: { store.send(.automaticScheduling(.send(.settings($0)))) }
            ))
            .disabled(!scheduling.canMutate)
            Button {
                store.send(.showPermissionPicker(.settings))
            } label: {
                HStack {
                    Text("提案してよい友達").foregroundStyle(Color.primary)
                    Spacer()
                    Text(friends.isEmpty ? "友達がいません" : "\(friends.count)人中\(permitted)人")
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .frame(minHeight: HimatchMetrics.minTapTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(scheduling.snapshot == nil || scheduling.ownerID == nil)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("提案してよい友達")
            .accessibilityValue(friends.isEmpty ? "友達がいません" : "\(friends.count)人中\(permitted)人")
            .accessibilityHint("選ぶ画面を開きます")
            .accessibilityAddTraits(.isButton)
            if scheduling.hasVisibleStatus {
                SchedulingStatusView(store: store.scope(state: \.automaticScheduling, action: \.automaticScheduling))
            }
        } header: {
            Text("自動提案")
        } footer: {
            Text("あなたと相手の両方が自動提案をオンにし、お互いを提案してよい友達に選んだ場合だけ提案します。暇登録は参加の承諾ではありません。提案日時から共通の暇があると推測される可能性があります。相手名は双方OK、または相手がOK共有を選んだ場合だけ表示します。")
        }
    }
}
