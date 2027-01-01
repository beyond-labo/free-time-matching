import ComposableArchitecture
import Foundation

@Reducer
struct AppFeature {
    private enum CancelID: Hashable {
        case friendship
        case openedNotifications
    }

    @ObservableState
    struct State: Equatable {
        enum Route: Equatable {
            case launching
            case onboarding
            case profile
            case main
            case deletionAccepted
        }

        enum Tab: Hashable {
            case home
            case plans
            case friends
        }

        var route: Route = .launching
        var selectedTab: Tab = .home
        var settingsPresented = false
        var hostingDetailID: UUID?
        var homeInvite = HomeInviteSelection()
        var snapshot: AppSnapshot?
        var systemActionOperationID: UUID?
        var availabilityRevision = 0
        var hostingRevision = 0
        var authenticationSession: AuthenticationSession?
        var isDemo = false
#if DEBUG
        /// STG test users offered on the sign-in screen. Kept across sign-out so another one can be chosen.
        var testAccounts: [TestAccount] = []
#endif
        var isLoading = false
        var isAvailabilityLoading = false
        var availabilityLoadError = false
        /// The account's free time has arrived at least once, so an empty list means "none registered".
        var hasLoadedAvailability = false
        /// The account's friends have arrived at least once, so an empty list means "no friend yet".
        var hasLoadedFriendships = false
        var isFriendshipLoading = false
        var friendshipLoadError = false
        /// The friendship load in flight was started by the app, not the user, so its failure shows no alert.
        var isFriendshipLoadQuiet = false
        var alertMessage: String?

        /// Empty until a profile is loaded or a new account is offered a generated nickname.
        var profileName = ""
        var profileIcon = ProfileIcon.standard.key
        /// A photo chosen while signing up, uploaded together with the profile.
        var newProfileImage: Data?
        var profileIconChoice: ProfileIconChoice {
            newProfileImage.map(ProfileIconChoice.newImage) ?? .icon(ProfileIcon(key: profileIcon) ?? .standard)
        }
        var profileValidationMessage: String?

        var homeTimeline = HomeTimelineFeature.State()
        var invitationHints = InvitationHintFeature.State()
        var safety = SafetyFeature.State()
        var notificationSettings = NotificationSettingsFeature.State()
        /// iOS refused the permission asked from the Home prompt; the prompt then points to the iOS settings.
        var notificationPromptRefused = false
        /// The one-time sheet after signing up or signing in (notification 6.11).
        var notificationIntro: NotificationIntro?
        /// The one-time sheet for the first friend (16.1).
        var firstFriend: FirstFriendMoment?
        /// An opened notification that arrived before the signed-in main screen was ready.
        var pendingOpenedNotification: OpenedNotification?
        /// An invite link opened before the main screen; kept through sign-up so a new user lands on it (F2).
        var pendingInviteCode: String?
        @Presents var availabilityEditor: AvailabilityEditorFeature.State?
        var calendarPresented = false
        var hostingLoadError = false

        @Presents var profileEditor: ProfileEditorFeature.State?
        @Presents var composer: InvitationComposerFeature.State?
        @Presents var reply: InvitationReplyFeature.State?
        var sentInvitation: Hosting?
        /// The invitation the user has just answered with 参加OK (7.12).
        var acceptedInvitation: Hosting?
        var firstMatchRecord = FirstMatchRecord()
        var participationBanner: ParticipationBanner?
        var shownParticipationKeys: Set<String> = []
        var hostingResponseOperationIDs: [String: UUID] = [:]
        var hostingCancelOperationIDs: [String: UUID] = [:]

        var inboxPresented = false
        var addFriendPresented = false
        /// Friend profiles pushed on the friends tab. A profile whose friend is gone leaves the path (ios-friendship 3.5).
        var friendsPath: [FriendProfile] = []
        var inviteCodeInput = ""
        /// Shown inside the add-friend sheet, so a failure keeps the sheet and what was typed.
        var inviteCodeError: String?
        var friendCandidate: FriendProfile?
        var friendshipOperationID: UUID?
        var friendshipOperationKey: String?
        var deleteConfirmationPresented = false
        var accountDeletionReceipt: AccountDeletionReceipt?
        var deletionOperationID: UUID?
        var deletionRecoveryMessage: String?

        var invitationNotifications = true
        var responseNotifications = true
        var planNotifications = true
        var reminderEnabled = false

        /// Device-local record key: the internal user ID, or `demo` for the DEBUG demo. Never a display name.
        var accountKey: String? {
            if isDemo { return FirstMatchLocalStore.demoAccountKey }
            return authenticationSession?.userID
        }

        /// Home recommends notifications once there is a friend who can send an invitation, until the user
        /// turns them on or declines (notification 6.8, 6.9).
        var notificationPrompt: NotificationPrompt? {
            guard !isDemo, notificationIntro == nil, snapshot?.friends.isEmpty == false else { return nil }
            switch notificationSettings.status {
            case .off: return firstMatchRecord.notificationPromptDeclined ? nil : .recommend
            case .deniedBySystem: return notificationPromptRefused ? .openSystemSettings : nil
            case .on, nil: return nil
            }
        }

        /// The friend shown on the first-friend sheet.
        var presentedFirstFriend: FriendProfile? {
            guard let firstFriend, firstFriend.phase == .presented else { return nil }
            return snapshot?.friends.first { $0.id == firstFriend.friendID }
        }

        /// Something already shown over the main screens. The notification sheet waits for it or gives way to it.
        var isPresentingOverMain: Bool {
            isPresentingUserSheet || firstFriend?.phase == .presented
        }

        /// Everything over the main screens except the two sheets the app opens by itself.
        var isPresentingUserSheet: Bool {
            invitationHints.promptPresented || addFriendPresented || settingsPresented || inboxPresented
                || availabilityEditor != nil || composer != nil || reply != nil || sentInvitation != nil
                || acceptedInvitation != nil
                || systemActionOperationID != nil || alertMessage != nil
                || safety.blockConfirmation != nil || safety.unblockConfirmation != nil || safety.notice != nil
        }

        mutating func operationID(forFriendshipKey key: String) -> UUID {
            if friendshipOperationKey == key, let friendshipOperationID {
                return friendshipOperationID
            }
            let operationID = UUID()
            friendshipOperationKey = key
            friendshipOperationID = operationID
            return operationID
        }

        /// Blocks the screen for a request that cancels a friendship load in flight.
        /// The cancelled load reports nothing back, so its loading state ends here.
        mutating func beginFriendshipOperation() {
            isLoading = true
            isFriendshipLoading = false
        }

        mutating func clearFriendshipOperation() {
            friendshipOperationKey = nil
            friendshipOperationID = nil
        }
    }

    enum Action {
        case task
        case systemActionsForeground
        case systemActionAvailable(UUID)
        case systemActionDismissed
        case systemActionCompleted
        case snapshotLoaded(AppSnapshot)
        case sessionRestored(AuthenticationSession?)
        case sessionRestoreFailed(String)
        case pendingDeletionRestored(AccountDeletionReceipt)
        case deletionAttemptRestored(UUID, AuthenticationSession?)
        case authenticationStateChanged(AuthenticationStateChange)
        case authenticationInvalidated(String)
        case operationFailed(String)
        case dismissAlert

        case appleAuthorizationCompleted(AppleAuthorizationCredential)
        case appleAuthorizationFailed(String?)
        case authenticationSucceeded(AuthenticationSession)
        case profileLoaded(UserProfile?)
        case reloadAvailability
        /// Started by the app when it returns to the foreground: a failure shows no alert.
        case autoReloadAvailability
        case reloadHostings
        case availabilityLoaded([AvailabilitySlot], revision: Int, userID: String)
        case availabilityLoadFailed(String, alerts: Bool, revision: Int, userID: String)
        case profileLoadFailed(String)
#if DEBUG
        case startDemo(DemoSeed)
        case testAccountSignInTapped(TestAccount.ID)
        case demoSnapshotLoaded(AppSnapshot)
        case demoFriendRequestTapped
        case demoAcceptanceTapped(UUID)
#endif
        case profileNameChanged(String)
        case profileIconChosen(ProfileIconChoice)
        case saveProfileTapped
        case profileSaved(AppSnapshot)
        case profileSaveFailed(String)
        case selectTab(State.Tab)
        case logoutTapped
        case logoutCompleted

        case homeTimeline(HomeTimelineFeature.Action)
        case invitationHints(InvitationHintFeature.Action)
        case safety(SafetyFeature.Action)
        case availabilityEditor(PresentationAction<AvailabilityEditorFeature.Action>)
        case removeAvailability(UUID)
        case quickSaveSucceeded(AppSnapshot, slotID: UUID)
        case quickSaveFailed(String)
        case availabilitySubtracted(AppSnapshot)
        case availabilityDeletionBlocked
        case hostingLoadCompleted([Hosting], [Hosting], revision: Int, userID: String)
        case hostingLoadFailed(String, revision: Int, userID: String)
        case showCalendar(Bool)
        case homeAppeared
        case homeRefreshed
        case registerAvailabilityTapped
        case showSettings(Bool)
        case editProfileTapped
        case profileEditor(PresentationAction<ProfileEditorFeature.Action>)
        case showHostingDetail(UUID?)
        case inviteFriendToggled(UUID)
        case inviteTimeSelected(HomeInviteSelection.Time)
        case inviteHintSelected(InvitationHint)
        case inviteTapped
        case inviteCodeShared
        case participationBannerDismissed

        case startInvitation(InvitationStart)
        case composer(PresentationAction<InvitationComposerFeature.Action>)
        case friendsPathChanged([FriendProfile])
        case inviteFriendFromProfile(UUID)
        /// A free time on a friend's profile was tapped (invitation-hints 10.8).
        case inviteFriendAtTime(UUID, TimeIntervalRange)
        case hostingCreated(AppSnapshot, owner: String?)
        case hostingCreationFailed(String, owner: String?)
        case sentInvitationDismissed
        case acceptedInvitationDismissed
        case inboxReplyTapped(UUID)
        case openReply(UUID)
        case reply(PresentationAction<InvitationReplyFeature.Action>)
        case responseFailed(String, owner: String?)
        case respondToInvitation(UUID, HostingInvitation.Status, [TimeIntervalRange])
        case hostingMutationCompleted(UUID, Bool, AppSnapshot, owner: String?)
        case cancelHosting(UUID)

        case showInbox(Bool)
        /// A push notification was opened (notification 7.1, ios-hosting 6.7).
        case notificationOpened(OpenedNotification)
        case notificationSettings(NotificationSettingsFeature.Action)
        case notificationPromptDismissed
        case notificationIntroDue
        /// Swiped away without an answer, so Home may still recommend notifications later (6.11).
        case notificationIntroClosed
        case firstFriendDue
        case firstFriendClosed
        /// A time offered on the first-friend sheet, or nil to choose one on the composer (16.2, 16.3).
        case firstFriendInviteTapped(TimeIntervalRange?)
        case firstFriendRegisterTapped
        case showAddFriend(Bool)
        /// An invite link (`aimano://invite?code=` or the shared https link) was opened.
        case inviteLinkOpened(URL)
        case inviteCodeChanged(String)
        case reloadFriendships
        /// Started by the app on foreground, home and the friends tab: a failure shows no alert.
        case autoReloadFriendships
        case friendshipsLoaded(FriendshipSnapshot, userID: String)
        case friendshipLoadFailed(String, userID: String)
        case rotateInviteCode
        case resolveInviteCode
        /// `code` is the one that was looked up; the input may have changed since.
        case inviteCodeResolved(FriendProfile, code: String, userID: String)
        case sendFriendRequest
        case acceptRequest(UUID)
        case rejectRequest(UUID)
        case cancelRequest(UUID)
        case removeFriend(UUID)
        case friendshipMutationCompleted(FriendshipSnapshot, userID: String)
        case friendshipMutationFailed(String, reload: Bool, userID: String)
        case snapshotMutationCompleted(AppSnapshot)


        case toggleInvitationNotifications
        case toggleResponseNotifications
        case togglePlanNotifications
        case toggleReminder
        case showDeleteConfirmation(Bool)
        case deleteAccountAuthorized(AppleAuthorizationCredential)
        case deletionSubmitted(AccountDeletionReceipt)
        case deletionSubmissionFailed(String)
    }

    @Dependency(\.himatchClient) var liveClient
#if DEBUG
    @Dependency(\.demoScenarioClient) var demoScenarioClient
#endif
    @Dependency(\.firstMatchLocalStore) var firstMatchLocalStore
    @Dependency(\.authenticationClient) var authenticationClient
    @Dependency(\.friendshipClient) var friendshipClient
    @Dependency(\.profileClient) var profileClient
    @Dependency(\.accountDeletionClient) var accountDeletionClient
    @Dependency(\.deletionStatusTokenStore) var deletionStatusTokenStore
    @Dependency(\.date.now) var now
    @Dependency(\.calendar) var calendar
    @Dependency(\.uuid) var uuid
    @Dependency(\.withRandomNumberGenerator) var withRandomNumberGenerator
    @Dependency(\.continuousClock) var clock
    @Dependency(\.systemActionHandoffClient) var systemActionHandoffClient
    @Dependency(\.notificationEffects) var notificationEffects

    var body: some ReducerOf<Self> {
        Scope(state: \.homeTimeline, action: \.homeTimeline) {
            HomeTimelineFeature()
        }
        Scope(state: \.invitationHints, action: \.invitationHints) {
            InvitationHintFeature()
        }
        Scope(state: \.safety, action: \.safety) {
            SafetyFeature()
        }
        Scope(state: \.notificationSettings, action: \.notificationSettings) {
            NotificationSettingsFeature()
        }
        firstMatchCore
            .ifLet(\.$composer, action: \.composer) { InvitationComposerFeature() }
            .ifLet(\.$reply, action: \.reply) { InvitationReplyFeature() }
            .ifLet(\.$profileEditor, action: \.profileEditor) { ProfileEditorFeature() }
        Reduce<State, Action> { state, _ in
            guard state.route == .main else { return .none }
            evaluateFirstMatch(&state)
            closeProfilesOfRemovedFriends(&state)
            let firstFriend = evaluateFirstFriend(&state)
            return .merge(firstFriend, evaluateNotificationIntro(&state))
        }
    }

    private var firstMatchCore: some ReducerOf<Self> {
        Reduce { state, action in
            let client = business(for: state)
            switch action {
            case .notificationSettings(.delegate(.authenticationInvalidated)):
                return .send(.authenticationInvalidated("サインインし直してください。"))
            case .notificationSettings(.toggled(false)):
                // Turning notifications off is a refusal too: Home does not recommend them again (6.9).
                declineNotificationPrompt(&state)
                return .none
            case let .notificationSettings(.completed(.deniedBySystem, owner)):
                guard owner == state.accountKey else { return .none }
                declineNotificationPrompt(&state)
                // The settings sheet shows its own row for this.
                state.notificationPromptRefused = !state.settingsPresented
                return .none
            case .notificationPromptDismissed:
                declineNotificationPrompt(&state)
                state.notificationPromptRefused = false
                state.notificationIntro = nil
                return .none
            case .notificationIntroDue:
                guard state.notificationIntro == .scheduled else { return .none }
                guard state.notificationSettings.status == .off, !state.isPresentingOverMain else {
                    state.notificationIntro = .ready
                    return .none
                }
                loadFirstMatchRecord(&state)
                state.firstMatchRecord.notificationIntroShown = true
                saveFirstMatchRecord(state)
                state.notificationIntro = .presented
                return .none
            case .notificationIntroClosed:
                guard state.notificationIntro == .presented else { return .none }
                state.notificationIntro = nil
                state.notificationPromptRefused = false
                return .none
            case let .invitationHints(.loaded(_, _, revision)):
                // Only hints loaded after the friendship tell whether the new friend's time overlaps.
                if let moment = state.firstFriend, moment.phase == .waitingForHints,
                   revision > moment.hintRevision, revision == state.invitationHints.revision {
                    state.firstFriend?.phase = .ready
                }
                // The hints decide whether their own one-time sheet comes first.
                if state.notificationIntro == .waitingForHints { state.notificationIntro = .ready }
                return .none
            case .firstFriendDue:
                guard state.firstFriend?.phase == .scheduled else { return .none }
                let isBlocked = state.isPresentingUserSheet
                state.firstFriend?.phase = isBlocked ? .ready : .presented
                return .none
            case .firstFriendClosed:
                guard state.firstFriend?.phase == .presented else { return .none }
                state.firstFriend = nil
                return .none
            case let .firstFriendInviteTapped(range):
                guard let id = state.firstFriend?.friendID else { return .none }
                state.firstFriend = nil
                return .run { [clock] send in
                    // Lets this sheet finish closing before the composer opens.
                    try await clock.sleep(for: .milliseconds(450))
                    if let range { await send(.inviteFriendAtTime(id, range)) } else { await send(.inviteFriendFromProfile(id)) }
                }
            case .firstFriendRegisterTapped:
                guard state.firstFriend != nil else { return .none }
                state.firstFriend = nil
                return .run { [clock] send in
                    try await clock.sleep(for: .milliseconds(450))
                    await send(.registerAvailabilityTapped)
                }
            case .safety(.delegate(.authenticationInvalidated)):
                return .send(.authenticationInvalidated("サインインし直してください。"))
            case .safety(.delegate(.relationshipsChanged)):
                // Blocking or unblocking changes friends, requests, invitations and hints (ios-safety-settings 2.6).
                if state.isDemo {
                    return .run { send in await send(.snapshotMutationCompleted(await client.load())) }
                }
                return .merge(.send(.reloadFriendships), .send(.reloadHostings), refreshMatching(state))
            case .notificationSettings, .invitationHints, .safety:
                return .none
            case .systemActionsForeground:
                guard state.route == .main, !state.isDemo, let owner = state.authenticationSession?.userID else { return .none }
                return .merge(
                    .send(.autoReloadFriendships), .send(.autoReloadAvailability), .send(.reloadHostings),
                    .send(.invitationHints(.activate(owner))),
                    .send(.safety(.activate(owner))),
                    // The permission may have changed in the iOS settings.
                    .send(.notificationSettings(.appeared(owner: owner))),
                    .run { _ in await notificationEffects.synchronize(owner) },
                    .run { send in
                        if let id = await systemActionHandoffClient.pendingOperationID() {
                            await send(.systemActionAvailable(id))
                        }
                    }
                )

            case let .systemActionAvailable(id):
                guard state.route == .main, !state.isDemo, state.systemActionOperationID == nil else { return .none }
                state.systemActionOperationID = id
                return .none

            case .systemActionDismissed:
                state.systemActionOperationID = nil
                return .none

            case .systemActionCompleted:
                state.systemActionOperationID = nil
                return .send(.systemActionsForeground)

            case .task:
                state.isLoading = true
                return .merge(
                    .run { send in
                        do {
                            if let pending = try deletionStatusTokenStore.load() {
                                do {
                                    let receipt = try await accountDeletionClient.status(pending)
                                    if receipt.status == .completed {
                                        try deletionStatusTokenStore.remove()
                                        try? deletionStatusTokenStore.removeOperationID()
                                    }
                                    await send(.pendingDeletionRestored(receipt))
                                } catch {
                                    await send(.pendingDeletionRestored(AccountDeletionReceipt(
                                        reference: pending.reference,
                                        status: .actionRequired,
                                        statusToken: pending.statusToken,
                                        message: "削除状況を確認できませんでした。通信環境を確認して再起動してください。"
                                    )))
                                }
                            } else if let operationID = try deletionStatusTokenStore.loadOperationID() {
                                let session = try? await authenticationClient.restoreSession()
                                await send(.deletionAttemptRestored(operationID, session))
                            } else {
                                await send(.sessionRestored(try await authenticationClient.restoreSession()))
                            }
                        } catch {
                            await send(.sessionRestoreFailed(error.localizedDescription))
                        }
                    },
                    .run { send in
                        for await change in authenticationClient.stateChanges() {
                            await send(.authenticationStateChanged(change))
                        }
                    },
                    .run { send in
                        for await opened in notificationEffects.openedNotifications() {
                            await send(.notificationOpened(opened))
                        }
                    }
                    .cancellable(id: CancelID.openedNotifications, cancelInFlight: true)
                )

            case let .pendingDeletionRestored(receipt):
                state.accountDeletionReceipt = receipt
                state.authenticationSession = nil
                state.snapshot = .empty()
                switch receipt.status {
                case .accepted:
                    state.snapshot?.deletionStatus = .accepted(reference: receipt.reference)
                case .processing:
                    state.snapshot?.deletionStatus = .processing(reference: receipt.reference)
                case .completed:
                    state.snapshot?.deletionStatus = .completed
                case .actionRequired:
                    state.snapshot?.deletionStatus = .actionRequired(
                        reference: receipt.reference,
                        message: receipt.message ?? "追加対応が必要です。"
                    )
                }
                state.isLoading = false
                state.route = .deletionAccepted
                return .none

            case let .deletionAttemptRestored(operationID, session):
                state.deletionOperationID = operationID
                state.authenticationSession = session
                state.snapshot = .empty()
                state.deletionRecoveryMessage = session == nil
                    ? "削除要求の結果を確認できません。操作ID \(operationID.uuidString) を控えてサポートへお問い合わせください。"
                    : "前回の削除要求は結果が不明です。Appleで再認証すると同じ操作IDで安全に再送できます。"
                state.isLoading = false
                state.route = .deletionAccepted
                return .none

            case let .snapshotLoaded(snapshot):
                state.snapshot = snapshot
                if state.authenticationSession == nil || state.isDemo {
                    state.profileName = snapshot.profileName
                    state.profileIcon = snapshot.profileIcon
                } else {
                    let profileName = state.profileName
                    let profileIcon = state.profileIcon
                    state.snapshot?.profileName = profileName
                    state.snapshot?.profileIcon = profileIcon
                }
                revalidateSelection(&state)
                return .none

            case let .sessionRestored(session):
                state.authenticationSession = session
                guard let session else {
                    state.route = .onboarding
                    state.isLoading = false
                    return .run { send in await send(.snapshotLoaded(client.load())) }
                }
                return loadProfile(session: session)

            case let .sessionRestoreFailed(message):
                state.route = .onboarding
                state.isLoading = false
                state.alertMessage = message
                return .none

            case let .authenticationStateChanged(change):
                switch change {
                case let .authenticated(session):
                    // The launch effect must resolve a locally stored deletion receipt
                    // before an SDK auth event can restore access to authenticated UI.
                    // A concurrent initial-session event is intentionally ignored here;
                    // sessionRestored performs the same profile load once that check ends.
                    guard state.route != .launching else { return .none }
                    if state.route == .deletionAccepted, state.accountDeletionReceipt != nil {
                        return .none
                    }
                    let previousOwner = state.authenticationSession?.userID
                    let ownerChanged = previousOwner != nil && previousOwner != session.userID
                    if ownerChanged {
                        resetAccountScopedState(&state)
                        state.systemActionOperationID = nil
                        state.snapshot = nil
                    }
                    state.authenticationSession = session
                    guard state.route != .deletionAccepted else { return .none }
                    return .merge(
                        .cancel(id: CancelID.friendship),
                        loadProfile(session: session),
                        .run { _ in
                            if ownerChanged, let previousOwner {
                                await systemActionHandoffClient.invalidate(previousOwner)
                                try? await notificationEffects.disable(previousOwner)
                            }
                        }
                    )
                case .signedOut:
                    guard state.route != .launching else { return .none }
                    let previousOwner = state.authenticationSession?.userID
                    resetAccountScopedState(&state)
                    state.systemActionOperationID = nil
                    state.authenticationSession = nil
                    state.isAvailabilityLoading = false
                    state.isFriendshipLoading = false
                    guard state.route != .deletionAccepted else { return .none }
                    state.snapshot = nil
                    state.route = .onboarding
                    state.isLoading = false
                    return .merge(.cancel(id: CancelID.friendship), .run { _ in
                        if let previousOwner {
                            await systemActionHandoffClient.invalidate(previousOwner)
                            try? await notificationEffects.disable(previousOwner)
                        }
                    })
                }

            case let .authenticationInvalidated(message):
                let previousOwner = state.authenticationSession?.userID
                resetAccountScopedState(&state)
                state.systemActionOperationID = nil
                state.authenticationSession = nil
                state.isAvailabilityLoading = false
                state.isFriendshipLoading = false
                state.snapshot = nil
                state.isDemo = false
                state.isLoading = false
                state.route = .onboarding
                state.alertMessage = message
                return .merge(.cancel(id: CancelID.friendship), .run { _ in
                    if let previousOwner {
                        await systemActionHandoffClient.invalidate(previousOwner)
                        try? await notificationEffects.disable(previousOwner)
                    }
                })

            case let .operationFailed(message):
                state.isLoading = false
                state.alertMessage = message
                return .none

            case .dismissAlert:
                state.alertMessage = nil
                return .none

            case let .appleAuthorizationCompleted(credential):
                state.isLoading = true
                return .run { send in
                    do { await send(.authenticationSucceeded(try await authenticationClient.signInWithApple(credential))) }
                    catch { await send(.operationFailed(error.localizedDescription)) }
                }

#if DEBUG
            case let .testAccountSignInTapped(id):
                guard let account = state.testAccounts.first(where: { $0.id == id }) else { return .none }
                state.isDemo = false
                state.isLoading = true
                return .run { send in
                    do { await send(.authenticationSucceeded(try await authenticationClient.signInWithTestAccount(account))) }
                    catch { await send(.operationFailed(error.localizedDescription)) }
                }
#endif

            case let .appleAuthorizationFailed(message):
                if let message { state.alertMessage = message }
                return .none

            case let .authenticationSucceeded(session):
                state.authenticationSession = session
                state.notificationIntro = .waitingForHints
                return .merge(
                    .cancel(id: CancelID.friendship),
                    loadProfile(session: session)
                )

            case let .profileLoaded(profile):
                state.isLoading = false
                guard let profile else {
                    // The profile can load again while the user is typing, so keep what is already there.
                    if state.profileName.isEmpty {
                        state.profileName = withRandomNumberGenerator { GeneratedNickname.make(using: &$0) }
                    }
                    state.route = .profile
                    return .none
                }
                state.profileName = profile.nickname
                state.profileIcon = profile.icon.key
                if state.snapshot == nil { state.snapshot = .empty() }
                state.snapshot?.profileName = profile.nickname
                state.snapshot?.profileIcon = profile.icon.key
                state.route = .main
                guard !state.isDemo, let owner = state.authenticationSession?.userID else { return .none }
                let opened = state.pendingOpenedNotification
                state.pendingOpenedNotification = nil
                return .merge(.send(.reloadFriendships), .send(.reloadAvailability), .send(.reloadHostings),
                              .send(.invitationHints(.activate(owner))),
                              .send(.safety(.activate(owner))),
                              .send(.notificationSettings(.appeared(owner: owner))),
                              .run { _ in await notificationEffects.synchronize(owner) },
                              opened.map { .send(.notificationOpened($0)) } ?? .none,
                              presentPendingInviteCode(&state))

            case .reloadAvailability:
                return loadAvailability(&state, alertsOnFailure: true)

            case .autoReloadAvailability:
                return loadAvailability(&state, alertsOnFailure: false)

            case .reloadHostings:
                guard !state.isDemo, let session = state.authenticationSession else { return .none }
                let revision = state.hostingRevision
                let userID = session.userID
                return .run { [client] send in
                    do {
                        let hosting = try await client.loadHostings()
                        await send(.hostingLoadCompleted(hosting.hostings, hosting.invitations, revision: revision, userID: userID))
                    } catch {
                        await send(.hostingLoadFailed(error.localizedDescription, revision: revision, userID: userID))
                    }
                }

            case let .availabilityLoaded(availability, revision, userID):
                guard revision == state.availabilityRevision, state.authenticationSession?.userID == userID else { return .none }
                state.isAvailabilityLoading = false
                state.availabilityLoadError = false
                state.hasLoadedAvailability = true
                if state.snapshot == nil { state.snapshot = .empty() }
                state.snapshot?.availability = availability
                revalidateSelection(&state)
                return .none

            case let .availabilityLoadFailed(message, alerts, revision, userID):
                guard revision == state.availabilityRevision, state.authenticationSession?.userID == userID else { return .none }
                state.isAvailabilityLoading = false
                state.availabilityLoadError = true
                if alerts { state.alertMessage = message }
                return .none

            case let .profileLoadFailed(message):
                state.isLoading = false
                state.alertMessage = message
                state.route = .profile
                return .none

#if DEBUG
            case let .startDemo(seed):
                state.isDemo = true
                // Each demo starts fresh, including the device-local guide record.
                firstMatchLocalStore.remove(FirstMatchLocalStore.demoAccountKey)
                resetAccountScopedState(&state)
                state.route = .profile
                state.isLoading = true
                state.profileValidationMessage = nil
                return .run { [demoScenarioClient] send in
                    await send(.demoSnapshotLoaded(await demoScenarioClient.reset(seed)))
                }

            case let .demoSnapshotLoaded(snapshot):
                state.isLoading = false
                state.snapshot = snapshot
                state.profileName = snapshot.profileName
                state.profileIcon = snapshot.profileIcon
                return .none

            case .demoFriendRequestTapped:
                guard state.isDemo else { return .none }
                return .run { [demoScenarioClient] send in
                    await send(.snapshotMutationCompleted(await demoScenarioClient.simulateFriendRequest()))
                }

            case let .demoAcceptanceTapped(hostingID):
                guard state.isDemo else { return .none }
                return .run { [demoScenarioClient] send in
                    await send(.snapshotMutationCompleted(await demoScenarioClient.simulateAcceptance(hostingID)))
                }

#endif

            case let .profileNameChanged(value):
                // The reason belongs to the rejected name, so it goes away once the name is edited.
                if value != state.profileName { state.profileValidationMessage = nil }
                state.profileName = value
                return .none

            case let .profileIconChosen(choice):
                switch choice {
                case let .icon(icon):
                    state.profileIcon = icon.key
                    state.newProfileImage = nil
                case let .newImage(jpeg):
                    state.newProfileImage = jpeg
                }
                return .none

            case .saveProfileTapped:
                let normalized: String
                do {
                    normalized = try ProfilePolicy.validatedNickname(state.profileName)
                    state.profileValidationMessage = nil
                } catch {
                    state.profileValidationMessage = error.localizedDescription
                    return .none
                }
                state.isLoading = true
                let choice = state.profileIconChoice
                if state.isDemo {
                    // The demo has no server to keep a photo, so its form offers templates only.
                    let iconKey = state.profileIcon
                    return .run { send in
                        do { await send(.profileSaved(try await client.saveProfile(normalized, iconKey))) }
                        catch { await send(.operationFailed(error.localizedDescription)) }
                    }
                }
                guard let session = state.authenticationSession else {
                    state.isLoading = false
                    state.alertMessage = "セッションを確認できません。Appleでサインインし直してください。"
                    state.route = .onboarding
                    return .none
                }
                let currentSnapshot = state.snapshot ?? .empty()
                return .run { send in
                    do {
                        let profile = try await profileClient.put(normalized, choice, session.accessToken)
                        var snapshot = currentSnapshot
                        snapshot.profileName = profile.nickname
                        snapshot.profileIcon = profile.icon.key
                        await send(.profileSaved(snapshot))
                    } catch {
                        if let message = authenticationRejectionMessage(error) {
                            try? await authenticationClient.signOut()
                            await send(.authenticationInvalidated(message))
                        } else if case let BackendClientError.response(status, message) = error, status == 400 {
                            await send(.profileSaveFailed(message ?? "プロフィールを保存できませんでした。"))
                        } else {
                            await send(.profileLoadFailed(error.localizedDescription))
                        }
                    }
                }

            case let .profileSaved(snapshot):
                state.snapshot = snapshot
                state.profileName = snapshot.profileName
                state.profileIcon = snapshot.profileIcon
                state.newProfileImage = nil
                state.profileValidationMessage = nil
                state.isLoading = false
                state.route = .main
                if state.isDemo {
                    // The demo owner is routed to the prototype scenario by composition.
                    return .merge(
                        .send(.invitationHints(.activate(FirstMatchLocalStore.demoAccountKey))),
                        .send(.safety(.activate(FirstMatchLocalStore.demoAccountKey)))
                    )
                }
                guard let owner = state.authenticationSession?.userID else { return .none }
                state.notificationIntro = .waitingForHints
                // Home offers registering free time once a friend is connected, so a new account needs these too (4.10).
                return .merge(.send(.reloadFriendships), .send(.reloadAvailability),
                              .send(.invitationHints(.activate(owner))),
                              .send(.notificationSettings(.appeared(owner: owner))),
                              presentPendingInviteCode(&state))

            case let .profileSaveFailed(message):
                state.isLoading = false
                state.profileValidationMessage = message
                state.route = .profile
                return .none

            case let .selectTab(tab):
                // A detail belongs to the tab that pushed it.
                let changed = tab != state.selectedTab
                if changed {
                    state.hostingDetailID = nil
                }
                state.selectedTab = tab
                return changed && tab == .friends ? .merge(.send(.autoReloadFriendships), refreshMatching(state)) : .none

            case .logoutTapped:
                if state.isDemo {
                    return .send(.logoutCompleted)
                }
                state.beginFriendshipOperation()
                return .merge(
                    .cancel(id: CancelID.friendship),
                    .run { [owner = state.authenticationSession?.userID] send in
                        do {
                            if let owner { await systemActionHandoffClient.invalidate(owner) }
                            var deviceDisableFailed = false
                            if let owner {
                                do { try await notificationEffects.disable(owner) }
                                catch { deviceDisableFailed = true }
                            }
                            try await authenticationClient.signOut()
                            await send(.logoutCompleted)
                            if deviceDisableFailed { await send(.operationFailed("ログアウトしました。端末の通知停止は確認できませんでした。この端末に、相手の名前と遊ぶ内容が出る通知が届くことがあります。")) }
                        } catch {
                            await send(.operationFailed(error.localizedDescription))
                        }
                    }
                )

            case .logoutCompleted:
#if DEBUG
                let testAccounts = state.testAccounts
                state = State()
                state.testAccounts = testAccounts
#else
                state = State()
#endif
                state.route = .onboarding
                state.isLoading = false
                return .cancel(id: CancelID.friendship)

            case let .homeTimeline(.delegate(.startAvailability(anchor))):
                guard var editor = AvailabilityEditorFeature.State(
                    anchor: anchor,
                    now: now,
                    calendar: calendar,
                    existing: state.snapshot?.availability ?? [],
                    slotID: uuid()
                ) else {
                    state.alertMessage = "この時間からは登録できません。今後14日以内の時間を選んでください。"
                    return .none
                }
                editor.usesDemoScenario = state.isDemo
                state.availabilityEditor = editor
                return .none

            case let .homeTimeline(.delegate(.removeAvailability(id))):
                return .send(.removeAvailability(id))

            case let .homeTimeline(.delegate(.startHosting(range))):
                return .send(.startInvitation(.range(range)))

            case let .homeTimeline(.delegate(.subtractAvailability(range, operationID))):
                let interval = TimeIntervalRange(start: range.start, end: range.end)
                if hasActiveHosting(overlapping: interval, in: state.snapshot?.hostings ?? []) {
                    state.alertMessage = "お誘い中の時間は削除できません。ホームでお誘いを取り消してから、もう一度削除してください。"
                    return .send(.showInbox(true))
                }
                state.homeTimeline.selection?.isSaving = true
                return .run { send in
                    do { await send(.availabilitySubtracted(try await client.subtractAvailability(interval, operationID))) }
                    catch let error as BackendClientError {
                        if case .response(409, _) = error { await send(.availabilityDeletionBlocked) }
                        else { await send(.quickSaveFailed(error.localizedDescription)) }
                    } catch { await send(.quickSaveFailed(error.localizedDescription)) }
                }

            case let .homeTimeline(.delegate(.quickSave(range, operationID))):
                guard let selection = state.homeTimeline.selection,
                      selection.range == range,
                      !selection.isSaving
                else { return .none }
                // Re-validate right before saving: the clock or the own slots may have changed.
                if let issue = availabilityIssue(range, existing: state.snapshot?.availability ?? []) {
                    state.homeTimeline.selection?.issue = issue
                    return .none
                }
                let slotID = operationID
                let overlapping = InvitationComposerFeature.State.connectedAvailability(range, existing: state.snapshot?.availability ?? [])
                if let first = overlapping.first,
                   overlapping.contains(where: { $0.category != first.category || $0.visibility != first.visibility }) {
                    state.availabilityEditor = AvailabilityEditorFeature.State(
                        range: range, now: now, calendar: calendar,
                        existing: state.snapshot?.availability ?? [], slotID: uuid()
                    )
                    let isDemo = state.isDemo
                    state.availabilityEditor?.usesDemoScenario = isDemo
                    return .none
                }
                let slot = AvailabilitySlot(
                    id: slotID,
                    interval: TimeIntervalRange(id: slotID, start: range.start, end: range.end),
                    category: overlapping.first?.category,
                    visibility: overlapping.first?.visibility ?? .privateUntilAccepted
                )
                state.homeTimeline.selection?.isSaving = true
                state.homeTimeline.selection?.saveError = nil
                return .run { send in
                    do {
                        await send(.quickSaveSucceeded(try await client.addAvailability(slot), slotID: slotID))
                    } catch let error as AvailabilityValidationError {
                        await send(.quickSaveFailed(error.message))
                    } catch {
                        await send(.quickSaveFailed(error.localizedDescription))
                    }
                }

            case let .homeTimeline(.delegate(.adjustSelection(range))):
                state.availabilityEditor = AvailabilityEditorFeature.State(
                    range: range,
                    now: now,
                    calendar: calendar,
                    existing: state.snapshot?.availability ?? [],
                    slotID: uuid()
                )
                let isDemo = state.isDemo
                state.availabilityEditor?.usesDemoScenario = isDemo
                return .none

            case .homeTimeline(.delegate):
                return .none

            case .homeTimeline:
                revalidateSelection(&state)
                return .none

            case let .quickSaveSucceeded(snapshot, slotID):
                state.availabilityRevision += 1
                state.isAvailabilityLoading = false
                let savedRange = state.homeTimeline.selection?.range
                applyBusinessSnapshot(snapshot, to: &state)
                state.homeTimeline.endSelection()
                let actualSlotID = snapshot.availability.first(where: {
                    guard let savedRange else { return false }
                    return $0.interval.start <= savedRange.start && $0.interval.end >= savedRange.end
                })?.id ?? slotID
                state.homeTimeline.lastSavedItem = .availability(actualSlotID)
                state.homeTimeline.quickSaveSuccessCount += 1
                return refreshMatching(state)

            case let .quickSaveFailed(message):
                state.homeTimeline.selection?.isSaving = false
                state.homeTimeline.selection?.saveError = message
                return .none

            case let .availabilitySubtracted(snapshot):
                state.availabilityRevision += 1
                applyBusinessSnapshot(snapshot, to: &state)
                state.homeTimeline.endSelection()
                return refreshMatching(state)

            case .availabilityDeletionBlocked:
                state.isLoading = false
                state.homeTimeline.selection?.isSaving = false
                state.alertMessage = "お誘い中の時間は削除できません。ホームでお誘いを取り消してから、もう一度削除してください。"
                return .send(.showInbox(true))

            case let .availabilityEditor(.presented(.delegate(.saved(snapshot)))):
                state.availabilityRevision += 1
                state.isAvailabilityLoading = false
                let savedStart = state.availabilityEditor?.start
                applyBusinessSnapshot(snapshot, to: &state)
                state.availabilityEditor = nil
                state.homeTimeline.endSelection()
                if let savedStart {
                    state.homeTimeline.focus(on: savedStart, item: nil, now: now, calendar: calendar)
                }
                return refreshMatching(state)

            case let .availabilityEditor(.presented(.delegate(.showExistingSlot(id)))):
                state.availabilityEditor = nil
                if let slot = state.snapshot?.availability.first(where: { $0.id == id }) {
                    state.homeTimeline.focus(
                        on: slot.interval.start,
                        item: .availability(id),
                        now: now,
                        calendar: calendar
                    )
                }
                return .none

            case .availabilityEditor:
                return .none

            case let .showCalendar(presented):
                state.calendarPresented = presented
                return .none

            case .homeAppeared:
                loadFirstMatchRecord(&state)
                let hints: Effect<Action> = state.invitationHints.ownerID != nil ? .send(.invitationHints(.refresh)) : .none
                return state.isDemo || state.authenticationSession == nil ? hints : .merge(.send(.autoReloadFriendships), .send(.reloadHostings), hints)

            case .homeRefreshed:
                if state.isDemo {
                    return .merge(
                        .run { [client] send in await send(.snapshotMutationCompleted(client.load())) },
                        refreshMatching(state)
                    )
                }
                guard state.authenticationSession != nil else { return .none }
                return .merge(.send(.reloadFriendships), .send(.reloadAvailability), .send(.reloadHostings), refreshMatching(state))

            case .registerAvailabilityTapped:
                // Opens the editor sheet from the next quarter hour; works from any tab (3.4, 13.3).
                return .send(.homeTimeline(.newAvailabilityTapped))

            case let .showSettings(presented):
                state.settingsPresented = presented
                if !presented { state.profileEditor = nil }
                return .none

            case .editProfileTapped:
                guard let snapshot = state.snapshot, let owner = state.accountKey else { return .none }
                state.profileEditor = ProfileEditorFeature.State(
                    owner: owner, isDemo: state.isDemo, nickname: snapshot.profileName, iconKey: snapshot.profileIcon
                )
                return .none

            case let .profileEditor(.presented(.delegate(.saved(nickname, iconKey)))):
                state.profileName = nickname
                state.profileIcon = iconKey
                state.snapshot?.profileName = nickname
                state.snapshot?.profileIcon = iconKey
                state.profileEditor = nil
                return .none

            case let .profileEditor(.presented(.delegate(.authenticationRejected(message)))):
                return .run { send in
                    try? await authenticationClient.signOut()
                    await send(.authenticationInvalidated(message))
                }

            case .profileEditor:
                return .none

            case let .showHostingDetail(id):
                state.hostingDetailID = id
                return .none

            case let .inviteFriendToggled(id):
                state.homeInvite.toggle(id)
                return .none

            case let .inviteHintSelected(hint):
                guard let snapshot = state.snapshot,
                      let candidate = InvitationHintPolicy.timeCandidates(
                        state.invitationHints.snapshot, selectedFriendIDs: [hint.friendID], now: now, calendar: calendar
                      ).first,
                      snapshot.friends.contains(where: { $0.id == hint.friendID }) else { return .none }
                state.homeInvite.selectHint(friendID: hint.friendID, candidate: candidate)
                return .none

            case let .inviteTimeSelected(time):
                guard !state.homeInvite.friendIDs.isEmpty else { return .none }
                state.homeInvite.time = time
                return .none

            case .inviteTapped:
                guard let start = state.homeInvite.invitationStart else { return .none }
                return .send(.startInvitation(start))

            case .inviteCodeShared:
                state.firstMatchRecord.inviteCodeShared = true
                saveFirstMatchRecord(state)
                return .none

            case .participationBannerDismissed:
                state.participationBanner = nil
                return .none

            case let .removeAvailability(id):
                // What the person sees may be a piece of the registered slot, cut by a 参加OK. Delete only that piece.
                let shown = state.snapshot?.freeAvailability.first { $0.id == id }
                let isPiece = shown.map { piece in
                    !(state.snapshot?.availability.contains {
                        $0.id == id && $0.interval.start == piece.interval.start && $0.interval.end == piece.interval.end
                    } ?? false)
                } ?? false
                if let slot = shown ?? state.snapshot?.availability.first(where: { $0.id == id }),
                   hasActiveHosting(overlapping: slot.interval, in: state.snapshot?.hostings ?? []) {
                    state.alertMessage = "お誘い中の時間は削除できません。ホームでお誘いを取り消してから、もう一度削除してください。"
                    return .send(.showInbox(true))
                }
                state.isLoading = true
                let pieceRemoval = isPiece ? shown.map { (interval: $0.interval, operationID: uuid()) } : nil
                return .run { send in
                    do {
                        if let pieceRemoval {
                            await send(.snapshotMutationCompleted(
                                try await client.subtractAvailability(pieceRemoval.interval, pieceRemoval.operationID)
                            ))
                        } else {
                            await send(.snapshotMutationCompleted(try await client.removeAvailability(id)))
                        }
                    } catch let error as BackendClientError {
                        if case .response(409, _) = error { await send(.availabilityDeletionBlocked) }
                        else { await send(.operationFailed(error.localizedDescription)) }
                    } catch {
                        await send(.operationFailed(error.localizedDescription))
                    }
                }

            case let .startInvitation(start):
                guard let snapshot = state.snapshot else { return .none }
                if snapshot.friends.isEmpty { return .send(.showAddFriend(true)) }
                loadFirstMatchRecord(&state)
                var candidates = HomeDashboard.inviteCandidates(
                    snapshot, hints: state.invitationHints.snapshot, selectedFriendIDs: start.homeFriendIDs,
                    now: now, calendar: calendar
                )
                // A time tapped on a friend's profile may be later than the one offered by default.
                if case let .home(_, .candidate(chosen)) = start, case .friendAvailability = chosen.kind,
                   !candidates.contains(where: { $0.id == chosen.id }) {
                    candidates.insert(chosen, at: 0)
                }
                state.composer = InvitationComposerFeature.State(
                    start: start,
                    friends: snapshot.friends,
                    availability: snapshot.availability,
                    candidates: candidates,
                    lastMeeting: state.firstMatchRecord.lastMeeting,
                    now: now,
                    operationID: uuid()
                )
                // The sheet lives on MainTabView, so the current tab stays as it is (4.9).
                return start.opensCustomTime ? .send(.composer(.presented(.customTimeSelected))) : .none

            case let .friendsPathChanged(path):
                state.friendsPath = path
                return .none

            case let .inviteFriendFromProfile(id):
                return .send(.startInvitation(.friend(id)))

            case let .inviteFriendAtTime(id, range):
                guard let friend = state.snapshot?.friends.first(where: { $0.id == id }),
                      let candidate = InvitationHintPolicy.candidate(friend: friend, range: range, now: now, calendar: calendar)
                else { return .none }
                return .send(.startInvitation(.home(friendIDs: [id], time: .candidate(candidate))))

            case let .composer(.presented(.delegate(.submit(draft)))):
                return .run { [owner = state.accountKey] send in
                    do { await send(.hostingCreated(try await client.createHosting(draft), owner: owner)) }
                    catch { await send(.hostingCreationFailed(error.localizedDescription, owner: owner)) }
                }

            case .composer(.presented(.delegate(.close))):
                guard state.composer?.isSubmitting != true else { return .none }
                state.composer = nil
                return .none

            case .composer:
                return .none

            case let .hostingCreated(snapshot, owner):
                // A result that arrives after an account switch belongs to the previous account.
                guard owner == state.accountKey else { return .none }
                state.hostingRevision += 1
                applyBusinessSnapshot(snapshot, to: &state)
                if let created = snapshot.hostings.first {
                    state.snapshot?.hostings.removeAll { $0.id == created.id }
                    state.snapshot?.hostings.append(created)
                    state.sentInvitation = created
                }
                if let composer = state.composer, let mode = composer.mode {
                    state.firstMatchRecord.lastMeeting = LastMeeting(mode: mode, area: mode == .offline ? composer.area : nil)
                    saveFirstMatchRecord(state)
                }
                state.composer = nil
                state.homeInvite = HomeInviteSelection()
                state.homeTimeline.endSelection()
                state.calendarPresented = false
                return refreshMatching(state)

            case let .hostingCreationFailed(message, owner):
                guard owner == state.accountKey else { return .none }
                guard state.composer != nil else {
                    state.alertMessage = "お誘いを送れませんでした。\n\(message)"
                    return .none
                }
                return .send(.composer(.presented(.submissionFailed("お誘いを送れませんでした。入力内容はそのままです。\n\(message)"))))

            case .sentInvitationDismissed:
                state.sentInvitation = nil
                return .none

            case .acceptedInvitationDismissed:
                state.acceptedInvitation = nil
                return .none

            case let .inboxReplyTapped(id):
                // Close お知らせ first; the reply sheet is presented from Home.
                state.inboxPresented = false
                return .run { [clock] send in
                    try await clock.sleep(for: .milliseconds(450))
                    await send(.openReply(id))
                }

            case let .openReply(id):
                guard let invitation = state.snapshot?.invitations.first(where: { $0.id == id }) else { return .none }
                state.reply = InvitationReplyFeature.State(invitation: invitation, now: now)
                return .none

            case let .reply(.presented(.delegate(.respond(status, intervals)))):
                guard let id = state.reply?.id else { return .none }
                return .send(.respondToInvitation(id, status, intervals))

            case .reply(.presented(.delegate(.close))):
                state.reply = nil
                return .none

            case let .reply(.presented(.delegate(.report(reason)))):
                // The reply sheet closes so the result can be shown on the main screens.
                guard let invitation = state.reply?.invitation, let host = invitation.host else { return .none }
                state.reply = nil
                let target = ReportTarget(userID: host.id, name: host.displayName, hostingID: invitation.id)
                return .send(.safety(.reportTapped(target, reason, .main)))

            case .reply:
                return .none

            case let .responseFailed(message, owner):
                guard owner == state.accountKey else { return .none }
                state.isLoading = false
                guard state.reply != nil else {
                    state.alertMessage = message
                    return .none
                }
                return .send(.reply(.presented(.submissionFailed("返事を送れませんでした。選んだ時間はそのままです。\n\(message)"))))

            case let .respondToInvitation(id, status, intervals):
                guard let invitation = state.snapshot?.invitations.first(where: { $0.id == id }),
                      let version = invitation.myInvitation?.version else { return .none }
                let responseKey = "\(id.uuidString)|\(version)|\(status.rawValue)|" + intervals.map { "\($0.start.timeIntervalSince1970):\($0.end.timeIntervalSince1970)" }.joined(separator: ",")
                let operationID = state.hostingResponseOperationIDs[responseKey] ?? uuid()
                state.hostingResponseOperationIDs[responseKey] = operationID
                state.isLoading = true
                return .run { [owner = state.accountKey] send in
                    do { await send(.hostingMutationCompleted(id, true, try await client.respondInvitation(id, status, intervals, operationID, version), owner: owner)) }
                    catch { await send(.responseFailed(error.localizedDescription, owner: owner)) }
                }

            case let .cancelHosting(id):
                guard let hosting = state.snapshot?.hostings.first(where: { $0.id == id }) else { return .none }
                let cancelKey = "\(id.uuidString)|\(hosting.version)"
                let operationID = state.hostingCancelOperationIDs[cancelKey] ?? uuid()
                state.hostingCancelOperationIDs[cancelKey] = operationID
                state.isLoading = true
                return .run { [owner = state.accountKey] send in
                    do { await send(.hostingMutationCompleted(id, false, try await client.cancelHosting(id, operationID, hosting.version), owner: owner)) }
                    catch { await send(.operationFailed(error.localizedDescription)) }
                }

            case let .hostingMutationCompleted(id, isResponse, snapshot, owner):
                guard owner == state.accountKey else { return .none }
                state.isLoading = false
                state.hostingRevision += 1
                if state.isDemo {
                    // The prototype returns the whole projection rather than the single updated item.
                    state.snapshot = snapshot
                } else if let updated = snapshot.hostings.first ?? snapshot.invitations.first {
                    if updated.isHostedByMe {
                        state.snapshot?.hostings.removeAll { $0.id == id }
                        state.snapshot?.hostings.append(updated)
                    } else {
                        state.snapshot?.invitations.removeAll { $0.id == id }
                        state.snapshot?.invitations.append(updated)
                    }
                }
                if isResponse {
                    state.hostingResponseOperationIDs = state.hostingResponseOperationIDs.filter { !$0.key.hasPrefix("\(id.uuidString)|") }
                } else {
                    state.hostingCancelOperationIDs = state.hostingCancelOperationIDs.filter { !$0.key.hasPrefix("\(id.uuidString)|") }
                }
                if isResponse {
                    state.reply = nil
                    let answered = state.snapshot?.invitations.first { $0.id == id }
                    state.acceptedInvitation = answered?.myInvitation?.status == .accepted ? answered : nil
                }
                if !isResponse, state.hostingDetailID == id { state.hostingDetailID = nil }
                return refreshMatching(state)

            case let .notificationOpened(opened):
                guard !state.isDemo else { return .none }
                guard state.route == .main, let session = state.authenticationSession else {
                    // Kept until sign-in finishes; a different account still never opens it.
                    if state.route == .launching || state.authenticationSession != nil {
                        state.pendingOpenedNotification = opened
                    }
                    return .none
                }
                // A notification addressed to another account on this device opens nothing (7.2).
                guard opened.isAddressed(to: session.userID),
                      let destination = NotificationRouting.destination(for: opened.kind) else { return .none }
                switch destination {
                case .inbox:
                    // Refresh first; お知らせ then shows only what is still actionable, so cancelled or
                    // expired invitations never offer a reply (ios-hosting 6.2, 6.7).
                    return .concatenate(.send(.systemActionsForeground), .send(.showInbox(true)))
                }

            case let .showInbox(presented):
                state.inboxPresented = presented
                if presented, let hostings = state.snapshot?.hostings {
                    // Opening お知らせ marks the current 参加OK as seen (8.1).
                    state.firstMatchRecord.seenParticipationKeys = ParticipationNoticeDetector.activeKeys(hostings: hostings)
                    saveFirstMatchRecord(state)
                }
                guard presented, !state.isDemo, let session = state.authenticationSession else { return .none }
                let revision = state.hostingRevision
                let userID = session.userID
                return .merge(refreshMatching(state), .run { [client] send in
                    do {
                        let hosting = try await client.loadHostings()
                        await send(.hostingLoadCompleted(hosting.hostings, hosting.invitations, revision: revision, userID: userID))
                    } catch { await send(.hostingLoadFailed(error.localizedDescription, revision: revision, userID: userID)) }
                })

            case let .hostingLoadCompleted(hostings, invitations, revision, userID):
                guard revision == state.hostingRevision, state.authenticationSession?.userID == userID else { return .none }
                state.snapshot?.hostings = hostings
                state.snapshot?.invitations = invitations
                state.hostingLoadError = false
                return .none

            case let .hostingLoadFailed(_, revision, userID):
                guard revision == state.hostingRevision, state.authenticationSession?.userID == userID else { return .none }
                state.hostingLoadError = true
                return .none

            case let .showAddFriend(presented):
                state.addFriendPresented = presented
                if !presented {
                    state.friendCandidate = nil
                    state.inviteCodeInput = ""
                    state.inviteCodeError = nil
                }
                return .none

            case let .inviteLinkOpened(url):
                guard let code = InviteLink.code(from: url) else { return .none }
                state.pendingInviteCode = code
                return presentPendingInviteCode(&state)

            case let .inviteCodeChanged(value):
                state.inviteCodeInput = value
                state.inviteCodeError = nil
                state.friendCandidate = nil
                return .none

            case .reloadFriendships:
                state.isFriendshipLoadQuiet = false
                return loadFriendships(&state)

            case .autoReloadFriendships:
                // A load cancels the friendship request in flight, so never interrupt what the user is sending.
                guard state.route == .main, !state.isLoading else { return .none }
                // Replacing a load the user asked for keeps its alert.
                state.isFriendshipLoadQuiet = !state.isFriendshipLoading || state.isFriendshipLoadQuiet
                return loadFriendships(&state)

            case let .friendshipsLoaded(friendship, userID):
                guard state.authenticationSession?.userID == userID else { return .none }
                if state.snapshot == nil { state.snapshot = .empty() }
                state.snapshot?.apply(friendship)
                state.hasLoadedFriendships = true
                state.isFriendshipLoading = false
                state.friendshipLoadError = false
                return .none

            case let .friendshipLoadFailed(message, userID):
                guard state.authenticationSession?.userID == userID else { return .none }
                state.isFriendshipLoading = false
                state.friendshipLoadError = true
                if !state.isFriendshipLoadQuiet { state.alertMessage = message }
                return .none

            case .rotateInviteCode:
                guard !state.isDemo, let session = state.authenticationSession else { return .none }
                state.beginFriendshipOperation()
                return .run { send in
                    do {
                        await send(.friendshipMutationCompleted(
                            try await friendshipClient.rotateCode(session.accessToken),
                            userID: session.userID
                        ))
                    } catch {
                        if let message = authenticationRejectionMessage(error) {
                            try? await authenticationClient.signOut()
                            await send(.authenticationInvalidated(message))
                        } else {
                            await send(.friendshipMutationFailed(
                                error.localizedDescription,
                                reload: false,
                                userID: session.userID
                            ))
                        }
                    }
                }
                .cancellable(id: CancelID.friendship, cancelInFlight: true)

            case .resolveInviteCode:
                guard let session = state.authenticationSession, !state.isDemo else {
                    state.alertMessage = "DEBUGデモでは共有済みの友達データを利用してください。"
                    return .none
                }
                guard let code = InviteCodePolicy.normalized(state.inviteCodeInput) else {
                    state.inviteCodeError = Self.inviteCodeFormatMessage
                    return .none
                }
                state.inviteCodeError = nil
                state.beginFriendshipOperation()
                return .run { send in
                    do {
                        await send(.inviteCodeResolved(
                            try await friendshipClient.resolveCode(code, session.accessToken),
                            code: code,
                            userID: session.userID
                        ))
                    } catch {
                        if let message = authenticationRejectionMessage(error) {
                            try? await authenticationClient.signOut()
                            await send(.authenticationInvalidated(message))
                        } else {
                            await send(.friendshipMutationFailed(
                                error.localizedDescription,
                                reload: false,
                                userID: session.userID
                            ))
                        }
                    }
                }
                .cancellable(id: CancelID.friendship, cancelInFlight: true)

            case let .inviteCodeResolved(friend, code, userID):
                guard state.authenticationSession?.userID == userID else { return .none }
                state.isLoading = false
                // The request is sent to the code in the input, so a late answer for another code
                // must not become the confirmed friend (ios-friendship 2.2).
                guard state.addFriendPresented, InviteCodePolicy.normalized(state.inviteCodeInput) == code
                else { return .none }
                state.friendCandidate = friend
                return .none

            case .sendFriendRequest:
                guard state.friendCandidate != nil,
                      let session = state.authenticationSession,
                      !state.isDemo,
                      let code = InviteCodePolicy.normalized(state.inviteCodeInput)
                else { return .none }
                let operationID = state.operationID(forFriendshipKey: "send:\(code)")
                state.beginFriendshipOperation()
                return .run { send in
                    do {
                        await send(.friendshipMutationCompleted(
                            try await friendshipClient.sendRequest(code, operationID, session.accessToken),
                            userID: session.userID
                        ))
                    } catch let error as BackendClientError {
                        if let message = authenticationRejectionMessage(error) {
                            try? await authenticationClient.signOut()
                            await send(.authenticationInvalidated(message))
                        } else {
                            await send(.friendshipMutationFailed(
                                error.localizedDescription,
                                reload: isFriendshipConflict(error),
                                userID: session.userID
                            ))
                        }
                    } catch {
                        await send(.friendshipMutationFailed(
                            error.localizedDescription,
                            reload: false,
                            userID: session.userID
                        ))
                    }
                }
                .cancellable(id: CancelID.friendship, cancelInFlight: true)

            case let .acceptRequest(id):
                if state.isDemo {
                    return .run { send in await send(.snapshotMutationCompleted(client.acceptRequest(id))) }
                }
                guard let request = state.snapshot?.requests.first(where: { $0.id == id }),
                      let session = state.authenticationSession
                else { return .none }
                state.beginFriendshipOperation()
                let operationID = state.operationID(
                    forFriendshipKey: "accept:\(request.id.uuidString):\(request.version)"
                )
                return friendshipTransitionEffect(
                    request,
                    .accept,
                    operationID,
                    session.accessToken,
                    session.userID
                )

            case let .rejectRequest(id):
                guard let request = state.snapshot?.requests.first(where: { $0.id == id }),
                      let session = state.authenticationSession,
                      !state.isDemo
                else { return .none }
                state.beginFriendshipOperation()
                let operationID = state.operationID(
                    forFriendshipKey: "reject:\(request.id.uuidString):\(request.version)"
                )
                return friendshipTransitionEffect(
                    request,
                    .reject,
                    operationID,
                    session.accessToken,
                    session.userID
                )

            case let .cancelRequest(id):
                guard let request = state.snapshot?.requests.first(where: { $0.id == id }),
                      let session = state.authenticationSession,
                      !state.isDemo
                else { return .none }
                state.beginFriendshipOperation()
                let operationID = state.operationID(
                    forFriendshipKey: "cancel:\(request.id.uuidString):\(request.version)"
                )
                return friendshipTransitionEffect(
                    request,
                    .cancel,
                    operationID,
                    session.accessToken,
                    session.userID
                )

            case let .removeFriend(id):
                if state.isDemo {
                    return .run { send in await send(.snapshotMutationCompleted(client.removeFriend(id))) }
                }
                guard let friend = state.snapshot?.friends.first(where: { $0.id == id }),
                      let version = friend.relationshipVersion,
                      let session = state.authenticationSession
                else { return .none }
                let operationID = state.operationID(
                    forFriendshipKey: "remove:\(id.uuidString):\(version)"
                )
                state.beginFriendshipOperation()
                return .run { send in
                    do {
                        await send(.friendshipMutationCompleted(
                            try await friendshipClient.removeFriend(id, version, operationID, session.accessToken),
                            userID: session.userID
                        ))
                    } catch let error as BackendClientError {
                        if let message = authenticationRejectionMessage(error) {
                            try? await authenticationClient.signOut()
                            await send(.authenticationInvalidated(message))
                        } else {
                            await send(.friendshipMutationFailed(
                                error.localizedDescription,
                                reload: isFriendshipConflict(error),
                                userID: session.userID
                            ))
                        }
                    } catch {
                        await send(.friendshipMutationFailed(
                            error.localizedDescription,
                            reload: false,
                            userID: session.userID
                        ))
                    }
                }
                .cancellable(id: CancelID.friendship, cancelInFlight: true)

            case let .friendshipMutationCompleted(friendship, userID):
                guard state.authenticationSession?.userID == userID else { return .none }
                if state.snapshot == nil { state.snapshot = .empty() }
                state.snapshot?.apply(friendship)
                state.hasLoadedFriendships = true
                state.friendCandidate = nil
                state.inviteCodeInput = ""
                state.inviteCodeError = nil
                state.addFriendPresented = false
                state.isLoading = false
                state.clearFriendshipOperation()
                return refreshMatching(state)

            case let .friendshipMutationFailed(message, reload, userID):
                guard state.authenticationSession?.userID == userID else { return .none }
                state.isLoading = false
                if state.addFriendPresented {
                    state.inviteCodeError = message
                } else {
                    state.alertMessage = message
                }
                if reload { state.clearFriendshipOperation() }
                return reload ? .send(.reloadFriendships) : .none

            case let .snapshotMutationCompleted(snapshot):
                state.availabilityRevision += 1
                state.isAvailabilityLoading = false
                applyBusinessSnapshot(snapshot, to: &state)
                state.isLoading = false
                revalidateSelection(&state)
                return refreshMatching(state)

            case .toggleInvitationNotifications:
                state.invitationNotifications.toggle()
                return .none
            case .toggleResponseNotifications:
                state.responseNotifications.toggle()
                return .none
            case .togglePlanNotifications:
                state.planNotifications.toggle()
                return .none
            case .toggleReminder:
                state.reminderEnabled.toggle()
                return .none

            case let .showDeleteConfirmation(presented):
                state.deleteConfirmationPresented = presented
                return .none

            case let .deleteAccountAuthorized(credential):
                guard let session = state.authenticationSession else {
                    state.deleteConfirmationPresented = false
                    state.alertMessage = "セッションを確認できません。Appleでサインインし直してください。"
                    return .none
                }
                state.isLoading = true
                let operationID = state.deletionOperationID ?? UUID()
                state.deletionOperationID = operationID
                do {
                    try deletionStatusTokenStore.saveOperationID(operationID)
                } catch {
                    state.isLoading = false
                    state.alertMessage = "削除要求を安全に記録できませんでした。端末の状態を確認して再試行してください。"
                    return .none
                }
                let authorization = AccountDeletionAuthorization(
                    appleAuthorizationCode: credential.authorizationCode,
                    operationID: operationID,
                    accessToken: session.accessToken
                )
                return .run { send in
                    do {
                        var receipt = try await accountDeletionClient.submit(authorization)
                        var pendingReceiptSaved = false
                        if receipt.status == .actionRequired {
                            do {
                                try deletionStatusTokenStore.save(PendingAccountDeletion(
                                    reference: receipt.reference,
                                    statusToken: receipt.statusToken
                                ))
                                pendingReceiptSaved = true
                            } catch {
                                receipt = AccountDeletionReceipt(
                                    reference: receipt.reference,
                                    status: receipt.status,
                                    statusToken: receipt.statusToken,
                                    message: [
                                        receipt.message,
                                        "削除状況を端末へ保存できませんでした。受付番号を控えてください。",
                                    ].compactMap { $0 }.joined(separator: " ")
                                )
                            }
                        } else if receipt.status == .completed {
                            try? deletionStatusTokenStore.remove()
                        } else {
                            do {
                                try deletionStatusTokenStore.save(PendingAccountDeletion(
                                    reference: receipt.reference,
                                    statusToken: receipt.statusToken
                                ))
                                pendingReceiptSaved = true
                            } catch {
                                receipt = AccountDeletionReceipt(
                                    reference: receipt.reference,
                                    status: receipt.status,
                                    statusToken: receipt.statusToken,
                                    message: "削除状況を端末へ保存できませんでした。受付番号を控えてください。"
                                )
                            }
                        }
                        var signedOut = false
                        do {
                            try await authenticationClient.signOut()
                            signedOut = true
                        } catch {
                            receipt = AccountDeletionReceipt(
                                reference: receipt.reference,
                                status: receipt.status,
                                statusToken: receipt.statusToken,
                                message: [receipt.message, "端末セッションの削除を再試行します。"].compactMap { $0 }.joined(separator: " ")
                            )
                        }
                        if (receipt.status == .completed && signedOut) || pendingReceiptSaved {
                            try? deletionStatusTokenStore.removeOperationID()
                        }
                        await send(.deletionSubmitted(receipt))
                    } catch {
                        await send(.deletionSubmissionFailed(error.localizedDescription))
                    }
                }

            case let .deletionSubmitted(receipt):
                if let key = state.accountKey { firstMatchLocalStore.remove(key) }
                let deletedOwner = state.authenticationSession?.userID
                resetAccountScopedState(&state)
                state.accountDeletionReceipt = receipt
                state.deletionOperationID = nil
                state.deletionRecoveryMessage = nil
                state.authenticationSession = nil
                state.snapshot = .empty()
                switch receipt.status {
                case .accepted:
                    state.snapshot?.deletionStatus = .accepted(reference: receipt.reference)
                case .processing:
                    state.snapshot?.deletionStatus = .processing(reference: receipt.reference)
                case .completed:
                    state.snapshot?.deletionStatus = .completed
                case .actionRequired:
                    state.snapshot?.deletionStatus = .actionRequired(
                        reference: receipt.reference,
                        message: receipt.message ?? "追加対応が必要です。"
                    )
                }
                state.deleteConfirmationPresented = false
                state.isLoading = false
                state.route = .deletionAccepted
                // The backend already stopped the devices when it accepted the request; this clears
                // the local setting and, if the session is still valid, the device row (6.4).
                return .merge(.cancel(id: CancelID.friendship), .run { _ in
                    if let deletedOwner { try? await notificationEffects.disable(deletedOwner) }
                })

            case let .deletionSubmissionFailed(message):
                state.deleteConfirmationPresented = false
                state.isLoading = false
                state.alertMessage = message
                return .none
            }
        }
        .ifLet(\.$availabilityEditor, action: \.availabilityEditor) {
            AvailabilityEditorFeature()
        }
    }

    /// Writes the Domain validation result of the current timeline selection back to it,
    /// so past, out-of-window and overlapping ranges are marked as soon as they are picked.
    private func revalidateSelection(_ state: inout State) {
        guard let selection = state.homeTimeline.selection, !selection.isSaving else { return }
        let existing = state.snapshot?.availability ?? []
        state.homeTimeline.selection?.issue = availabilityIssue(selection.range, existing: existing)
    }

    private func availabilityIssue(_ range: QuarterRange, existing: [AvailabilitySlot]) -> AvailabilityValidationError? {
        let candidate = AvailabilitySlot(
            id: Self.selectionCandidateID,
            interval: TimeIntervalRange(id: Self.selectionCandidateID, start: range.start, end: range.end),
            category: nil,
            visibility: .privateUntilAccepted
        )
        let nonOverlapping = existing.filter {
            !$0.interval.overlaps(candidate.interval)
        }
        do {
            try AvailabilityPolicy.validate(candidate, now: now, existing: nonOverlapping, calendar: calendar)
            return nil
        } catch let error as AvailabilityValidationError {
            return error
        } catch {
            return .invalidInterval
        }
    }

    /// Every change is saved immediately, so the stored record is the source of truth for the current account.
    private func loadFirstMatchRecord(_ state: inout State) {
        guard let key = state.accountKey else { return }
        let record = firstMatchLocalStore.load(key)
        if record != state.firstMatchRecord { state.firstMatchRecord = record }
    }

    private func saveFirstMatchRecord(_ state: State) {
        guard let key = state.accountKey else { return }
        firstMatchLocalStore.save(key, state.firstMatchRecord)
    }

    private func declineNotificationPrompt(_ state: inout State) {
        loadFirstMatchRecord(&state)
        state.firstMatchRecord.notificationPromptDeclined = true
        saveFirstMatchRecord(state)
    }

    /// Shows the notification sheet once per account on this device, after signing up or signing in, and never
    /// together with another sheet (6.11).
    private func evaluateNotificationIntro(_ state: inout State) -> Effect<Action> {
        switch state.notificationIntro {
        case .ready:
            guard let status = state.notificationSettings.status else { return .none }
            loadFirstMatchRecord(&state)
            let record = state.firstMatchRecord
            guard status == .off, !record.notificationIntroShown, !record.notificationPromptDeclined else {
                state.notificationIntro = nil
                return .none
            }
            guard !state.isPresentingOverMain, state.firstFriend?.phase != .scheduled else { return .none }
            state.notificationIntro = .scheduled
            return .run { [clock] send in
                // Lets a sheet that was just closed finish its animation.
                try await clock.sleep(for: .milliseconds(450))
                await send(.notificationIntroDue)
            }
        case .presented:
            if state.isPresentingOverMain || state.notificationSettings.status == .on { state.notificationIntro = nil }
            return .none
        case .waitingForHints, .scheduled, nil:
            return .none
        }
    }

    /// Runs after every main-route action. Shows the first-friend sheet once when an account that had no friend
    /// gets one, whichever side approved, after the hints for that friend arrived (16.1, 16.5).
    private func evaluateFirstFriend(_ state: inout State) -> Effect<Action> {
        guard state.accountKey != nil, state.isDemo || state.hasLoadedFriendships,
              let friends = state.snapshot?.friends else { return .none }
        guard let friend = friends.first else {
            state.firstFriend = nil
            if !state.firstMatchRecord.awaitingFirstFriend {
                state.firstMatchRecord.awaitingFirstFriend = true
                saveFirstMatchRecord(state)
            }
            return .none
        }
        if state.firstMatchRecord.awaitingFirstFriend {
            state.firstMatchRecord.awaitingFirstFriend = false
            saveFirstMatchRecord(state)
            state.firstFriend = FirstFriendMoment(friendID: friend.id, hintRevision: state.invitationHints.revision)
            return refreshMatching(state)
        }
        guard let moment = state.firstFriend else { return .none }
        guard friends.contains(where: { $0.id == moment.friendID }) else {
            state.firstFriend = nil
            return .none
        }
        switch moment.phase {
        case .ready:
            guard !state.isPresentingUserSheet,
                  state.notificationIntro != .scheduled, state.notificationIntro != .presented else { return .none }
            state.firstFriend?.phase = .scheduled
            return .run { [clock] send in
                // Lets a sheet that was just closed finish its animation.
                try await clock.sleep(for: .milliseconds(450))
                await send(.firstFriendDue)
            }
        case .presented:
            if state.isPresentingUserSheet { state.firstFriend = nil }
            return .none
        case .waitingForHints, .scheduled:
            return .none
        }
    }

    /// Runs after every main-route action: keeps the invite card's choice valid (4.1)
    /// and shows each new 参加OK once as an in-app banner (8.1).
    private func evaluateFirstMatch(_ state: inout State) {
        guard let snapshot = state.snapshot else { return }
        if state.homeInvite != HomeInviteSelection() {
            let candidates = HomeDashboard.inviteCandidates(
                snapshot, hints: state.invitationHints.snapshot, selectedFriendIDs: state.homeInvite.friendIDs,
                now: now, calendar: calendar
            )
            state.homeInvite.reconcile(friends: snapshot.friends, candidates: candidates)
        }
        guard state.accountKey != nil else { return }
        loadFirstMatchRecord(&state)
        let known = state.firstMatchRecord.seenParticipationKeys.union(state.shownParticipationKeys)
        let notices = ParticipationNoticeDetector.newNotices(hostings: snapshot.hostings, seenKeys: known)
        guard let latest = notices.last else { return }
        state.shownParticipationKeys.formUnion(ParticipationNoticeDetector.activeKeys(hostings: snapshot.hostings))
        let others = notices.count - 1
        state.participationBanner = ParticipationBanner(
            title: latest.isChange ? "\(latest.friend.displayName)さんが時間を変えました" : "\(latest.friend.displayName)さんが参加OK",
            detail: AvailabilityFormatting.friendlyRange(latest.interval, calendar: calendar, now: now) + (others > 0 ? "　ほか\(others)件" : "")
        )
    }

    /// Runs after every main-route action, so any way of losing a friend closes the open profile.
    private func closeProfilesOfRemovedFriends(_ state: inout State) {
        guard !state.friendsPath.isEmpty, let friends = state.snapshot?.friends else { return }
        let path = state.friendsPath.filter { profile in friends.contains { $0.id == profile.id } }
        if path != state.friendsPath { state.friendsPath = path }
    }

    /// Opens the add-friend sheet with a code from an invite link and looks it up, once the main screen is shown.
    /// The user still confirms the profile before sending a request (ios-friendship 2.2).
    private func presentPendingInviteCode(_ state: inout State) -> Effect<Action> {
        guard state.route == .main, !state.isDemo, state.authenticationSession != nil,
              let code = state.pendingInviteCode else { return .none }
        state.pendingInviteCode = nil
        state.addFriendPresented = true
        state.inviteCodeInput = code
        state.inviteCodeError = nil
        state.friendCandidate = nil
        return .send(.resolveInviteCode)
    }

    /// Clears everything that belongs to the signed-in account (or the demo) at an account boundary,
    /// and invalidates in-flight results by advancing the revisions (requirement 11).
    private func resetAccountScopedState(_ state: inout State) {
        state.profileName = ""
        state.profileIcon = ProfileIcon.standard.key
        state.newProfileImage = nil
        state.profileEditor = nil
        state.notificationSettings = .init()
        state.notificationPromptRefused = false
        state.notificationIntro = nil
        state.invitationHints = .init()
        state.pendingOpenedNotification = nil
        state.composer = nil
        state.reply = nil
        state.availabilityEditor = nil
        state.sentInvitation = nil
        state.acceptedInvitation = nil
        state.firstFriend = nil
        state.participationBanner = nil
        state.shownParticipationKeys = []
        state.firstMatchRecord = FirstMatchRecord()
        state.hostingResponseOperationIDs = [:]
        state.hostingCancelOperationIDs = [:]
        state.calendarPresented = false
        state.inboxPresented = false
        state.addFriendPresented = false
        state.friendsPath = []
        state.friendCandidate = nil
        state.inviteCodeInput = ""
        state.inviteCodeError = nil
        state.safety = .init()
        state.homeTimeline.endSelection()
        state.homeInvite = HomeInviteSelection()
        state.hostingDetailID = nil
        state.settingsPresented = false
        state.hostingLoadError = false
        state.hasLoadedAvailability = false
        state.hasLoadedFriendships = false
        state.hostingRevision += 1
        state.availabilityRevision += 1
        state.selectedTab = .home
    }

    private func hasActiveHosting(overlapping interval: TimeIntervalRange, in hostings: [Hosting]) -> Bool {
        hostings.contains {
            $0.status == .recruiting
                && $0.candidateRange.start < interval.end
                && interval.start < $0.candidateRange.end
        }
    }

    /// Placeholder id for validating a not-yet-created selection.
    static let inviteCodeFormatMessage = "HIMA- から始まるコードを確かめてください。"
    private static let selectionCandidateID = UUID(uuidString: "00000000-0000-0000-0000-00000000C0DE")!

    private func loadAvailability(_ state: inout State, alertsOnFailure: Bool) -> Effect<Action> {
        guard !state.isDemo, let session = state.authenticationSession else { return .none }
        state.isAvailabilityLoading = true
        state.availabilityLoadError = false
        let revision = state.availabilityRevision
        let userID = session.userID
        return .run { [client = business(for: state)] send in
            do {
                await send(.availabilityLoaded(try await client.loadAvailability(), revision: revision, userID: userID))
            } catch {
                await send(.availabilityLoadFailed(
                    error.localizedDescription, alerts: alertsOnFailure, revision: revision, userID: userID
                ))
            }
        }
    }

    private func loadFriendships(_ state: inout State) -> Effect<Action> {
        guard !state.isDemo, let session = state.authenticationSession else { return .none }
        state.isFriendshipLoading = true
        state.friendshipLoadError = false
        return .run { send in
            do {
                await send(.friendshipsLoaded(
                    try await friendshipClient.load(session.accessToken),
                    userID: session.userID
                ))
            } catch {
                if let message = authenticationRejectionMessage(error) {
                    try? await authenticationClient.signOut()
                    await send(.authenticationInvalidated(message))
                } else {
                    await send(.friendshipLoadFailed(error.localizedDescription, userID: session.userID))
                }
            }
        }
        .cancellable(id: CancelID.friendship, cancelInFlight: true)
    }

    private func loadProfile(session: AuthenticationSession) -> Effect<Action> {
        .run { send in
            do { await send(.profileLoaded(try await profileClient.get(session.accessToken))) }
            catch {
                if let message = authenticationRejectionMessage(error) {
                    try? await authenticationClient.signOut()
                    await send(.authenticationInvalidated(message))
                } else {
                    await send(.profileLoadFailed(error.localizedDescription))
                }
            }
        }
    }

    /// Reloads what depends on free time, invitations and friends: the hints (invitation-hints 4.8).
    private func refreshMatching(_ state: State) -> Effect<Action> {
        guard let owner = state.accountKey else { return .none }
        var effects: [Effect<Action>] = []
        if state.invitationHints.ownerID == owner { effects.append(.send(.invitationHints(.refresh))) }
        return .merge(effects)
    }

    /// The explicit DEBUG demo uses the prototype scenario; every other path uses the injected business client.
    private func business(for state: State) -> HimatchClient {
#if DEBUG
        if state.isDemo { return demoScenarioClient.business }
#endif
        return liveClient
    }

    private func applyBusinessSnapshot(_ snapshot: AppSnapshot, to state: inout State) {
        if !state.isDemo, state.authenticationSession != nil, state.snapshot != nil {
            state.snapshot?.availability = snapshot.availability
        } else {
            state.snapshot = snapshot
        }
    }

    private func friendshipTransitionEffect(
        _ request: FriendRequest,
        _ transition: FriendRequestTransition,
        _ operationID: UUID,
        _ accessToken: String,
        _ userID: String
    ) -> Effect<Action> {
        .run { send in
            do {
                await send(.friendshipMutationCompleted(
                    try await friendshipClient.transitionRequest(
                        request.id,
                        transition,
                        request.version,
                        operationID,
                        accessToken
                    ),
                    userID: userID
                ))
            } catch let error as BackendClientError {
                if let message = authenticationRejectionMessage(error) {
                    try? await authenticationClient.signOut()
                    await send(.authenticationInvalidated(message))
                } else {
                    await send(.friendshipMutationFailed(
                        error.localizedDescription,
                        reload: isFriendshipConflict(error),
                        userID: userID
                    ))
                }
            } catch {
                await send(.friendshipMutationFailed(
                    error.localizedDescription,
                    reload: false,
                    userID: userID
                ))
            }
        }
        .cancellable(id: CancelID.friendship, cancelInFlight: true)
    }
}

func authenticationRejectionMessage(_ error: Error) -> String? {
    guard case let BackendClientError.response(status, message) = error,
          status == 401 || status == 403
    else { return nil }
    return message ?? "サインイン状態を確認できません。Appleでサインインし直してください。"
}

private func isFriendshipConflict(_ error: BackendClientError) -> Bool {
    guard case .response(409, _) = error else { return false }
    return true
}

/// Transient in-app notice for a new 参加OK (8.1).
struct ParticipationBanner: Equatable, Sendable {
    var title: String
    var detail: String
}
