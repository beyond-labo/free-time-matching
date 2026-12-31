import ComposableArchitecture
import SwiftUI

struct ProfileEditorView: View {
    let store: StoreOf<ProfileEditorFeature>

    var body: some View {
        NavigationStack {
            Form {
                Section("表示名") {
                    TextField(
                        "表示名",
                        text: Binding(get: { store.nickname }, set: { store.send(.nicknameChanged($0)) })
                    )
                    .textInputAutocapitalization(.never)
                    .frame(minHeight: HimatchMetrics.minTapTarget)
                    Text("\(store.nickname.count)/20文字")
                        .font(HimatchFont.caption)
                        .foregroundStyle(store.nickname.count > 20 ? HimatchColor.danger : .secondary)
                    if let message = store.message {
                        Label(message, systemImage: "exclamationmark.circle.fill")
                            .font(HimatchFont.caption)
                            .foregroundStyle(HimatchColor.danger)
                    }
                }
                ProfileIconSection(choice: store.icon, allowsPhoto: !store.isDemo) { store.send(.iconChosen($0)) }
            }
            .disabled(store.isSaving)
            .navigationTitle("プロフィール")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { store.send(.cancelTapped) }.disabled(store.isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if store.isSaving {
                        ProgressView().accessibilityLabel("保存中")
                    } else {
                        Button("保存") { store.send(.saveTapped) }
                    }
                }
            }
        }
        .interactiveDismissDisabled(store.isSaving)
    }
}
