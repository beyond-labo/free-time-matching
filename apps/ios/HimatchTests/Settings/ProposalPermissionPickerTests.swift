import ComposableArchitecture
import Foundation
import Testing
@testable import Himatch

/// 「提案してよい友達」 picker (ios-first-match-flow 14.3–14.6, 12.x).
@MainActor
@Suite("Proposal permission picker")
struct ProposalPermissionPickerTests {
    let aoi = FriendProfile(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!, displayName: "あおい", icon: "sun.max.fill")
    let riku = FriendProfile(id: UUID(uuidString: "00000000-0000-0000-0000-0000000000B2")!, displayName: "りく", icon: "moon.fill")

    func scheduling(enabled: Bool = true, permitted: [UUID]) -> SchedulingSnapshot {
        SchedulingSnapshot(enabled: enabled, permissions: permitted.map { .init(friendId: $0, enabled: true) }, proposals: [], notifications: [])
    }

    func pickerState(permitted: [UUID] = []) -> ProposalPermissionPickerFeature.State {
        .init(owner: "owner", friends: [aoi, riku], scheduling: scheduling(permitted: permitted))
    }

    @Test("保存済みの許可で選択が始まり、変更がなければ保存しない")
    func startsFromSavedAndIgnoresNoChange() async {
        let store = TestStore(initialState: pickerState(permitted: [aoi.id])) { ProposalPermissionPickerFeature() }
        #expect(store.state.selected == [aoi.id])
        #expect(!store.state.hasChanges)
        await store.send(.saveTapped)
        await store.send(.toggled(riku.id)) { $0.selected = [self.aoi.id, self.riku.id] }
        await store.send(.toggled(riku.id)) { $0.selected = [self.aoi.id] }
        await store.send(.saveTapped)
    }

    @Test("すべて選ぶと解除を切り替える")
    func toggleAll() async {
        let store = TestStore(initialState: pickerState(permitted: [aoi.id])) { ProposalPermissionPickerFeature() }
        await store.send(.allToggled) { $0.selected = [self.aoi.id, self.riku.id] }
        #expect(store.state.allSelected)
        await store.send(.allToggled) { $0.selected = [] }
    }

    @Test("変更した友達だけを順に送り、すべて成功したら保存を伝える")
    func savesOnlyChanges() async {
        let calls = LockIsolated<[SchedulingCommand]>([])
        let after = scheduling(permitted: [riku.id])
        let store = TestStore(initialState: pickerState(permitted: [aoi.id])) { ProposalPermissionPickerFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.automaticSchedulingEffects.execute = { command, _, owner in
                #expect(owner == "owner")
                calls.withValue { $0.append(command) }
                return after
            }
        }
        await store.send(.toggled(aoi.id)) { $0.selected = [] }
        await store.send(.toggled(riku.id)) { $0.selected = [self.riku.id] }
        await store.send(.saveTapped) {
            $0.isSaving = true
            $0.operationIDs = [self.aoi.id: UUID(0), self.riku.id: UUID(1)]
        }
        await store.receive(\.saved) {
            $0.saved = []
            $0.operationIDs = [self.riku.id: UUID(1)]
            $0.latestSnapshot = after
        }
        await store.receive(\.saved) {
            $0.saved = [self.riku.id]
            $0.operationIDs = [:]
        }
        await store.receive(\.saveFinished) { $0.isSaving = false }
        await store.receive(\.delegate.saved)
        #expect(calls.value == [.permission(aoi.id, false), .permission(riku.id, true)])
    }

    @Test("一部が失敗したら成功分を保ち、失敗分だけを同じ操作IDで再送する")
    func partialFailureRetriesWithSameOperation() async {
        let attempts = LockIsolated<[UUID: [UUID]]>([:])
        let failRiku = LockIsolated(true)
        let snapshot = scheduling(permitted: [aoi.id])
        let store = TestStore(initialState: pickerState()) { ProposalPermissionPickerFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.automaticSchedulingEffects.execute = { command, operationID, _ in
                guard case let .permission(id, _) = command else { throw SchedulingFailure.invalidResponse }
                attempts.withValue { $0[id, default: []].append(operationID) }
                if id == riku.id, failRiku.value { throw SchedulingFailure.unavailable }
                return snapshot
            }
        }
        await store.send(.allToggled) { $0.selected = [self.aoi.id, self.riku.id] }
        await store.send(.saveTapped) {
            $0.isSaving = true
            $0.operationIDs = [self.aoi.id: UUID(0), self.riku.id: UUID(1)]
        }
        await store.receive(\.saved) {
            $0.saved = [self.aoi.id]
            $0.operationIDs = [self.riku.id: UUID(1)]
            $0.latestSnapshot = snapshot
        }
        await store.receive(\.saveFailed) { $0.failedIDs = [self.riku.id] }
        await store.receive(\.saveFinished) { $0.isSaving = false }
        #expect(store.state.hasChanges)

        failRiku.setValue(false)
        await store.send(.saveTapped) {
            $0.isSaving = true
            $0.failedIDs = []
        }
        await store.receive(\.saved) {
            $0.saved = [self.aoi.id, self.riku.id]
            $0.operationIDs = [:]
        }
        await store.receive(\.saveFinished) { $0.isSaving = false }
        await store.receive(\.delegate.saved)
        #expect(attempts.value[aoi.id] == [UUID(0)])
        #expect(attempts.value[riku.id] == [UUID(1), UUID(1)])
    }

    @Test("競合した変更は再送時に新しい操作IDを使う")
    func conflictGetsNewOperation() async {
        let store = TestStore(initialState: pickerState()) { ProposalPermissionPickerFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.automaticSchedulingEffects.execute = { _, _, _ in throw SchedulingFailure.conflict }
        }
        await store.send(.toggled(aoi.id)) { $0.selected = [self.aoi.id] }
        await store.send(.saveTapped) {
            $0.isSaving = true
            $0.operationIDs = [self.aoi.id: UUID(0)]
        }
        await store.receive(\.saveFailed) {
            $0.failedIDs = [self.aoi.id]
            $0.operationIDs = [:]
        }
        await store.receive(\.saveFinished) { $0.isSaving = false }
    }

    @Test("保存中は選択と閉じる操作を受け付けない")
    func ignoresInputWhileSaving() async {
        var state = pickerState()
        state.selected = [aoi.id]
        state.isSaving = true
        let store = TestStore(initialState: state) { ProposalPermissionPickerFeature() }
        await store.send(.toggled(riku.id))
        await store.send(.allToggled)
        await store.send(.saveTapped)
        await store.send(.closeTapped)
    }

    @Test("認証が切れたら保存をやめて伝える")
    func unauthorizedStops() async {
        let store = TestStore(initialState: pickerState()) { ProposalPermissionPickerFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.automaticSchedulingEffects.execute = { _, _, _ in throw SchedulingFailure.unauthorized }
        }
        await store.send(.toggled(aoi.id)) { $0.selected = [self.aoi.id] }
        await store.send(.saveTapped) {
            $0.isSaving = true
            $0.operationIDs = [self.aoi.id: UUID(0)]
        }
        await store.receive(\.saveFailed) {
            $0.failedIDs = [self.aoi.id]
            $0.isSaving = false
        }
        await store.receive(\.delegate.authenticationInvalidated)
        await store.receive(\.saveFinished)
    }

    // MARK: - Root

    func rootState(enabled: Bool = true) -> AppFeature.State {
        var state = AppFeature.State()
        state.route = .main
        state.authenticationSession = .init(userID: "owner", accessToken: "token")
        state.snapshot = AppSnapshot(profileName: "わたし", profileIcon: "person.fill", inviteCode: nil, availability: [], friends: [riku, aoi], requests: [], hostings: [], invitations: [], plans: [], blocked: [], deletionStatus: .idle)
        state.automaticScheduling.ownerID = "owner"
        state.automaticScheduling.snapshot = scheduling(enabled: enabled, permitted: [riku.id])
        return state
    }

    @Test("設定から開くと名前順の友達と保存済みの許可で始まる")
    func openFromSettings() async {
        let store = TestStore(initialState: rootState()) { AppFeature() }
        await store.send(.showPermissionPicker(.settings)) {
            $0.permissionPicker = .init(owner: "owner", friends: [self.aoi, self.riku], scheduling: self.scheduling(permitted: [self.riku.id]))
            $0.permissionPickerOrigin = .settings
        }
        #expect(store.state.permissionPicker?.selected == [riku.id])
    }

    @Test("保存しないで戻ると選択を捨てる")
    func dismissDiscards() async {
        let store = TestStore(initialState: rootState()) { AppFeature() }
        await store.send(.showPermissionPicker(.friendProfile)) {
            $0.permissionPicker = .init(owner: "owner", friends: [self.aoi, self.riku], scheduling: self.scheduling(permitted: [self.riku.id]))
            $0.permissionPickerOrigin = .friendProfile
        }
        await store.send(.permissionPicker(.presented(.toggled(aoi.id)))) { $0.permissionPicker?.selected = [self.aoi.id, self.riku.id] }
        await store.send(.permissionPicker(.dismiss)) {
            $0.permissionPicker = nil
            $0.permissionPickerOrigin = nil
        }
    }

    @Test("設定シートを閉じると設定から開いたピッカーも閉じる")
    func closingSettingsClosesPicker() async {
        var state = rootState()
        state.settingsPresented = true
        let store = TestStore(initialState: state) { AppFeature() }
        await store.send(.showPermissionPicker(.settings)) {
            $0.permissionPicker = .init(owner: "owner", friends: [self.aoi, self.riku], scheduling: self.scheduling(permitted: [self.riku.id]))
            $0.permissionPickerOrigin = .settings
        }
        await store.send(.showSettings(false)) {
            $0.settingsPresented = false
            $0.permissionPicker = nil
            $0.permissionPickerOrigin = nil
        }
    }

    @Test("自動提案がオフならピッカーからオンにできる")
    func enableFromPicker() async {
        let commands = LockIsolated<[SchedulingCommand]>([])
        let store = TestStore(initialState: rootState(enabled: false)) { AppFeature() } withDependencies: {
            $0.uuid = .incrementing
            $0.automaticSchedulingEffects.execute = { command, _, _ in
                commands.withValue { $0.append(command) }
                return SchedulingSnapshot(enabled: true, permissions: [], proposals: [], notifications: [])
            }
        }
        store.exhaustivity = .off
        await store.send(.showPermissionPicker(.settings))
        #expect(store.state.permissionPicker?.proposalsEnabled == false)
        await store.send(.permissionPicker(.presented(.enableTapped)))
        await store.receive(\.permissionPicker.presented.delegate.enableProposals)
        await store.receive(\.automaticScheduling.send)
        await store.receive(\.automaticScheduling.mutationCompleted)
        #expect(commands.value == [.settings(true)])
        #expect(store.state.permissionPicker?.proposalsEnabled == true)
    }

    @Test("ログアウトでピッカーを破棄する")
    func logoutDiscardsPicker() async {
        let store = TestStore(initialState: rootState()) { AppFeature() }
        store.exhaustivity = .off
        await store.send(.showPermissionPicker(.settings))
        await store.send(.logoutCompleted)
        #expect(store.state.permissionPicker == nil)
        #expect(store.state.permissionPickerOrigin == nil)
    }
}
