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
    - apps/backend/test/runtime.worker.test.ts
    - .kiro/specs/invitation-hints/design.md
    - .kiro/specs/notification/design.md
    - .kiro/specs/backend-safety/design.md
---

> 適用範囲（2026-12-06 改訂）: お誘いは第一段階の主導線である。招待の受信通知は [notification](../notification/design.md) の `private.notification_request` を使い、ブロックの拒否は [backend-safety](../backend-safety/design.md) のガードに従う。ヒントから作られたお誘いは `origin` で記録する（Requirement 8、[invitation-hints](../invitation-hints/design.md)）。既存タスクのチェックは記載された既存契約の証拠であり、通知・安全・ヒントの新しい達成を示さない。


# Implementation Plan

- [x] 1. 募集と受信者別回答のDB・RLS・RPCを追加する
  - 本人暇との原子的作成、承認済み友達全件検証、再送とversion、取消・期限をDBテストで確認する。
  - _Requirements: 1.1, 1.2, 1.3, 1.4, 2.2, 2.3, 2.4, 2.5, 4.4, 4.5, 5.1, 5.2, 5.3, 5.4_
  - _Boundary: HostingData, HostingPrivacy_
  - _Depends: backend-availability task 6_

- [x] 2. Rust の `src/hosting.rs` で Worker API と役割別投影を実装する
  - 作成、一覧、詳細、部分回答、辞退、取消の入力・応答・エラーを固定し、非公開情報がレスポンスとログへ出ないことを確認する。
  - _Requirements: 1.1, 2.1, 3.1, 3.2, 3.3, 3.4, 4.1, 4.2, 4.3, 4.4, 6.3_
  - _Boundary: hosting::handle, hosting::project, Io_
  - _Depends: 1_

- [ ] 3. 実招待の縦断検証を行う
  - Rust 版の Worker で別actor・非友達・同時再送・期限・取消・募集中削除と2アカウントの送受信を確認し、未実施環境検証を区別して記録する。
  - _Requirements: 1.3, 2.4, 2.5, 3.1, 4.4, 5.2, 6.1, 6.2_
  - _Boundary: HostingValidation_
  - _Depends: 1, 2_

- [x] 4. 招待の受信通知を通知の依頼へ載せ替える
  - `hosting_invitations` の AFTER INSERT トリガー `hosting_invitation_notify` が `private.notification_request(invitee, 'hosting_invitation', 'hosting', hosting_id)` を呼び、`hostings` の削除で `notification_withdraw` を呼ぶ。旧トリガー `scheduling_notify_hosting_invitation` を置き換える。
  - 完了条件: pgTAP で招待ごとの通知1件・ホストへの通知なし・再送で重複なし・作成の失敗で通知なし・削除で未配信の停止を確認する。実 APNs と STG は未実施として区別する。
  - 再評価（2026-12-06）: 旧版（通知テーブルへ `hosting_id` と種類 `invitation` を追加し、自動提案の通知基盤へ直接書く）は migration `202612060001_hosting_invitation_notification.sql` と pgTAP 13件で完了していたが、要件7を通知の依頼の形へ改めたため未完了に戻した。旧版の完了の根拠は git の履歴と research.md に残る。実装は notification の移行 migration と同じ変更で行う。
  - 検証（2026-12-06）: `202612070001_notification.sql` で実装し、ローカル DB の pgTAP（`hosting_invitation_notification.test.sql` 13件、既存の全テスト）が通った。実 APNs と STG は未実施。
  - _Requirements: 7.1, 7.2, 7.3, 7.4, 7.5, 7.6_
  - _Boundary: HostingData_
  - _Depends: 1, notification（移行 migration）_

- [x] 5. ヒント由来の記録を加える
  - `hostings.origin`（manual・hint）と `hosting_create` の `p_origin` 引数を加え、再送の payload に含める。`POST /v1/hostings` の任意の `origin` を検証して渡す。役割別の投影に `origin` を含めない。
  - 完了条件: pgTAP で保存・再送の比較・投影に出ないことを、Worker テストで入力検証を確認する。
  - 検証（2026-12-06）: migration `202612070003_hosting_origin.sql` で実装し、ローカル DB の pgTAP（`hosting_origin.test.sql` 13件、`hosting.test.sql` 46件、既存の全テスト）と Worker のテスト（入力検証と、ヒントのときだけ `p_origin` を送ること）が通った。STG は未実施。
  - _Requirements: 8.1, 8.2, 8.3_
  - _Boundary: HostingData, HostingApi_
  - _Depends: 1_

- [x] 6. 自由に書いた内容を保存して返す
  - migration `202612310001_hosting_activity.sql`、`src/hosting.rs` の検証と投影、`src/nickname.rs` の語の一覧の分割を行う。
  - 完了条件: pgTAP で保存・両者への投影・再送・排他制約を、Rust のテストで文字数・制御文字・不適切な語・カテゴリとの排他を確認する。
  - 検証（2026-12-31）: Rust のテスト61件と、素の PostgreSQL 16 に全 migration を適用した pgTAP（`hosting_activity.test.sql` 13件と既存の全テスト）が通った。STG は未実施。
  - _Requirements: 2.1, 3.2, 9.1, 9.2, 9.3, 9.4_
  - _Boundary: HostingData, HostingApi_
  - _Depends: 1, 5_

- [x] 7. 回答期限を候補の終了時刻にする
  - migration `202612310002_hosting_reply_until_end.sql` で、投影の状態、回答、取消、募集中の暇の保護の判定を開始時刻から終了時刻へ変える。終わった区間の参加OKを拒否する。
  - 完了条件: pgTAP で、開始後の回答・撤回・取消・暇の保護と、終了後の期限切れを確認する。
  - 検証（2026-12-31）: 素の PostgreSQL 16 に全 migration を適用した pgTAP（`hosting_reply_until_end.test.sql` 14件と既存の全テスト）が通った。STG は未実施。
  - _Requirements: 2.3, 3.2, 4.4, 4.6, 5.1_
  - _Boundary: HostingData_
  - _Depends: 6_
