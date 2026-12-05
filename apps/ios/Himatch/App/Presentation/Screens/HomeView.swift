import ComposableArchitecture
import SwiftUI

/// Home tab: what to do now, decided plans and the invite card, built from the `HomeDashboard` projection
/// (requirements 2–4, 8). Availability and the 14-day timeline live in the 予定 tab.
struct HomeView: View {
    @Bindable var store: StoreOf<AppFeature>
    @Environment(\.calendar) private var calendar

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                let now = context.date
                Group {
                    if let snapshot = store.snapshot {
                        let dashboard = HomeDashboard.make(
                            snapshot: snapshot, scheduling: store.automaticScheduling.snapshot,
                            record: store.firstMatchRecord, now: now, calendar: calendar
                        )
                        content(dashboard, snapshot: snapshot, now: now)
                            .toolbar {
                                ToolbarItem(placement: .topBarLeading) { profileButton(snapshot) }
                                ToolbarItem(placement: .topBarTrailing) { bell(count: dashboard.noticeCount) }
                            }
                    } else {
                        ProgressView("読み込み中…").frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .overlay(alignment: .top) {
                    if let banner = store.participationBanner {
                        ParticipationNoticeBannerView(
                            banner: banner,
                            onTap: { store.send(.participationBannerDismissed); store.send(.showInbox(true)) },
                            onDismiss: { store.send(.participationBannerDismissed) }
                        )
                        .padding(.horizontal, HimatchSpacing.m)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .animation(.default, value: store.participationBanner)
            }
            .background(HimatchColor.background)
            .navigationTitle("ホーム")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: Binding(get: { store.selectedTab == .home ? store.hostingDetailID : nil }, set: { store.send(.showHostingDetail($0)) })) { id in
                HostingDetailView(hostingID: id, store: store)
            }
            .navigationDestination(item: Binding(get: { store.selectedTab == .home ? store.proposalDetailID : nil }, set: { store.send(.showProposalDetail($0)) })) { id in
                ProposalDetailView(proposalID: id, store: store)
            }
            .task { store.send(.homeAppeared) }
        }
    }

    @ViewBuilder
    private func content(_ dashboard: HomeDashboard, snapshot: AppSnapshot, now: Date) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: HimatchSpacing.l) {
                if store.hostingLoadError {
                    HStack {
                        Label("お誘いを読み込めませんでした", systemImage: "exclamationmark.triangle")
                            .font(HimatchFont.supporting)
                        Spacer()
                        Button("再読み込み") { store.send(.reloadHostings) }
                    }
                    .himatchCard(tint: HimatchColor.attention)
                }
                ForEach(dashboard.sections, id: \.kind) { section in
                    sectionView(section, snapshot: snapshot, now: now)
                }
#if DEBUG
                if store.isDemo, Self.hasDemoActions(snapshot, scheduling: store.automaticScheduling.snapshot) { demoControls(snapshot) }
#endif
            }
            .padding(HimatchSpacing.m)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
        .refreshable { store.send(.homeRefreshed) }
    }

    @ViewBuilder
    private func sectionView(_ section: HomeDashboard.Section, snapshot: AppSnapshot, now: Date) -> some View {
        switch section {
        case let .todo(items):
            VStack(alignment: .leading, spacing: HimatchSpacing.xs) {
                SectionHeader("やること")
                TodoSection(items: items, now: now, store: store)
                let scheduling = store.automaticScheduling
                if scheduling.showsStatus {
                    SchedulingStatusView(store: store.scope(state: \.automaticScheduling, action: \.automaticScheduling))
                }
            }
        case let .confirmedPlans(proposals):
            VStack(alignment: .leading, spacing: HimatchSpacing.xs) {
                SectionHeader("決まった予定")
                ForEach(proposals) { proposal in
                    ConfirmedPlanRow(proposal: proposal, now: now) { store.send(.showProposalDetail(proposal.id)) }
                }
            }
        case let .invite(candidates):
            InviteCard(friends: snapshot.friends, candidates: candidates, now: now, store: store)
        case let .connectFriends(codeShared):
            ConnectFriendsCard(codeShared: codeShared, store: store)
        case let .openInvitations(hostings):
            VStack(alignment: .leading, spacing: HimatchSpacing.xs) {
                SectionHeader("お誘い中")
                ForEach(hostings) { hosting in
                    OpenInvitationRow(hosting: hosting, now: now) { store.send(.showHostingDetail(hosting.id)) }
                }
            }
        }
    }

    /// The user's own icon and name open 設定 (13.1).
    private func profileButton(_ snapshot: AppSnapshot) -> some View {
        Button { store.send(.showSettings(true)) } label: {
            HStack(spacing: HimatchSpacing.xs) {
                IconAvatar(systemImage: snapshot.profileIcon, size: 30)
                Text(snapshot.profileName).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary).lineLimit(1)
            }
            .frame(minHeight: HimatchMetrics.minTapTarget)
        }
        .accessibilityLabel("\(snapshot.profileName)、設定")
    }

    private func bell(count: Int) -> some View {
        Button { store.send(.showInbox(true)) } label: {
            Image(systemName: count > 0 ? "bell.badge" : "bell")
                .frame(minWidth: HimatchMetrics.minTapTarget, minHeight: HimatchMetrics.minTapTarget)
                .overlay(alignment: .topTrailing) {
                    if count > 0 {
                        Text("\(count)")
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .background(Capsule().fill(HimatchColor.danger))
                            .offset(x: 2, y: 4)
                    }
                }
        }
        .accessibilityLabel(count > 0 ? "お知らせ \(count)件" : "お知らせ")
    }

#if DEBUG
    static func hasDemoActions(_ snapshot: AppSnapshot, scheduling: SchedulingSnapshot?) -> Bool {
        (snapshot.friends.isEmpty && snapshot.requests.isEmpty)
            || snapshot.hostings.contains { $0.isHostedByMe && $0.status == .recruiting && $0.participants.count < $0.friends.count }
            || canSimulateProposal(snapshot, scheduling: scheduling)
            || !(scheduling?.proposals.filter { $0.status == .pending && $0.peerResponse == nil }.isEmpty ?? true)
    }

    /// Mirrors the backend precondition: both sides enabled and permitted, with registered free time.
    static func canSimulateProposal(_ snapshot: AppSnapshot, scheduling: SchedulingSnapshot?) -> Bool {
        guard let scheduling, scheduling.enabled,
              !scheduling.proposals.contains(where: { $0.status == .pending }) else { return false }
        return FirstMatchProgress.readiness(snapshot: snapshot, scheduling: scheduling, now: Date()).isReady
    }

    @ViewBuilder
    private func demoControls(_ snapshot: AppSnapshot) -> some View {
        let open = snapshot.hostings.filter { $0.isHostedByMe && $0.status == .recruiting }
        VStack(alignment: .leading, spacing: HimatchSpacing.xs) {
            Label("デモ操作", systemImage: "hammer.fill").font(HimatchFont.cardTitle)
            Text("実際の友達の操作を再現します。デモだけの表示です。").font(HimatchFont.caption).foregroundStyle(.secondary)
            if snapshot.friends.isEmpty, snapshot.requests.isEmpty {
                Button("りくさんがあなたのコードで申請する") { store.send(.demoFriendRequestTapped) }
                    .buttonStyle(.himatchSecondary(tint: HimatchColor.accent))
            }
            let scheduling = store.automaticScheduling.snapshot
            if Self.canSimulateProposal(snapshot, scheduling: scheduling) {
                Button("共通の暇が見つかり、提案が届く") { store.send(.demoProposalTapped) }
                    .buttonStyle(.himatchSecondary(tint: HimatchColor.accent))
            }
            ForEach(scheduling?.proposals.filter { $0.status == .pending && $0.peerResponse == nil } ?? []) { proposal in
                Button("相手が \(AvailabilityFormatting.timeSpan(proposal.interval, calendar: calendar)) の提案に参加OKする") {
                    store.send(.demoPeerAcceptanceTapped(proposal.id))
                }
                .buttonStyle(.himatchSecondary(tint: HimatchColor.accent))
            }
            ForEach(open) { hosting in
                if hosting.participants.count < hosting.friends.count {
                    Button("友達が \(AvailabilityFormatting.timeSpan(hosting.candidateRange, calendar: calendar)) のお誘いに参加OKする") {
                        store.send(.demoAcceptanceTapped(hosting.id))
                    }
                    .buttonStyle(.himatchSecondary(tint: HimatchColor.accent))
                }
            }
        }
        .himatchCard()
    }
#endif

    static func scheduleItems(_ snapshot: AppSnapshot, scheduling: SchedulingSnapshot? = nil) -> [HomeScheduleItem] {
        let availability = snapshot.availability.map { slot in
            HomeScheduleItem(
                id: .availability(slot.id),
                interval: slot.interval,
                title: slot.category?.rawValue ?? "暇",
                systemImage: slot.category?.systemImage ?? "clock.fill",
                kind: .availability(slot.visibility)
            )
        }
        let hostings = snapshot.hostings.filter { $0.status == .recruiting }.map { hosting in
            HomeScheduleItem(
                id: .hosting(hosting.id), interval: hosting.candidateRange,
                title: "お誘い中", systemImage: "megaphone.fill", kind: .hosting,
                notes: hosting.participants.map { "\($0.friend.displayName)さんが参加OK" }
            )
        }
        let automaticPlans = (scheduling?.proposals ?? []).filter { $0.status == .confirmed }.map { proposal in
            HomeScheduleItem(id: .plan(proposal.id), interval: proposal.interval,
                             title: "オンラインで遊ぶ予定", systemImage: "calendar.badge.checkmark", kind: .plan,
                             notes: [proposal.peer.map { "参加者: \($0.nickname)" } ?? "参加者を確認中", "取消や実施後の任意回答は「提案と予定」から行えます。"])
        }
#if DEBUG
        let plans = snapshot.plans.map { plan in
            HomeScheduleItem(
                id: .plan(plan.id),
                interval: plan.interval,
                title: plan.category?.rawValue ?? "遊ぶ予定",
                systemImage: "calendar.badge.checkmark",
                kind: .plan,
                notes: [
                    "参加者: \(plan.participants.map(\.displayName).joined(separator: "、"))",
                    "集合場所や接続先は、普段の連絡手段で確認してください。",
                ]
            )
        }
        return availability + hostings + plans + automaticPlans
#else
        return availability + hostings + automaticPlans
#endif
    }
}
