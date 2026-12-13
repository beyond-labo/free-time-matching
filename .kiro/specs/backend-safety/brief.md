---
type: Brief
title: "Backend ブロック・通報"
description: "ブロックと通報を自動提案から切り出し、友達・申請・お誘い・ヒントに共通の安全規則にする"
status: draft
sources:
  - id: user-invite-hints
    resource: conversation://2026-12-06/invite-hints
    title: 自動提案をテーブルごと削除し、通知を独立させる決定
  - id: old-block-draft
    resource: ../ios-safety-settings/requirements.md
    title: iOS 安全・設定要件（Requirement 1 通報、Requirement 2 ブロック）
kiro:
  depends_on:
    - .kiro/steering/roadmap.md
    - .kiro/specs/ios-safety-settings/requirements.md
    - .kiro/specs/backend-friendship/requirements.md
    - .kiro/specs/backend-hosting/requirements.md
    - .kiro/specs/backend-user-account-management/requirements.md
---

# Backend ブロック・通報 Brief

## Problem（切り出し前の課題）

ブロックと通報は初版の完成条件だが、Backend の実装は自動提案（automatic-friend-scheduling）の中にある。保存先は `private.scheduling_blocks`・`scheduling_reports`、API は `/v1/automatic-scheduling/blocks`・`reports` で、友達関係・申請・お誘いのブロック判定（トリガー）も自動提案の関数 `scheduling_blocked` を参照している。
自動提案をテーブルごと削除する決定により、このままではブロックと通報も失われる。[^user-invite-hints]

## Current State

ブロックの作成・解除・一覧と通報には本人 JWT を使う `/v1/safety` を用いる。Rust の `safety::handle` が入力と公開項目を検証し、DB の `private.safety_blocked` とペア単位の排他処理を維持する。

### 変更前の構成（履歴）

ブロックは、友達関係・申請・提案のいずれかがある相手にだけ作れる。作成すると、友達関係の解除、未処理の申請の取消、募集中のお誘いの招待の見送り扱い、自動提案の許可のオフと提案の取消を行う。解除と一覧の API はない。
通報は提案または友達・申請の相手に、定型理由（spam・harassment・other）で保存する。手動のお誘いの主催者を、お誘いから通報する経路はない。
iOS は友達プロフィールのブロックと通報を自動提案の Feature 経由で送っている。

## Desired Outcome

ブロックと通報を独立した Backend の仕様・モジュールにする。友達関係、申請、招待コード、お誘い、お誘いのヒントは、この仕様のブロック判定を使う。
既存のブロックと通報のデータは移行で引き継ぎ、自動提案を削除しても失われないようにする。

## Approach

既存のブロックの効果（友達解除、申請の取消、募集中の招待の無効化、以後の申請・招待の拒否）と秘匿の規則を維持し、自動提案に固有の効果（許可のオフ、提案・確定予定の取消）を外す。
iOS が前提にしているブロックの解除と一覧を加える。通報は、友達・申請・お誘いの相手を対象にする。

## Scope

### In

- ブロックの作成・解除・一覧、冪等性と競合、秘匿。
- ブロックが友達関係・申請・招待コード・お誘い・ヒントに与える影響。
- 通報の受付（友達・申請・お誘いの相手、定型理由）。
- 既存データの移行、退会時の扱い。

### Out

- 運営による通報の処理・是正の運用、ブロックの理由の入力、期限付きのブロック。
- iOS の画面（ios-safety-settings が所有）。
- 予定の最終確定への影響（後続の plan-confirmation が所有）。

## Boundary Candidates

- Safety（Backend）: ブロック・通報の保存と API、他機能が参照するブロック判定。
- 他機能: friendship・hosting・invitation-hints はブロック判定を読み取りで使い、ブロックの作成時の効果はこの仕様が適用する。

## Out of Boundary

友達関係・お誘いの業務規則を複製しない。暇を変更しない。

## Upstream / Downstream

- Upstream: backend-user-account-management、backend-friendship、backend-hosting。
- Downstream: invitation-hints（ヒントの対象外判定、自動提案の削除の前提）、ios-safety-settings。

## Existing Spec Touchpoints

- Adjacent: ios-safety-settings Requirement 1・2 の接続先を変える。backend-hosting のブロックの拒否（招待作成時）をこの仕様の判定へ移す。automatic-friend-scheduling Requirement 5.4・5.5 は置換済みにする。

## Constraints

- ブロックした事実、した人、日時を、相手と第三者へ返さない。
- 通報とブロックを独立に受け付ける。
- 既存のブロック・通報を失わない。

[^user-invite-hints]: 2026-12-06 の決定。自動提案はテーブルごと削除する。削除の前に、通知とブロック・通報を切り出す必要がある。
