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
        /// The confirmation that friends see one's free time, offered once per launch until confirmed (10.3).
        var promptPresented = false
        var promptShown = false
        var isAcknowledging = false
        var acknowledgeFailed = false
    }

    enum Action: Equatable {
        /// Starts loading for `owner`; a different owner drops the previous owner's hints.
        case activate(String)
        case refresh
        case loaded(HintSnapshot?, owner: String, revision: Int)
        case acknowledgeTapped
        /// 「あとで」: nothing is shared until the person confirms.
        case postponeTapped
        /// Opened again from a friend's profile.
        case promptRequested
        case acknowledged(owner: String)
        case acknowledgeFailed(owner: String)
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
                if snapshot?.acknowledged == false, !state.promptShown {
                    state.promptShown = true
                    state.promptPresented = true
                }
                return .none

            case .postponeTapped:
                guard !state.isAcknowledging else { return .none }
                state.promptPresented = false
                state.acknowledgeFailed = false
                return .none

            case .promptRequested:
                guard state.snapshot?.acknowledged == false else { return .none }
                state.promptPresented = true
                return .none

            case .acknowledgeTapped:
                guard let owner = state.ownerID, state.promptPresented, !state.isAcknowledging else { return .none }
                state.isAcknowledging = true
                state.acknowledgeFailed = false
                return .run { send in
                    do {
                        try await effects.acknowledge(owner)
                        await send(.acknowledged(owner: owner))
                    } catch {
                        await send(.acknowledgeFailed(owner: owner))
                    }
                }

            case let .acknowledged(owner):
                guard state.ownerID == owner else { return .none }
                state.isAcknowledging = false
                state.promptPresented = false
                return .send(.refresh)

            case let .acknowledgeFailed(owner):
                guard state.ownerID == owner else { return .none }
                // The sheet stays until the confirmation is saved; the button retries.
                state.isAcknowledging = false
                state.acknowledgeFailed = true
                return .none
            }
        }
    }
}
