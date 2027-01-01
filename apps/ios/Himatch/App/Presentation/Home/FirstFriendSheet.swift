import ComposableArchitecture
import SwiftUI

/// Shown once, when the first friend is connected: when both are free, and one tap to invite (16.1–16.4).
struct FirstFriendSheet: View {
    let friend: FriendProfile
    let store: StoreOf<AppFeature>

    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView {
            content(now: Date())
        }
        .scrollBounceBehavior(.basedOnSize)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .presentationDetents(dynamicTypeSize.isAccessibilitySize ? [.large] : [.medium, .large])
    }

    private func content(now: Date) -> some View {
        let offer = FirstFriendMoment.offer(
            friend: friend, hints: store.invitationHints.snapshot,
            availability: store.snapshot?.freeAvailability ?? [],
            availabilityKnown: store.isDemo || store.hasLoadedAvailability,
            now: now, calendar: calendar
        )
        return VStack(spacing: HimatchSpacing.m) {
            // Large text needs the room more than the decoration does.
            if !dynamicTypeSize.isAccessibilitySize { ProfileAvatar(iconKey: friend.icon, size: 64) }
            Text("\(friend.displayName)さんと友達になりました")
                .font(HimatchFont.sectionTitle)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            offerView(offer, now: now)
            Button("あとで") { store.send(.firstFriendClosed) }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: HimatchMetrics.minTapTarget)
        }
        .frame(maxWidth: .infinity)
        .padding(HimatchSpacing.l)
    }

    @ViewBuilder
    private func offerView(_ offer: FirstFriendMoment.Offer, now: Date) -> some View {
        switch offer {
        case let .overlap(range):
            line("2人の暇が重なる時間があります。")
            Text(AvailabilityFormatting.friendlyRange(range, calendar: calendar, now: now))
                .font(HimatchFont.emphasizedValue)
                .multilineTextAlignment(.center)
            Button { store.send(.firstFriendInviteTapped(range)) } label: {
                Label("この時間に誘う", systemImage: "paperplane.fill")
            }
            .buttonStyle(.himatchPrimary)
        case let .friendTimes(ranges):
            line("この時間が空いていそうです。押すと誘えます。")
            ForEach(ranges, id: \.start) { range in
                let when = AvailabilityFormatting.friendlyRange(range, calendar: calendar, now: now)
                Button(when) { store.send(.firstFriendInviteTapped(range)) }
                    .buttonStyle(.himatchSecondary)
                    .accessibilityLabel("\(when)、この時間に誘う")
            }
        case .register:
            line("暇を登録すると、2人の暇が重なる時間が分かります。")
            Button { store.send(.firstFriendRegisterTapped) } label: { Label("暇を登録", systemImage: "plus") }
                .buttonStyle(.himatchPrimary)
        case .chooseTime:
            line("時間を選んで、遊びに誘ってみましょう。")
            Button { store.send(.firstFriendInviteTapped(nil)) } label: {
                Label("時間を選んで誘う", systemImage: "paperplane.fill")
            }
            .buttonStyle(.himatchPrimary)
        }
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .font(HimatchFont.body)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }
}
