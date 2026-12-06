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

## 現状（main bc2abe4 時点）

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
- 配備順は migration → Worker。旧 Worker は旧表から取り出すが、招待の行は移した後に旧表から消すため二重に送らない。移行の直前に lease された行は同じ delivery id（APNs の collapse id）なので、再送しても重複表示にならない。
- 種類は `private.notification_kinds` に登録し、`subject_type` との組を検査する。お誘いの種類名は `hosting_invitation`（旧 `invitation`）。
- 対象の削除は依頼元が `notification_withdraw` を呼ぶ契約にし、通知は依頼元のテーブルに外部キーを持たない。
- APNs のペイロードに独自キー `kind`・`recipientId` を加え、iOS が開封時に受信者と現在の本人を照合する（Requirement 7.2）。ロック画面には出ない。
- 配送の cron を毎分にする。これまでは自動提案の tick と同じ15分ごとで、お誘いの受信の通知が最大15分遅れていた。自動提案の tick は削除まで15分ごとの別の cron に分ける。
- iOS の設定シートの通知は、トグル1行と i ボタンにする（product.md「画面の簡潔さ」）。
- セッション失効では Backend への停止を送れない場合がある。そのときはローカルの設定だけを消し、次の本人の登録で所有者が移るときに前の所有者の未配信を止める。既知の限界として、次の登録まで前の所有者の通知がその端末に届きうる。

## 変更記録

- 2026-12-06: 設計を生成した。上記の設計判断を記録し、未決事項を解消した。
- 2026-12-06: ユーザーの指示で新設。お誘いの受信通知を自動提案の通知基盤に相乗りさせた PR #23 の構成を、通知を独立させる方向へ改める。

[^migration-scheduling]: 2026-10-30 の自動提案の migration。
[^migration-invitation]: 2026-12-06 の PR #23 の migration。
