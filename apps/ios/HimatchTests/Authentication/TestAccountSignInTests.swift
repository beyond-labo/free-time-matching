import ComposableArchitecture
import Foundation
import Testing
@testable import Himatch

@Suite("STG test account configuration")
struct TestAccountConfigurationTests {
    @Test("Space-separated emails and one shared password become lettered test users")
    func readsAccounts() {
        let accounts = TestAccountConfiguration.accounts(values: [
            "HIMATCH_TEST_ACCOUNT_EMAILS": " qa-a@example.test  qa-b@example.test ",
            "HIMATCH_TEST_ACCOUNT_PASSWORD": "pass-word-1",
        ])
        #expect(accounts.map(\.label) == ["テストユーザー A", "テストユーザー B"])
        #expect(accounts.map(\.email) == ["qa-a@example.test", "qa-b@example.test"])
        #expect(accounts.allSatisfy { $0.password == "pass-word-1" })
        #expect(accounts.map(\.id) == accounts.map(\.email))
    }

    @Test("Missing, unexpanded, partial or blank values hide the entry", arguments: [
        [String: String](),
        ["HIMATCH_TEST_ACCOUNT_EMAILS": "$(HIMATCH_TEST_ACCOUNT_EMAILS)", "HIMATCH_TEST_ACCOUNT_PASSWORD": "$(HIMATCH_TEST_ACCOUNT_PASSWORD)"],
        ["HIMATCH_TEST_ACCOUNT_EMAILS": "qa-a@example.test"],
        ["HIMATCH_TEST_ACCOUNT_EMAILS": "   ", "HIMATCH_TEST_ACCOUNT_PASSWORD": "pass-word-1"],
        ["HIMATCH_TEST_ACCOUNT_EMAILS": "qa-a@example.test", "HIMATCH_TEST_ACCOUNT_PASSWORD": ""],
    ])
    func hidesWhenNotConfigured(values: [String: String]) {
        #expect(TestAccountConfiguration.accounts(values: values).isEmpty)
    }

    @Test("Printing a test user never shows the password")
    func descriptionHidesPassword() {
        let account = TestAccount(label: "テストユーザー A", email: "qa-a@example.test", password: "secret-pass")
        #expect(!String(describing: account).contains("secret-pass"))
        #expect(!String(reflecting: account).contains("secret-pass"))
        #expect(!"\(account)".contains("secret-pass"))
        var dumped = ""
        customDump(account, to: &dumped)
        #expect(!dumped.contains("secret-pass"))
        #expect(dumped.contains("qa-a@example.test"))
    }
}

@MainActor
@Suite("STG test account sign-in")
struct TestAccountSignInTests {
    private let accountA = TestAccount(label: "テストユーザー A", email: "qa-a@example.test", password: "pass-a")
    private let accountB = TestAccount(label: "テストユーザー B", email: "qa-b@example.test", password: "pass-b")

    private func state() -> AppFeature.State {
        var state = AppFeature.State()
        state.route = .onboarding
        state.testAccounts = [accountA, accountB]
        return state
    }

    @Test("Choosing a test user signs in with that account and continues the normal authenticated flow")
    func signsInWithChosenAccount() async {
        let chosen = LockIsolated<TestAccount?>(nil)
        let session = AuthenticationSession(userID: "user-b", accessToken: "access-b")
        var initial = state()
        initial.isDemo = true
        let store = TestStore(initialState: initial) {
            AppFeature()
        } withDependencies: {
            $0.authenticationClient = AuthenticationClient(
                restoreSession: { nil },
                signInWithApple: { _ in throw AuthenticationFailure.invalidAppleCredential },
                signInWithTestAccount: { account in
                    chosen.setValue(account)
                    return session
                },
                signOut: {},
                stateChanges: { AsyncStream { $0.finish() } }
            )
            $0.profileClient = ProfileClient.unconfigured("profile is not under test")
        }
        store.exhaustivity = .off

        await store.send(.testAccountSignInTapped(accountB.id)) {
            $0.isDemo = false
            $0.isLoading = true
        }
        await store.receive(\.authenticationSucceeded) {
            $0.authenticationSession = session
        }
        #expect(chosen.value == accountB)
    }

    @Test("A failed test-user sign-in shows a retryable error and stays signed out")
    func failureStaysSignedOut() async {
        let store = TestStore(initialState: state()) {
            AppFeature()
        } withDependencies: {
            $0.authenticationClient = AuthenticationClient(
                restoreSession: { nil },
                signInWithApple: { _ in throw AuthenticationFailure.invalidAppleCredential },
                signInWithTestAccount: { _ in throw AuthenticationFailure.invalidTestAccount },
                signOut: {},
                stateChanges: { AsyncStream { $0.finish() } }
            )
        }

        await store.send(.testAccountSignInTapped(accountA.id)) {
            $0.isLoading = true
        }
        await store.receive(\.operationFailed) {
            $0.isLoading = false
            $0.alertMessage = AuthenticationFailure.invalidTestAccount.localizedDescription
        }
        #expect(store.state.authenticationSession == nil)
        #expect(store.state.route == .onboarding)
    }

    @Test("An unknown test-user id is ignored")
    func unknownAccountIsIgnored() async {
        let store = TestStore(initialState: state()) {
            AppFeature()
        }
        await store.send(.testAccountSignInTapped("someone@example.test"))
    }

    @Test("Signing out keeps the test users so another one can be chosen")
    func signOutKeepsAccounts() async {
        var initial = state()
        initial.route = .main
        initial.authenticationSession = AuthenticationSession(userID: "user-a", accessToken: "access-a")
        initial.snapshot = .empty()
        let store = TestStore(initialState: initial) {
            AppFeature()
        } withDependencies: {
            $0.authenticationClient = AuthenticationClient(
                restoreSession: { nil },
                signInWithApple: { _ in throw AuthenticationFailure.invalidAppleCredential },
                signOut: {},
                stateChanges: { AsyncStream { $0.finish() } }
            )
            $0.notificationEffects = .unconfigured
        }
        store.exhaustivity = .off

        await store.send(.logoutTapped)
        await store.receive(\.logoutCompleted)
        #expect(store.state.route == .onboarding)
        #expect(store.state.authenticationSession == nil)
        #expect(store.state.testAccounts == [accountA, accountB])
    }
}
