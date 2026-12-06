---
type: Implementation Plan
title: "Backend 友達招待実装計画"
description: "実招待、回答、取消、認可と検証"
status: stable
sources:
  - id: backend-hosting-design
    resource: ./design.md
    title: Backend 友達招待設計
kiro:
  depends_on:
    - .kiro/specs/backend-hosting/requirements.md
    - .kiro/specs/backend-hosting/design.md
---

> 適用範囲（2026-10-29）: この文書は既存の手動募集・招待・部分回答の互換性契約を記録する。第一段階の中心は [自動提案・予定成立](../automatic-friend-scheduling/requirements.md) へ置換した。本文の「対象外」は手動Hosting境界の対象外を意味し、製品全体の自動確定・通知を後続へ送る判断には使わない。既存タスクの完了は自動提案の達成証拠ではない。


# Implementation Plan

- [x] 1. 募集と受信者別回答のDB・RLS・RPCを追加する
  - 本人暇との原子的作成、承認済み友達全件検証、再送とversion、取消・期限をDBテストで確認する。
  - _Requirements: 1.1, 1.2, 1.3, 1.4, 2.2, 2.3, 2.4, 2.5, 4.4, 4.5, 5.1, 5.2, 5.3, 5.4_
  - _Boundary: HostingData, HostingPrivacy_
  - _Depends: backend-availability task 6_

- [x] 2. Worker APIと役割別投影を実装する
  - 作成、一覧、詳細、部分回答、辞退、取消の入力・応答・エラーを固定し、非公開情報がレスポンスとログへ出ないことを確認する。
  - _Requirements: 1.1, 2.1, 3.1, 3.2, 3.3, 3.4, 4.1, 4.2, 4.3, 4.4, 6.3_
  - _Boundary: HostingPresentation, HostingRepository_
  - _Depends: 1_

- [ ] 3. 実招待の縦断検証を行う
  - 別actor・非友達・同時再送・期限・取消・募集中削除と2アカウントの送受信を確認し、未実施環境検証を区別して記録する。
  - _Requirements: 1.3, 2.4, 2.5, 3.1, 4.4, 5.2, 6.1, 6.2_
  - _Boundary: HostingValidation_
  - _Depends: 1, 2_

- [x] 4. 招待の受信通知を通知基盤へつなぐ
  - 通知テーブルへ `hosting_id` と種類 `invitation` を追加し、招待の挿入と同じトランザクションで受信者ごとの通知行と有効な端末への配信行を作る。自動提案の snapshot には招待の通知を返さない。
  - 配送 Worker が `invitation` を受け付け、募集の内容を含まない固定文で APNs へ送る。
  - 完了条件: pgTAP で通知行・配信行・ホストへの通知なし・再送で重複なし・snapshot の分離を、Worker テストで `invitation` の受付と本文を確認する。実 APNs と STG は未実施として区別する。
  - 完了の根拠（2026-12-06）: migration `202612060001_hosting_invitation_notification.sql` と pgTAP `hosting_invitation_notification.test.sql`（13件）。ローカル DB へ migration を同じトランザクションで当てて全6ファイルの pgTAP が通過した（ロールバック済み、`supabase test db` での適用は CI に委ねる）。Worker は typecheck と vitest 58件が通過した。ブロック関係・退会済みの宛先は既存ガードで招待自体が拒否されることを既存の pgTAP が示す。実 APNs と STG は未実施。
  - _Requirements: 7.1, 7.2, 7.3, 7.4, 7.5, 7.6_
  - _Boundary: HostingData, NotificationDelivery_
  - _Depends: 1, automatic-friend-scheduling task 4_
