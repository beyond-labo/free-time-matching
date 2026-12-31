---
type: Research
title: "Backend 友達招待調査"
description: "既存の空白と今回の契約判断"
status: stable
sources:
  - id: user-hosting-20260926
    resource: conversation://2026-09-26/availability-hosting-invitations
    title: 暇時間と友達招待に関する確定指示
kiro:
  depends_on:
    - .kiro/specs/backend-availability/design.md
    - .kiro/specs/backend-friendship/design.md
---

# 調査と設計判断

## Summary

本人の暇と友達関係を使って募集を作り、回答を役割別に返す。置換前の STG では [Simulator 2台での送受信・参加OK](../invitation-hints/research.md) が確認された。Rust 版の単体・Worker 結合試験と、STG や実機での検証を区別する。

## Design Decisions

### Decision: 暇と募集を原子的に作成する

- **Selected Approach**: DB RPC 内で本人暇OR統合と募集・招待先の保存を確定する。
- **Rationale**: 未登録時間からの招待で、暇だけまたは招待だけが残る状態を防ぐ。

### Decision: 招待先の暇を配信条件にしない

- **Selected Approach**: 選んだ承認済み友達全員へ送信し、回答した一部の時間だけをホストへ公開する。
- **Rationale**: 本人の予定希望と参加意思を分け、受信者の非公開情報を漏らさない。

## Change Log

- 2026-12-13: [Rust 版の STG での確認](../ios-staging-test-accounts/research.md)で、2人の暇登録、ヒントからの招待、後半のみの参加OK、主催者の取消と各自の暇削除を確認した。並行再送や権限違いの検証とは区別する。

- 2026-12-13: Rust 置換依頼に基づき [hosting.rs](../../../apps/backend/src/hosting.rs) と既存 RPC を照合。作成・一覧・詳細・回答・取消を Rust に移し、ヒント由来の指定と役割別の公開範囲を保持した。

- 2026-12-06: タスク5を migration `202612070003_hosting_origin.sql` で実装した。`hosting_create` の名前付き引数が PostgREST で2つの候補に分かれないよう、9引数の関数を消して `p_origin text default 'manual'` を持つ10引数の関数1つにした（自動提案の直列化のラッパーと `hosting_create_before_scheduling` の両方）。本体は現行の処理に origin の検証と保存を加えたもの。再送の比較は、移行前に保存した操作の再送が一致し続けるよう、`hint` のときだけ payload に `origin` を加える。Worker は `origin` が `hint` のときだけ `p_origin` を送り、`hint` 以外の値は400にする。
- 2026-12-06: 改めたタスク4を、通知の migration `202612070001_notification.sql` の中で実装した（トリガー `hosting_invitation_notify` と、お誘いの削除で取り下げる `hosting_notification_withdraw`）。`hosting_invitation_notification.test.sql` を通知の表に合わせて書き直し、ローカルで13件が通った。実 APNs と STG は未実施。
- 2026-12-31: TestFlight 版へのフィードバック（遊ぶ内容を自由に決めたい）により Requirement 9 を加え、設計・タスク・実装を同期した。文字数の上限、語の検査、カテゴリとの排他は実装時の判断で、要件はユーザーの確認待ち。
- 2026-12-06: 設計とタスクの自動提案の記述を、[invitation-hints](../invitation-hints/design.md)・[notification](../notification/design.md)・[backend-safety](../backend-safety/design.md) の設計へ同期した。冒頭の第一段階での適用を改め、本文の自動提案の前提を外した。招待の受信通知を通知の依頼（`private.notification_request`）へ載せ替え、ヒント由来の記録（`hostings.origin`、Requirement 8）を設計に加えた。旧版の通知のタスク4は、改めた Requirement 7 を証明しないため未完了に戻し、タスク5（origin）を追加した。
- 2026-12-06: ユーザーの決定（自動提案をお誘いのヒントに置き換え、通知とブロック・通報を独立させる。[roadmap](../../steering/roadmap.md)）に合わせて要件を同期した。根拠と新しい正本は [invitation-hints](../invitation-hints/requirements.md)、[notification](../notification/requirements.md)、[backend-safety](../backend-safety/requirements.md)。この仕様の要件は今回の変更より前から未承認のため、承認は再設定していない（Requirement 7・8 を含めて承認待ち）。設計とタスクの自動提案の記述は未同期で、次の設計工程で扱う。

- 2026-12-06: タスク4を実装した。通知の行と配信の行は `hosting_invitations` の AFTER INSERT トリガーで作り、作成関数の再定義を避けた。自動提案の snapshot は `proposal_id` のある通知だけを返す。検証は tasks.md のタスク4に記録した。
- 2026-12-06: ios-hosting Requirement 6.5–6.8 の追加に合わせ、招待作成と同じトランザクションで受信者ごとの通知を保存して iOS 端末への配信を予約する Requirement 7 を追加した。端末登録と APNs 配送は自動提案の通知基盤を使う。要件の意味が変わったため要件以降は未承認のまま、設計・タスクの同期を待つ。
- 2026-12-06: Requirement 7 をユーザーが承認した。設計に「招待の受信通知」（通知テーブルの拡張、招待挿入時のトリガー、配送 Worker の種類追加、配備順）を追記し、タスク4を追加した。設計・タスクは承認待ち。
- 2026-09-26: ユーザーの計画承認により、実Backendで招待・受信・部分回答までを対象とし、最終予定確定は後続に分離した。
- 2026-09-27: 招待・回答・取消を別レコードと RPC で実装。友達行ロック、本人暇との原子的統合、役割別投影、再送・version 競合を Worker/pgTAP で確認した。STG の送受信確認は残る。
- 2026-09-27: クロス仕様レビューにより、作成レスポンスは `{ hosting }` のみで本人暇は別途再取得する契約へ記述を修正。回答期限は別フィールドを返さず候補開始時刻から導出する。
- 2026-11-08: 参加OK後の時間変更・取消が常に `hosting_conflict` になる不具合を修正した。`hosting_respond_before_scheduling`（202609260002 で導入）は参加OK済みの招待を一律に拒否しており、Requirement 4.4 の「expectedVersion が現在と異なる場合だけ競合」と矛盾していた。`supabase/migrations/202611080001_hosting_response_change.sql` で版一致時の変更・取消・再参加を受け付けるよう置き換え、`supabase/tests/hosting.test.sql`（計46件）で確認した。Supabase CLI 2.117.0 の `db lint` と `test db` は成功。契約とAPIは変えていない。
