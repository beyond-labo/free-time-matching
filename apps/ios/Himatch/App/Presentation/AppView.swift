import AuthenticationServices
import ComposableArchitecture
import SwiftUI

struct AppView: View {
    @Bindable var store: StoreOf<AppFeature>
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            switch store.route {
            case .launching:
                ProgressView("サインイン状態を確認中…")
            case .onboarding:
                OnboardingView(store: store)
            case .profile:
                ProfileSetupView(store: store)
            case .main:
                MainTabView(store: store)
            case .deletionAccepted:
                DeletionAcceptedView(store: store)
            }

            if store.isLoading {
                Color.black.opacity(0.12).ignoresSafeArea()
                ProgressView("更新中…")
                    .padding(HimatchSpacing.l)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: HimatchRadius.card, style: .continuous))
                    .accessibilityLabel("更新中")
            }
        }
        .tint(HimatchColor.accent)
        .task { store.send(.task) }
        .onOpenURL { store.send(.inviteLinkOpened($0)) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { store.send(.systemActionsForeground) }
        }
        .onChange(of: store.route) { _, route in
            if route == .main { store.send(.systemActionsForeground) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .systemActionRequested)) { _ in
            store.send(.systemActionsForeground)
        }
        .sheet(isPresented: Binding(
            get: { store.route == .main && store.systemActionOperationID != nil },
            set: { if !$0 { store.send(.systemActionDismissed) } }
        )) {
            if let id = store.systemActionOperationID {
                SystemActionReviewView(operationID: id, service: AppRuntime.shared.systemActions) {
                    store.send(.systemActionCompleted)
                }
            }
        }
        .alert(
            "お知らせ",
            isPresented: Binding(
                get: { store.alertMessage != nil },
                set: { if !$0 { store.send(.dismissAlert) } }
            )
        ) {
            Button("OK") { store.send(.dismissAlert) }
        } message: {
            Text(store.alertMessage ?? "")
        }
    }
}

private struct OnboardingView: View {
    let store: StoreOf<AppFeature>
    @State private var rawNonce: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HimatchSpacing.l) {
                Spacer(minLength: HimatchSpacing.l)
                IconAvatar(systemImage: "calendar.badge.clock", size: 72)
                VStack(alignment: .leading, spacing: HimatchSpacing.xs) {
                    Text(HimatchApp.displayName)
                        .font(HimatchFont.screenTitle)
                        .foregroundStyle(HimatchColor.accent)
                    Text("「いつ空いてる？」と聞かずに、友達を誘える。")
                        .font(HimatchFont.hero)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: HimatchSpacing.m) {
                    OnboardingStep(number: 1, title: "暇を登録", detail: "友達どうしで、空いている日時が見えます。", tint: HimatchColor.accent)
                    OnboardingStep(number: 2, title: "時間が合う友達を誘う", detail: "2人の暇が重なる時間が、ホームに出ます。", tint: HimatchColor.hosting)
                    OnboardingStep(number: 3, title: "参加OKで集まる", detail: "返事は時間を選ぶだけ。見送っても、相手に通知されません。", tint: HimatchColor.plan)
                }
                .himatchCard()

                AvailabilityMeaningLine()

                SignInWithAppleButton(.signIn) { request in
                    request.requestedScopes = []
                    do {
                        let nonce = try AppleNonce.generate()
                        rawNonce = nonce
                        request.nonce = AppleNonce.sha256(nonce)
                    } catch {
                        rawNonce = nil
                        store.send(.appleAuthorizationFailed(error.localizedDescription))
                    }
                } onCompletion: { result in
                    switch result {
                    case let .success(authorization):
                        do {
                            store.send(.appleAuthorizationCompleted(try appleCredential(authorization, rawNonce: rawNonce)))
                        } catch {
                            store.send(.appleAuthorizationFailed(error.localizedDescription))
                        }
                        rawNonce = nil
                    case let .failure(error):
                        rawNonce = nil
                        let cancelled = (error as? ASAuthorizationError)?.code == .canceled
                        store.send(.appleAuthorizationFailed(cancelled ? nil : error.localizedDescription))
                    }
                }
                .signInWithAppleButtonStyle(.black)
                .frame(minHeight: HimatchMetrics.primaryButtonHeight)
                .clipShape(RoundedRectangle(cornerRadius: HimatchRadius.control, style: .continuous))
                .accessibilityHint("Apple認証を開始します")

#if DEBUG
                if !store.testAccounts.isEmpty {
                    VStack(alignment: .leading, spacing: HimatchSpacing.xs) {
                        ForEach(store.testAccounts) { account in
                            Button {
                                store.send(.testAccountSignInTapped(account.id))
                            } label: {
                                Label("\(account.label)（\(account.shortName)）", systemImage: "person.badge.key.fill")
                            }
                            .buttonStyle(.himatchSecondary)
                            .disabled(store.isLoading)
                            .accessibilityHint("\(account.email) でサインインします")
                        }
                        Text("STG のテストユーザーでサインインします。")
                            .font(HimatchFont.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: HimatchSpacing.xs) {
                    Button {
                        store.send(.startDemo(.noFriends))
                    } label: {
                        Label("デモではじめから試す", systemImage: "hammer.fill")
                    }
                    .buttonStyle(.himatchSecondary)
                    Button {
                        store.send(.startDemo(.withFriends))
                    } label: {
                        Label("デモで友達がいる状態から試す", systemImage: "person.2.fill")
                    }
                    .buttonStyle(.himatchSecondary)
                    Text("デモは実際のApple認証・通知・データ削除を行いません。")
                        .font(HimatchFont.caption)
                        .foregroundStyle(.secondary)
                }
#endif

                VStack(alignment: .leading, spacing: HimatchSpacing.xs) {
                    Text("サインインすると、利用規約とプライバシーポリシーに同意したことになります。")
                        .font(HimatchFont.caption)
                        .foregroundStyle(.secondary)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: HimatchSpacing.m) { publicPageLinks }
                        VStack(alignment: .leading, spacing: 0) { publicPageLinks }
                    }
                    .font(.footnote)
                    Text("日本向け・18歳以上の、知り合い同士での利用を想定した初版です。")
                        .font(HimatchFont.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(HimatchSpacing.l)
        }
        .background(HimatchColor.background)
    }

    private var publicPageLinks: some View {
        ForEach(PublicPage.allCases, id: \.self) { page in
            Link(page.title, destination: page.url)
                .frame(minHeight: HimatchMetrics.minTapTarget)
        }
    }
}

private struct OnboardingStep: View {
    let number: Int
    let title: String
    let detail: String
    let tint: Color

    var body: some View {
        HStack(alignment: .top, spacing: HimatchSpacing.s) {
            Text("\(number)")
                .font(.headline.weight(.heavy))
                .foregroundStyle(tint)
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: HimatchRadius.control, style: .continuous).fill(HimatchColor.tint(tint)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: HimatchSpacing.xxs) {
                Text(title).font(HimatchFont.cardTitle)
                Text(detail).font(HimatchFont.supporting).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("ステップ\(number)、\(title)。\(detail)")
    }
}

private struct ProfileSetupView: View {
    let store: StoreOf<AppFeature>

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(
                        "表示名",
                        text: Binding(
                            get: { store.profileName },
                            set: { store.send(.profileNameChanged($0)) }
                        )
                    )
                    .textInputAutocapitalization(.never)
                    .frame(minHeight: HimatchMetrics.minTapTarget)
                    Text("\(store.profileName.count)/20文字")
                        .font(HimatchFont.caption)
                        .foregroundStyle(store.profileName.count > 20 ? HimatchColor.danger : .secondary)
                    if let message = store.profileValidationMessage {
                        Label(message, systemImage: "exclamationmark.circle.fill")
                            .font(HimatchFont.caption)
                            .foregroundStyle(HimatchColor.danger)
                    }
                } header: {
                    Text("表示名")
                } footer: {
                    Text("本名を使う必要はありません。本人確認は内部IDで行います。")
                }

                ProfileIconSection(choice: store.profileIconChoice, allowsPhoto: !store.isDemo) {
                    store.send(.profileIconChosen($0))
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button("プロフィールを保存") { store.send(.saveProfileTapped) }
                    .buttonStyle(.himatchPrimary)
                    .disabled(store.profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.profileName.count > 20)
                    .padding(.horizontal, HimatchSpacing.m)
                    .padding(.vertical, HimatchSpacing.s)
                    .background(.bar)
            }
            .navigationTitle("プロフィール設定")
        }
    }
}

private struct MainTabView: View {
    @Bindable var store: StoreOf<AppFeature>

    var body: some View {
        TabView(
            selection: Binding(
                get: { store.selectedTab },
                set: { store.send(.selectTab($0)) }
            )
        ) {
            HomeView(store: store)
                .tabItem { Label("ホーム", systemImage: "house") }
                .tag(AppFeature.State.Tab.home)
            PlansView(store: store)
                .tabItem { Label("予定", systemImage: "calendar") }
                .tag(AppFeature.State.Tab.plans)
            FriendsView(store: store)
                .tabItem { Label("友達", systemImage: "person.2") }
                .tag(AppFeature.State.Tab.friends)
        }
        // Shared sheets open from any tab without switching it (ios-first-match-flow 13.1).
        .sheet(isPresented: Binding(
            get: { store.invitationHints.promptPresented },
            set: { if !$0 { store.send(.invitationHints(.noticeClosed)) } }
        )) {
            AvailabilityMeaningPrompt(store: store.scope(state: \.invitationHints, action: \.invitationHints))
        }
        .sheet(isPresented: Binding(get: { store.addFriendPresented }, set: { store.send(.showAddFriend($0)) })) {
            AddFriendView(store: store)
        }
        .sheet(isPresented: Binding(get: { store.settingsPresented }, set: { store.send(.showSettings($0)) })) {
            SettingsView(store: store)
        }
        .sheet(item: $store.scope(state: \.availabilityEditor, action: \.availabilityEditor)) { editorStore in
            AvailabilityEditorView(store: editorStore)
        }
        .sheet(item: $store.scope(state: \.composer, action: \.composer)) { composerStore in
            InvitationComposerView(store: composerStore)
        }
        .sheet(item: $store.scope(state: \.reply, action: \.reply)) { replyStore in
            InvitationReplyView(store: replyStore, profileName: store.profileName)
        }
        .sheet(isPresented: Binding(get: { store.inboxPresented }, set: { store.send(.showInbox($0)) })) {
            InboxView(store: store)
        }
        .sheet(item: Binding(get: { store.sentInvitation }, set: { if $0 == nil { store.send(.sentInvitationDismissed) } })) { invitation in
            InvitationSentView(invitation: invitation, now: Date()) { store.send(.sentInvitationDismissed) }
        }
        .sheet(item: Binding(get: { store.acceptedInvitation }, set: { if $0 == nil { store.send(.acceptedInvitationDismissed) } })) { invitation in
            InvitationAcceptedView(invitation: invitation, now: Date()) { store.send(.acceptedInvitationDismissed) }
        }
        .sheet(item: Binding(get: { store.presentedFirstFriend }, set: { if $0 == nil { store.send(.firstFriendClosed) } })) { friend in
            FirstFriendSheet(friend: friend, store: store)
        }
        .sheet(isPresented: Binding(get: { store.notificationIntro == .presented }, set: { if !$0 { store.send(.notificationIntroClosed) } })) {
            NotificationIntroSheet(
                store: store.scope(state: \.notificationSettings, action: \.notificationSettings),
                onDismiss: { store.send(.notificationPromptDismissed) }
            )
        }
        .safetyPresentation(store.scope(state: \.safety, action: \.safety), surface: .main)
    }
}

private struct FriendsView: View {
    @Bindable var store: StoreOf<AppFeature>
    @Environment(\.calendar) private var calendar
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The friend's next free time under the name (invitation-hints 10.6).
    private func freeTime(_ friend: FriendProfile) -> String? {
        let now = Date()
        return InvitationHintPolicy.friendTimes(store.invitationHints.snapshot, friendID: friend.id, now: now).first
            .map { "暇: " + AvailabilityFormatting.friendlyRange($0, calendar: calendar, now: now) }
    }

    var body: some View {
        NavigationStack(path: Binding(get: { store.friendsPath }, set: { store.send(.friendsPathChanged($0)) })) {
            List {
                Section("受信した申請") {
                    if let requests = store.snapshot?.requests.filter({ $0.direction == .incoming }), !requests.isEmpty {
                        ForEach(requests) { request in
                            HStack(spacing: HimatchSpacing.xs) {
                                FriendLabel(friend: request.person)
                                Spacer()
                                Button("拒否") { store.send(.rejectRequest(request.id)) }
                                    .buttonStyle(.bordered)
                                    .disabled(store.isLoading)
                                Button("承認") { store.send(.acceptRequest(request.id)) }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(store.isLoading)
                            }
                            .frame(minHeight: HimatchMetrics.minTapTarget)
                        }
                    } else {
                        EmptyRowText("受信中の申請はありません")
                    }
                }

                Section("送信した申請") {
                    if let requests = store.snapshot?.requests.filter({ $0.direction == .outgoing }), !requests.isEmpty {
                        ForEach(requests) { request in
                            HStack {
                                FriendLabel(friend: request.person)
                                Spacer()
                                Button("取消") { store.send(.cancelRequest(request.id)) }
                                    .buttonStyle(.bordered)
                                    .disabled(store.isLoading)
                            }
                            .frame(minHeight: HimatchMetrics.minTapTarget)
                        }
                    } else {
                        EmptyRowText("送信中の申請はありません")
                    }
                }

                Section("友達") {
                    if let friends = store.snapshot?.friends, !friends.isEmpty {
                        ForEach(friends) { friend in
                            // Beside 「誘う」 the largest text sizes would leave the name a few characters wide.
                            let layout = typeSize.isAccessibilitySize
                                ? AnyLayout(VStackLayout(alignment: .leading, spacing: HimatchSpacing.xs))
                                : AnyLayout(HStackLayout())
                            layout {
                                NavigationLink(value: friend) {
                                    FriendLabel(friend: friend, detail: freeTime(friend))
                                }
                                Button("誘う") { store.send(.inviteFriendFromProfile(friend.id)) }
                                    .buttonStyle(.bordered)
                                    .accessibilityLabel("\(friend.displayName)さんを誘う")
                            }
                        }
                    } else {
                        EmptyRowText("友達を追加すると、遊びに誘えます")
                    }
                }

                if let code = store.snapshot?.inviteCode, !code.value.isEmpty {
                    Section("招待コード") {
                        VStack(alignment: .leading, spacing: HimatchSpacing.xxs) {
                            Text("あなたのコード")
                                .font(HimatchFont.caption)
                                .foregroundStyle(.secondary)
                            Text(code.value)
                                .font(.title3.monospaced().weight(.semibold))
                                .textSelection(.enabled)
                            Text("有効期限: \(code.expiresAt.formatted(date: .abbreviated, time: .omitted))")
                                .font(HimatchFont.caption)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        InviteShareButton(title: "コードを共有", code: code.value) { store.send(.inviteCodeShared) }
                        Button("コードを再発行", role: .destructive) {
                            store.send(.rotateInviteCode)
                        }
                        .disabled(store.isLoading)
                    }
                } else if !store.isDemo {
                    Section("招待コード") {
                        if store.isFriendshipLoading {
                            ProgressView("友達情報を読み込み中…")
                        } else if store.friendshipLoadError {
                            Text("友達情報を読み込めませんでした")
                        } else {
                            Text("招待コードがありません")
                        }
                        Button("再読み込み") { store.send(.reloadFriendships) }
                            .disabled(store.isFriendshipLoading)
                    }
                }
            }
            .refreshable { store.send(.homeRefreshed) }
            .navigationTitle("友達")
            .navigationDestination(for: FriendProfile.self) { profile in
                FriendDetailView(store: store, friend: store.snapshot?.friends.first { $0.id == profile.id } ?? profile)
            }
            .toolbar {
                Button { store.send(.reloadFriendships) } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("友達情報を再読み込み")
                    .disabled(store.isLoading || store.isFriendshipLoading || store.isDemo)
                Button { store.send(.showAddFriend(true)) } label: { Image(systemName: "person.badge.plus") }
                    .accessibilityLabel("友達を追加")
            }
        }
    }
}

private struct SettingsView: View {
    @Bindable var store: StoreOf<AppFeature>

    var body: some View {
        NavigationStack {
            Form {
                Section("アカウント") {
                    if let snapshot = store.snapshot {
                        Button { store.send(.editProfileTapped) } label: {
                            HStack(spacing: HimatchSpacing.s) {
                                ProfileAvatar(iconKey: snapshot.profileIcon, size: 40)
                                Text(snapshot.profileName).foregroundStyle(Color.primary)
                                Spacer(minLength: HimatchSpacing.xs)
                                Text("編集")
                            }
                        }
                        .accessibilityLabel("\(snapshot.profileName)、プロフィールを編集")
                    }
                    Button { store.send(.logoutTapped) } label: {
                        Label("ログアウト", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                    Button(role: .destructive) { store.send(.showDeleteConfirmation(true)) } label: {
                        Label("アカウントを削除", systemImage: "person.crop.circle.badge.xmark")
                    }
                }

                if !store.isDemo {
                    // The demo has no account to register a device for.
                    NotificationSettingsSection(store: store.scope(state: \.notificationSettings, action: \.notificationSettings))
                }

                AvailabilityVisibilitySection(store: store.scope(state: \.invitationHints, action: \.invitationHints))

                Section {
                    NavigationLink {
                        BlockedPeopleView(store: store.scope(state: \.safety, action: \.safety))
                            .safetyPresentation(store.scope(state: \.safety, action: \.safety), surface: .settings)
                    } label: {
                        Label("ブロックした人", systemImage: "hand.raised.slash")
                    }
                } header: {
                    Text("安全")
                } footer: {
                    Text("通報とブロックは、友達のプロフィールや届いたお誘いからできます。")
                }

                Section("サポート") {
                    ForEach(PublicPage.allCases, id: \.self) { page in
                        Link(destination: page.url) {
                            Label(page.title, systemImage: page.systemImage)
                        }
                    }
                }

                Section("アプリ情報") {
                    LabeledContent("バージョン", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                    LabeledContent("運営", value: "beyond-labo")
                }
            }
            .navigationTitle("設定")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { store.send(.showSettings(false)) }
                }
            }
            .sheet(item: $store.scope(state: \.profileEditor, action: \.profileEditor)) { editorStore in
                ProfileEditorView(store: editorStore)
            }
            .sheet(isPresented: Binding(
                get: { store.deleteConfirmationPresented },
                set: { store.send(.showDeleteConfirmation($0)) }
            )) {
                AccountDeletionView(store: store)
            }
        }
    }
}

struct InboxView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.calendar) private var calendar
    let store: StoreOf<AppFeature>

    var body: some View {
        let now = Date()
        let requests = (store.snapshot?.requests ?? []).filter { $0.direction == .incoming }
        let invitations = (store.snapshot?.invitations ?? []).filter { !$0.isHostedByMe && HomeDashboard.needsAnswer($0, now: now) }
        let mine = (store.snapshot?.hostings ?? []).filter { $0.isHostedByMe && $0.status == .recruiting }
        NavigationStack {
            List {
                Section("要対応") {
                    ForEach(requests) { request in
                        HStack {
                            Label("\(request.person.displayName)さんから友達申請", systemImage: "person.badge.plus")
                            Spacer()
                            Button("承認") { store.send(.acceptRequest(request.id)) }
                                .buttonStyle(.bordered)
                        }
                        .frame(minHeight: HimatchMetrics.minTapTarget)
                    }
                    ForEach(invitations) { invitation in
                        Button { store.send(.inboxReplyTapped(invitation.id)) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Label("\(invitation.host?.displayName ?? "友達")さんからのお誘い", systemImage: "envelope.badge")
                                Text(AvailabilityFormatting.friendlyRange(invitation.candidateRange, calendar: calendar, now: now))
                                    .font(HimatchFont.supporting).foregroundStyle(.secondary)
                            }
                            .frame(minHeight: HimatchMetrics.minTapTarget, alignment: .leading)
                        }
                    }
                    if requests.isEmpty && invitations.isEmpty {
                        EmptyRowText("対応が必要なお知らせはありません")
                    }
                }
                Section("あなたのお誘い") {
                    ForEach(mine) { hosting in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(AvailabilityFormatting.friendlyRange(hosting.candidateRange, calendar: calendar, now: now))
                            if hosting.participants.isEmpty {
                                Text("返事待ち").font(HimatchFont.supporting).foregroundStyle(.secondary)
                            }
                            ForEach(hosting.participants) { participant in
                                Label(
                                    "\(participant.friend.displayName)さんが参加OK \(participant.approvedIntervals.map { AvailabilityFormatting.timeSpan($0, calendar: calendar) }.joined(separator: "、"))",
                                    systemImage: "checkmark.circle.fill"
                                )
                                .font(HimatchFont.supporting)
                                .foregroundStyle(HimatchColor.plan)
                            }
                        }
                    }
                    if mine.isEmpty { EmptyRowText("送ったお誘いはありません") }
                }
            }
            .navigationTitle("お知らせ")
            .toolbar { Button("閉じる") { dismiss() } }
        }
        .safeAreaInset(edge: .bottom) {
            Text("通知をオフにしていても、ここで確認できます。")
                .font(HimatchFont.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, HimatchSpacing.s)
                .background(.bar)
        }
    }
}

private struct AddFriendView: View {
    @Environment(\.dismiss) private var dismiss
    let store: StoreOf<AppFeature>

    var body: some View {
        NavigationStack {
            Form {
                if let code = store.snapshot?.inviteCode, !code.value.isEmpty {
                    Section {
                        Text(code.value)
                            .font(.title3.monospaced().weight(.semibold))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, HimatchSpacing.xs)
                        InviteShareButton(title: "コードを送る", code: code.value) { store.send(.inviteCodeShared) }
                        .frame(minHeight: HimatchMetrics.minTapTarget)
                    } header: {
                        Text("あなたの招待コード")
                    } footer: {
                        Text("SNSやメッセージで送ると、相手はリンクを開いて申請できます。届いた申請を承認すると友達になります。有効期限: \(code.expiresAt.formatted(date: .abbreviated, time: .omitted))")
                    }
                }
                Section {
                    TextField("HIMA-XXXX-XXXX-XXXX-XXXX", text: Binding(get: { store.inviteCodeInput }, set: { store.send(.inviteCodeChanged($0)) }))
                        .keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit { if !store.inviteCodeInput.isEmpty { store.send(.resolveInviteCode) } }
                        .font(.body.monospaced())
                        .frame(minHeight: HimatchMetrics.minTapTarget)
                        .accessibilityLabel("相手の招待コード")
                    if let error = store.inviteCodeError {
                        Label(error, systemImage: "exclamationmark.circle")
                            .font(HimatchFont.supporting)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("相手からコードをもらった場合")
                } footer: {
                    Text("届いたメッセージをそのまま貼り付けても読み取れます。")
                }
                Section {
                    Button("プロフィールを確認") {
                        store.send(.resolveInviteCode)
                    }
                    .frame(minHeight: HimatchMetrics.minTapTarget)
                    .disabled(store.inviteCodeInput.isEmpty || store.isLoading)
                }
                if let candidate = store.friendCandidate {
                    Section("申請する相手") {
                        FriendLabel(friend: candidate)
                        Text("この相手に友達申請を送信します。相手が承認すると友達になります。")
                            .font(HimatchFont.caption)
                            .foregroundStyle(.secondary)
                        Button("友達申請を送る") { store.send(.sendFriendRequest) }
                            .buttonStyle(.himatchPrimary)
                            .disabled(store.isLoading)
                    }
                }
            }
            .navigationTitle("友達を招待")
            .toolbar { Button("閉じる") { dismiss() } }
        }
    }
}

private struct FriendDetailView: View {
    let store: StoreOf<AppFeature>
    let friend: FriendProfile
    @State private var removeConfirmationPresented = false
    @State private var reportConfirmationPresented = false

    var body: some View {
        List {
            Section {
                HStack(spacing: HimatchSpacing.s) {
                    ProfileAvatar(iconKey: friend.icon, size: 56)
                    Text(friend.displayName).font(HimatchFont.sectionTitle)
                }
                .padding(.vertical, HimatchSpacing.xxs)
                .accessibilityElement(children: .combine)
            }
            FriendAvailabilitySection(
                friend: friend, snapshot: store.invitationHints.snapshot, now: Date(),
                onInvite: { store.send(.inviteFriendAtTime(friend.id, $0)) }
            )
            Section {
                Button { store.send(.inviteFriendFromProfile(friend.id)) } label: {
                    Label("自分で誘う", systemImage: "paperplane")
                }
                Button { reportConfirmationPresented = true } label: {
                    Label("通報", systemImage: "exclamationmark.bubble")
                }.disabled(store.safety.isSending)
                Button(role: .destructive) {
                    store.send(.safety(.blockTapped(userID: friend.id, name: friend.displayName, .main)))
                } label: {
                    Label("ブロック", systemImage: "hand.raised.slash")
                }.disabled(store.safety.isSending)
                Button(role: .destructive) { removeConfirmationPresented = true } label: {
                    Label("友達を解除", systemImage: "person.badge.minus")
                }
            }
        }
        .navigationTitle(friend.displayName)
        .reportReasonDialog(isPresented: $reportConfirmationPresented) { reason in
            store.send(.safety(.reportTapped(ReportTarget(userID: friend.id, name: friend.displayName), reason, .main)))
        }
        .confirmationDialog(
            "\(friend.displayName)さんとの友達関係を解除しますか？",
            isPresented: $removeConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button("友達を解除", role: .destructive) { store.send(.removeFriend(friend.id)) }
                .disabled(store.isLoading)
        } message: {
            Text("新しいお誘いを送り合えなくなります。")
        }
    }
}

private struct DeletionAcceptedView: View {
    let store: StoreOf<AppFeature>
    @State private var rawNonce: String?

    var body: some View {
        ScrollView {
            VStack(spacing: HimatchSpacing.l) {
                IconAvatar(systemImage: statusIcon, size: 88, tint: statusColor)
                VStack(spacing: HimatchSpacing.s) {
                    if store.accountDeletionReceipt == nil {
                        Text("削除結果の確認が必要です").font(HimatchFont.hero)
                    } else if store.accountDeletionReceipt?.status == .actionRequired {
                        Text("削除手続きに対応が必要です").font(HimatchFont.hero)
                    } else if store.accountDeletionReceipt?.status == .accepted
                                || store.accountDeletionReceipt?.status == .processing {
                        Text("削除手続きを処理中です").font(HimatchFont.hero)
                    } else {
                        Text("アカウントを削除しました").font(HimatchFont.hero)
                    }
                    if let receipt = store.accountDeletionReceipt {
                        Text("受付番号: \(receipt.reference)")
                            .font(.body.monospaced())
                            .textSelection(.enabled)
                        if let message = receipt.message { Text(message).foregroundStyle(.secondary) }
                    } else if let message = store.deletionRecoveryMessage {
                        Text(message).foregroundStyle(.secondary)
                    }
                }
                .multilineTextAlignment(.center)
                Text("通常画面へのアクセスは停止しました。削除完了後に再登録する場合はAppleでサインインしてください。")
                    .font(HimatchFont.supporting)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .himatchCard()
                if store.accountDeletionReceipt == nil, store.authenticationSession != nil {
                    SignInWithAppleButton(.continue) { request in
                        request.requestedScopes = []
                        do {
                            let nonce = try AppleNonce.generate()
                            rawNonce = nonce
                            request.nonce = AppleNonce.sha256(nonce)
                        } catch {
                            rawNonce = nil
                            store.send(.appleAuthorizationFailed(error.localizedDescription))
                        }
                    } onCompletion: { result in
                        switch result {
                        case let .success(authorization):
                            do {
                                store.send(.deleteAccountAuthorized(try appleCredential(authorization, rawNonce: rawNonce)))
                            } catch {
                                store.send(.appleAuthorizationFailed(error.localizedDescription))
                            }
                        case let .failure(error):
                            let cancelled = (error as? ASAuthorizationError)?.code == .canceled
                            store.send(.appleAuthorizationFailed(cancelled ? nil : error.localizedDescription))
                        }
                        rawNonce = nil
                    }
                    .signInWithAppleButtonStyle(.black)
                    .frame(minHeight: HimatchMetrics.primaryButtonHeight)
                    .clipShape(RoundedRectangle(cornerRadius: HimatchRadius.control, style: .continuous))
                } else if store.accountDeletionReceipt?.status == .completed {
                    Button("登録画面へ戻る") { store.send(.logoutTapped) }
                        .buttonStyle(.himatchSecondary)
                }
            }
            .padding(HimatchSpacing.xl)
        }
        .background(HimatchColor.background)
    }

    private var statusIcon: String {
        guard let status = store.accountDeletionReceipt?.status else { return "exclamationmark.shield.fill" }
        switch status {
        case .accepted, .processing: return "clock.badge.checkmark.fill"
        case .completed: return "checkmark.circle.fill"
        case .actionRequired: return "exclamationmark.triangle.fill"
        }
    }

    private var statusColor: Color {
        guard let status = store.accountDeletionReceipt?.status else { return HimatchColor.attention }
        switch status {
        case .accepted, .processing: return HimatchColor.attention
        case .completed: return HimatchColor.plan
        case .actionRequired: return HimatchColor.attention
        }
    }
}

private struct AccountDeletionView: View {
    @Environment(\.dismiss) private var dismiss
    let store: StoreOf<AppFeature>
    @State private var rawNonce: String?

    var body: some View {
        NavigationStack {
            List {
                Section("削除されるもの") {
                    Label("プロフィール、暇時間、友達、お誘いと返事", systemImage: "trash")
                    Text("通知の配信も停止します。")
                    Label("主催中の予定は取消され、参加予定から離脱します", systemImage: "calendar.badge.minus")
                    Label("この端末のセッションを停止します", systemImage: "iphone.slash")
                }
                Section {
                    Text("既に他の人が閲覧した情報やスクリーンショットまでは削除できません。削除理由や追加の連絡先は必要ありません。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("本人確認") {
                    Text("削除を確定するため、Appleで再認証してください。")
                    SignInWithAppleButton(.continue) { request in
                        request.requestedScopes = []
                        do {
                            let nonce = try AppleNonce.generate()
                            rawNonce = nonce
                            request.nonce = AppleNonce.sha256(nonce)
                        } catch {
                            rawNonce = nil
                            store.send(.appleAuthorizationFailed(error.localizedDescription))
                        }
                    } onCompletion: { result in
                        switch result {
                        case let .success(authorization):
                            do {
                                store.send(.deleteAccountAuthorized(try appleCredential(authorization, rawNonce: rawNonce)))
                            } catch {
                                store.send(.appleAuthorizationFailed(error.localizedDescription))
                            }
                            rawNonce = nil
                        case let .failure(error):
                            rawNonce = nil
                            let cancelled = (error as? ASAuthorizationError)?.code == .canceled
                            store.send(.appleAuthorizationFailed(cancelled ? nil : error.localizedDescription))
                        }
                    }
                    .signInWithAppleButtonStyle(.black)
                    .frame(minHeight: HimatchMetrics.primaryButtonHeight)
                }
            }
            .navigationTitle("アカウント削除")
            .toolbar { Button("閉じる") { dismiss() } }
        }
    }
}

struct FriendLabel: View {
    let friend: FriendProfile
    var detail: String?
    var body: some View {
        HStack(spacing: HimatchSpacing.s) {
            ProfileAvatar(iconKey: friend.icon, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(friend.displayName)
                if let detail {
                    Text(detail).font(HimatchFont.supporting).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct EmptyRowText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(HimatchFont.supporting)
            .foregroundStyle(.secondary)
    }
}

private func appleCredential(
    _ authorization: ASAuthorization,
    rawNonce: String?
) throws -> AppleAuthorizationCredential {
    guard
        let rawNonce,
        let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
        credential.identityToken != nil,
        credential.authorizationCode != nil
    else { throw AuthenticationFailure.invalidAppleCredential }
    return AppleAuthorizationCredential(
        identityToken: try AppleCredentialDataDecoder.identityToken(credential.identityToken),
        authorizationCode: try AppleCredentialDataDecoder.authorizationCode(credential.authorizationCode),
        rawNonce: rawNonce
    )
}

#if DEBUG
#Preview {
    let scenario = HimatchPrototypeScenario()
    AppView(
        store: Store(initialState: AppFeature.State()) {
            AppFeature()
        } withDependencies: {
            $0.himatchClient = scenario.client()
        }
    )
}
#endif
