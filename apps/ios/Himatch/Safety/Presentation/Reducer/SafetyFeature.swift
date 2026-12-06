import ComposableArchitecture
import Foundation

/// Reports, blocks and unblocks for the signed-in user (ios-safety-settings task 7). Each is its own
/// operation: reporting never blocks and blocking never reports (Requirement 2.1). An operation whose
/// result is unknown keeps its ID, so retrying cannot apply it twice (Requirements 1.5, 2.5).
@Reducer
struct SafetyFeature {
    /// Where the safety alerts are shown: the main screens, or the settings sheet on top of them.
    enum Surface: Equatable, Sendable { case main, settings }

    struct Pending: Equatable, Sendable {
        var command: SafetyCommand
        var operationID: UUID
    }

    enum Notice: Equatable, Sendable {
        /// A report was accepted; its operation ID is the receipt (Requirement 1.4).
        case reported(receipt: String, userID: UUID, name: String)
        case blocked(name: String)
        case unblocked(name: String)
        case failed(String, retryable: Bool)
    }

    @ObservableState
    struct State: Equatable {
        var ownerID: String?
        var surface: Surface = .main
        var pending: Pending?
        var isSending = false
        var notice: Notice?
        /// The person whose block waits for confirmation of its fixed effect (Requirement 2.2).
        var blockConfirmation: BlockConfirmation?
        var unblockConfirmation: BlockedPerson?
        var blocked: [BlockedPerson]?
        var isLoadingBlocked = false
        var blockedLoadFailed = false
    }

    struct BlockConfirmation: Equatable, Sendable {
        var userID: UUID
        var name: String
    }

    enum Action: Equatable {
        case activate(String)
        case reset
        case reportTapped(ReportTarget, SafetyReportReason, Surface)
        case blockTapped(userID: UUID, name: String, Surface)
        case blockConfirmed
        case blockCancelled
        case unblockTapped(BlockedPerson)
        case unblockConfirmed
        case unblockCancelled
        case retryTapped
        case noticeDismissed
        case completed(Pending, owner: String)
        case failed(Pending, SafetyFailure, owner: String)
        case loadBlocked
        case blockedLoaded([BlockedPerson]?, owner: String)
        case delegate(Delegate)

        @CasePathable
        enum Delegate: Equatable {
            /// Relationships, invitations or hints may have changed: the owning features reload (Requirement 2.6).
            case relationshipsChanged
            case authenticationInvalidated
        }
    }

    private enum CancelID { case send, list }

    @Dependency(\.safetyEffects) var effects
    @Dependency(\.uuid) var uuid

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case let .activate(owner):
                if state.ownerID != owner { state = State(ownerID: owner) }
                return .none

            case .reset:
                state = State()
                return .merge(.cancel(id: CancelID.send), .cancel(id: CancelID.list))

            case let .reportTapped(target, reason, surface):
                state.surface = surface
                return start(.report(target, reason), &state)

            case let .blockTapped(userID, name, surface):
                state.surface = surface
                state.blockConfirmation = BlockConfirmation(userID: userID, name: name)
                return .none

            case .blockConfirmed:
                guard let confirmation = state.blockConfirmation else { return .none }
                state.blockConfirmation = nil
                return start(.block(userID: confirmation.userID, name: confirmation.name), &state)

            case .blockCancelled:
                state.blockConfirmation = nil
                return .none

            case let .unblockTapped(person):
                state.surface = .settings
                state.unblockConfirmation = person
                return .none

            case .unblockConfirmed:
                guard let person = state.unblockConfirmation else { return .none }
                state.unblockConfirmation = nil
                return start(.unblock(userID: person.id, name: person.nickname), &state)

            case .unblockCancelled:
                state.unblockConfirmation = nil
                return .none

            case .retryTapped:
                guard let pending = state.pending else { return .none }
                state.notice = nil
                return start(pending.command, &state)

            case .noticeDismissed:
                state.notice = nil
                return .none

            case let .completed(pending, owner):
                guard state.ownerID == owner, state.pending == pending else { return .none }
                state.pending = nil
                state.isSending = false
                switch pending.command {
                case let .report(target, _):
                    state.notice = .reported(receipt: Self.receipt(pending.operationID), userID: target.userID, name: target.name)
                    return .none
                case let .block(_, name):
                    state.notice = .blocked(name: name)
                    return .merge(.send(.delegate(.relationshipsChanged)), state.blocked == nil ? .none : .send(.loadBlocked))
                case let .unblock(userID, name):
                    state.notice = .unblocked(name: name)
                    state.blocked = state.blocked?.filter { $0.id != userID }
                    return .send(.delegate(.relationshipsChanged))
                }

            case let .failed(pending, failure, owner):
                guard state.ownerID == owner, state.pending == pending else { return .none }
                state.isSending = false
                switch failure {
                case .unauthorized:
                    state.pending = nil
                    return .send(.delegate(.authenticationInvalidated))
                case .ambiguous:
                    // Not shown as accepted; the retry sends the same operation ID (Requirement 1.5).
                    state.notice = .failed("通信を確認できませんでした。", retryable: true)
                case .deletionInProgress:
                    state.pending = nil
                    state.notice = .failed("アカウントの削除手続き中です。", retryable: false)
                case .unavailable:
                    state.pending = nil
                    state.notice = .failed("この操作はできません。", retryable: false)
                case .conflict:
                    state.pending = nil
                    state.notice = .failed("別の操作と重なりました。もう一度操作してください。", retryable: false)
                }
                return .none

            case .loadBlocked:
                guard let owner = state.ownerID else { return .none }
                state.isLoadingBlocked = true
                state.blockedLoadFailed = false
                return .run { send in
                    do { await send(.blockedLoaded(try await effects.listBlocked(owner), owner: owner)) }
                    catch is CancellationError { }
                    catch { await send(.blockedLoaded(nil, owner: owner)) }
                }
                .cancellable(id: CancelID.list, cancelInFlight: true)

            case let .blockedLoaded(people, owner):
                guard state.ownerID == owner else { return .none }
                state.isLoadingBlocked = false
                if let people {
                    state.blocked = people
                } else {
                    state.blockedLoadFailed = true
                }
                return .none

            case .delegate:
                return .none
            }
        }
    }

    /// Reuses the pending operation ID when the same command is sent again after an unknown result.
    private func start(_ command: SafetyCommand, _ state: inout State) -> Effect<Action> {
        guard let owner = state.ownerID, !state.isSending else { return .none }
        let pending = state.pending?.command == command ? state.pending! : Pending(command: command, operationID: uuid())
        state.pending = pending
        state.isSending = true
        state.notice = nil
        return .run { send in
            do {
                try await effects.execute(pending.command, pending.operationID, owner)
                await send(.completed(pending, owner: owner))
            } catch is CancellationError {
            } catch let failure as SafetyFailure {
                await send(.failed(pending, failure, owner: owner))
            } catch {
                await send(.failed(pending, .ambiguous, owner: owner))
            }
        }
        .cancellable(id: CancelID.send)
    }

    /// A short, readable form of the operation ID that identifies the stored report.
    static func receipt(_ operationID: UUID) -> String {
        String(operationID.uuidString.replacingOccurrences(of: "-", with: "").prefix(8))
    }
}
