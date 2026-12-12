---
type: Requirements
title: "STG のテストユーザーでのサインイン"
description: "DEBUG ビルドだけで STG のテストユーザーにサインインし、2台の Simulator で利用者間の流れを確かめる要件"
status: draft
sources:
  - id: user-staging-test-accounts
    resource: conversation://2026-12-12/staging-test-accounts
    title: Simulator 2台での確認のため STG にテストユーザーを置く決定（方式A）
  - id: simulator-apple-signin-failure
    resource: conversation://2026-12-12/simulator-apple-signin-failure
    title: Simulator で Apple Account へのサインインが 401 で失敗し、Sandbox アカウントでは Sign in with Apple を試せないという調査
  - id: invitation-hints-stg-record
    resource: ../invitation-hints/research.md
    title: サインインした2アカウントでの STG 確認が未実施という記録
  - id: signup-shared-setting
    resource: ./research.md
    title: 新規登録の設定が全プロバイダ共通であることと、確認メールで止める決定
kiro:
  depends_on:
    - .kiro/specs/ios-app-foundation/requirements.md
    - .kiro/specs/backend-user-account-management/requirements.md
    - supabase/config.toml
    - apps/ios/Config/Local.xcconfig.example
---

# Requirements Document

## Introduction

アイマノは友達どうしのやり取りが中心で、友達申請・暇・ヒント・お誘い・参加OK・ブロック・通報は2人以上のアカウントがないと確かめられない。
サインインは Sign in with Apple だけで、Simulator では Apple Account へのサインインが失敗し、Sandbox アカウントも Sign in with Apple に使えない。[^simulator-apple-signin-failure]
このため STG で、サインインした2アカウントによる確認が残っている。[^invitation-hints-stg-record]

この仕様は、開発者が DEBUG ビルドから STG のテストユーザーにサインインし、2台の Simulator で利用者間の流れを確かめられるようにする。[^user-staging-test-accounts]
テストユーザーは STG だけに置き、Release ビルドと production には入れない。
Apple 認証そのものの確認は、実機と TestFlight で引き続き行う。

## Boundary Context

- **In scope**: DEBUG ビルドのサインイン画面のテストユーザー入口、テストユーザーの資格情報の置き場所、Supabase のメール・パスワード認証によるセッション取得、STG の認証設定とテストユーザーの用意の手順、Release と production からの除外。
- **Out of scope**: 利用者向けのメール・パスワード認証、テストユーザーのアプリ内からの作成・パスワード変更、テストユーザーのアプリ内アカウント削除（Apple の再認証が要るため）、Push 通知の確認、Android、production のテストユーザー。
- **Adjacent expectations**: サインイン後のプロフィール・3タブ・ログアウト・セッション復元は [ios-app-foundation](../ios-app-foundation/requirements.md) の要件をそのまま満たす。Backend は Supabase の JWT を検証するだけで、認証手段を区別しない（[backend-user-account-management](../backend-user-account-management/requirements.md)）。

## Requirements

### Requirement 1: DEBUG ビルドのテストユーザー入口

**Objective:** As a 開発者, I want DEBUG ビルドのサインイン画面からテストユーザーを選んでサインインしたい, so that Apple Account なしで Simulator ごとに別のアカウントを使える

#### Acceptance Criteria

1. Where DEBUG ビルドにテストユーザーの資格情報が設定されている, the iOS app shall サインイン画面に、設定されたテストユーザーごとの入口を、Apple でのサインインとデモの入口と見分けられる表示で出す
2. When 開発者がテストユーザーの入口を選んだ, the iOS app shall そのテストユーザーの資格情報で Supabase Auth にサインインし、得たセッションを Apple でサインインしたときと同じ認証済みの状態として扱う
3. If テストユーザーのサインインが失敗した, the iOS app shall 認証済みと扱わず、Apple でのサインインと同じ再試行できるエラーを表示する
4. Where DEBUG ビルドにテストユーザーの資格情報が設定されていない, the iOS app shall テストユーザーの入口を出さない
5. When テストユーザーでサインインしたあとにログアウトした, the iOS app shall サインイン画面へ戻り、別のテストユーザーを選べるようにする

### Requirement 2: Release と production からの除外

**Objective:** As a 運営者, I want テストユーザーの入口と資格情報が配布するアプリと本番に入らないようにしたい, so that 利用者がパスワードでサインインできる経路が生まれない

#### Acceptance Criteria

1. The iOS app shall Release ビルドにテストユーザーの入口、資格情報、パスワードでのサインイン処理を含めない
2. The iOS app shall テストユーザーの資格情報を Git で管理しない開発者ごとの構成ファイルからだけ受け取り、リポジトリには値のない例だけを置く
3. The 運用手順 shall テストユーザーとメール・パスワード認証を STG だけで有効にし、production では無効のまま保つことを定める
4. The 運用手順 shall STG でメールの確認（Confirm email）を有効のまま保ち、メールで新規登録しても確認されるまでサインインできない状態にし、サインインできるテストユーザーは管理者が確認済みとして作ることを定める。新規登録の許可は Apple の新規登録と共通の設定のため、無効にしない[^signup-shared-setting]

### Requirement 3: STG のテストユーザーの用意と確認

**Objective:** As a 開発者, I want STG にテストユーザーを用意して2台で確かめる手順を知りたい, so that 誰でも同じ手順で利用者間の流れを再現できる

#### Acceptance Criteria

1. The 運用手順 shall STG の Supabase でメール・パスワード認証を有効にする手順、テストユーザーを作る手順、資格情報を構成ファイルへ置く手順を示す
2. The 運用手順 shall 2台の Simulator で別々のテストユーザーにサインインし、友達申請・暇・ヒント・お誘い・参加OK・ブロック・通報を確かめる順序を示す
3. The 運用手順 shall テストユーザーではアプリ内のアカウント削除ができないこと、Apple 認証と Push 通知は実機で確かめることを示す
4. If テストユーザーの資格情報が漏れた疑いがある, the 運用手順 shall STG で該当ユーザーのパスワードを変えるか削除する手順を示す
5. The 運用手順 shall STG に確認されないまま残ったメールのユーザーを見つけて削除する手順を示す

[^user-staging-test-accounts]: 2026-12-12 の決定。Simulator 2台で確かめるため、STG にテストユーザーを置き、DEBUG ビルドのサインイン画面にだけ入口を出す方式（A）を選んだ。ローカルだけの方式（B）は STG への配備を確かめられないため選ばなかった。
[^simulator-apple-signin-failure]: 2026-12-12 の調査。Simulator の Apple Account へのサインインが 401 で失敗した。Sandbox アカウントは課金のテスト用で Sign in with Apple に使えない。
[^invitation-hints-stg-record]: invitation-hints の research.md、2026-12-06 の STG 配備の記録。
[^signup-shared-setting]: 2026-12-12 の決定。Supabase の「Allow new users to sign up」は全プロバイダ共通で、メールだけの新規登録を止める設定がない。Auth Hook で拒否する案より軽い、確認メールで止める方式をユーザーが選んだ。詳細は [research](research.md)。
