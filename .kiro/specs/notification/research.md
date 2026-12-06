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

## 未決事項（設計で扱う）

- テーブル・RPC の名前の変更方法（rename か新設＋移し替えか）と、Worker と migration の配備順。
- 配送の取り出しの直列化を、自動提案の lock から独立させる方法。

## 変更記録

- 2026-12-06: ユーザーの指示で新設。お誘いの受信通知を自動提案の通知基盤に相乗りさせた PR #23 の構成を、通知を独立させる方向へ改める。

[^migration-scheduling]: 2026-10-30 の自動提案の migration。
[^migration-invitation]: 2026-12-06 の PR #23 の migration。
