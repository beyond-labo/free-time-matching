import ComposableArchitecture
import Foundation

/// The signed-in user's hints for Home (invitation-hints 4.8, 4.9). Only the latest load counts;
/// a failed load leaves no hints, so the 「合いそう」 section disappears without blocking the card.
@Reducer
struct InvitationHintFeature {
    @ObservableState
    struct State: Equatable {
        var ownerID: String?
        var revision = 0
        var snapshot: HintSnapshot?
        /// The notice that friends see one's free time, shown until it has been closed once (10.3).
        var promptPresented = false
        var promptShown = false
        /// The value of 「友達に暇を見せる」 being saved (10.4).
        var savingVisibility: Bool?
        var visibilityFailed = false

        var isVisible: Bool { savingVisibility ?? snapshot?.visibleToFriends ?? true }
    }

    enum Action: Equatable {
        /// Starts loading for `owner`; a different owner drops the previous owner's hints.
        case activate(String)
        case refresh
        case loaded(HintSnapshot?, owner: String, revision: Int)
        /// The notice was closed, by its button or a swipe.
        case noticeClosed
        case visibilityToggled(Bool)
        case visibilitySaved(Bool, owner: String)
        case visibilityFailed(owner: String)
    }

    @Dependency(\.invitationHintEffects) var effects

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case let .activate(owner):
                if state.ownerID != owner {
                    let revision = state.revision + 1
                    state = State()
                    state.ownerID = owner
                    state.revision = revision
                }
                return .send(.refresh)

            case .refresh:
                guard let owner = state.ownerID else { return .none }
                state.revision += 1
                let revision = state.revision
                // Loads are not cancelled by a newer one: two started together may begin in either order, and the
                // older could cancel the newer, leaving no result. The revision alone decides which one counts.
                return .run { send in
                    do { await send(.loaded(try await effects.load(owner), owner: owner, revision: revision)) }
                    catch is CancellationError { }
                    catch { await send(.loaded(nil, owner: owner, revision: revision)) }
                }

            case let .loaded(snapshot, owner, revision):
                guard state.ownerID == owner, state.revision == revision else { return .none }
                state.snapshot = snapshot
                if snapshot?.acknowledged == false, !state.promptShown {
                    state.promptShown = true
                    state.promptPresented = true
                }
                return .none

            case .noticeClosed:
                guard let owner = state.ownerID, state.promptPresented else { return .none }
                state.promptPresented = false
                // If this is not saved, the notice comes back at the next launch.
                return .run { _ in try? await effects.acknowledge(owner) }

            case let .visibilityToggled(visible):
                guard let owner = state.ownerID, state.snapshot != nil, state.savingVisibility == nil,
                      state.isVisible != visible else { return .none }
                state.savingVisibility = visible
                state.visibilityFailed = false
                return .run { send in
                    do {
                        try await effects.setVisible(visible, owner)
                        await send(.visibilitySaved(visible, owner: owner))
                    } catch {
                        await send(.visibilityFailed(owner: owner))
                    }
                }

            case let .visibilitySaved(visible, owner):
                guard state.ownerID == owner else { return .none }
                state.savingVisibility = nil
                state.snapshot?.visibleToFriends = visible
                // Loads again, which also drops a load that started before the change.
                return .send(.refresh)

            case let .visibilityFailed(owner):
                guard state.ownerID == owner else { return .none }
                state.savingVisibility = nil
                state.visibilityFailed = true
                // The change may have been saved although the answer was lost: show what the server has.
                return .send(.refresh)
            }
        }
    }
}
