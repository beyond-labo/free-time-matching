---
type: Research
title: "STG のテストユーザーでのサインインの調査"
description: "Supabase の新規登録とメール認証の設定、STG の現状、iOS の認証境界の調査と判断の記録"
status: draft
sources:
  - id: supabase-general-configuration
    resource: https://supabase.com/docs/guides/auth/general-configuration
    title: Supabase Auth General configuration（2026-12-12確認）
  - id: supabase-passwords
    resource: https://supabase.com/docs/guides/auth/passwords
    title: Supabase Password-based Auth（2026-12-12確認）
  - id: supabase-swift-signin
    resource: https://supabase.com/docs/reference/swift/auth-signinwithpassword
    title: Supabase Swift Sign in a user（2026-12-12確認）
  - id: supabase-before-user-created
    resource: https://supabase.com/docs/guides/auth/auth-hooks/before-user-created-hook
    title: Supabase Before User Created hook（2026-12-12確認）
  - id: supabase-auth-ops
    resource: ../../../docs/operations/supabase-auth.md
    title: Supabase Auth・Database CI/CD
kiro:
  depends_on:
    - supabase/config.toml
    - docs/operations/supabase-auth.md
    - apps/ios/Himatch/Authentication/Infrastructure/Supabase/SupabaseAuthenticationAdapter.swift
    - apps/ios/Config/Himatch-Info.plist
---

# 調査と判断

## 現行の要約

- Supabase の「Allow new users to sign up」は全プロバイダ共通の設定で、メールだけの新規登録を止める設定はない。[^supabase-general-configuration] 無効にすると Apple の初回サインインも作成できなくなるため、STG でも有効のまま保つ。
- 「Confirm email」が有効なら、メールで登録した人は確認するまでサインインできない。hosted ではこれが既定で有効。[^supabase-passwords] テストユーザーは管理者が確認済みとして作る。
- STG の現状（2026-12-12、`/auth/v1/settings` を publishable key で読み取り）: `external.email: true`、`external.apple: true`、`disable_signup: false`、`mailer_autoconfirm: false`。メール認証はすでに有効で、確認メールも有効。この仕様のために STG の設定を変える必要はない。
- 一方、[運用手順](../../../docs/operations/supabase-auth.md) の 3.4 は staging と production の両方でメール認証を OFF にすると定めており、STG の実態と食い違う。この仕様で、STG はメール認証を有効（確認メールあり）、production は OFF と書き分ける。production の現状は読み取っていない（URL がリポジトリにない）。
- Swift SDK のメール・パスワードのサインインは `supabase.auth.signIn(email:password:)`。[^supabase-swift-signin] 返す `Session` は Apple の `signInWithIdToken` と同じ型で、既存の `map(_:)` をそのまま使える。
- Backend（Worker）は Supabase の JWT を検証するだけで、認証手段を見ない。Apple の情報を使うのはアカウント削除の再認証だけで、テストユーザーは削除できない（要件の対象外）。

## 判断

### 確認メールで止める方式を採用（2026-12-12、ユーザーの決定）

- 候補1: Confirm email を有効のまま保ち、確認されていないユーザーはサインインできない状態にする。
- 候補2: Before User Created hook の Postgres 関数で `user.app_metadata.provider = 'email'` の作成を拒否する。[^supabase-before-user-created] migration が増え、管理者の作成や Apple の初回作成にフックがどう効くかが文書から読み取れず、STG での確認が要る。
- Simulator での確認のための仕組みには候補1で十分とし、ユーザーが選んだ。確認されないまま残るユーザーは運用手順で定期的に消す。

### 資格情報の置き場所

- `Local.xcconfig`（Git 管理外）に `HIMATCH_TEST_ACCOUNT_EMAILS`（空白区切り）と `HIMATCH_TEST_ACCOUNT_PASSWORD` を置き、`Himatch-Info.plist` から build setting として参照する。
- Debug だけが `Debug.xcconfig` 経由で `Local.xcconfig` を読む。Release は base xcconfig を持たず、CI も値を渡さないため、Info.plist の値は空文字に展開される。読み取るコードも `#if DEBUG` に閉じる。
- 棄却: アプリ内でパスワードを入力する方式は、2台で毎回入力する手間が大きく、入力値を扱う画面が増える。生成した Swift ファイルに埋め込む方式は、ビルド手順が増えるわりに守れるものが変わらない。

## 変更記録

- 2026-12-12: 新設。要件2.4を、新規登録を無効にする記述から、確認メールで止める記述へ改めた（ユーザーの決定）。STG の認証設定を読み取りで確かめた。

[^supabase-general-configuration]: Supabase Auth General configuration、2026-12-12 確認。「If this config is disabled, only existing users can sign in.」
[^supabase-passwords]: Supabase Password-based Auth、2026-12-12 確認。hosted ではメールの確認が既定で有効。
[^supabase-swift-signin]: Supabase Swift reference「Sign in a user」、2026-12-12 確認。
[^supabase-before-user-created]: Supabase Before User Created hook、2026-12-12 確認。管理者の作成やネイティブの ID token の初回作成で動くかは記載がない。
