import ComposableArchitecture
import SwiftUI

/// Shown once to people who used the app before hints, until they confirm (invitation-hints 6.3).
struct AvailabilityMeaningPrompt: View {
    static let title = "暇の伝わり方が変わりました"
    static let points = [
        "友達の暇と重なる時間だけが、友達のホームに「空いていそう」と出ます",
        "暇の一覧やカテゴリは見えません",
        "暇の登録は参加OKではありません",
    ]

    let store: StoreOf<InvitationHintFeature>

    var body: some View {
        VStack(alignment: .leading, spacing: HimatchSpacing.m) {
            Text(Self.title).font(HimatchFont.sectionTitle).accessibilityAddTraits(.isHeader)
            ForEach(Self.points, id: \.self) { point in
                Label(point, systemImage: "checkmark.circle")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if store.acknowledgeFailed {
                Label("保存できませんでした。もう一度お試しください。", systemImage: "exclamationmark.circle.fill")
                    .font(HimatchFont.supporting)
                    .foregroundStyle(HimatchColor.danger)
            }
            Button { store.send(.acknowledgeTapped) } label: {
                if store.isAcknowledging { ProgressView().tint(.white) } else { Text("わかった") }
            }
            .buttonStyle(.himatchPrimary)
            .disabled(store.isAcknowledging)
        }
        .padding(HimatchSpacing.l)
        .presentationDetents([.medium])
        .interactiveDismissDisabled()
    }
}
