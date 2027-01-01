---
type: Implementation Plan
title: "通知の実装計画"
description: "通知の DB・Worker・iOS モジュールの新設と、旧通知基盤からの移行"
status: draft
sources:
  - id: design
    resource: ./design.md
    title: 通知の設計
kiro:
  depends_on:
    - .kiro/specs/notification/requirements.md
    - .kiro/specs/notification/design.md
    - .kiro/specs/backend-hosting/tasks.md
---

# Implementation Plan

- [x] 1. 通知の DB を作り、旧基盤から移す
- [x] 1.1 通知・端末・配送の表と、依頼・取り下げ・端末の関数を作る
  - `private.notification_kinds`・`notifications`・`notification_devices`・`notification_deliveries` と、`private.notification_request`・`notification_withdraw`、`public.notification_device` を migration `202612070001_notification.sql` に置く。権限の剥奪と RLS を設計どおりにする。
  - 完了条件: pgTAP で、有効な受信者だけに1件、重複なし、未知の種類の拒否、無効な受信者で何もしない、依頼より後の端末へ配送しない、取り下げで未配信が止まる、所有者の移転と古いセッションの停止、形式の誤りの拒否、`authenticated` から依頼を呼べないことが通る。
  - _Requirements: 1.1, 1.2, 1.3, 1.4, 1.5, 1.6, 1.7, 2.1, 2.2, 2.3, 3.1, 3.2, 3.3, 3.4, 3.5, 3.6, 5.2_
- [x] 1.2 配送の取り出しと結果の記録を作る
  - `public.notification_delivery_claim`・`notification_delivery_finish`（service role だけ）と、退会の受付で端末と未配信を止めるトリガーを加える。自動提案の lock を使わない。
  - 完了条件: pgTAP で、lease 中の重複なし、retry で戻る、invalid_token で端末と未配信が止まる、退会の受付・端末の停止・移転で送らない、通知と端末の組の一意性、クライアントから取り出せないことが通る。
  - _Requirements: 4.1, 4.2, 4.3, 4.4, 4.6, 4.7_
- [x] 1.3 旧通知基盤のデータを移し、お誘いの通知と旧端末登録を載せ替える
  - 同じ migration で `scheduling_lock` を取り、端末、招待の通知、未配信の配送を id・状態・lease を保って移し、旧表の未配信を止める（旧表の行は自動提案の削除で消す）。自動提案の種類は移さない。
  - お誘いの通知のトリガーを `notification_request` の呼び出しへ置き換え、お誘いの削除で `notification_withdraw` を呼ぶ（backend-hosting タスク4と同じ変更）。`automatic_scheduling_device` を新しい端末登録へ委ねる。
  - 完了条件: pgTAP で、移行後の端末と通知・配送の一致、自動提案の種類が移らないこと、お誘いの作成で通知が1件でき作成の失敗では残らないこと、旧 device RPC で登録した端末が新しい表に入ることが通る。既存の `hosting_invitation_notification.test.sql` を新しい表に合わせて書き直す。
  - _Requirements: 8.1, 8.2, 8.3, 8.5_
  - _Depends: backend-hosting 4_

- [x] 2. 配送の Worker と端末 API を通知のモジュールにする
- [x] 2.1 配送の制御と固定本文を Rust の通知モジュールに置く
  - `src/notification.rs` が配送の取得・検証・結果の記録を行い、`host/apns.ts` が署名・送信する。種類 `hosting_invitation` の固定本文と独自キー `kind`・`recipientId` を使い、未知の種類は送らない。
  - 完了条件: Rust と Worker のテストで、配送 RPC 名、固定本文、独自キー、未知の種類を送らないこと、資格情報なしで取り出さないこと、ログにトークンの全体が出ないことが通る。
  - _Requirements: 1.5, 4.1, 4.3, 4.4, 4.5, 5.1, 5.2, 5.3_
  - _Depends: 1.2_
- [x] 2.2 端末 API を作る
  - `PUT /v1/notifications/device` を `src/router.rs` に登録し、`notification::handle` から本人 JWT を使って `notification_device` を呼ぶ。
  - 完了条件: Rust と Worker のテストで、入力の検証、認証、退会手続き中の 403、`no-store`、応答に他の機能の状態がないことが通る。
  - _Requirements: 3.1, 3.6, 3.7_
  - _Depends: 1.1_
- [x] 2.3 定期実行を毎分の通知配送に限定する
  - `wrangler.jsonc` と `host/index.ts` で `* * * * *` のみを受け付ける。移行中に分けていた自動提案の定期処理は invitation-hints タスク4.2で削除した。
  - 完了条件: Worker のテストで、毎分の配送、未知の cron の拒否、配信に必要な設定がないときに取り出さないことを確認する。
  - _Requirements: 4.1, 2.1_
  - _Depends: 2.1_

- [ ] 3. iOS の通知モジュールを作る
- [x] 3.1 push の許可・トークン・AppDelegate を通知モジュールへ移す
  - `SchedulingPushAdapter`・`SchedulingAppDelegate`・`SchedulingDeviceWriter` を `PushRegistrationAdapter`・`NotificationAppDelegate`・`NotificationDeviceWriter` として `Notification/` へ移し、UserDefaults の旧キーを1度だけ新しいキーへ移す。開封は `OpenedNotification(kind:recipientId:)` を流し、完了処理をメインスレッドで呼ぶ。
  - 完了条件: Swift Testing で、旧キーの移し替え、環境の判定、32バイトのトークンの処理が通り、ビルドが通る。
  - _Requirements: 6.2, 7.3, 8.1_
- [x] 3.2 端末登録の Adapter と NotificationEffects を作る
  - `BackendNotificationDeviceAdapter`（`PUT v1/notifications/device`）と `NotificationEffects`（status・enable・disable・synchronize・openedNotifications）を作り、本人の照合と直列化を入れる。
  - 完了条件: Swift Testing で、操作からだけ許可を求める、拒否時に求めない、本人が違えば送らない、失効でローカルの設定だけを消す、Adapter の要求と応答・エラーの対応が通る。
  - _Requirements: 3.1, 3.3, 6.2, 6.3, 6.4, 6.5, 6.6, 6.7_
  - _Depends: 2.2, 3.1_
- [x] 3.3 設定シートの通知の区分を作る
  - `NotificationSettingsFeature` と `NotificationSettingsSection`（トグル1行、i ボタンのシート、OS で拒否されているときだけ設定を開く行、行内の失敗と再試行）を作る。
  - 完了条件: Reducer テストで、トグル・拒否・失敗・再試行の状態が通り、Simulator で区分と i ボタンのシートを確かめる。
  - _Requirements: 6.1, 6.3, 6.7_
  - _Depends: 3.2_
- [ ] 3.4 AppFeature とアプリに通知を組み込む
  - `HimatchApp` の AppDelegate、`AppRuntime`・`AppCompositionRoot` の組み立て、設定シートの区分の差し替え、サインアウト・失効・切替・削除の受付での `disable`、起動・サインイン・フォアグラウンドでの `synchronize`、開封の購読と `NotificationRouting`（`hosting_invitation` → お知らせ）を入れる。`schedulingEffects` から push の処理を外す。
  - 完了条件: Reducer テストで、4つの契機での停止、開封で受信者が違えば画面を開かないこと、受信者が一致すれば再取得してお知らせを開くことが通る。Simulator で `simctl push` の通知を開いてお知らせが開き、異常終了しないことを確かめる。
  - _Requirements: 6.4, 6.5, 6.6, 7.1, 7.2, 7.4_
  - 残り: Simulator で `simctl push` の通知を開く確認。[STG の DEBUG テストユーザー](../../../docs/operations/staging-test-accounts.md) を使える。実機の APNs 配信確認とは区別する。
  - _Depends: 3.3_

- [ ] 3.5 ホームで通知を勧め、新規登録の直後から設定できるようにする
  - `NotificationPromptCard` をホームに置き、断った記録を `FirstMatchRecord` にアカウント別で残す。`profileSaved` とフォアグラウンドへの復帰で通知の状態を読み直す（[issue #35](https://github.com/beyond-labo/free-time-matching/issues/35)）。
  - 完了条件: Reducer テストで、表示の条件、オン・断る・OS の拒否・失敗・設定でのオフ、新規登録直後の状態の読み込みが通る。実機でカードから OS の許可を求め、通知がオンになることを確かめる。
  - _Requirements: 6.8, 6.9, 6.10_
  - 残り: 実機での確認。
  - _Depends: 3.4_

- [ ] 3.6 登録・ログインの直後に通知のモーダルを一度だけ出す
  - `NotificationIntroSheet` と `State.notificationIntro` を加え、ほかのシートとホームのカードに重ねない。
  - 完了条件: Reducer テストで、表示の契機、一度だけの表示、出さない条件、ほかのシートを待つこと、閉じ方ごとの記録が通る。実機で登録とログインの直後に表示され、通知がオンになることを確かめる。
  - _Requirements: 6.11_
  - 残り: 実機での確認。
  - _Depends: 3.5_

- [x] 3.7 お誘いの通知に、主催者の名前と遊ぶ内容を出す
  - migration `202612310004_notification_content.sql` で取り出しに `content` を加え、`invitation_text` が題と本文を作る。iOS の説明文を実際の表示に合わせる。
  - 完了条件: pgTAP で差し込む内容と、取消・ブロック・宛先でない人に出さないことを、Rust と Worker のテストで文とペイロードを、iOS のテストで説明文を確認する。
  - 検証（2026-12-31）: Rust 67件、Worker 54件、素の PostgreSQL 16 に全 migration を適用した pgTAP の全テストが通った。iOS は CI で確認する。実機の受信は未確認。
  - _Requirements: 5.1, 5.2, 5.3, 5.4, 5.5_
  - _Depends: 2.1, 3.5_

- [x] 4. 移行の手順と文書を整え、通しで確認する
  - 配備順（migration → Worker）とロールバックの条件を `docs/operations/` の手順に書き、`docs/architecture/api-contracts.md` に端末 API を加える。ローカル DB に migration を当てて全 pgTAP、Rust の単体テスト、Wasm ビルド、ホストの型検査と Worker のテスト、iOS のテストを流す。
  - STG での2アカウントの受信と実機の開封は、配備の許可を得てから行い、未実施なら成功と記録しない。
  - 完了条件: 文書が更新され、ローカルの検証結果が research.md に記録されている。
  - _Requirements: 8.4_
  - _Depends: 1.3, 2.3, 3.4_
