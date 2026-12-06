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
    }

    enum Action: Equatable {
        /// Starts loading for `owner`; a different owner drops the previous owner's hints.
        case activate(String)
        case refresh
        case loaded(HintSnapshot?, owner: String, revision: Int)
    }

    private enum CancelID { case load }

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
                return .run { send in
                    do { await send(.loaded(try await effects.load(owner), owner: owner, revision: revision)) }
                    catch is CancellationError { }
                    catch { await send(.loaded(nil, owner: owner, revision: revision)) }
                }
                .cancellable(id: CancelID.load, cancelInFlight: true)

            case let .loaded(snapshot, owner, revision):
                guard state.ownerID == owner, state.revision == revision else { return .none }
                state.snapshot = snapshot
                return .none
            }
        }
    }
}
