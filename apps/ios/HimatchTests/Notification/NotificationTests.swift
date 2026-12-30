import ComposableArchitecture
import Foundation
import Testing
@testable import Himatch

@Suite("Notification registration")
struct NotificationRegistrationTests {
    @Test("トークンと通知の設定を端末に保存する")
    func storesPreferences() throws {
        let suite = "notification-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = PushPreferenceStore(defaults: defaults)
        #expect(store.token == nil)
        #expect(!store.enabled)
        store.setToken(String(repeating: "a", count: 64))
        store.setEnabled(true)
        let reloaded = PushPreferenceStore(defaults: defaults)
        #expect(reloaded.token == String(repeating: "a", count: 64))
        #expect(reloaded.enabled)
    }

    @Test("32バイトのトークンだけを16進にする")
    func hexToken() {
        #expect(PushPreferenceStore.hexToken(Data(repeating: 0xab, count: 32)) == String(repeating: "ab", count: 32))
        #expect(PushPreferenceStore.hexToken(Data(repeating: 0xab, count: 31)) == nil)
    }

    @Test("開発とTestFlightのAPNs環境はビルド構成から変換する")
    func pushEnvironment() throws {
        #expect(try PushEnvironment.apiValue("development") == "sandbox")
        #expect(try PushEnvironment.apiValue("production") == "production")
        #expect(throws: NotificationFailure.rejected) { try PushEnvironment.apiValue(nil) }
    }

    @Test("開封の独自キーから種類と受信者を読み、欠けていれば無視する")
    func openedNotificationPayload() {
        let recipient = UUID()
        let opened = OpenedNotification(userInfo: ["kind": "hosting_invitation", "recipientId": recipient.uuidString.lowercased(), "aps": [:]])
        #expect(opened == OpenedNotification(kind: "hosting_invitation", recipientID: recipient.uuidString.lowercased()))
        #expect(opened?.isAddressed(to: recipient.uuidString) == true)
        #expect(opened?.isAddressed(to: UUID().uuidString) == false)
        #expect(OpenedNotification(userInfo: ["kind": "hosting_invitation"]) == nil)
        #expect(OpenedNotification(userInfo: ["kind": "hosting_invitation", "recipientId": "someone"]) == nil)
    }

    @Test("お誘いの通知はお知らせへ、知らない種類はどこへも開かない")
    func routing() {
        #expect(NotificationRouting.destination(for: "hosting_invitation") == .inbox)
        #expect(NotificationRouting.destination(for: "proposal") == nil)
    }
}

/// Records what the live effects did, standing in for the system and the backend.
private final class PushFake: @unchecked Sendable {
    let lock = NSLock()
    var authorization: PushAuthorization
    var grants: Bool
    var enabled: Bool
    var token: String?
    var permissionRequests = 0
    var writes: [(token: String, enabled: Bool, accessToken: String)] = []

    init(authorization: PushAuthorization, grants: Bool = true, enabled: Bool = false, token: String? = nil) {
        self.authorization = authorization
        self.grants = grants
        self.enabled = enabled
        self.token = token
    }

    func with<T>(_ body: (PushFake) -> T) -> T { lock.withLock { body(self) } }

    var client: PushRegistrationClient {
        PushRegistrationClient(
            authorization: { self.with { $0.authorization } },
            requestAuthorization: {
                self.with { fake in
                    fake.permissionRequests += 1
                    fake.authorization = fake.grants ? .allowed : .denied
                    return fake.grants
                }
            },
            register: { self.with { fake in fake.token = fake.token ?? String(repeating: "c", count: 64); return fake.token! } },
            storedToken: { self.with { $0.token } },
            isEnabled: { self.with { $0.enabled } },
            setEnabled: { value in self.with { $0.enabled = value } }
        )
    }

    func effects(sessionOwner: String?, environment: String? = "sandbox", failure: Error? = nil) -> NotificationEffects {
        .live(
            push: client,
            repository: NotificationDeviceRepository(put: { token, _, enabled, accessToken in
                if let failure { throw failure }
                self.with { $0.writes.append((token, enabled, accessToken)) }
                return enabled
            }),
            environment: environment,
            accessToken: { owner in
                guard let sessionOwner, sessionOwner == owner else { throw NotificationFailure.unauthorized }
                return "access-\(owner)"
            },
            writer: NotificationDeviceWriter(),
            openedNotifications: { AsyncStream { $0.finish() } }
        )
    }
}

@Suite("NotificationEffects")
struct NotificationEffectsTests {
    @Test("利用者の操作で初めて許可を求め、許可されれば本人の端末を登録する")
    func enableAsksOnlyFromUserAction() async throws {
        let fake = PushFake(authorization: .notDetermined)
        let effects = fake.effects(sessionOwner: "owner")
        await effects.synchronize("owner")
        #expect(fake.permissionRequests == 0, "synchronize never asks for permission")
        #expect(await effects.status("owner") == .off)

        #expect(try await effects.enable("owner") == .on)
        #expect(fake.permissionRequests == 1)
        #expect(fake.writes.count == 1)
        #expect(fake.writes.first?.enabled == true)
        #expect(fake.writes.first?.accessToken == "access-owner")
        #expect(await effects.status("owner") == .on)
    }

    @Test("OSで拒否済みなら許可を求めず、登録もしない")
    func deniedDoesNotAskAgain() async throws {
        let fake = PushFake(authorization: .denied)
        let effects = fake.effects(sessionOwner: "owner")
        #expect(try await effects.enable("owner") == .deniedBySystem)
        #expect(fake.permissionRequests == 0)
        #expect(fake.writes.isEmpty)
        #expect(await effects.status("owner") == .deniedBySystem)
    }

    @Test("求めた許可を断られたら拒否として返し、登録しない")
    func refusedPermission() async throws {
        let fake = PushFake(authorization: .notDetermined, grants: false)
        #expect(try await fake.effects(sessionOwner: "owner").enable("owner") == .deniedBySystem)
        #expect(fake.writes.isEmpty)
    }

    @Test("現在の本人と違う所有者の書き込みは送らない")
    func ownerMismatchSendsNothing() async {
        let fake = PushFake(authorization: .allowed, enabled: true, token: String(repeating: "d", count: 64))
        let effects = fake.effects(sessionOwner: "someone-else")
        await #expect(throws: NotificationFailure.unauthorized) { try await effects.enable("owner") }
        await effects.synchronize("owner")
        #expect(fake.writes.isEmpty)
    }

    @Test("失効したセッションの停止はローカルの設定だけを消し、失敗にしない")
    func expiredSessionClearsLocalOnly() async throws {
        let fake = PushFake(authorization: .allowed, enabled: true, token: String(repeating: "d", count: 64))
        try await fake.effects(sessionOwner: nil).disable("owner")
        #expect(!fake.enabled)
        #expect(fake.writes.isEmpty)
    }

    @Test("停止の通信の失敗は呼び出し元へ返す")
    func disableNetworkFailure() async {
        let fake = PushFake(authorization: .allowed, enabled: true, token: String(repeating: "d", count: 64))
        let effects = fake.effects(sessionOwner: "owner", failure: NotificationFailure.unavailable)
        await #expect(throws: NotificationFailure.unavailable) { try await effects.disable("owner") }
        #expect(!fake.enabled)
    }

    @Test("同期はオンなら登録し直し、オフなら保存済みのトークンで停止を送る")
    func synchronize() async {
        let on = PushFake(authorization: .allowed, enabled: true, token: String(repeating: "e", count: 64))
        await on.effects(sessionOwner: "owner").synchronize("owner")
        #expect(on.writes.map(\.enabled) == [true])

        let off = PushFake(authorization: .allowed, enabled: false, token: String(repeating: "e", count: 64))
        await off.effects(sessionOwner: "owner").synchronize("owner")
        #expect(off.writes.map(\.enabled) == [false])

        let revoked = PushFake(authorization: .denied, enabled: true, token: String(repeating: "e", count: 64))
        await revoked.effects(sessionOwner: "owner").synchronize("owner")
        #expect(revoked.writes.map(\.enabled) == [false])
    }

    @Test("APNs環境がないビルドでは登録を送らない")
    func missingEnvironment() async {
        let fake = PushFake(authorization: .allowed)
        await #expect(throws: NotificationFailure.rejected) { try await fake.effects(sessionOwner: "owner", environment: nil).enable("owner") }
        #expect(fake.writes.isEmpty)
    }
}

@Suite("Notification device HTTP", .serialized)
struct NotificationDeviceAdapterTests {
    @Test("本人のトークンで端末の状態だけを送り、応答の有効を返す")
    func requestContract() async throws {
        let recorded = LockIsolated<[(URLRequest, Data?)]>([])
        let repository = BackendNotificationDeviceAdapter(baseURL: URL(string: "https://api.example.com/")!, session: notificationSession { request, body in
            recorded.withValue { $0.append((request, body)) }
            return (200, Data(#"{"device":{"enabled":true}}"#.utf8))
        }).repository()
        #expect(try await repository.put(String(repeating: "a", count: 64), "sandbox", true, "access"))
        let (request, body) = try #require(recorded.value.first)
        #expect(request.url?.path == "/v1/notifications/device")
        #expect(request.httpMethod == "PUT")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access")
        let data = try #require(body)
        let json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json.count == 3)
        #expect(json["token"] as? String == String(repeating: "a", count: 64))
        #expect(json["environment"] as? String == "sandbox")
        #expect(json["enabled"] as? Bool == true)
    }

    @Test("認証・拒否・退会中・障害・不正な応答を安全なエラーにする")
    func errors() async {
        for (status, body, expected) in [
            (401, "{}", NotificationFailure.unauthorized),
            (400, #"{"error":{"code":"notification_invalid"}}"#, .rejected),
            (403, #"{"error":{"code":"account_deletion_in_progress"}}"#, .rejected),
            (503, "private details", .unavailable),
            (200, #"{"enabled":true}"#, .unavailable),
        ] {
            let repository = BackendNotificationDeviceAdapter(baseURL: URL(string: "https://api.example.com/")!, session: notificationSession { _, _ in
                (status, Data(body.utf8))
            }).repository()
            await #expect(throws: expected) { try await repository.put(String(repeating: "a", count: 64), "sandbox", true, "access") }
        }
    }
}

@MainActor
@Suite("NotificationSettingsFeature")
struct NotificationSettingsFeatureTests {
    @Test("トグルで有効にし、OSで拒否されていれば設定を開く行の状態になる")
    func toggles() async {
        let results = LockIsolated<[NotificationSettingStatus]>([.on, .deniedBySystem])
        let store = TestStore(initialState: NotificationSettingsFeature.State(owner: "owner", status: .off)) {
            NotificationSettingsFeature()
        } withDependencies: {
            $0.notificationEffects.enable = { _ in results.withValue { $0.removeFirst() } }
        }
        await store.send(.toggled(true)) { $0.isWorking = true }
        await store.receive(\.completed) { $0.isWorking = false; $0.status = .on }
        await store.send(.toggled(true)) { $0.isWorking = true }
        await store.receive(\.completed) { $0.isWorking = false; $0.status = .deniedBySystem }
        #expect(store.state.isOn)
    }

    @Test("失敗はトグルを戻さずに残し、再試行で同じ操作をやり直す")
    func failureAndRetry() async {
        let attempts = LockIsolated(0)
        let store = TestStore(initialState: NotificationSettingsFeature.State(owner: "owner", status: .on)) {
            NotificationSettingsFeature()
        } withDependencies: {
            $0.notificationEffects.disable = { _ in
                let attempt = attempts.withValue { $0 += 1; return $0 }
                if attempt == 1 { throw NotificationFailure.unavailable }
            }
        }
        await store.send(.toggled(false)) { $0.isWorking = true }
        await store.receive(\.failed) { $0.isWorking = false; $0.failedOperation = .disable }
        #expect(store.state.status == .on)
        await store.send(.retryTapped) { $0.isWorking = true; $0.failedOperation = nil }
        await store.receive(\.completed) { $0.isWorking = false; $0.status = .off }
    }

    @Test("認証が切れていればサインインし直しを親へ伝える")
    func unauthorized() async {
        let store = TestStore(initialState: NotificationSettingsFeature.State(owner: "owner", status: .off)) {
            NotificationSettingsFeature()
        } withDependencies: {
            $0.notificationEffects.enable = { _ in throw NotificationFailure.unauthorized }
        }
        await store.send(.toggled(true)) { $0.isWorking = true }
        await store.receive(\.failed) { $0.isWorking = false }
        await store.receive(\.delegate)
    }

    @Test("表示で本人の状態を読み、別の本人の結果は捨てる")
    func appearedLoadsStatus() async {
        let store = TestStore(initialState: NotificationSettingsFeature.State()) {
            NotificationSettingsFeature()
        } withDependencies: {
            $0.notificationEffects.status = { _ in .deniedBySystem }
        }
        await store.send(.appeared(owner: "owner")) { $0.owner = "owner" }
        await store.receive(\.statusLoaded) { $0.status = .deniedBySystem }
        await store.send(.statusLoaded(.on, owner: "other"))
    }
}

@MainActor
@Suite("Notification in AppFeature")
struct NotificationAppFeatureTests {
    private func mainState(owner: String = "owner") -> AppFeature.State {
        var state = AppFeature.State()
        state.route = .main
        state.authenticationSession = .init(userID: owner, accessToken: "token")
        state.snapshot = .empty()
        return state
    }

    private func store(_ state: AppFeature.State, disabled: LockIsolated<[String]>) -> TestStoreOf<AppFeature> {
        let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
            $0.notificationEffects.disable = { owner in disabled.withValue { $0.append(owner) } }
            $0.authenticationClient.signOut = {}
            $0.firstMatchLocalStore = .inMemory()
        }
        store.exhaustivity = .off
        return store
    }

    @Test("サインアウトで本人の端末を止める")
    func signOut() async {
        let disabled = LockIsolated<[String]>([])
        let store = store(mainState(), disabled: disabled)
        await store.send(.logoutTapped)
        await store.receive(\.logoutCompleted)
        #expect(disabled.value == ["owner"])
    }

    @Test("セッションの失効で前の本人の端末を止める")
    func invalidated() async {
        let disabled = LockIsolated<[String]>([])
        let store = store(mainState(), disabled: disabled)
        await store.send(.authenticationInvalidated("サインインし直してください。"))
        await store.finish()
        #expect(disabled.value == ["owner"])
    }

    @Test("別のアカウントへの切替で前の本人の端末を止める")
    func accountSwitch() async {
        let disabled = LockIsolated<[String]>([])
        let store = store(mainState(), disabled: disabled)
        store.dependencies.profileClient.get = { _ in nil }
        store.dependencies.withRandomNumberGenerator = WithRandomNumberGenerator(SystemRandomNumberGenerator())
        await store.send(.authenticationStateChanged(.authenticated(.init(userID: "next", accessToken: "next-token"))))
        await store.skipReceivedActions()
        #expect(disabled.value == ["owner"])
        #expect(store.state.notificationSettings == .init())
    }

    @Test("アカウント削除の受付で端末を止める")
    func deletionAccepted() async {
        let disabled = LockIsolated<[String]>([])
        let store = store(mainState(), disabled: disabled)
        await store.send(.deletionSubmitted(.init(reference: "ref", status: .accepted, statusToken: "status", message: nil)))
        await store.finish()
        #expect(disabled.value == ["owner"])
    }

    @Test("別の本人宛ての通知を開いても画面を開かない")
    func otherRecipient() async {
        let store = store(mainState(), disabled: LockIsolated([]))
        await store.send(.notificationOpened(.init(kind: "hosting_invitation", recipientID: "someone-else")))
        #expect(!store.state.inboxPresented)
    }

    @Test("本人宛ての通知を開くと取り直してからお知らせを開く")
    func sameRecipient() async {
        let store = store(mainState(), disabled: LockIsolated([]))
        await store.send(.notificationOpened(.init(kind: "hosting_invitation", recipientID: "owner")))
        await store.receive(\.systemActionsForeground)
        await store.receive(\.showInbox)
        #expect(store.state.inboxPresented)
    }

    @Test("知らない種類の通知はどこへも開かない")
    func unknownKind() async {
        let store = store(mainState(), disabled: LockIsolated([]))
        await store.send(.notificationOpened(.init(kind: "proposal", recipientID: "owner")))
        #expect(!store.state.inboxPresented)
    }
}

@MainActor
@Suite("ホームで通知を勧める")
struct NotificationPromptTests {
    private func store(
        friends: [FriendProfile] = [FriendProfile(id: UUID(), displayName: "りく", icon: "figure.run")],
        status: NotificationSettingStatus? = .off,
        records: FirstMatchLocalStore = .inMemory(),
        enable: @escaping @Sendable (String) async throws -> NotificationSettingStatus = { _ in .on }
    ) -> TestStoreOf<AppFeature> {
        var state = AppFeature.State()
        state.route = .main
        state.authenticationSession = .init(userID: "owner", accessToken: "token")
        state.snapshot = .empty()
        state.snapshot?.friends = friends
        state.notificationSettings = .init(owner: "owner", status: status)
        let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
            $0.notificationEffects.enable = enable
            $0.firstMatchLocalStore = records
        }
        store.exhaustivity = .off
        return store
    }

    @Test("新規登録の直後に通知の状態を読み、スイッチを使えるようにする")
    func profileSavedLoadsStatus() async {
        var state = AppFeature.State()
        state.route = .profile
        state.authenticationSession = .init(userID: "owner", accessToken: "token")
        let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
            $0.notificationEffects.status = { _ in .off }
            $0.firstMatchLocalStore = .inMemory()
            $0.continuousClock = ImmediateClock()
        }
        store.exhaustivity = .off
        await store.send(.profileSaved(.empty()))
        await store.receive(\.notificationSettings.statusLoaded)
        #expect(store.state.notificationSettings.owner == "owner")
        #expect(store.state.notificationSettings.status == .off)
    }

    @Test("友達がいて通知がオフのときだけ勧める")
    func shownOnlyWhenUseful() {
        #expect(store().state.notificationPrompt == .recommend)
        #expect(store(friends: []).state.notificationPrompt == nil)
        #expect(store(status: nil).state.notificationPrompt == nil)
        #expect(store(status: .on).state.notificationPrompt == nil)
        #expect(store(status: .deniedBySystem).state.notificationPrompt == nil)
    }

    @Test("オンにすると消え、断った記録は残さない")
    func enabled() async {
        let records = FirstMatchLocalStore.inMemory()
        let store = store(records: records)
        await store.send(.notificationSettings(.toggled(true)))
        await store.receive(\.notificationSettings.completed)
        #expect(store.state.notificationPrompt == nil)
        #expect(!records.load("owner").notificationPromptDeclined)
    }

    @Test("今はしないを選ぶと消え、ほかの記録を保って次の起動でも勧めない")
    func dismissed() async {
        let records = FirstMatchLocalStore.inMemory()
        var saved = FirstMatchRecord()
        saved.inviteCodeShared = true
        records.save("owner", saved)
        let first = store(records: records)
        await first.send(.notificationPromptDismissed)
        #expect(first.state.notificationPrompt == nil)
        #expect(records.load("owner").inviteCodeShared)

        let relaunched = store(records: records)
        await relaunched.send(.homeAppeared)
        #expect(relaunched.state.notificationPrompt == nil)
    }

    @Test("OSで拒否されていれば設定への案内に変わり、閉じた後は勧めない")
    func refusedBySystem() async {
        let records = FirstMatchLocalStore.inMemory()
        let store = store(records: records, enable: { _ in .deniedBySystem })
        await store.send(.notificationSettings(.toggled(true)))
        await store.receive(\.notificationSettings.completed)
        #expect(store.state.notificationPrompt == .openSystemSettings)
        #expect(records.load("owner").notificationPromptDeclined)
        await store.send(.notificationPromptDismissed)
        #expect(store.state.notificationPrompt == nil)
    }

    @Test("iPhoneの設定で許可して戻ると、案内が消える")
    func allowedInSystemSettings() async {
        let store = store(enable: { _ in .deniedBySystem })
        await store.send(.notificationSettings(.toggled(true)))
        await store.receive(\.notificationSettings.completed)
        store.dependencies.notificationEffects.status = { _ in .on }
        await store.send(.systemActionsForeground)
        await store.receive(\.notificationSettings.statusLoaded)
        #expect(store.state.notificationSettings.status == .on)
        #expect(store.state.notificationPrompt == nil)
    }

    @Test("登録に失敗したら勧めたまま残し、もう一度試せる")
    func failureKeepsPrompt() async {
        let store = store(enable: { _ in throw NotificationFailure.unavailable })
        await store.send(.notificationSettings(.toggled(true)))
        await store.receive(\.notificationSettings.failed)
        #expect(store.state.notificationPrompt == .recommend)
        #expect(store.state.notificationSettings.failedOperation == .enable)
    }

    @Test("設定でオフにした人には勧めない")
    func turnedOffInSettings() async {
        let store = store(status: .on)
        await store.send(.notificationSettings(.toggled(false)))
        await store.receive(\.notificationSettings.completed)
        #expect(store.state.notificationSettings.status == .off)
        #expect(store.state.notificationPrompt == nil)
    }
}

@MainActor
@Suite("登録・ログイン直後の通知のモーダル")
struct NotificationIntroTests {
    private let session = AuthenticationSession(userID: "owner", accessToken: "token")

    private func store(
        records: FirstMatchLocalStore = .inMemory(),
        status: NotificationSettingStatus = .off,
        friends: [FriendProfile] = [],
        acknowledged: Bool = true,
        enable: @escaping @Sendable (String) async throws -> NotificationSettingStatus = { _ in .on },
        configure: (inout AppFeature.State) -> Void = { _ in }
    ) -> TestStoreOf<AppFeature> {
        var state = AppFeature.State()
        state.route = .profile
        state.authenticationSession = session
        configure(&state)
        let friendship = FriendshipSnapshot(inviteCode: nil, friends: friends, requests: [])
        let store = TestStore(initialState: state) { AppFeature() } withDependencies: {
            $0.notificationEffects.status = { _ in status }
            $0.notificationEffects.enable = enable
            $0.invitationHintEffects.load = { _ in HintSnapshot(acknowledged: acknowledged, hints: []) }
            $0.friendshipClient.load = { _ in friendship }
            $0.himatchClient.loadAvailability = { [] }
            $0.himatchClient.loadHostings = { ([], []) }
            $0.firstMatchLocalStore = records
            $0.continuousClock = InstantClock()
            $0.date.now = Date(timeIntervalSince1970: 1_800_000_000)
        }
        // `finish()` gives up silently after 1 second by default when exhaustivity is off.
        store.timeout = .seconds(10)
        store.exhaustivity = .off
        return store
    }

    private func signUp(_ store: TestStoreOf<AppFeature>) async {
        await store.send(.profileSaved(.empty()))
        await store.finish()
        await store.skipReceivedActions(strict: false)
    }

    @Test("新規登録の直後に一度だけ出し、友達がいてもホームのカードと重ねない")
    func shownAfterSignUp() async {
        let records = FirstMatchLocalStore.inMemory()
        let store = store(records: records, friends: [FriendProfile(id: UUID(), displayName: "りく", icon: "figure.run")])
        await signUp(store)
        #expect(store.state.notificationIntro == .presented)
        #expect(store.state.notificationPrompt == nil)
        #expect(records.load("owner").notificationIntroShown)

        let again = self.store(records: records)
        await signUp(again)
        #expect(again.state.notificationIntro == nil)
    }

    @Test("ログインの直後に出し、起動時のセッション復元では出さない")
    func shownAfterSignInOnly() async {
        let profile = UserProfile(userID: "owner", nickname: "りく", presetIcon: .sun)
        let signedIn = store(configure: { $0.route = .onboarding; $0.authenticationSession = nil })
        signedIn.dependencies.profileClient.get = { _ in profile }
        await signedIn.send(.authenticationSucceeded(session))
        await signedIn.finish()
        await signedIn.skipReceivedActions(strict: false)
        #expect(signedIn.state.route == .main)
        #expect(signedIn.state.notificationIntro == .presented)

        let restored = store(configure: { $0.route = .launching; $0.authenticationSession = nil })
        restored.dependencies.profileClient.get = { _ in profile }
        await restored.send(.sessionRestored(session))
        await restored.finish()
        await restored.skipReceivedActions(strict: false)
        #expect(restored.state.route == .main)
        #expect(restored.state.notificationIntro == nil)
    }

    @Test("すでに通知がオンなら出さない")
    func notShownWhenOn() async {
        let store = store(status: .on)
        await signUp(store)
        #expect(store.state.notificationIntro == nil)
    }

    @Test("前に断った人には出さない")
    func notShownAfterDecline() async {
        let records = FirstMatchLocalStore.inMemory()
        var record = FirstMatchRecord()
        record.notificationPromptDeclined = true
        records.save("owner", record)
        let store = store(records: records)
        await signUp(store)
        #expect(store.state.notificationIntro == nil)
    }

    @Test("ほかのシートが出ている間は待ち、閉じた後に出す")
    func waitsForOtherSheet() async {
        let store = store(acknowledged: false)
        await signUp(store)
        #expect(store.state.invitationHints.promptPresented)
        #expect(store.state.notificationIntro == .ready)
        await store.send(.invitationHints(.acknowledged(owner: "owner")))
        await store.finish()
        await store.skipReceivedActions(strict: false)
        #expect(store.state.notificationIntro == .presented)
    }

    @Test("オンにすると閉じる")
    func enabled() async {
        let store = store()
        await signUp(store)
        await store.send(.notificationSettings(.toggled(true)))
        await store.receive(\.notificationSettings.completed)
        #expect(store.state.notificationIntro == nil)
    }

    @Test("今はしないを選ぶと断った記録を残し、スワイプで閉じただけなら残さない")
    func dismissal() async {
        let declined = FirstMatchLocalStore.inMemory()
        let first = store(records: declined)
        await signUp(first)
        await first.send(.notificationPromptDismissed)
        #expect(first.state.notificationIntro == nil)
        #expect(declined.load("owner").notificationPromptDeclined)

        let closed = FirstMatchLocalStore.inMemory()
        let second = store(records: closed)
        await signUp(second)
        await second.send(.notificationIntroClosed)
        #expect(second.state.notificationIntro == nil)
        #expect(!closed.load("owner").notificationPromptDeclined)
    }

    @Test("OSで拒否されたら案内を残し、閉じた後はホームでも勧めない")
    func refusedBySystem() async {
        let store = store(friends: [FriendProfile(id: UUID(), displayName: "りく", icon: "figure.run")], enable: { _ in .deniedBySystem })
        await signUp(store)
        await store.send(.notificationSettings(.toggled(true)))
        await store.receive(\.notificationSettings.completed)
        #expect(store.state.notificationIntro == .presented)
        await store.send(.notificationIntroClosed)
        #expect(store.state.notificationIntro == nil)
        #expect(store.state.notificationPrompt == nil)
    }
}

/// Returns from `sleep` at once. `ImmediateClock` also waits there for background-priority tasks, which cannot run on
/// a CI runner with few cores while `finish()` keeps yielding at a higher priority.
private struct InstantClock: Clock {
    var now: ContinuousClock.Instant { .now }
    var minimumResolution: Duration { .zero }
    func sleep(until deadline: ContinuousClock.Instant, tolerance: Duration?) async throws { try Task.checkCancellation() }
}

private final class NotificationURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest, Data?) throws -> (Int, Data))?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var body = request.httpBody
        if body == nil, let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            stream.close()
            body = data
        }
        do {
            let (status, data) = try Self.handler?(request, body) ?? (500, Data())
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() { }
}

private func notificationSession(_ handler: @escaping @Sendable (URLRequest, Data?) throws -> (Int, Data)) -> URLSession {
    NotificationURLProtocol.handler = handler
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [NotificationURLProtocol.self]
    return URLSession(configuration: configuration)
}
