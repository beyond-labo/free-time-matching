---
type: Implementation Plan
title: "STG のテストユーザーでのサインインの実装計画"
description: "構成の読み取り、認証の Port と Supabase 実装、サインイン画面の入口、運用手順、Release と STG での確認"
status: draft
sources:
  - id: requirements
    resource: ./requirements.md
    title: STG のテストユーザーでのサインインの要件
  - id: design
    resource: ./design.md
    title: STG のテストユーザーでのサインインの設計
kiro:
  depends_on:
    - .kiro/specs/ios-staging-test-accounts/requirements.md
    - .kiro/specs/ios-staging-test-accounts/design.md
---

# Implementation Plan

- [x] 1. テストユーザーの資格情報を DEBUG ビルドへ受け渡す
  - `Local.xcconfig.example` に値のない `HIMATCH_TEST_ACCOUNT_EMAILS` と `HIMATCH_TEST_ACCOUNT_PASSWORD` と、xcconfig での注意（`//` と `$` を避ける）を置き、`Himatch-Info.plist` から build setting として参照する。
  - `#if DEBUG` の `TestAccount` と `TestAccountConfiguration.accounts(values:)` を作る。空白区切りのメールに A、B…のラベルを付け、未設定・未展開・片方だけ・空白だけでは空の一覧を返す。`description` にパスワードを出さない。
  - 完了条件: 構成の読み取りの単体テスト（2件の一覧、空になる4つの場合、パスワードを出さない表示）が通る。
  - _Requirements: 1.1, 1.4, 2.2_

- [x] 2. テストユーザーで Supabase にサインインできる認証の Port と実装を作る
  - `AuthenticationClient` に `#if DEBUG` の `signInWithTestAccount` を足し、`unconfigured` とテストのスタブを合わせる。
  - `SupabaseAuthenticationAdapter` で `auth.signIn(email:password:)` を呼び、既存の写しで `AuthenticationSession` を返す。失敗は `AuthenticationFailure.invalidTestAccount` にする。
  - 完了条件: 既存の iOS テストを含めてビルドとテストが通り、Release 構成でもコンパイルが通る。
  - _Requirements: 1.2, 1.3, 2.1_
  - _Depends: 1_

- [x] 3. サインイン画面からテストユーザーを選んでサインインできるようにする
  - `AppRuntime` が構成からテストユーザーの一覧を作り、`AppCompositionRoot` が `AppFeature.State.testAccounts` の初期値として渡す（DEBUG だけ）。
  - `AppFeature` に `testAccountSignInTapped` を足す。成功は既存の `authenticationSucceeded` へ、失敗は `operationFailed` へ進め、`isDemo` を false にする。`testAccounts` はログアウトでリセットしない。
  - `AppView` の DEBUG 欄で、一覧が空でないときだけ「テストユーザー A（メール）」の入口と短い注記を出す。
  - 完了条件: TestStore のテスト（成功で認証済みとプロフィールの読み込みへ進む、失敗でアラートが出て認証済みにならない、ログアウト後も一覧が残る、一覧にない ID を無視する）が通り、資格情報を設定した Simulator で入口が見え、設定しないと見えない。
  - _Requirements: 1.1, 1.2, 1.3, 1.4, 1.5_
  - _Depends: 2_

- [x] 4. STG のテストユーザーの運用手順を書き、関連文書を同期する
  - `docs/operations/staging-test-accounts.md` に、STG の設定の確認（メール認証・Confirm email・新規登録）、確認済みのテストユーザーの作成、`Local.xcconfig` への記入、2台での確認順、アカウント削除ができないこと、Apple 認証と Push は実機で確かめること、漏えい時の対処、未確認ユーザーの見つけ方と削除を書く。
  - `docs/operations/supabase-auth.md` の 3.4 を、production はメール認証 OFF、staging はメール認証 ON・Confirm email ON に書き分け、production の現状を確かめる項目を置く。`docs/operations/development.md`、`apps/ios/README.md`、`docs/README.md` から新しい手順へリンクする。
  - 完了条件: `node scripts/verify.mjs`（ローカル文書リンクの検査を含む）が通り、要件2.3〜3.5の各項目が手順書の節に対応している。
  - _Requirements: 2.3, 2.4, 3.1, 3.2, 3.3, 3.4, 3.5_
  - _Depends: 3_

- [x] 5. Release ビルドから除かれていることと、iOS の全テストを確かめる
  - `bash scripts/ios/test.sh` を通す。
  - Release 構成で Simulator 向けにビルドし、Info.plist の2キーが空文字で、実行ファイルに `signInWithTestAccount` とテストユーザーの文言が含まれないことを確かめる。
  - 完了条件: 結果を research.md に記録している。
  - _Requirements: 2.1, 2.2_
  - _Depends: 3_

- [ ] 6. STG の2アカウントで利用者間の流れを確かめる
  - 前提: 開発者が STG に確認済みのテストユーザーを2人以上作り、`Local.xcconfig` に記入している（アカウントの作成は開発者の作業で、実装の許可に含まれない）。
  - 2台の Simulator で A と B にサインインし、友達申請と承認、暇の登録、ヒントの表示、お誘いと参加OK、ブロックと通報を手順書の順に確かめる。ログアウトして別のテストユーザーへ切り替えられることも確かめる。
  - 完了条件: 各項目の成否を research.md と invitation-hints の research.md に記録している。失敗した項目は成功と記録しない。
  - _Requirements: 1.2, 1.5, 3.2_
  - _Depends: 4, 5_
