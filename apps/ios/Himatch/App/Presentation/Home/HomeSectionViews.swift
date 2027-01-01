import ComposableArchitecture
import SwiftUI

// MARK: - やること

/// One line per thing only the user can move forward; the explanation lives on the screen the row opens (2.2, 2.7).
struct TodoSection: View {
    let items: [HomeDashboard.TodoItem]
    let now: Date
    let store: StoreOf<AppFeature>

    @Environment(\.calendar) private var calendar

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 { Divider().padding(.leading, HimatchSpacing.m + 10 + HimatchSpacing.s) }
                switch item {
                case let .friendRequest(request):
                    TodoRow(
                        tint: HimatchColor.accent,
                        title: "\(request.person.displayName)さんから友達申請",
                        detail: "承認すると友達になります",
                        action: "確認する"
                    ) { store.send(.selectTab(.friends)) }
                case let .answer(invitation):
                    TodoRow(
                        tint: HimatchColor.hosting,
                        title: "\(invitation.host?.displayName ?? "友達")さんからお誘い",
                        detail: [
                            AvailabilityFormatting.friendlyRange(invitation.candidateRange, calendar: calendar, now: now),
                            invitation.summary,
                            "返事は\(AvailabilityFormatting.friendlyMoment(invitation.answerDeadline, calendar: calendar, now: now))まで",
                        ].joined(separator: "・"),
                        action: "返事する"
                    ) { store.send(.openReply(invitation.id)) }
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: HimatchRadius.card, style: .continuous).fill(HimatchColor.surface))
    }
}

struct TodoRow: View {
    let tint: Color
    let title: String
    let detail: String
    let action: String
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: HimatchSpacing.s) {
                Circle().fill(tint).frame(width: 10, height: 10).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(Color.primary)
                    Text(detail).font(HimatchFont.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer(minLength: HimatchSpacing.xs)
                Text(action).font(.subheadline.weight(.bold)).foregroundStyle(HimatchColor.accent)
            }
            .padding(.horizontal, HimatchSpacing.m)
            .padding(.vertical, HimatchSpacing.s)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title)。\(detail)")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(action)
    }
}

// MARK: - 誘うカード

/// だれと → いつ → 誘う, the only invitation entry on Home (4.1–4.7).
struct InviteCard: View {
    /// Scroll target for the invite button.
    static let inviteButtonID = "invite-button"

    let friends: [FriendProfile]
    var matchHints: [InvitationHint] = []
    var availabilityCue: HomeDashboard.AvailabilityCue?
    let candidates: [TimeCandidate]
    let now: Date
    let store: StoreOf<AppFeature>
    /// Called on every choice of a time, also when one was already chosen, to bring the invite button into view (4.12).
    let onTimeChosen: () -> Void

    @Environment(\.calendar) private var calendar

    private var selection: HomeInviteSelection { store.homeInvite }

    var body: some View {
        VStack(alignment: .leading, spacing: HimatchSpacing.s) {
            if !matchHints.isEmpty {
                MatchHintSection(hints: matchHints, now: now) {
                    store.send(.inviteHintSelected($0))
                    onTimeChosen()
                }
                Divider()
            } else if let availabilityCue {
                AvailabilityCueRow(cue: availabilityCue) { store.send(.registerAvailabilityTapped) }
                Divider()
            }
            Text("だれと遊ぶ？").font(HimatchFont.sectionTitle).accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: HimatchSpacing.s) {
                    ForEach(friends) { friend in
                        FriendPickButton(friend: friend, isSelected: selection.friendIDs.contains(friend.id)) {
                            store.send(.inviteFriendToggled(friend.id))
                        }
                    }
                    Button { store.send(.showAddFriend(true)) } label: {
                        VStack(spacing: HimatchSpacing.xxs) {
                            Image(systemName: "plus")
                                .font(.title3.weight(.semibold))
                                .frame(width: 48, height: 48)
                                .background(Circle().strokeBorder(HimatchColor.separator, style: StrokeStyle(lineWidth: 1.5, dash: [4])))
                                .padding(4)
                            Text("追加").font(HimatchFont.caption)
                        }
                        .frame(minWidth: 60)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("友達を追加")
                }
                .padding(.vertical, 2)
            }
            if selection.friendIDs.isEmpty {
                Text("一緒に遊びたい人を選んでください。何人でも選べます。")
                    .font(HimatchFont.supporting).foregroundStyle(.secondary)
            } else {
                Text("いつ？").font(HimatchFont.cardTitle).accessibilityAddTraits(.isHeader)
                FlowLayout(spacing: HimatchSpacing.xs) {
                    ForEach(candidates) { candidate in
                        CandidateChip(
                            title: candidate.title,
                            detail: AvailabilityFormatting.friendlyRange(candidate.range, calendar: calendar, now: now),
                            isSelected: selection.isSelected(candidate)
                        ) {
                            store.send(.inviteTimeSelected(.candidate(candidate)))
                            onTimeChosen()
                        }
                    }
                    CandidateChip(title: "ほかの日時", detail: "14日先まで", isSelected: selection.time == .custom) {
                        store.send(.inviteTimeSelected(.custom))
                        onTimeChosen()
                    }
                }
                Button { store.send(.inviteTapped) } label: {
                    Label(
                        selection.missingItem?.message ?? "\(selection.friendIDs.count)人を誘う",
                        systemImage: "paperplane.fill"
                    )
                }
                .buttonStyle(.himatchPrimary)
                .disabled(selection.missingItem != nil)
                // Keeps a gap to the tab bar when scrolled into view.
                .padding(.bottom, HimatchSpacing.xs)
                .id(Self.inviteButtonID)
            }
        }
        .himatchCard()
    }
}

/// Takes the place of 「合いそう」 while there is no hint, or stands on the waiting card before the first friend:
/// one short line, and the way to register free time (3.7, 4.10, 4.11).
private struct AvailabilityCueRow: View {
    let cue: HomeDashboard.AvailabilityCue
    let onRegister: () -> Void

    var body: some View {
        switch cue {
        case .register:
            register("暇を登録すると、時間が合いそうな友達を探せます。")
        case .noMatchYet:
            line("時間が合いそうな友達が見つかると、ここに出ます。")
        case .registerWhileWaiting:
            register("待つ間に暇を登録しておくと、つながってすぐ、2人の暇が重なる時間が分かります。")
        case .readyWhileWaiting:
            line("暇は登録済みです。つながったとき、2人の暇が重なる時間があれば、すぐ出ます。")
        }
    }

    private func register(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: HimatchSpacing.s) {
            line(text)
            Button(action: onRegister) { Label("暇を登録", systemImage: "plus") }
                .buttonStyle(.himatchSecondary)
        }
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .font(HimatchFont.supporting)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct FriendPickButton: View {
    let friend: FriendProfile
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            VStack(spacing: HimatchSpacing.xxs) {
                ProfileAvatar(iconKey: friend.icon, size: 48)
                    .iconSelection(isSelected)
                Text(friend.displayName)
                    .font(HimatchFont.caption.weight(isSelected ? .semibold : .regular))
                    .lineLimit(1)
                    .foregroundStyle(isSelected ? HimatchColor.accent : Color.primary)
            }
            .frame(minWidth: 60, maxWidth: 76)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(friend.displayName)さん")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - 友達をつなげる案内

/// Shown instead of the invite card while there is no friend yet (3.1, 3.2, 3.6, 3.7).
struct ConnectFriendsCard: View {
    let codeShared: Bool
    var requested: [FriendProfile] = []
    var availabilityCue: HomeDashboard.AvailabilityCue?
    let store: StoreOf<AppFeature>

    var body: some View {
        VStack(alignment: .leading, spacing: HimatchSpacing.s) {
            if requested.isEmpty {
                Text("まず、遊ぶ友達を1人つなげよう").font(HimatchFont.sectionTitle).accessibilityAddTraits(.isHeader)
                Text("招待を送り、相手がリンクを開いて申請すると届きます。承認すると友達になり、誘えるようになります。")
                    .font(HimatchFont.supporting).foregroundStyle(.secondary)
                if codeShared {
                    Label("コードを送りました。相手からの申請を待っています。", systemImage: "hourglass")
                        .font(HimatchFont.supporting.weight(.semibold)).foregroundStyle(HimatchColor.hosting)
                }
            } else {
                Label("\(requested.map { "\($0.displayName)さん" }.joined(separator: "、"))の承認を待っています", systemImage: "hourglass")
                    .font(HimatchFont.sectionTitle).accessibilityAddTraits(.isHeader)
                Text("承認されると友達になり、誘えるようになります。")
                    .font(HimatchFont.supporting).foregroundStyle(.secondary)
            }
            if let availabilityCue {
                Divider()
                AvailabilityCueRow(cue: availabilityCue) { store.send(.registerAvailabilityTapped) }
                Divider()
            }
            if requested.isEmpty {
                shareButton.buttonStyle(.himatchPrimary)
            } else {
                shareButton.buttonStyle(.himatchSecondary)
            }
            Button("コードを受け取った") { store.send(.showAddFriend(true)) }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: HimatchMetrics.minTapTarget)
        }
        .himatchCard()
    }

    @ViewBuilder
    private var shareButton: some View {
        if let code = store.snapshot?.inviteCode, !code.value.isEmpty {
            InviteShareButton(title: shareTitle, code: code.value) { store.send(.inviteCodeShared) }
        } else {
            Button { store.send(.showAddFriend(true)) } label: {
                Label(shareTitle, systemImage: "square.and.arrow.up")
            }
        }
    }

    private var shareTitle: String {
        if !requested.isEmpty { return "ほかの友達も招待する" }
        return codeShared ? "もう一度コードを送る" : "招待コードを送る"
    }
}

// MARK: - お誘い中

/// One line per own recruiting invitation; names and times are on the detail screen (2.5, 8.2).
struct OpenInvitationRow: View {
    let hosting: Hosting
    let now: Date
    let onTap: () -> Void

    @Environment(\.calendar) private var calendar

    var body: some View {
        let count = hosting.participants.count
        Button(action: onTap) {
            HStack(spacing: HimatchSpacing.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(AvailabilityFormatting.friendlyRange(hosting.candidateRange, calendar: calendar, now: now))
                        .font(.body.weight(.semibold).monospacedDigit())
                        .foregroundStyle(Color.primary)
                    Text(hosting.summary).font(HimatchFont.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: HimatchSpacing.xs)
                if count == 0 {
                    StatusBadge(title: "返事待ち", systemImage: "hourglass", tint: HimatchColor.hosting)
                } else {
                    StatusBadge(title: "参加OK \(count)人", systemImage: "checkmark.circle.fill", tint: HimatchColor.plan)
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .himatchCard()
        .accessibilityElement(children: .combine)
        .accessibilityHint("お誘いの詳細を開きます")
    }
}

// MARK: - 参加OKの一時表示

struct ParticipationNoticeBannerView: View {
    let banner: ParticipationBanner
    let onTap: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: HimatchSpacing.s) {
                IconAvatar(systemImage: "checkmark.circle.fill", size: 36, tint: HimatchColor.plan)
                VStack(alignment: .leading, spacing: 2) {
                    Text(banner.title).font(HimatchFont.cardTitle)
                    Text(banner.detail).font(HimatchFont.supporting).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(HimatchSpacing.m)
            .background(RoundedRectangle(cornerRadius: HimatchRadius.card, style: .continuous).fill(HimatchColor.elevatedSurface))
            .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("お知らせを開きます")
        .task {
            AccessibilityNotification.Announcement("\(banner.title)。\(banner.detail)").post()
            try? await Task.sleep(for: .seconds(5))
            onDismiss()
        }
    }
}
