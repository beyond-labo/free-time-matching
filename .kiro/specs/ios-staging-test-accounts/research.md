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

## 実装の確認（2026-12-12）

- 単体・Reducer: `TestAccountSignInTests.swift` の11件（構成の読み取り、パスワードを出さない表示、成功・失敗・未知のID・ログアウト後の一覧の保持）が通った。ログアウト時の `logoutCompleted` が `State()` で作り直して一覧を消すことをテストの作成中に見つけ、一覧を引き継ぐよう直した。
- 全体: `bash scripts/ios/test.sh`（iPhone 17 Simulator、iOS 27.0）で Swift Testing 297件が通った。`node scripts/verify.mjs` が通った。
- Simulator: ダミーの資格情報を入れた Debug ビルドで、サインイン画面に「テストユーザー A（qa-a）」「テストユーザー B（qa-b）」が出た。メール全体だと折り返すため、表示を `@` より前に改めた（設計に反映）。ダミーで選ぶと STG が拒否し、「テストユーザーでサインインできませんでした。…」のアラートが出て、サインイン画面に留まった。
- Release: 同じダミーの資格情報を `Local.xcconfig` に入れたまま Release 構成で Simulator 向けにビルドした。Info.plist の `HIMATCH_TEST_ACCOUNT_EMAILS` と `HIMATCH_TEST_ACCOUNT_PASSWORD` は空文字で、実行ファイルに `signInWithTestAccount`、`testAccountSignInTapped`、`TestAccountConfiguration`、ダミーのメールとパスワード、「テストユーザー」は見つからなかった。対照として Debug ビルドの `Himatch.debug.dylib` では `signInWithTestAccount` と「テストユーザー」が見つかり、検査の方法が有効なことを確かめた。
- 独立レビュー（2026-12-12）: コードの Release からの除外、認証状態、秘密の扱いに欠陥はなかった。手順書の確認順（ブロックすると友達でなくなり通報の入口が消えるため、通報をブロックより前へ）と画面名（「ブロックした人」）を直した。提案に従い、TCA のダンプ（`CustomDumpReflectable`、Presentation 層）でもパスワードを伏せ、サインイン中は入口を押せなくし、Release で使わない `var` を除いた。シェルの環境変数がビルド設定として読まれることを手順書に足した。
- 再確認（レビュー対応後）: `bash scripts/ios/test.sh` で Swift Testing 297件が通った。Release ビルドは警告0件で成功し、Info.plist の2キーは空文字、実行ファイルに `TestAccount`、`signInWithTestAccount`、`testAccountSignInTapped`、`<redacted>`、ダミーの資格情報、「テストユーザー」は見つからなかった。

## STG の2アカウントでの確認（2026-12-13、タスク6）

- 環境: main `ebddb09` から切ったこのブランチの Debug ビルド、iPhone 17 Simulator 2台（iOS 27.0、iOS 27.2）、STG。テストユーザーは開発者が作った確認済みの2人で、表示名を QAA（A）と QAB（B）にした。
- 資格情報: パスワードは `$` を含むが、build setting と組み込み後の Info.plist の値が元の値とハッシュで一致し、展開されないことを確かめた。値は表示していない。
- 成功: 手順書の順に、次をすべて確かめた。
  1. サインイン（要件1.2）: A・B がそれぞれの入口からサインインし、初回のプロフィール登録を経てホームへ進んだ。
  2. 友達申請と承認: A の招待コードを B が入力して申請し、A が承認すると双方の友達一覧に相手が出た。
  3. 暇とヒント: A・B が同じ区間（今日 1:15〜3:15）を登録すると、A のホームの「合いそう」に QAB が出た。
  4. お誘いと参加OK: A がヒントから送ったお誘いが B の「やること」とお知らせのバッジに届き、B の参加OKが A の「参加OK 1人」に出た。
  5. 通報とブロック: B が A のプロフィールから通報すると受付番号が出た。続けてブロックすると、双方の友達一覧から相手が消え、A のお誘いから B の参加OKが消えた。
  6. ログアウトと切り替え（要件1.5）: A の端末でログアウトすると入口が2つとも残り、B を選ぶとプロフィール登録なしで QAB のホームへ進んだ。
  7. ブロックの解除: 設定「ブロックした人」から解除でき、一覧が空になった。テストユーザーは再び使える状態に戻した。
- 手順書（要件3.2）は、この順で詰まらずに進められた。Simulator ではプッシュがないため、相手の操作を見るには更新ボタンか引き下げが要ることを手順書に足した。
- 未確認: ブロック後にヒントから外れること（送ったお誘いと重なるため、ブロック前にヒントが消えていた）。日本語の表示名の入力（Simulator ツールが ASCII だけを入力できるため）。プッシュ通知、Apple のサインイン、アカウント削除。

## ローカル Rust Worker と STG Supabase の結合確認（2026-12-13）

- main `b34da32` に Rust 置換を反映した worktree。iOS 27.2 の iPhone 18 Pro と iPhone 17e、署名ありの Debug ビルドを使用。API だけをループバックへ向け、認証と DB は STG のテストユーザー2人で確認した。Cloudflare への配備はしていない。
- 初回のプロフィール取得で発生した [503 の原因と修正](../backend-ci-cd/research.md) を確認後、両端末で既存プロフィールを取得。友達情報を再読み込みし、双方で相手が表示された。既存の友達関係を利用した。
- 両者が 13:30〜15:30 に暇を登録し、双方のホームで相手を「合いそう」に確認。A がヒントからオンラインの作業に誘うと作成は 201、B のやることとお知らせに1件表示。B が前半のみを選んで参加OKを送ると 200。A が再読込すると参加OK 1人、詳細で B の 13:30〜14:30 を確認できた。
- 作成したお誘いを A が取り消し（200）、両端末で今回の暇だけを削除（各 204）。元の 11:00〜13:00 が残った。B のブロック一覧取得は 200。B の端末でログアウト後に A へ切り替えて既存プロフィールを確認した。
- 初回プロフィール作成、友達の新規申請、通報やブロックの変更、Apple 認証・退会、実機への通知は今回の範囲外。

## Cloudflare STG の Rust Worker を利用した確認（2026-12-13）

- [手動配備した Worker](../backend-ci-cd/research.md) を使用。iPhone 18 Pro と iPhone 17e（ともに iOS 27.2 Simulator）の Debug アプリで API 接続先が `https://api-staging.beyond-labo.com` であることを確認した。
- 既存のテストユーザー A・B でサインインし、双方でプロフィール、相手、既存の予定を確認した。各自が同日 14:00〜16:00 に暇を登録すると、双方の「合いそう」に相手が出た。
- A がヒントから通話のお誘いを送り、B がタブを切り替えると「やること」とお知らせのバッジに1件表示された。B が後半だけで参加OKを送り、A のお誘い詳細で参加OK 1人、相手と 15:00〜16:00 の表示を確認した。
- A が今回のお誘いを取り消し、両者が今回の暇だけを削除した。B の予定を更新し、今回の回答が「取り消されました」と表示されることを確認した。ブロック一覧を表示した後、B の端末でログアウトし、A に切り替えてプロフィールを確認した。友達の新規追加、通報やブロックの変更、Apple サインイン・退会、実機プッシュは今回の範囲外。

## 変更記録

- 2026-12-13: Rust 版の STG への配備後に利用者間の操作を再検証し、ローカル実行と分けて記録した。

- 2026-12-13: タスク6として STG の2アカウントで利用者間の流れを確かめた。手順書に、相手の操作を画面へ反映する方法を足した。
- 2026-12-12: タスク1〜5を実装・確認した。表示をメールの `@` より前に改めた。
- 2026-12-12: 新設。要件2.4を、新規登録を無効にする記述から、確認メールで止める記述へ改めた（ユーザーの決定）。STG の認証設定を読み取りで確かめた。

[^supabase-general-configuration]: Supabase Auth General configuration、2026-12-12 確認。「If this config is disabled, only existing users can sign in.」
[^supabase-passwords]: Supabase Password-based Auth、2026-12-12 確認。hosted ではメールの確認が既定で有効。
[^supabase-swift-signin]: Supabase Swift reference「Sign in a user」、2026-12-12 確認。
[^supabase-before-user-created]: Supabase Before User Created hook、2026-12-12 確認。管理者の作成やネイティブの ID token の初回作成で動くかは記載がない。
