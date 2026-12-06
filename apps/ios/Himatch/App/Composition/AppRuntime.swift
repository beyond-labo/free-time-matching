import ComposableArchitecture
import Foundation
import Supabase
import UIKit

/// One real dependency graph for the app and system actions. Demo dependencies
/// are injected only after an explicit in-app demo action.
@MainActor
final class AppRuntime {
    static let shared = AppRuntime()
    let authentication: AuthenticationClient
    let profile: ProfileClient
    let deletion: AccountDeletionClient
    let friendship: FriendshipClient
    let availability: BackendAvailabilityAdapter
    let hosting: BackendHostingAdapter
    let scheduling: AutomaticSchedulingUseCase
    let notificationDevices: NotificationDeviceRepository
    let invitationHints: InvitationHintRepository
    let safety: SafetyRepository
    let pushEnvironment: String?
    private let notificationDeviceWriter = NotificationDeviceWriter()
    let deletionStore = KeychainDeletionStatusTokenStore().client()
    let handoff = SystemActionHandoffCoordinator()

    init(bundle: Bundle = .main) {

        pushEnvironment = try? PushEnvironment.apiValue(bundle.object(forInfoDictionaryKey: "HIMATCH_APNS_ENVIRONMENT") as? String)

        do {
            let configuration = try AppConfiguration(bundle: bundle)
            let supabase = SupabaseClient(
                supabaseURL: configuration.supabaseURL,
                supabaseKey: configuration.supabasePublishableKey
            )
            authentication = SupabaseAuthenticationAdapter(supabase: supabase).client()
            profile = BackendProfileAdapter(baseURL: configuration.apiBaseURL).client()
            deletion = BackendAccountDeletionAdapter(baseURL: configuration.apiBaseURL).client()
            friendship = BackendFriendshipAdapter(baseURL: configuration.apiBaseURL).client()
            availability = BackendAvailabilityAdapter(baseURL: configuration.apiBaseURL)
            hosting = BackendHostingAdapter(baseURL: configuration.apiBaseURL)
            scheduling = AutomaticSchedulingUseCase(repository: BackendAutomaticSchedulingAdapter(baseURL: configuration.apiBaseURL).repository())
            notificationDevices = BackendNotificationDeviceAdapter(baseURL: configuration.apiBaseURL).repository()
            invitationHints = BackendInvitationHintAdapter(baseURL: configuration.apiBaseURL).repository()
            safety = BackendSafetyAdapter(baseURL: configuration.apiBaseURL).repository()
        } catch {
            let message = error.localizedDescription
            authentication = .unconfigured(message)
            profile = .unconfigured(message)
            deletion = .unconfigured(message)
            friendship = .unconfigured(message)
            availability = BackendAvailabilityAdapter(baseURL: URL(string: "https://invalid.local/")!)
            hosting = BackendHostingAdapter(baseURL: URL(string: "https://invalid.local/")!)
            scheduling = AutomaticSchedulingUseCase(repository: BackendAutomaticSchedulingAdapter(baseURL: URL(string: "https://invalid.local/")!).repository())
            notificationDevices = BackendNotificationDeviceAdapter(baseURL: URL(string: "https://invalid.local/")!).repository()
            invitationHints = BackendInvitationHintAdapter(baseURL: URL(string: "https://invalid.local/")!).repository()
            safety = BackendSafetyAdapter(baseURL: URL(string: "https://invalid.local/")!).repository()
        }

    }

    lazy var systemActions: SystemActionService = {
        let authentication = authentication
        let profile = profile
        let friendship = friendship
        let availability = availability
        let hosting = hosting
        let deletionStore = deletionStore
        let directory = URL.applicationSupportDirectory.appending(path: "SystemActions", directoryHint: .isDirectory)
        return SystemActionService(dependencies: SystemActionDependencies(
            authenticatedOwner: {
                if try deletionStore.load() != nil || deletionStore.loadOperationID() != nil {
                    throw SystemActionAccessError.accountStopped
                }
                guard let session = try await authentication.restoreSession() else {
                    throw SystemActionAccessError.needsAuthentication
                }
                guard let ownProfile = try await profile.get(session.accessToken) else {
                    throw SystemActionAccessError.profileRequired
                }
                guard ownProfile.userID == session.userID else { throw SystemActionAccessError.accountChanged }
                return session.userID
            },
            businessClientForOwner: { owner in
                Self.productionBusiness(authentication: authentication, availability: availability, hosting: hosting, expectedUserID: owner, includeAvailabilitySnapshot: false, accessGate: {
                    if try deletionStore.load() != nil || deletionStore.loadOperationID() != nil {
                        throw SystemActionAccessError.accountStopped
                    }
                })
            },
            friendsForOwner: { owner in
                guard let session = try await authentication.restoreSession(), session.userID == owner else {
                    throw SystemActionAccessError.accountChanged
                }
                return try await friendship.load(session.accessToken).friends
            },
            protectedDataAvailable: { await MainActor.run { UIApplication.shared.isProtectedDataAvailable } },
            journal: SystemActionJournal(directory: directory).client,
            restoredOwnerID: { try await authentication.restoreSession()?.userID }
        ))
    }()

    var business: HimatchClient {
        Self.productionBusiness(authentication: authentication, availability: availability, hosting: hosting)
    }

    var schedulingEffects: AutomaticSchedulingEffects {
        let scheduling = scheduling
        let token = ownerAccessToken(failure: SchedulingFailure.unauthorized)
        return .init(
            load: { owner in try await scheduling.load(token: token(owner)) },
            execute: { command, operationID, owner in
                try await scheduling.execute(command, operationID: operationID, token: token(owner))
            }
        )
    }

    var invitationHintEffects: InvitationHintEffects {
        .live(repository: invitationHints, accessToken: ownerAccessToken(failure: InvitationHintFailure.unauthorized))
    }

    var safetyEffects: SafetyEffects {
        .live(repository: safety, accessToken: ownerAccessToken(failure: SafetyFailure.unauthorized))
    }

    var notificationEffects: NotificationEffects {
        .live(
            push: PushRegistrationAdapter.shared.client,
            repository: notificationDevices,
            environment: pushEnvironment,
            accessToken: ownerAccessToken(failure: NotificationFailure.unauthorized),
            writer: notificationDeviceWriter,
            openedNotifications: { AsyncStream { continuation in
                let task = Task { @MainActor in
                    for await opened in OpenedNotificationCenter.shared.stream() { continuation.yield(opened) }
                    continuation.finish()
                }
                continuation.onTermination = { _ in task.cancel() }
            } }
        )
    }

    /// The current session's access token, only while it belongs to `owner` and no account
    /// deletion is pending.
    private func ownerAccessToken(failure: some Error & Sendable) -> @Sendable (String) async throws -> String {
        let authentication = authentication
        let deletionStore = deletionStore
        return { expectedOwner in
            guard try deletionStore.load() == nil, try deletionStore.loadOperationID() == nil,
                  let session = try await authentication.restoreSession(), session.userID == expectedOwner else {
                throw failure
            }
            return session.accessToken
        }
    }

    func requestSystemActionHandoff(operationID: UUID) {
        handoff.request(operationID)
    }

    nonisolated static func productionBusiness(
        authentication: AuthenticationClient,
        availability: BackendAvailabilityAdapter,
        hosting: BackendHostingAdapter,
        expectedUserID: String? = nil,
        includeAvailabilitySnapshot: Bool = true,
        accessGate: @escaping @Sendable () throws -> Void = {}
    ) -> HimatchClient {
        var client = HimatchClient.productionPlaceholder
        client.loadAvailability = {
            guard let session = try await authentication.restoreSession() else {
                throw AuthenticationFailure.unavailable("サインイン状態を確認できません。もう一度お試しください。")
            }
            if let expectedUserID, session.userID != expectedUserID {
                throw SystemActionAccessError.accountChanged
            }
            try accessGate()
            return try await availability.load(accessToken: session.accessToken)
        }
        client.addAvailability = { slot in
            guard let session = try await authentication.restoreSession() else {
                throw AuthenticationFailure.unavailable("サインイン状態を確認できません。もう一度お試しください。")
            }
            if let expectedUserID, session.userID != expectedUserID {
                throw SystemActionAccessError.accountChanged
            }
            try accessGate()
            return AppSnapshot.empty(availability: try await availability.put(slot, accessToken: session.accessToken))
        }
        client.removeAvailability = { id in
            guard let session = try await authentication.restoreSession() else {
                throw AuthenticationFailure.unavailable("サインイン状態を確認できません。もう一度お試しください。")
            }
            if let expectedUserID, session.userID != expectedUserID {
                throw SystemActionAccessError.accountChanged
            }
            return AppSnapshot.empty(availability: try await availability.delete(id: id, accessToken: session.accessToken))
        }
        client.subtractAvailability = { interval, operationID in
            guard let session = try await authentication.restoreSession() else {
                throw AuthenticationFailure.unavailable("サインイン状態を確認できません。もう一度お試しください。")
            }
            if let expectedUserID, session.userID != expectedUserID {
                throw SystemActionAccessError.accountChanged
            }
            try accessGate()
            return AppSnapshot.empty(availability: try await availability.subtract(interval, operationID: operationID, accessToken: session.accessToken))
        }
        client.loadHostings = {
            guard let session = try await authentication.restoreSession() else {
                throw AuthenticationFailure.unavailable("サインイン状態を確認できません。もう一度お試しください。")
            }
            if let expectedUserID, session.userID != expectedUserID {
                throw SystemActionAccessError.accountChanged
            }
            return try await hosting.load(accessToken: session.accessToken)
        }
        client.createHosting = { draft in
            guard let session = try await authentication.restoreSession() else {
                throw AuthenticationFailure.unavailable("サインイン状態を確認できません。もう一度お試しください。")
            }
            if let expectedUserID, session.userID != expectedUserID {
                throw SystemActionAccessError.accountChanged
            }
            try accessGate()
            let created = try await hosting.create(draft, operationID: draft.operationID, accessToken: session.accessToken)
            let availabilitySlots = includeAvailabilitySnapshot ? try await availability.load(accessToken: session.accessToken) : []
            var snapshot = AppSnapshot.empty(availability: availabilitySlots)
            snapshot.hostings = created.isHostedByMe ? [created] : []
            snapshot.invitations = created.isHostedByMe ? [] : [created]
            return snapshot
        }
        client.respondInvitation = { id, status, intervals, operationID, version in
            guard let session = try await authentication.restoreSession() else {
                throw AuthenticationFailure.unavailable("サインイン状態を確認できません。もう一度お試しください。")
            }
            if let expectedUserID, session.userID != expectedUserID {
                throw SystemActionAccessError.accountChanged
            }
            let response = try await hosting.respond(id: id, status: status, intervals: intervals,
                                                    operationID: operationID, expectedVersion: version,
                                                    accessToken: session.accessToken)
            var snapshot = AppSnapshot.empty(availability: try await availability.load(accessToken: session.accessToken))
            snapshot.invitations = response.isHostedByMe ? [] : [response]
            snapshot.hostings = response.isHostedByMe ? [response] : []
            return snapshot
        }
        client.cancelHosting = { id, operationID, version in
            guard let session = try await authentication.restoreSession() else {
                throw AuthenticationFailure.unavailable("サインイン状態を確認できません。もう一度お試しください。")
            }
            if let expectedUserID, session.userID != expectedUserID {
                throw SystemActionAccessError.accountChanged
            }
            try accessGate()
            let cancelled = try await hosting.cancel(id: id, operationID: operationID, expectedVersion: version,
                                                     accessToken: session.accessToken)
            let slots = includeAvailabilitySnapshot ? try await availability.load(accessToken: session.accessToken) : []
            var snapshot = AppSnapshot.empty(availability: slots)
            snapshot.hostings = [cancelled]
            return snapshot
        }
        return client
    }
}
