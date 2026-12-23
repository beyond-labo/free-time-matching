import ComposableArchitecture
import SwiftUI

/// The user's own invitation: participants, their times, when everyone can make it, and cancel (2.5, 6.3, 6.4, 8.2–8.4).
/// The hosting is looked up from the snapshot on every render, so reloads and new 参加OK show up as they arrive.
struct HostingDetailView: View {
    let hostingID: UUID
    @Bindable var store: StoreOf<AppFeature>

    @Environment(\.calendar) private var calendar
    @State private var confirmCancel = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            ScrollView {
                if let hosting = store.snapshot?.hostings.first(where: { $0.id == hostingID }) {
                    content(hosting, now: context.date).padding(HimatchSpacing.m)
                } else {
                    Text("このお誘いは見つかりませんでした。取り消されたか、終了した可能性があります。")
                        .font(HimatchFont.supporting).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .himatchCard()
                        .padding(HimatchSpacing.m)
                }
            }
            .refreshable { store.send(.homeRefreshed) }
        }
        .background(HimatchColor.background)
        .navigationTitle("お誘いの詳細")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func content(_ hosting: Hosting, now: Date) -> some View {
        let participants = hosting.participants
        let isOpen = hosting.status == .recruiting && hosting.candidateRange.end > now
        VStack(alignment: .leading, spacing: HimatchSpacing.m) {
            VStack(alignment: .leading, spacing: HimatchSpacing.s) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(AvailabilityFormatting.friendlyRange(hosting.candidateRange, calendar: calendar, now: now))
                            .font(HimatchFont.emphasizedValue)
                        Text(hosting.summary).font(HimatchFont.supporting).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    statusBadge(hosting, isOpen: isOpen)
                }
                CandidateTimeBar(candidate: hosting.candidateRange, highlights: participants.flatMap(\.approvedIntervals))
                if isOpen, now < hosting.answerDeadline {
                    Text("返事の期限 \(AvailabilityFormatting.friendlyMoment(hosting.answerDeadline, calendar: calendar, now: now))まで")
                        .font(HimatchFont.caption).foregroundStyle(.secondary)
                }
            }
            .himatchCard()

            VStack(alignment: .leading, spacing: HimatchSpacing.s) {
                SectionHeader("参加OK")
                if participants.isEmpty {
                    Text("参加OKの返事が届くと、ここに名前と時間が出ます。返事がない人や見送った人は表示されません。")
                        .font(HimatchFont.supporting).foregroundStyle(.secondary)
                }
                ForEach(participants) { participant in
                    HStack(spacing: HimatchSpacing.s) {
                        FriendLabel(friend: participant.friend)
                        Spacer()
                        Text(participant.approvedIntervals.map { AvailabilityFormatting.timeSpan($0, calendar: calendar) }.joined(separator: "、"))
                            .font(.subheadline.monospacedDigit())
                    }
                    .accessibilityElement(children: .combine)
                }
                if let everyone = HostingPolicy.everyoneAvailable(candidate: hosting.candidateRange, participants: participants) {
                    StatusBadge(title: "全員そろう時間 \(AvailabilityFormatting.timeSpan(everyone, calendar: calendar))", systemImage: "person.3.fill", tint: HimatchColor.plan)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .himatchCard(tint: participants.isEmpty ? nil : HimatchColor.plan)

            if !participants.isEmpty {
                InfoRow(icon: "bubble.left.and.bubble.right", title: "あとはいつもの連絡手段で", detail: "場所や集合のことは、LINE など普段の連絡手段で相談してください。", tint: HimatchColor.plan)
                    .himatchCard()
            }

            if isOpen {
                Button("お誘いを取り消す", role: .destructive) { confirmCancel = true }
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: HimatchMetrics.minTapTarget)
                    .disabled(store.isLoading)
                    .confirmationDialog("このお誘いを取り消しますか？", isPresented: $confirmCancel, titleVisibility: .visible) {
                        Button("取り消す", role: .destructive) { store.send(.cancelHosting(hosting.id)) }
                    } message: {
                        Text("友達の返事も無効になります。あなたの暇は残ります。")
                    }
            }
        }
    }

    @ViewBuilder
    private func statusBadge(_ hosting: Hosting, isOpen: Bool) -> some View {
        if hosting.status == .cancelled {
            StatusBadge(title: "取り消し済み", systemImage: "xmark.circle")
        } else if !isOpen {
            StatusBadge(title: "終了", systemImage: "clock")
        } else if hosting.participants.isEmpty {
            StatusBadge(title: "返事待ち", systemImage: "hourglass", tint: HimatchColor.hosting)
        } else {
            StatusBadge(title: "参加OK \(hosting.participants.count)人", systemImage: "checkmark.circle.fill", tint: HimatchColor.plan)
        }
    }
}
