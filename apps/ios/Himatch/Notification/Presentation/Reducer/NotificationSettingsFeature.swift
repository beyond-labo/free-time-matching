import ComposableArchitecture
import Foundation
import UIKit

/// The 通知 section of the settings sheet. One switch for the whole app, not per feature (6.1).
@Reducer
struct NotificationSettingsFeature {
    @ObservableState
    struct State: Equatable {
        var owner: String?
        var status: NotificationSettingStatus?
        var isWorking = false
        /// The last failed write, kept for the inline retry. A failure never flips the switch (6.7).
        var failedOperation: Operation?

        enum Operation: Equatable { case enable, disable }

        var isOn: Bool { status == .on || status == .deniedBySystem }
    }

    enum Action: Equatable {
        case appeared(owner: String)
        case reset
        case toggled(Bool)
        case retryTapped
        case openSystemSettingsTapped
        case statusLoaded(NotificationSettingStatus, owner: String)
        case completed(NotificationSettingStatus, owner: String)
        case failed(State.Operation, NotificationFailure, owner: String)
        case delegate(Delegate)
        enum Delegate: Equatable { case authenticationInvalidated }
    }

    @Dependency(\.notificationEffects) var effects
    @Dependency(\.openURL) var openURL

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case let .appeared(owner):
                if state.owner != owner { state = State(owner: owner) }
                return .run { send in await send(.statusLoaded(await effects.status(owner), owner: owner)) }
            case .reset:
                state = State()
                return .none
            case let .toggled(isOn):
                return perform(isOn ? .enable : .disable, &state)
            case .retryTapped:
                guard let operation = state.failedOperation else { return .none }
                return perform(operation, &state)
            case .openSystemSettingsTapped:
                return .run { _ in
                    guard let url = URL(string: await MainActor.run { UIApplication.openSettingsURLString }) else { return }
                    await openURL(url)
                }
            case let .statusLoaded(status, owner):
                guard state.owner == owner, !state.isWorking else { return .none }
                state.status = status
                return .none
            case let .completed(status, owner):
                guard state.owner == owner else { return .none }
                state.isWorking = false
                state.failedOperation = nil
                state.status = status
                return .none
            case let .failed(operation, failure, owner):
                guard state.owner == owner else { return .none }
                state.isWorking = false
                if failure == .unauthorized {
                    state.failedOperation = nil
                    return .send(.delegate(.authenticationInvalidated))
                }
                state.failedOperation = operation
                return .none
            case .delegate:
                return .none
            }
        }
    }

    private func perform(_ operation: State.Operation, _ state: inout State) -> Effect<Action> {
        guard let owner = state.owner, !state.isWorking else { return .none }
        state.isWorking = true
        state.failedOperation = nil
        return .run { send in
            do {
                switch operation {
                case .enable: await send(.completed(try await effects.enable(owner), owner: owner))
                case .disable:
                    try await effects.disable(owner)
                    await send(.completed(.off, owner: owner))
                }
            } catch {
                await send(.failed(operation, error as? NotificationFailure ?? .unavailable, owner: owner))
            }
        }
    }
}
