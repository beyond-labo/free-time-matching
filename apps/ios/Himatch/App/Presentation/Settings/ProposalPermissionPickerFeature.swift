import ComposableArchitecture
import Foundation

/// 「提案してよい友達」: choose friends in one list and save only the changes (ios-first-match-flow 14.3–14.6).
/// Each change is sent with the existing per-friend `permission` command, one after another; there is no bulk API.
@Reducer
struct ProposalPermissionPickerFeature {
    /// Where the picker was opened; only that NavigationStack shows it.
    enum Origin: Equatable, Sendable {
        case settings
        case friendProfile
    }

    @ObservableState
    struct State: Equatable {
        /// Automatic-proposal owner when the picker opened (user ID or `demo`).
        var owner: String
        var friends: [FriendProfile]
        /// Permissions already saved on the server.
        var saved: Set<UUID>
        /// The selection on screen.
        var selected: Set<UUID>
        /// One operation ID per friend, reused when the same change is retried.
        var operationIDs: [UUID: UUID] = [:]
        var isSaving = false
        var failedIDs: Set<UUID> = []
        var latestSnapshot: SchedulingSnapshot?
        /// Mirrors the global switch so the off notice updates after 「オンにする」 (14.5).
        var proposalsEnabled: Bool

        init(owner: String, friends: [FriendProfile], scheduling: SchedulingSnapshot) {
            self.owner = owner
            self.friends = friends
            proposalsEnabled = scheduling.enabled
            let permitted = Set(friends.filter { scheduling.permits($0.id) }.map(\.id))
            saved = permitted
            selected = permitted
        }

        var hasChanges: Bool { selected != saved }
        var allSelected: Bool { !friends.isEmpty && selected.count == friends.count }
        /// Changes still to send, in the friends' display order.
        var changes: [(UUID, Bool)] {
            friends.compactMap { friend in
                let wanted = selected.contains(friend.id)
                return wanted == saved.contains(friend.id) ? nil : (friend.id, wanted)
            }
        }
    }

    enum Action: Equatable {
        case toggled(UUID)
        case allToggled
        case saveTapped
        case saved(UUID, enabled: Bool, SchedulingSnapshot)
        case saveFailed(UUID, SchedulingFailure)
        case saveFinished
        case enableTapped
        case closeTapped
        case delegate(Delegate)

        @CasePathable
        enum Delegate: Equatable {
            case saved(SchedulingSnapshot?)
            case enableProposals
            case authenticationInvalidated
            case close
        }
    }

    @Dependency(\.automaticSchedulingEffects) var effects
    @Dependency(\.uuid) var uuid

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case let .toggled(id):
                guard !state.isSaving, state.friends.contains(where: { $0.id == id }) else { return .none }
                if state.selected.contains(id) { state.selected.remove(id) } else { state.selected.insert(id) }
                return .none

            case .allToggled:
                guard !state.isSaving else { return .none }
                state.selected = state.allSelected ? [] : Set(state.friends.map(\.id))
                return .none

            case .saveTapped:
                guard state.hasChanges, !state.isSaving else { return .none }
                state.isSaving = true
                state.failedIDs = []
                let changes = state.changes
                for (id, _) in changes where state.operationIDs[id] == nil { state.operationIDs[id] = uuid() }
                let operations = changes.map { ($0.0, $0.1, state.operationIDs[$0.0]!) }
                let owner = state.owner
                return .run { [effects] send in
                    // Sequential on purpose: a failure does not stop the rest, and each result is counted.
                    for (id, enabled, operationID) in operations {
                        do {
                            let snapshot = try await effects.execute(.permission(id, enabled), operationID, owner)
                            await send(.saved(id, enabled: enabled, snapshot))
                        } catch is CancellationError {
                            return
                        } catch {
                            await send(.saveFailed(id, error as? SchedulingFailure ?? .unavailable))
                        }
                    }
                    await send(.saveFinished)
                }

            case let .saved(id, enabled, snapshot):
                if enabled { state.saved.insert(id) } else { state.saved.remove(id) }
                state.operationIDs[id] = nil
                state.latestSnapshot = snapshot
                return .none

            case let .saveFailed(id, failure):
                state.failedIDs.insert(id)
                if failure == .unauthorized {
                    state.isSaving = false
                    return .send(.delegate(.authenticationInvalidated))
                }
                // The server state moved on: a retry needs a new operation for this friend.
                if failure == .conflict || failure == .rejected { state.operationIDs[id] = nil }
                return .none

            case .saveFinished:
                state.isSaving = false
                guard state.failedIDs.isEmpty else { return .none }
                return .send(.delegate(.saved(state.latestSnapshot)))

            case .enableTapped:
                return .send(.delegate(.enableProposals))

            case .closeTapped:
                guard !state.isSaving else { return .none }
                return .send(.delegate(.close))

            case .delegate:
                return .none
            }
        }
    }
}
