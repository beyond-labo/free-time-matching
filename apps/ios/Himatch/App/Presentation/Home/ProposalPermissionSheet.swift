import ComposableArchitecture
import SwiftUI

/// 「提案してよい友達を選ぶ」: per-friend permission for automatic proposals, opened from a preparation row (3.3).
struct ProposalPermissionSheet: View {
    let store: StoreOf<AppFeature>

    var body: some View {
        let scheduling = store.scope(state: \.automaticScheduling, action: \.automaticScheduling)
        let friends = store.snapshot?.friends ?? []
        NavigationStack {
            List {
                if friends.isEmpty {
                    Text("友達とつながると、ここで提案してよい相手を選べます。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(friends) { friend in
                    Section {
                        SchedulingPermissionView(store: scheduling, friendID: friend.id)
                    } header: {
                        Label(friend.displayName, systemImage: friend.icon)
                    }
                }
                if store.automaticScheduling.showsStatus {
                    Section {
                        SchedulingStatusView(store: scheduling)
                    }
                }
            }
            .navigationTitle("提案してよい友達")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { store.send(.showPermissionSheet(false)) }
                }
            }
        }
    }
}
