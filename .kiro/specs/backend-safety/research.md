---
type: Research
title: "Backend ブロック・通報の切り出しの調査"
description: "自動提案に埋め込まれたブロック・通報の現状と、切り出しの判断・未決事項"
status: draft
sources:
  - id: migration-scheduling
    resource: ../../../supabase/migrations/202610300001_automatic_scheduling.sql
    title: 自動提案の migration（ブロック・通報のテーブルと RPC、友達・お誘いのガード）
  - id: user-invite-hints
    resource: conversation://2026-12-06/invite-hints
    title: 自動提案をテーブルごと削除する決定
kiro:
  depends_on:
    - .kiro/specs/backend-safety/requirements.md
---

# Backend ブロック・通報の切り出しの調査

## 現状（main bc2abe4 時点）

- `private.scheduling_blocks`（本人→相手の主キー）と `scheduling_reports`（通報者、操作ID、相手、提案、定型理由）。[^migration-scheduling]
- `scheduling_apply_block` が、友達解除、申請の取消、募集中の招待の見送り扱い、自動提案の許可のオフと提案の再評価を行う。ブロックできるのは友達関係・申請・提案のいずれかがある相手。
- `scheduling_guard_relationship`・`scheduling_guard_invitation` のトリガーが、友達関係の成立・申請・招待をブロック中に拒否する。お誘いの受信通知の migration も `scheduling_blocked` を参照する。
- 解除・一覧の API はない。iOS の安全要件（ios-safety-settings Requirement 2.4）は解除を前提にしている。
- 旧ブランチ（e69e733）に、自動提案より前の前提で書いた `backend-safety-block` の要件の下書きがある。影響の事前確認（版つき）や予定確定への影響を含んでいたが、今回は現行の固定効果と iOS の要件に合わせ、事前確認は含めない。

## 判断

- 自動提案に固有の効果（許可のオフ、提案・確定予定の取消）は外す。予定の確定は後続の plan-confirmation で扱う。
- お誘いの主催者を、お誘いから通報できるようにする（招待先に限る）。これまで提案から通報できた経路の置き換え。
- 提案を対象にした既存の通報は、相手・理由・日時を残し、提案への参照を外して引き継ぐ。

## 未決事項（設計で扱う）

- 友達・申請・お誘いとブロックの直列化を、自動提案の lock とラッパー関数から独立させる方法。
- 退会時の通報の保持範囲（Requirement 7.3）の具体。

## 変更記録

- 2026-12-06: 自動提案をテーブルごと削除する決定に伴い新設。

[^migration-scheduling]: 2026-10-30 の自動提案の migration。
