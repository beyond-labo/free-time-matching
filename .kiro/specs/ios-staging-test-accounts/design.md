---
type: Design
title: "STG のテストユーザーでのサインインの設計"
description: "DEBUG ビルドだけのテストユーザー入口、資格情報の受け渡し、Supabase のメール・パスワード認証、運用手順の設計"
status: draft
sources:
  - id: requirements
    resource: ./requirements.md
    title: STG のテストユーザーでのサインインの要件
  - id: research
    resource: ./research.md
    title: 調査と判断
kiro:
  depends_on:
    - .kiro/specs/ios-staging-test-accounts/requirements.md
    - .kiro/specs/ios-app-foundation/requirements.md
    - apps/ios/Himatch/Authentication/Application/Port/AuthenticationClient.swift
    - apps/ios/Himatch/Authentication/Infrastructure/Supabase/SupabaseAuthenticationAdapter.swift
    - apps/ios/Himatch/App/Presentation/AppFeature.swift
    - apps/ios/Config/Himatch-Info.plist
    - docs/operations/supabase-auth.md
---

# Design Document

## Overview

**Purpose**: 開発者が DEBUG ビルドのサインイン画面から STG のテストユーザーを選び、Apple Account なしで Simulator ごとに別のアカウントでサインインできるようにする。[^requirements]
**Users**: アイマノの開発者が、2台の Simulator で友達申請からブロック・通報までの利用者間の流れを確かめるときに使う。
**Impact**: 認証の Port に DEBUG だけの操作を1つ足し、サインイン画面の DEBUG 欄に入口を足す。Release ビルド、Backend、DB、STG の Supabase の設定は変えない。運用手順の、STG のメール認証の記述を実態に合わせる。

### Goals

- テストユーザーのセッションを、Apple のセッションと同じ認証済みの状態として既存の流れ（プロフィール、3タブ、ログアウト、復元）に渡す。
- 資格情報を Git と Release ビルドに入れない。
- 2台での確認と、テストユーザーの管理を手順として残す。

### Non-Goals

- 利用者向けのメール・パスワード認証、アプリ内でのテストユーザーの作成・パスワード変更。
- テストユーザーのアプリ内アカウント削除（Apple の再認証が要るため、既存の削除の流れは変えない）。
- production のテストユーザー、Push 通知の確認、Android。

## Boundary Commitments

### This Spec Owns

- `AuthenticationClient.signInWithTestAccount`（DEBUG だけ）とその Supabase 実装。
- テストユーザーの資格情報の構成キー（`HIMATCH_TEST_ACCOUNT_EMAILS`、`HIMATCH_TEST_ACCOUNT_PASSWORD`）と読み取り（`TestAccountConfiguration`）。
- サインイン画面の DEBUG 欄のテストユーザー入口と、その操作（`AppFeature.Action.testAccountSignInTapped`）。
- STG のテストユーザーの運用手順（`docs/operations/staging-test-accounts.md`）と、`supabase-auth.md` の STG のメール認証の記述。

### Out of Boundary

- 認証済みになったあとの振る舞い（プロフィール、3タブ、ログアウト、セッションの復元と失効）は [ios-app-foundation](../ios-app-foundation/requirements.md) が持つ。この仕様は変えない。
- JWT の検証とアカウント削除は [backend-user-account-management](../backend-user-account-management/requirements.md) が持つ。
- DEBUG のデモ（端末内の疑似データ）は ios-first-match-flow のまま変えない。

### Allowed Dependencies

- Presentation → Application Port（`AuthenticationClient`）→ Infrastructure（`SupabaseAuthenticationAdapter`）の既存の向き。
- supabase-swift の `auth.signIn(email:password:)`。新しい依存パッケージは足さない。
- Composition（`AppRuntime`、`AppCompositionRoot`）が構成を読み、State と依存へ渡す。

### Revalidation Triggers

- `AuthenticationClient` の形が変わったとき（テストのスタブを含む）。
- `Himatch-Info.plist`、`Debug.xcconfig`、Release の build setting、CI の iOS ビルドに値を渡す方法が変わったとき。
- STG の Supabase で、メール認証、Confirm email、新規登録の設定が変わったとき。

## Architecture

### Existing Architecture Analysis

- Apple のサインインは `AppView` の `SignInWithAppleButton` → `AppFeature.appleAuthorizationCompleted` → `authenticationClient.signInWithApple` → `authenticationSucceeded(session)` の順に進み、以降はプロフィールの読み込みへ続く。
- `AuthenticationClient` は Supabase の `Session` を `AuthenticationSession(userID, accessToken)` に写す。Backend への呼び出しは `restoreSession()` から access token を得る。認証手段には依存しない。
- 構成値は `Himatch-Info.plist` の build setting 参照で受け取る。Debug は `Debug.xcconfig` 経由で Git 管理外の `Local.xcconfig` を読み、Release は base xcconfig を持たず CI が値を渡す。
- DEBUG のデモ入口は `#if DEBUG` でサインイン画面に置かれている。テストユーザーの入口も同じ欄に置く。

### Architecture Pattern & Boundary Map

```mermaid
flowchart LR
    Local["Local.xcconfig<br>(Git 管理外)"] --> Plist["Himatch-Info.plist<br>build setting"]
    Plist --> Config["TestAccountConfiguration<br>#if DEBUG"]
    Config --> Root["AppCompositionRoot<br>initialState.testAccounts"]
    Root --> View["AppView<br>DEBUG 欄の入口"]
    View --> Feature["AppFeature<br>testAccountSignInTapped"]
    Feature --> Port["AuthenticationClient<br>signInWithTestAccount"]
    Port --> Adapter["SupabaseAuthenticationAdapter<br>auth.signIn(email:password:)"]
    Adapter --> STG["Supabase Auth (STG)"]
    Feature --> Existing["authenticationSucceeded<br>(既存の流れ)"]
```

- 既存の Clean Architecture の向きを保ち、新しい層は作らない。
- 追加する型と処理はすべて `#if DEBUG` に閉じる。Release ではコンパイルされない。

### Technology Stack

| Layer | Choice / Version | Role in Feature | Notes |
|-------|------------------|-----------------|-------|
| iOS | SwiftUI / TCA 1.26.1 / Swift 6 / iOS 17 | 入口と状態 | 既存 |
| 認証 | supabase-swift（既存の固定版）`auth.signIn(email:password:)` | セッション取得 | 新しい依存なし[^research] |
| 構成 | xcconfig → Info.plist build setting | 資格情報の受け渡し | Debug だけ値が入る |
| STG | Supabase Auth（メール有効、Confirm email 有効、新規登録有効） | テストユーザーの保管 | 2026-12-12 時点で設定済み |

## File Structure Plan

### New Files

- `apps/ios/Himatch/Platform/Configuration/TestAccountConfiguration.swift` — `#if DEBUG`。Info.plist の値からテストユーザーの一覧を作る。値が欠けている、`$(` が残る、メールが空のときは空の一覧を返す（設定エラーにしない）。
- `apps/ios/HimatchTests/Authentication/TestAccountSignInTests.swift` — 構成の読み取りと、AppFeature の入口・成功・失敗・ログアウト後の再選択のテスト。
- `docs/operations/staging-test-accounts.md` — STG のテストユーザーの用意、資格情報の置き方、2台での確認順、漏えい時と未確認ユーザーの削除、制約。

### Modified Files

- `apps/ios/Himatch/Authentication/Domain/Model/AuthenticationModels.swift` — `#if DEBUG` の `TestAccount`（表示名、メール、パスワード）と、`AuthenticationFailure.invalidTestAccount`。
- `apps/ios/Himatch/Authentication/Application/Port/AuthenticationClient.swift` — `#if DEBUG` の `signInWithTestAccount: (TestAccount) async throws -> AuthenticationSession`。`unconfigured` も同様に設定エラーを返す。
- `apps/ios/Himatch/Authentication/Infrastructure/Supabase/SupabaseAuthenticationAdapter.swift` — `#if DEBUG` で `auth.signIn(email:password:)` を呼び、既存の `map(_:)` で写す。失敗は `invalidTestAccount`。
- `apps/ios/Himatch/App/Composition/AppRuntime.swift` — `#if DEBUG` で `testAccounts` を持つ（構成の読み取り失敗時は空）。
- `apps/ios/Himatch/App/Composition/AppCompositionRoot.swift` — `#if DEBUG` で `AppFeature.State(testAccounts:)` を初期状態に渡す。
- `apps/ios/Himatch/App/Presentation/AppFeature.swift` — `#if DEBUG` の `State.testAccounts` と `Action.testAccountSignInTapped(TestAccount.ID)`。
- `apps/ios/Himatch/App/Presentation/AppView.swift` — サインイン画面の DEBUG 欄に、一覧が空でないときだけテストユーザーの入口を出す。
- `apps/ios/Config/Himatch-Info.plist` — `HIMATCH_TEST_ACCOUNT_EMAILS`、`HIMATCH_TEST_ACCOUNT_PASSWORD` の build setting 参照。
- `apps/ios/Config/Local.xcconfig.example` — 値のない2キーと、xcconfig での注意（`//` と `$` を避ける）。
- テストのスタブ（`HimatchTests/Presentation/AppFeatureTests.swift` ほか、`AuthenticationClient(...)` を直接作る箇所）— 新しい引数を足す。
- `docs/operations/supabase-auth.md` — 3.4 の手順を、production はメール認証 OFF、staging はメール認証 ON・Confirm email ON に書き分け、新しい手順へリンクする。
- `docs/operations/development.md`、`apps/ios/README.md`、`docs/README.md` — 新しい手順へのリンク。

## System Flows

```mermaid
sequenceDiagram
    participant Dev as 開発者
    participant View as AppView
    participant Feature as AppFeature
    participant Auth as AuthenticationClient
    participant Supa as Supabase Auth (STG)
    Dev->>View: テストユーザー A を選ぶ
    View->>Feature: testAccountSignInTapped(A)
    Feature->>Feature: isLoading = true, isDemo = false
    Feature->>Auth: signInWithTestAccount(A)
    Auth->>Supa: signIn(email, password)
    alt 成功
        Supa-->>Auth: Session
        Auth-->>Feature: AuthenticationSession
        Feature->>Feature: authenticationSucceeded（既存の流れ）
    else 失敗（パスワード誤り・未確認・ネットワーク）
        Supa-->>Auth: error
        Auth-->>Feature: invalidTestAccount
        Feature->>Feature: operationFailed（アラート、再試行可）
    end
```

- ログアウトは既存の `logoutTapped` → `signedOut` でサインイン画面へ戻る。`State.testAccounts` は認証状態のリセットの対象にしないので、別のテストユーザーをそのまま選べる（要件1.5）。

## Requirements Traceability

| Requirement | Summary | Components | Flows |
|-------------|---------|------------|-------|
| 1.1 | 設定があるとき入口を見分けられる表示で出す | AppView、TestAccountConfiguration、AppCompositionRoot | — |
| 1.2 | Supabase にサインインし、同じ認証済みの状態にする | AppFeature、AuthenticationClient、SupabaseAuthenticationAdapter | サインイン |
| 1.3 | 失敗時は認証済みにせず再試行できるエラー | AppFeature（operationFailed）、AuthenticationFailure.invalidTestAccount | サインイン（失敗） |
| 1.4 | 設定がないとき入口を出さない | TestAccountConfiguration（空の一覧）、AppView | — |
| 1.5 | ログアウト後に別のテストユーザーを選べる | AppFeature（testAccounts を保持）、既存のログアウト | ログアウト |
| 2.1 | Release に入口・資格情報・処理を含めない | 全追加型の `#if DEBUG`、Release の build setting が空 | — |
| 2.2 | Git 管理外の構成からだけ受け取る | Local.xcconfig、Himatch-Info.plist、Local.xcconfig.example | — |
| 2.3 | メール認証は STG だけ、production は無効 | supabase-auth.md、staging-test-accounts.md | — |
| 2.4 | STG は Confirm email を有効に保ち、管理者が確認済みで作る | staging-test-accounts.md、supabase-auth.md | — |
| 3.1 | STG の設定、作成、構成の手順 | staging-test-accounts.md | — |
| 3.2 | 2台での確認順 | staging-test-accounts.md | — |
| 3.3 | 削除できないこと、Apple と Push は実機 | staging-test-accounts.md | — |
| 3.4 | 漏えい時の手順 | staging-test-accounts.md | — |
| 3.5 | 未確認ユーザーの削除 | staging-test-accounts.md | — |

## Components and Interfaces

| Component | Layer | Intent | Req | Contracts |
|-----------|-------|--------|-----|-----------|
| TestAccountConfiguration | Platform | Info.plist からテストユーザーの一覧を作る | 1.1, 1.4, 2.2 | State |
| AuthenticationClient.signInWithTestAccount | Application Port | テストユーザーのセッションを得る | 1.2, 1.3 | Service |
| SupabaseAuthenticationAdapter | Infrastructure | Supabase のメール・パスワード認証を呼ぶ | 1.2, 1.3 | Service |
| AppFeature（追加分） | Presentation | 入口の操作を既存の認証の流れにつなぐ | 1.2, 1.3, 1.5 | State |
| AppView（追加分） | Presentation | DEBUG 欄に入口を出す | 1.1, 1.4 | — |
| staging-test-accounts.md | 運用 | 用意・確認・管理の手順 | 2.3, 2.4, 3.1–3.5 | — |

### Platform

#### TestAccountConfiguration

```swift
#if DEBUG
struct TestAccount: Equatable, Identifiable, Sendable {
    let id: String          // メールアドレス
    let label: String       // "テストユーザー A" など、並び順の英字
    let email: String
    let password: String
}

enum TestAccountConfiguration {
    /// 値が欠けている・展開されていない・メールが空なら [] を返す。
    static func accounts(values: [String: Any]) -> [TestAccount]
}
#endif
```

- `HIMATCH_TEST_ACCOUNT_EMAILS` を空白で区切り、順に A、B、C… のラベルを付ける（26件まで。それ以上は捨てる）。
- パスワードは全員共通の1つ。片方だけ設定されているときも空の一覧にする。
- `TestAccount` は `CustomStringConvertible` 等でパスワードを出さない（`description` はラベルとメールだけ）。ログ・アラートにパスワードを載せない。

### Application Port

```swift
struct AuthenticationClient: Sendable {
    var restoreSession: ...
    var signInWithApple: ...
#if DEBUG
    var signInWithTestAccount: @Sendable (TestAccount) async throws -> AuthenticationSession
#endif
    var signOut: ...
    var stateChanges: ...
}
```

- 事後条件: 成功時は Supabase のセッションが端末に保存され、`stateChanges` と `restoreSession` が Apple と同じく働く。
- `AuthenticationFailure.invalidTestAccount` の文言: 「テストユーザーでサインインできませんでした。STG の設定と資格情報を確認してください。」

### Presentation

- `State.testAccounts: [TestAccount]`（DEBUG、既定は空）。`resetAccountScopedState` の対象にしない。
- `Action.testAccountSignInTapped(TestAccount.ID)`: 一覧にない ID は無視する。`isLoading = true`、`isDemo = false` にして `signInWithTestAccount` を呼び、成功は `authenticationSucceeded`、失敗は `operationFailed(message)`。
- 表示: デモの入口の上に、`Label("\(label)（\(shortName)）", systemImage: "person.badge.key.fill")` を `himatchSecondary` で並べ、下に「STG のテストユーザーでサインインします。」の短い注記。`shortName` はメールの `@` より前で、1行に収めるため。入口の accessibilityHint はメール全体を読み上げる（「\(email) でサインインします」）。

## Error Handling

| 状況 | 扱い |
|------|------|
| パスワード誤り、未確認のメール、ユーザーなし | `invalidTestAccount` のアラート。認証済みにしない（1.3） |
| ネットワーク失敗 | 同上。再度選べば再試行できる |
| 資格情報が未設定・未展開 | 入口を出さない（1.4）。設定エラーにはしない |
| Supabase の構成値が欠けている | 既存どおり `unconfigured` の設定エラー（ios-app-foundation 5.5） |
| テストユーザーでアカウント削除を試す | 既存の Apple 再認証の流れのまま。手順書で「できない」と示す（3.3） |

## Testing Strategy

- Unit（Swift Testing）
  - `TestAccountConfiguration`: 2件のメールと共通パスワードから A・B の一覧を作る / 未設定・`$(` 付き・片方だけ・空白だけで空になる / `description` にパスワードが出ない。
- Reducer（TestStore）
  - 入口の選択で `signInWithTestAccount` が選んだアカウントで呼ばれ、`authenticationSucceeded` へ進み `isDemo` が false になる。
  - 失敗で `alertMessage` が出て `authenticationSession` が nil のまま。
  - ログアウト後も `testAccounts` が残る。
- ビルド
  - `bash scripts/ios/test.sh` の全テスト。
  - Release 構成のビルドで、`Info.plist` の2キーが空文字であること、バイナリに `signInWithTestAccount` の記号と「テストユーザー」の文字列がないことを確かめる。
- STG・Simulator（手動）
  - 2台で A・B にサインインし、友達申請 → 承認 → 暇 → ヒント → お誘い → 参加OK → ブロック → 通報を確かめる。結果は invitation-hints の research にも記録する。

## Security Considerations

- 資格情報は Git 管理外の `Local.xcconfig` と、それで作った Debug ビルドの Info.plist にだけ入る。Debug ビルドを他人に渡さない。
- テストユーザーは STG だけに置き、production に同じメール・パスワードを作らない。STG の DB には実利用者のデータを置かない前提を保つ。
- STG のメール認証は新規登録を受け付けるが、Confirm email により確認されるまでサインインできない。未確認のユーザーは手順書に従って消す（2.4、3.5）。
- 運用手順は production のメール認証を OFF と定める。production の現状は未確認のため、手順書に確認項目として置く。

[^requirements]: [要件](requirements.md)。
[^research]: [調査と判断](research.md)。STG の設定の読み取り結果と、資格情報の置き場所の判断。
