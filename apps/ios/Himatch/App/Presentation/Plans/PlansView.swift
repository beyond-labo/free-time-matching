import ComposableArchitecture
import SwiftUI

/// 予定 tab: confirmed plans, own invitations, answered items and the user's private availability (13.2–13.4).
struct PlansView: View {
    @Bindable var store: StoreOf<AppFeature>
    @Environment(\.calendar) private var calendar

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let now = context.date
                if let snapshot = store.snapshot {
                    let dashboard = PlansDashboard.make(snapshot: snapshot, scheduling: store.automaticScheduling.snapshot, now: now)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: HimatchSpacing.l) {
                            ForEach(dashboard.sections, id: \.kind) { section in
                                sectionView(section, canInvite: !snapshot.friends.isEmpty, now: now)
                            }
                        }
                        .padding(HimatchSpacing.m)
                        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    }
                    .refreshable { store.send(.homeRefreshed) }
                } else {
                    ProgressView("読み込み中…").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .background(HimatchColor.background)
            .navigationTitle("予定")
            .navigationDestination(isPresented: Binding(get: { store.calendarPresented }, set: { store.send(.showCalendar($0)) })) {
                AvailabilityCalendarView(store: store)
            }
            .navigationDestination(item: Binding(get: { store.selectedTab == .plans ? store.hostingDetailID : nil }, set: { store.send(.showHostingDetail($0)) })) { id in
                HostingDetailView(hostingID: id, store: store)
            }
            .navigationDestination(item: Binding(get: { store.selectedTab == .plans ? store.proposalDetailID : nil }, set: { store.send(.showProposalDetail($0)) })) { id in
                ProposalDetailView(proposalID: id, store: store)
            }
        }
    }

    @ViewBuilder
    private func sectionView(_ section: PlansDashboard.Section, canInvite: Bool, now: Date) -> some View {
        switch section {
        case let .confirmedPlans(proposals):
            VStack(alignment: .leading, spacing: HimatchSpacing.xs) {
                SectionHeader("決まった予定")
                if proposals.isEmpty { EmptySectionText("決まった予定はまだありません") }
                ForEach(proposals) { proposal in
                    ConfirmedPlanRow(proposal: proposal, now: now) { store.send(.showProposalDetail(proposal.id)) }
                }
            }
        case let .openInvitations(hostings):
            VStack(alignment: .leading, spacing: HimatchSpacing.xs) {
                SectionHeader("お誘い中")
                hostingLoadErrorRow
                if hostings.isEmpty { EmptySectionText("お誘い中のものはありません") }
                ForEach(hostings) { hosting in
                    OpenInvitationRow(hosting: hosting, now: now) { store.send(.showHostingDetail(hosting.id)) }
                }
            }
        case let .answered(items):
            VStack(alignment: .leading, spacing: HimatchSpacing.xs) {
                SectionHeader("返事したもの")
                if items.isEmpty { EmptySectionText("返事したものはありません") }
                ForEach(items) { item in
                    switch item {
                    case let .proposal(proposal):
                        AnsweredProposalRow(proposal: proposal, now: now) { store.send(.showProposalDetail(proposal.id)) }
                    case let .invitation(invitation):
                        AnsweredInvitationRow(invitation: invitation, now: now) { store.send(.openReply(invitation.id)) }
                    }
                }
            }
        case let .availability(slots, busyIDs):
            VStack(alignment: .leading, spacing: HimatchSpacing.xs) {
                HStack {
                    SectionHeader("あなたの暇（非公開）")
                    Spacer(minLength: 0)
                    Button { store.send(.showCalendar(true)) } label: { Label("カレンダー", systemImage: "calendar") }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: HimatchMetrics.minTapTarget)
                }
                availabilityList(slots, busyIDs: busyIDs, canInvite: canInvite, now: now)
            }
        }
    }

    @ViewBuilder private var hostingLoadErrorRow: some View {
        if store.hostingLoadError {
            HStack {
                Label("お誘いを読み込めませんでした", systemImage: "exclamationmark.triangle").font(HimatchFont.supporting)
                Spacer()
                Button("再読み込み") { store.send(.reloadHostings) }
            }
            .himatchCard(tint: HimatchColor.attention)
        }
    }

    private func availabilityList(_ slots: [AvailabilitySlot], busyIDs: Set<UUID>, canInvite: Bool, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.isAvailabilityLoading {
                ProgressView("あなたの暇を読み込み中…").frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: 52)
            } else if store.availabilityLoadError {
                HStack {
                    Text("あなたの暇を読み込めませんでした").font(HimatchFont.supporting)
                    Spacer()
                    Button("再読み込み") { store.send(.reloadAvailability) }
                }
                .frame(minHeight: 52)
            } else if slots.isEmpty {
                Text("空いている時間を登録すると、自動提案と誘う候補に使われます。暇の時間は相手に見えません。")
                    .font(HimatchFont.supporting).foregroundStyle(.secondary)
                    .padding(.vertical, HimatchSpacing.xs)
            }
            ForEach(Array(slots.enumerated()), id: \.element.id) { index, slot in
                if index > 0 { Divider() }
                HStack(spacing: HimatchSpacing.s) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(AvailabilityFormatting.friendlyRange(slot.interval, calendar: calendar, now: now))
                            .font(.body.weight(.semibold).monospacedDigit())
                        if busyIDs.contains(slot.id) {
                            Text("お誘い中の時間を含みます").font(HimatchFont.caption).foregroundStyle(HimatchColor.hosting)
                        }
                    }
                    Spacer()
                    if canInvite, !busyIDs.contains(slot.id) {
                        Button("この時間で誘う") {
                            let start = max(slot.interval.start, AvailabilityPolicy.nextQuarterHour(after: now, calendar: calendar))
                            store.send(.startInvitation(.range(QuarterRange(start: start, end: slot.interval.end))))
                        }
                        .buttonStyle(.himatchSecondary(tint: HimatchColor.accent, fullWidth: false))
                    }
                }
                .frame(minHeight: 56)
            }
            Button {
                store.send(.registerAvailabilityTapped)
            } label: {
                Label("暇を追加", systemImage: "plus")
            }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: HimatchMetrics.minTapTarget)
        }
        .himatchCard()
    }
}

/// An automatic proposal the user already answered while the other side has not (7.8).
struct AnsweredProposalRow: View {
    let proposal: SchedulingProposal
    let now: Date
    let onTap: () -> Void

    @Environment(\.calendar) private var calendar

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: HimatchSpacing.s) {
                IconAvatar(systemImage: "sparkles", size: 36, tint: HimatchColor.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("遊ぶ時間の提案").font(.body.weight(.semibold)).foregroundStyle(Color.primary)
                    Text(AvailabilityFormatting.friendlyRange(proposal.interval, calendar: calendar, now: now))
                        .font(HimatchFont.caption.monospacedDigit()).foregroundStyle(.secondary)
                    Text("相手の返事を待っています").font(HimatchFont.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: HimatchSpacing.xs)
                if proposal.myResponse == .accepted {
                    StatusBadge(title: "参加OK", systemImage: "checkmark.circle.fill", tint: HimatchColor.plan)
                } else {
                    StatusBadge(title: "見送り", systemImage: "moon.zzz")
                }
            }
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .himatchCard()
        .accessibilityElement(children: .combine)
        .accessibilityHint("提案の詳細を開きます")
    }
}

/// A received invitation the user already answered (7.8, 7.9).
struct AnsweredInvitationRow: View {
    let invitation: Hosting
    let now: Date
    let onTap: () -> Void

    @Environment(\.calendar) private var calendar

    private var acceptedRange: TimeIntervalRange? {
        invitation.myInvitation?.status == .accepted ? invitation.myInvitation?.intervals?.first : nil
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: HimatchSpacing.s) {
                IconAvatar(systemImage: invitation.host?.icon ?? "person.fill", size: 36, tint: HimatchColor.hosting)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(invitation.host?.displayName ?? "友達")さんから")
                        .font(.body.weight(.semibold)).foregroundStyle(Color.primary)
                    Text(invitation.summary).font(HimatchFont.caption).foregroundStyle(.secondary)
                    Text(acceptedRange.map { "あなたの参加OK：" + AvailabilityFormatting.friendlyRange($0, calendar: calendar, now: now) }
                        ?? AvailabilityFormatting.friendlyRange(invitation.candidateRange, calendar: calendar, now: now))
                        .font(HimatchFont.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer(minLength: HimatchSpacing.xs)
                statusBadge
            }
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .himatchCard()
        .accessibilityElement(children: .combine)
        .accessibilityHint("返事の画面を開きます")
    }

    @ViewBuilder private var statusBadge: some View {
        if invitation.status == .cancelled {
            StatusBadge(title: "取り消されました", systemImage: "xmark.circle")
        } else if acceptedRange != nil {
            StatusBadge(title: "参加OK", systemImage: "checkmark.circle.fill", tint: HimatchColor.plan)
        } else {
            StatusBadge(title: "見送り", systemImage: "moon.zzz")
        }
    }
}

struct EmptySectionText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(HimatchFont.supporting).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .himatchCard()
    }
}
