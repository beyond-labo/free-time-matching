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

## 現行の実装（2026-12-13）

ブロックの作成・解除・一覧と通報には本人 JWT を使う `/v1/safety` を用いる。Rust の `safety::handle` が入力と公開項目を検証し、DB の `private.safety_blocked` とペア単位の排他処理を維持する。 公開 API と DB 契約は維持する。以下の旧実装の検証結果は Rust 版の配備や実機確認を示さない。

## 切り出し前の構成（main bc2abe4 時点）

- `private.scheduling_blocks`（本人→相手の主キー）と `scheduling_reports`（通報者、操作ID、相手、提案、定型理由）。[^migration-scheduling]
- `scheduling_apply_block` が、友達解除、申請の取消、募集中の招待の見送り扱い、自動提案の許可のオフと提案の再評価を行う。ブロックできるのは友達関係・申請・提案のいずれかがある相手。
- `scheduling_guard_relationship`・`scheduling_guard_invitation` のトリガーが、友達関係の成立・申請・招待をブロック中に拒否する。お誘いの受信通知の migration も `scheduling_blocked` を参照する。
- 解除・一覧の API はない。iOS の安全要件（ios-safety-settings Requirement 2.4）は解除を前提にしている。
- 旧ブランチ（e69e733）に、自動提案より前の前提で書いた `backend-safety-block` の要件の下書きがある。影響の事前確認（版つき）や予定確定への影響を含んでいたが、今回は現行の固定効果と iOS の要件に合わせ、事前確認は含めない。

## 判断

- 自動提案に固有の効果（許可のオフ、提案・確定予定の取消）は外す。予定の確定は後続の plan-confirmation で扱う。
- お誘いの主催者を、お誘いから通報できるようにする（招待先に限る）。これまで提案から通報できた経路の置き換え。
- 提案を対象にした既存の通報は、相手・理由・日時を残し、提案への参照を外して引き継ぐ。

## 設計判断（2026-12-06）

- 直列化は、2人の識別子から作る鍵の advisory lock（`safety_pair_lock`）にする。ブロックの作成・解除と、友達・申請・招待のガードトリガー、招待コードの解決が同じ鍵を取る。どちらが先でも、ブロック後に関係や有効な招待が残らない。自動提案のグローバルな lock は使わない。
- ガードは今と同じエラー（`friendship_unavailable`・`hosting_unavailable`）を返し、既存の Worker と iOS のエラーの扱いを変えない。
- 招待コードの解決にブロックの判定を加え、無効なコードと同じエラーにする（Requirement 2.4）。今は申請の挿入時にだけ拒否していた。
- 退会時の通報は、通報者と相手の識別子を null にし、理由・日時・お誘いの参照を残す（Requirement 7.3）。
- ブロックの一覧は日時を返さない。並び順にだけ使う。
- 旧 RPC（`automatic_scheduling_block`・`_block_proposal`・`_report`・`_report_friend`）と `scheduling_blocked` を、自動提案の削除までこの仕様の処理へ委ねる。旧表は残して書き込みを止め、自動提案の表と一緒に invitation-hints の contract migration で消す（実装時に変更。下記）。
- API は `/v1/safety/blocks`（POST・DELETE・GET）と `/v1/safety/reports`。相手の有無と理由を区別しない404を共通にする。

## 実装の記録（2026-12-06、タスク1〜3）

- migration `202612070002_safety.sql` を追加した。設計に加えた細部は次のとおり。
  - 旧 `scheduling_blocks`・`scheduling_reports` は消さず、以後は書き込まない。`scripts/verify.mjs` と運用（`docs/operations/supabase-auth.md`）は表の削除を承認済みの contract migration に分けるため。自動提案の削除の migration（invitation-hints タスク4.1）で他の表と一緒に消す。この migration の破壊的な候補は `safety_unblock` の実行時の DELETE だけで、既存の migration と同じくマーカーと説明を付けた。
  - 通報に `operation_id` を持たせ、移行した通報の操作IDを残した。旧経路の再送は、自動提案の削除までは旧 `scheduling_operations` で判定する。
  - ブロックの作成は `safety_create_block` にまとめ、lock を取ってから接点を判定する。新たに保存したときだけ効果を適用する（既にあれば成功だけ返す）。旧 `scheduling_apply_block` はこれを呼び、旧エラー `scheduling_unavailable` と自動提案の許可のオフを保つ。
  - `resolve_friend_invite_code` は lock の後の判定が確定したブロックを読むよう `volatile` にした。
  - Worker は通報の理由の値の誤りを 400 `safety_invalid` で返す。DB は直接の呼び出しに対して要件 5.6 どおり `safety_unavailable` を返す。
- 検証（ローカル DB `supabase_db_himatch`）:
  - `safety.test.sql` 65件と、既存の全 pgTAP（認証23、自動提案75、暇29、友達38、お誘い46、お誘いの通知13、通知39）が通った。`automatic_scheduling.test.sql` の通報の3件は、保存先を `safety_reports` に改めた。
  - 移行のデータは、スキーマを複製した一時の DB に旧ブロック2件と旧通報2件（提案からの通報を含む）を置いてから migration を当てる検査で9件を確かめた。全て移り、提案からの通報は相手・理由・日時・操作IDを保ち、移行の直後も拒否が続き、旧ガードがなく新しいガードが3つある。
  - 同じ一時の DB で自動提案のグローバルな lock のトリガーを止め（自動提案の削除後の状態）、2つのセッションで次を確かめた。承認が先ならブロックは lock を待って友達を解除する。ブロックが先なら承認は `friendship_unavailable` で拒否される。招待が先ならブロックは待って招待を見送る。いずれも関係や有効な招待が残らない。
  - 移行前の状態と並行の検査は CI の pgTAP では作れないため、リポジトリに置かない。
  - Worker の typecheck とテスト（68件、うち Safety 4件）が通った。
- 未実施: STG への適用、`supabase db lint`。

## 変更記録

- 2026-12-13: 未リリース中に Backend を Rust へ置き換える依頼に合わせ、[実装](../../../apps/backend/src/safety.rs) と [ルーター](../../../apps/backend/src/router.rs) に設計と作業項目を同期した。ブロック日時を含めず、接点がない場合と対象が存在しない場合の区別も公開しない。DB の応答を名前付きの項目で検証し、配列を誤って相手のプロフィールに読み替える場合も拒否する。

- 2026-12-06: invitation-hints タスク4.1で自動提案を削除した。旧ブロック・通報の経路（8.4）は約束どおり終わり、`safety.test.sql` から旧経路の7件を外した（65件 → 58件）。`automatic_scheduling.test.sql` は削除された。

- 2026-12-06: タスク1〜3を実装し、ローカルで確かめた。旧表は残し、自動提案の削除で消すように設計を改めた。

- 2026-12-06: 設計を生成した。上記の設計判断を記録し、未決事項を解消した。
- 2026-12-06: 自動提案をテーブルごと削除する決定に伴い新設。

[^migration-scheduling]: 2026-10-30 の自動提案の migration。
