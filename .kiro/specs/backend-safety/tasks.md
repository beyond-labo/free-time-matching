---
type: Implementation Plan
title: "Backend ブロック・通報の実装計画"
description: "Safety の DB・API の新設と、自動提案からのブロック・通報の移行"
status: draft
sources:
  - id: design
    resource: ./design.md
    title: Backend ブロック・通報の設計
kiro:
  depends_on:
    - .kiro/specs/backend-safety/requirements.md
    - .kiro/specs/backend-safety/design.md
---

# Implementation Plan

- [x] 1. Safety の DB を作り、旧ブロック・通報を移す
- [x] 1.1 ブロック・通報の表と RPC を作る
  - migration `202612070002_safety.sql` に `private.safety_blocks`・`safety_reports`・`safety_operations`、`safety_pair_lock`・`safety_blocked`・`safety_has_contact`・`safety_apply_block`、`public.safety_block`・`safety_unblock`・`safety_blocks`・`safety_report` を置く。
  - 完了条件: pgTAP で、接点の条件と共通のエラー、友達の解除後のブロック・通報、効果（友達の解除、申請の双方向の取消、主催・招待の両方向の招待の見送り、暇の不変）、解除で関係が戻らないこと、一覧の項目と削除済みの相手の除外、お誘いからの通報は招待先だけ、理由の値、冪等性と競合、退会中の拒否、退会時の cascade と通報の匿名化が通る。
  - `safety_blocked` はヒントの対象外の判定にも使う。ヒントからの除外は invitation-hints タスク1.2の pgTAP で確かめる。
  - _Requirements: 1.1, 1.2, 1.3, 1.4, 1.5, 2.1, 2.2, 2.3, 2.5, 2.6, 3.1, 3.2, 3.3, 4.1, 4.2, 4.4, 4.5, 5.1, 5.2, 5.3, 5.4, 5.5, 5.6, 6.1, 6.2, 7.1, 7.2, 7.3_
- [x] 1.2 友達・申請・招待・招待コードのガードを Safety の判定へ切り替える
  - 新しいガードトリガーと、ブロックを判定する `resolve_friend_invite_code` を置き、2人の lock を取ってから判定する。今と同じエラーを返す。
  - 完了条件: pgTAP で、ブロック中の申請・友達の成立・招待の拒否、招待コードの解決が無効なコードと同じエラーになること、解除後は通常に戻ることが通る。2つのセッションでブロックと友達の承認・招待を並行に実行し、関係や有効な招待が残らないことを確かめる。
  - _Requirements: 2.4, 4.3, 6.3_
  - _Depends: 1.1_
- [x] 1.3 旧ブロック・通報を移し、旧 RPC を委ねる
  - 同じ migration で `scheduling_lock` を取り、`scheduling_blocks`・`scheduling_reports` を移して（提案への参照は外す）、旧ガードトリガーを消す。`scheduling_blocked`・`scheduling_apply_block`・`automatic_scheduling_report`・`_report_friend` を Safety の処理へ委ねる。旧表は書き込みを止めて残し、invitation-hints タスク4.1で消す。
  - 完了条件: pgTAP で、既存のブロックと通報（提案からの通報を含む）が移ること、移行の前後で拒否が途切れないこと、旧 RPC がこの仕様の処理になることが通る。既存の `automatic_scheduling.test.sql`・`friendship.test.sql`・`hosting.test.sql` が通る。
  - _Requirements: 8.1, 8.2, 8.3, 8.4_
  - _Depends: 1.2_

- [x] 2. Safety の API を作る
  - Worker の `Safety` モジュール（Domain、Port、Supabase Repository、`/v1/safety` の route）と `ApiError` の対応を作り、`createApp` に載せる。
  - 完了条件: Worker テストで、入力の検証、`no-store`、404・409・400・403 の対応、一覧の項目に日時がないことが通る。
  - _Requirements: 1.1, 1.3, 3.4, 4.1, 4.4, 5.1, 5.6, 6.2_
  - _Depends: 1.1_

- [x] 3. 文書を更新し、通しで確認する
  - `docs/architecture/api-contracts.md` に `/v1/safety` を加える。ローカル DB に migration を当てて全 pgTAP、Worker の typecheck とテストを流し、結果を research.md に記録する。
  - 完了条件: 文書が更新され、検証結果が記録されている。
  - _Requirements: 3.4, 8.1_
  - _Depends: 1.3, 2_
