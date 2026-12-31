---
type: Brief
title: "通知"
description: "通知の記録・端末登録・配送を自動提案から切り出し、どの機能からも使える汎用の仕組みにする"
status: draft
sources:
  - id: user-notification-split
    resource: conversation://2026-12-06/invite-hints
    title: 通知を自動提案の前提から切り離し、汎用の「通知」として切り出す指示
  - id: invitee-notification
    resource: ../backend-hosting/requirements.md
    title: 招待の受信通知（backend-hosting Requirement 7）
kiro:
  depends_on:
    - .kiro/steering/roadmap.md
    - .kiro/specs/automatic-friend-scheduling/design.md
    - .kiro/specs/backend-hosting/requirements.md
    - .kiro/specs/backend-user-account-management/requirements.md
---

# 通知 Brief

## Problem（切り出し前の課題）

通知の記録、端末登録、APNs への配送が、自動提案（automatic-friend-scheduling）の一部として作られている。手動のお誘いの受信通知（backend-hosting Requirement 7）は、自動提案のテーブル・RPC・端末登録 API に相乗りしている。
自動提案はお誘いのヒントへ置き換えてテーブルごと削除するため、このままでは通知も一緒に失われる。また、お誘いの通知が自動提案の内部構造に依存しており、関心の分離ができていない。[^user-notification-split]

## Current State

端末の登録・停止は `PUT /v1/notifications/device` に一本化した。Rust の `notification::scheduled` が毎分の配送を担当し、Worker のホストが APNs への署名と送信を行う。旧自動提案の端末 API と定期処理は削除済み。

### 変更前の構成（履歴）

`private.scheduling_notifications`・`scheduling_devices`・`scheduling_deliveries` と、`automatic_scheduling_device`・`automatic_scheduling_delivery_claim`・`automatic_scheduling_delivery_finish` の RPC、Worker の `Notification` モジュール（APNs への署名付き送信）がある。
通知の行は `proposal_id` か `hosting_id` のどちらかを持ち、種類は `proposal`・`confirmed`・`cancelled`・`invitation`。端末登録は `PUT /v1/automatic-scheduling/device`。
iOS では `SchedulingPushAdapter` と `SchedulingAppDelegate` が `AutomaticScheduling` モジュールの中にあり、通知の許可は設定シートの自動提案の区分に置かれている。通知を開くと最新の状態を取り直してお知らせを開く（PR #24 で異常終了を修正済み）。

## Desired Outcome

通知を独立した仕様・モジュールにする。通知は「誰に、どの種類の、どの対象についての知らせか」だけを扱い、各機能の内部に依存しない。
各機能（今はお誘いの受信）は通知を作る側として、自分の業務トランザクションの中で通知を依頼する。端末登録、配送、再送、無効な端末の停止、iOS の通知許可と通知を開いたときの処理は通知が持つ。

## Approach

既存の配送・端末登録の振る舞い（lease、再送、無効トークンの停止、トークン所有者の移転、本文の固定文）を維持したまま、テーブル・RPC・API・iOS のモジュールを通知の名前と境界へ移す。既存の端末登録とお誘いの通知は移行で引き継ぎ、利用者に再登録を求めない。
自動提案の通知（`proposal`・`confirmed`・`cancelled`）は移さず、invitation-hints の移行で自動提案と一緒に削除する。

## Scope

### In

- 通知の記録と配送の予約を、各機能から依頼できる契約。
- 端末の登録・停止・所有者の移転、APNs への配送、再送、無効な端末の停止。
- 種類ごとの文と、含めてよい情報の規則。
- iOS の通知の許可、端末登録、ログアウト時の停止、通知を開いたときの処理、設定シートの通知の区分。
- 既存データの移行と、お誘いの受信通知の載せ替え。

### Out

- 通知を作る業務規則（いつ、誰に送るか）。各機能の仕様が持つ。
- アプリ内のお知らせ一覧（受信箱）の内容。各機能の投影が持つ。
- 種類ごとの購読設定、アイコンのバッジ、Android への配信、メール。

## Boundary Candidates

- Notification（Backend）: 通知・端末・配送の保存、配送 Worker、端末登録 API。
- Notification（iOS）: 通知の許可、端末登録、通知を開いたときの経路。
- 通知を作る側: backend-hosting（お誘いの受信）。今後の機能も同じ契約を使う。

## Out of Boundary

通知を作る側の業務状態を参照・変更しない。通知の成否を業務の成否に反映しない。

## Upstream / Downstream

- Upstream: backend-user-account-management（本人・退会状態）。
- Downstream: backend-hosting、invitation-hints（自動提案の削除の前提）、ios-safety-settings、ios-app-integration。

## Existing Spec Touchpoints

- Extends: なし（新規）。
- Adjacent: backend-hosting Requirement 7 を通知を使う側として書き直す。automatic-friend-scheduling の通知の記述は置換済みにする。ios-safety-settings Requirement 3 の通知設定の接続先を変える。

## Constraints

- お誘いの通知に含めるのは相手の名前と遊ぶ内容だけとし、通常ログには記録しない。
- 配送の失敗・未登録・拒否で、通知を作った業務トランザクションを失敗させない。
- 通知を作る側の対象が消えたとき、未配信の通知を送らない。
- Push を利用の条件にしない。

[^user-notification-split]: 2026-12-06 の指示。通知は自動提案の前提から切り離し、「通知」として切り出して汎用化する。自動提案と密結合しないようにする。
