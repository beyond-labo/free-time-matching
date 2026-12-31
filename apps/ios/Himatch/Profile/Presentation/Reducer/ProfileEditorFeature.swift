import ComposableArchitecture
import Foundation

/// Changes the name and icon after signing up. Opened from the settings sheet.
@Reducer
struct ProfileEditorFeature {
    @ObservableState
    struct State: Equatable {
        let owner: String
        let isDemo: Bool
        var nickname: String
        var icon: ProfileIconChoice
        var message: String?
        var isSaving = false

        init(owner: String, isDemo: Bool, nickname: String, iconKey: String) {
            self.owner = owner
            self.isDemo = isDemo
            self.nickname = nickname
            icon = .icon(ProfileIcon(key: iconKey) ?? .standard)
        }
    }

    enum Action: Equatable {
        case nicknameChanged(String)
        case iconChosen(ProfileIconChoice)
        case saveTapped
        case saveFailed(String)
        case cancelTapped
        case delegate(Delegate)

        enum Delegate: Equatable {
            case saved(nickname: String, iconKey: String)
            case authenticationRejected(String)
        }
    }

    @Dependency(\.profileClient) var profileClient
    @Dependency(\.authenticationClient) var authenticationClient
#if DEBUG
    @Dependency(\.demoScenarioClient) var demoScenarioClient
#endif
    @Dependency(\.dismiss) var dismiss

    var body: some ReducerOf<Self> {
        Reduce { state, action in
            switch action {
            case let .nicknameChanged(value):
                if value != state.nickname { state.message = nil }
                state.nickname = value
                return .none

            case let .iconChosen(choice):
                state.icon = choice
                state.message = nil
                return .none

            case .saveTapped:
                guard !state.isSaving else { return .none }
                let nickname: String
                do { nickname = try ProfilePolicy.validatedNickname(state.nickname) }
                catch {
                    state.message = error.localizedDescription
                    return .none
                }
                state.message = nil
                state.isSaving = true
                return save(nickname, state.icon, owner: state.owner, isDemo: state.isDemo)

            case let .saveFailed(message):
                state.isSaving = false
                state.message = message
                return .none

            case .cancelTapped:
                return .run { _ in await dismiss() }

            case .delegate:
                return .none
            }
        }
    }

    private func save(_ nickname: String, _ icon: ProfileIconChoice, owner: String, isDemo: Bool) -> Effect<Action> {
#if DEBUG
        if isDemo {
            guard case let .icon(icon) = icon else { return .none }
            return .run { [client = demoScenarioClient.business] send in
                do {
                    let snapshot = try await client.saveProfile(nickname, icon.key)
                    await send(.delegate(.saved(nickname: snapshot.profileName, iconKey: snapshot.profileIcon)))
                } catch {
                    await send(.saveFailed(error.localizedDescription))
                }
            }
        }
#endif
        return .run { send in
            do {
                guard let session = try await authenticationClient.restoreSession(), session.userID == owner else {
                    await send(.saveFailed("サインイン状態を確認できません。もう一度お試しください。"))
                    return
                }
                let profile = try await profileClient.put(nickname, icon, session.accessToken)
                await send(.delegate(.saved(nickname: profile.nickname, iconKey: profile.icon.key)))
            } catch {
                if let message = authenticationRejectionMessage(error) {
                    await send(.delegate(.authenticationRejected(message)))
                } else {
                    await send(.saveFailed(error.localizedDescription))
                }
            }
        }
    }
}
