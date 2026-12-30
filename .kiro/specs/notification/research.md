---
type: Research
title: "通知の切り出しの調査"
description: "自動提案に埋め込まれた通知基盤の現状と、切り出しの判断・未決事項"
status: draft
sources:
  - id: user-notification-split
    resource: conversation://2026-12-06/invite-hints
    title: 通知を自動提案から切り離して汎用化する指示
  - id: migration-scheduling
    resource: ../../../supabase/migrations/202610300001_automatic_scheduling.sql
    title: 自動提案の migration（通知・端末・配送のテーブルと RPC）
  - id: migration-invitation
    resource: ../../../supabase/migrations/202612060001_hosting_invitation_notification.sql
    title: お誘いの受信通知の migration
kiro:
  depends_on:
    - .kiro/specs/notification/requirements.md
---

# 通知の切り出しの調査

## 現行の実装（2026-12-13）

端末の登録・停止は `PUT /v1/notifications/device` に一本化した。Rust の `notification::scheduled` が毎分の配送を担当し、Worker のホストが APNs への署名と送信を行う。旧自動提案の端末 API と定期処理は削除済み。 公開 API と DB 契約は維持する。以下の旧実装の検証結果は Rust 版の配備や実機確認を示さない。

## 切り出し前の構成（main bc2abe4 時点）

- テーブル: `private.scheduling_notifications`（`proposal_id` か `hosting_id`、種類 proposal・confirmed・cancelled・invitation）、`scheduling_devices`（token 主キー、所有者、環境、有効）、`scheduling_deliveries`（通知×token で一意、pending・leased・sent・stopped、5分の lease）。[^migration-scheduling][^migration-invitation]
- RPC: `automatic_scheduling_device`（本人の端末登録・停止、所有者の移転で前の所有者の配送を停止）、`automatic_scheduling_delivery_claim`・`_finish`（service role 専用）。配送の取り出しは自動提案の advisory lock（`scheduling_lock`）を使う。
- Worker: `apps/backend/src/Notification`（APNs ES256、資格情報なしは未配信のまま）。定期実行は自動提案の tick と同じ cron。
- iOS: `AutomaticScheduling/Infrastructure/Adapter/SchedulingPushAdapter.swift` と `SchedulingAppDelegate`。通知の許可は設定シートの自動提案の区分。通知を開くと最新状態を取得してお知らせを開く（PR #24）。

## 判断

- 通知は依頼元の業務テーブルへの外部キーを持たず、対象の種別と識別子で参照する。依頼元が対象の削除時に未配信の通知を止める契約にする（Requirement 1.6）。詳細は設計で決める。
- 既存の端末登録とお誘いの通知は移行で引き継ぐ。自動提案の通知の種類は引き継がず、invitation-hints の削除で消す。
- 旧端末登録の経路（`/v1/automatic-scheduling/device`）は、自動提案の API を削除するまで新しい端末登録として扱う。内部 TestFlight の旧ビルドは、その後は端末登録ができなくなる。

## 設計判断（2026-12-06）

- 名前の変更は rename ではなく新設と移し替えにする。自動提案の関数が旧テーブル名を参照したまま削除まで残るため、rename すると自動提案の関数を全て書き換える必要がある。移行では端末、招待の通知、未配信の配送を id・状態・lease を保って移す。
- 取り出しの重複は `for update skip locked` と lease だけで防ぎ、自動提案の advisory lock を使わない。移行の migration だけは旧 Worker と直列化するため `scheduling_lock` を取る。
- 配備順は migration → Worker。旧 Worker は旧表から取り出すが、移した後に旧表の未配信を全て `stopped` にするため二重に送らない（当初は旧表から招待の行を消す案だったが、実装で改めた。下の「実装の記録」）。移行の直前に lease された行は同じ delivery id（APNs の collapse id）なので、再送しても重複表示にならない。
- 種類は `private.notification_kinds` に登録し、`subject_type` との組を検査する。お誘いの種類名は `hosting_invitation`（旧 `invitation`）。
- 対象の削除は依頼元が `notification_withdraw` を呼ぶ契約にし、通知は依頼元のテーブルに外部キーを持たない。
- APNs のペイロードに独自キー `kind`・`recipientId` を加え、iOS が開封時に受信者と現在の本人を照合する（Requirement 7.2）。ロック画面には出ない。
- 配送の cron を毎分にする。これまでは自動提案の tick と同じ15分ごとで、お誘いの受信の通知が最大15分遅れていた。自動提案の tick は削除まで15分ごとの別の cron に分ける。
- iOS の設定シートの通知は、トグル1行と i ボタンにする（product.md「画面の簡潔さ」）。
- セッション失効では Backend への停止を送れない場合がある。そのときはローカルの設定だけを消し、次の本人の登録で所有者が移るときに前の所有者の未配信を止める。既知の限界として、次の登録まで前の所有者の通知がその端末に届きうる。

## 実装の記録（2026-12-06、タスク1）

- migration `202612070001_notification.sql` を追加した。設計に加えた細部は次の3点。
  - 端末の登録は、行がまだない場合の競合も直列化するため、トークンごとの advisory lock（`741904`, `hashtext(token)`）を取る。
  - 移行の後、旧 `scheduling_devices` を全て無効にし、旧表の未配信を `stopped` にした。自動提案の通知はこの migration の後は配送しない（設計「Migration Strategy」3）ため、旧表に残った端末の所有者が新しい表と食い違って誤配するのを防ぐ。
  - 退会の受付のトリガー `notification_account_deletion` は、端末の無効化と未配信の停止だけを行う。
  - 旧表から招待の通知を消す代わりに、旧表の未配信を全て `stopped` にした。`scripts/verify.mjs` は `DELETE FROM` を破壊的な migration として止め、運用（`docs/operations/supabase-auth.md`）は破壊的な変更を承認済みの contract の migration に分けるため。二重送信を防ぐ効果は同じで、旧表の行は自動提案の削除の migration で消える。
- ローカル DB（`supabase_db_himatch`、1トランザクションで migration を当ててロールバック）で次を確かめた。
  - `notification.test.sql` 39件、書き直した `hosting_invitation_notification.test.sql` 13件、既存の全 pgTAP（認証23、自動提案75、暇29、友達38、お誘い46）が通る。
  - `automatic_scheduling.test.sql` の配送の4件は、旧 device RPC が新しい表へ登録し、旧表から配送しないことの確認へ改めた。
  - 移行のデータは、移行前の状態（端末2台、招待の通知3件、`pending`・`leased`・`sent` の配送）を置いてから migration を当てる一時の検査で9件を確かめた。端末の所有者・環境・有効、通知の id、未配信だけの id・状態・lease が保たれ、旧表に招待が残らず、新しい取り出しが lease 中の行を取らない。移行前の状態は CI の pgTAP では作れないため、この検査はリポジトリに置かない。
- 未実施: `supabase db lint`、Worker と iOS（タスク2・3）、STG と実機。

## 実装の記録（2026-12-06、タスク2）

- Worker の `Notification` モジュールを汎用の名前（`DeliverNotifications`・`dispatchNotifications`・`Domain/Model/Notification.ts`）へ改め、`notification_delivery_claim`・`finish` を使うようにした。本文は `notificationBody` の表から引き、APNs のペイロードに `kind`・`recipientId` を加えた。
- 取り出した行に本文の表にない種類が含まれると、その回は1件も送らずに例外にする。行は lease 切れの後に再び取り出されるため、DB が先に種類を登録しても Worker の更新後に届く。
- `PUT /v1/notifications/device` を追加した。応答は `{device: {enabled}}` だけ。退会手続き中は DB が `account_deletion_in_progress` を返し、403 にする（タスク1の端末の関数もこの形に揃えた）。
- cron は `* * * * *`（配送）と `*/15 * * * *`（自動提案の tick）の2つにし、`controller.cron` で振り分ける。知らない cron は例外にする。
- 検証: `pnpm --dir apps/backend run typecheck`、テスト64件（通知の配送・端末 API・cron・ログ）、`build`（dry-run）が通った。

## 実装の記録（2026-12-06、タスク3・4）

- iOS の `Notification` モジュールを作った。`PushRegistrationAdapter`（UserDefaults の旧キー `automaticScheduling.*` を1度だけ移す）、`NotificationAppDelegate`、`NotificationDeviceWriter`、`BackendNotificationDeviceAdapter`、`NotificationEffects`、`NotificationSettingsFeature`・`NotificationSettingsSection`、`NotificationRouting` を置き、自動提案のモジュールから push の処理を外した。
- 設計との差は次の2点。
  - 本人の識別子は `String`（既存の `authenticationSession.userID` の型）にした。
  - Effects のクロージャは型付き throws でなく `throws` にした。TCA の依存の差し替えで扱いやすくするため。失敗は `NotificationFailure` に正規化して Reducer へ渡す。
- 起動直後に開いた通知は、受信者を確かめられるまで `OpenedNotificationCenter` と `pendingOpenedNotification` で保つ。デモでは開封を扱わず、設定シートの通知の区分も出さない（登録する端末の所有者がいないため）。
- 設定の区分はトグル1行と i ボタンにし、説明は i ボタンのシート（3行）へ移した。
- 文書: `docs/operations/notification.md`（配備順は migration → Worker、ロールバックは Worker を先に戻し migration は戻さない、STG の確認項目）を新設し、`docs/architecture/api-contracts.md` に通知契約、`docs/operations/automatic-scheduling.md` に cron の分割を反映した。`scripts/verify.mjs` の cron の期待値を2つに改めた。
- 検証（ローカル）:
  - 全 pgTAP（認証23、自動提案75、暇29、友達38、お誘い46、お誘いの通知13、通知39）が通った。移行の一時検査9件が通った。
  - Worker の typecheck・テスト・build が通った。
  - iOS の build と Swift Testing 289件が通った（XcodeBuildMCP がこのセッションで使えないため xcodebuild CLI で実行）。
  - `node scripts/verify.mjs` が通った。
  - Simulator で設定の通知の区分と i ボタンのシートを確かめた。
- 未実施:
  - Simulator で `simctl push` の通知を開く確認。サインインが Sign in with Apple だけで、本物のアカウントでサインインできず、デモは開封を扱わないため。受信者の照合と遷移は Reducer テストで確かめた。
  - STG での2アカウントの受信、実機の開封、`supabase db lint`。配備の許可を得てから行う。

## 変更記録

- 2026-12-30: ユーザーの依頼で、登録・ログインの直後に一度だけ出す通知のモーダル（6.11）を加えた。スワイプで閉じただけの人には、友達ができたときにホームのカードで勧める。要件6.11は同日、ユーザーが画面と動きを確かめて承認した。

- 2026-12-25: [issue #35](https://github.com/beyond-labo/free-time-matching/issues/35) に合わせ、要件6.8〜6.10とホームの勧めを加えた。最初のお誘いを送った後ではなく、友達ができた時点から勧める。Push の対象はお誘いの受信だけで、送った側には返事の通知が届かず、送信後に勧めると誤解を招くため。シートはホームのほかのシートと重なるため、カードにした。要件は 2026-12-29 にユーザーが承認した。

- 2026-12-13: 未リリース中に Backend を Rust へ置き換える依頼に合わせ、[実装](../../../apps/backend/src/notification.rs) と [ルーター](../../../apps/backend/src/router.rs) に設計と作業項目を同期した。本人の端末登録と定期実行専用の配送権限を分離する。配信前の一括検証、固定本文、再送、lease と識別子は維持し、APNs 通信を `host/apns.ts` に残した。実機配信の確認は別に扱う。

- 2026-12-06: invitation-hints タスク4.1で自動提案を削除した。旧端末登録の経路（8.5）は約束どおり終わり、`hosting_invitation_notification.test.sql` から旧経路の3件を外した（13件 → 10件）。

- 2026-12-06: タスク3（iOS）・4（文書と通しの確認）を実装し、ローカルで確かめた。Simulator の開封・STG・実機は未実施。
- 2026-12-06: タスク2（Worker）を実装し、Worker のテストで確かめた。
- 2026-12-06: タスク1（DB）を実装し、ローカルの pgTAP で確かめた。
- 2026-12-06: 設計を生成した。上記の設計判断を記録し、未決事項を解消した。
- 2026-12-06: ユーザーの指示で新設。お誘いの受信通知を自動提案の通知基盤に相乗りさせた PR #23 の構成を、通知を独立させる方向へ改める。

[^migration-scheduling]: 2026-10-30 の自動提案の migration。
[^migration-invitation]: 2026-12-06 の PR #23 の migration。
