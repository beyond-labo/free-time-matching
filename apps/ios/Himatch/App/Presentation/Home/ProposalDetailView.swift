import ComposableArchitecture
import SwiftUI

/// Detail of one automatic proposal or confirmed plan, opened from 「やること」, 決まった予定 or 返事したもの (2.4, 13.2).
/// Answering, cancelling, blocking and reporting stay in automatic-friend-scheduling's card.
struct ProposalDetailView: View {
    let proposalID: UUID
    let store: StoreOf<AppFeature>

    var body: some View {
        let scheduling = store.scope(state: \.automaticScheduling, action: \.automaticScheduling)
        ScrollView {
            VStack(alignment: .leading, spacing: HimatchSpacing.m) {
                if let proposal = store.automaticScheduling.snapshot?.proposals.first(where: { $0.id == proposalID }) {
                    SchedulingProposalCard(store: scheduling, proposal: proposal)
                        .himatchCard()
                } else {
                    Text("この提案は終了しました")
                        .font(HimatchFont.supporting).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .himatchCard()
                }
                if store.automaticScheduling.showsStatus {
                    SchedulingStatusView(store: scheduling)
                }
            }
            .padding(HimatchSpacing.m)
        }
        .background(HimatchColor.background)
        .navigationTitle("遊ぶ時間の提案")
        .navigationBarTitleDisplayMode(.inline)
    }
}
