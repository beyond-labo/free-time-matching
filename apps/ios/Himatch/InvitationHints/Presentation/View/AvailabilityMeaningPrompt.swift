import ComposableArchitecture
import SwiftUI

/// Asks once per launch, until confirmed, before friends can see the free time (invitation-hints 10.3).
struct AvailabilityMeaningPrompt: View {
    static let title = "友達と暇を見せ合いましょう"
    static let points = [
        "登録した暇の日時が、友達全員に見えます。登録済みの暇も見えます",
        "お誘いを送った時間も暇に加わり、見えるようになります",
        "友達の暇も、友達のプロフィールで見られます",
        "見せたくない暇は、予定タブで消せます",
    ]

    let store: StoreOf<InvitationHintFeature>
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: HimatchSpacing.m) {
            ScrollView {
                VStack(alignment: .leading, spacing: HimatchSpacing.m) {
                    Text(Self.title).font(HimatchFont.sectionTitle).accessibilityAddTraits(.isHeader)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(Self.points, id: \.self) { point in
                        Label(point, systemImage: "checkmark.circle")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            if store.acknowledgeFailed {
                Label("保存できませんでした。もう一度お試しください。", systemImage: "exclamationmark.circle.fill")
                    .font(HimatchFont.supporting)
                    .foregroundStyle(HimatchColor.danger)
            }
            Button { store.send(.acknowledgeTapped) } label: {
                if store.isAcknowledging { ProgressView().tint(.white) } else { Text("見せ合う") }
            }
            .buttonStyle(.himatchPrimary)
            .disabled(store.isAcknowledging)
            Button("あとで") { store.send(.postponeTapped) }
                .frame(maxWidth: .infinity, minHeight: HimatchMetrics.minTapTarget)
                .disabled(store.isAcknowledging)
        }
        .padding(HimatchSpacing.l)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .interactiveDismissDisabled()
    }
}
