import ComposableArchitecture
import SwiftUI

/// Tells once that friends see the free time (invitation-hints 10.3). It asks for nothing: free time is
/// visible with or without it, so it closes by a swipe too.
struct AvailabilityMeaningPrompt: View {
    static let title = "登録した暇は、友達に見えます"
    static let points = [
        "日時が友達全員に見えます。すでに登録した暇も見えます",
        "お誘いを送った時間も暇に加わり、見えるようになります",
        "友達の暇も、友達のプロフィールで見られます",
        "見せたくないときは、設定の「友達に暇を見せる」をオフにできます",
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
            Button("わかった") { store.send(.noticeClosed) }
                .buttonStyle(.himatchPrimary)
        }
        .padding(HimatchSpacing.l)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
    }
}
