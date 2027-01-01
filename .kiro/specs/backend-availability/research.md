---
type: Research
title: "Backend 暇時間 API 調査"
description: "現行の認証、Worker、Supabase migration、RLS、テスト証拠の調査記録"
status: draft
sources:
  - id: route-source
    resource: ../../../apps/backend/src/availability.rs
    title: Availability route
  - id: repository-source
    resource: ../../../apps/backend/src/lib.rs
    title: Rust の DB 接続境界
  - id: migration-source
    resource: ../../../supabase/migrations/202609250001_availability.sql
    title: Availability migration
  - id: db-test-source
    resource: ../../../supabase/tests/availability.test.sql
    title: Availability pgTAP test
  - id: worker-test-source
    resource: ../../../apps/backend/test/runtime.worker.test.ts
    title: Availability Worker test
  - id: api-policy
    resource: ../../../docs/architecture/api-contracts.md
    title: API 契約方針
kiro:
  depends_on:
    - apps/backend/src/router.rs
    - apps/backend/host/auth.ts
    - supabase/migrations/202609210001_auth_profile_and_deletion.sql
    - .kiro/specs/ios-availability/requirements.md
---

# 調査と設計判断

## Summary

`/v1/availability` の HTTP 契約と JWT・RLS による本人境界を保ち、入力検証・再送・応答投影を Rust に移した。DB では所有者単位のロックと重複制約を使い、区間の統合・減算、募集中の候補の削除拒否を行う。旧版の STG での確認記録と、Rust 版のローカル試験を区別する。

## Research Log

### 本人区間のOR統合と減算

- **Context**: 重複・接する暇を一つにし、選択区間を複数枠から差し引く。
- **Sources Consulted**: `202609260001_availability_interval_ops.sql`, `202609260002_hosting.sql`, `supabase/tests/availability.test.sql`, `supabase/tests/hosting.test.sql`, `src/availability.rs`
- **Findings**: 所有者の advisory lock を取得し、連鎖する隣接区間を一つに統合する。減算は残る左右へ元属性を引き継ぐ。操作IDと payload の組を保存して同内容再送を返す。募集中の重複は delete trigger が拒否し、募集作成時の統合だけ private な取引中 guard を通す。旧テーブル CHECK が小数秒を丸め得るため、既存行を変更せず書込 trigger に正確な15分境界判定を加えた。
- **Implications**: 旧ID API は互換維持し、新規操作は区間APIを使う。ローカルの同一 owner 同時登録でロック待ち後に1区間へ統合されることを確認した。STG/本番の接続は別途確認する。

### 現行 Worker 境界

`src/router.rs` は JWT 検証に成功した場合だけ `src/availability.rs` へ処理を渡す。`host/auth.ts` が返す主体を保存時の所有者とし、本人の JWT と publishable key で Supabase に接続する。

### 入力と DB 制約

- **Context**: API の入力検証だけでなく、DB の最終防衛を確認した。
- **Sources Consulted**: `src/availability.rs`, `202609250001_availability.sql`
- **Findings**: category は `game|meal|call|work|null`、visibility は `privateUntilAccepted|shareOnHosting`。日時は timezone 付き、15 分境界、現在から 14 日以内。DB は interval、quarter-hour、enum-like CHECK、window trigger、同一 owner の `[)` overlap exclusion を持つ。
- **Implications**: route と DB を重複防御として扱い、DB error code `23P01`, `23505`, `availability_overlap`, `23514`, `availability_invalid` を安定 error へ変換する。

### Privacy、RLS、アカウント削除

- **Context**: 非公開情報と削除状態が本 API で漏れないことを確認した。
- **Sources Consulted**: migration、`supabase/tests/availability.test.sql`、`202609210001_auth_profile_and_deletion.sql`、`apps/backend/src/lib.rs`
- **Findings**: select/insert/update/delete policy は `owner_user_id = auth.uid()` と `public.is_account_active()` を要求する。`auth.users` 外部キーは cascade。pgTAP は別 actor の read/create を拒否し、削除 request 後に read/create が拒否されることを検証する。
- **Implications**: Worker 単独の owner check や prototype 表示を認可の証拠にしない。service role key を通常操作へ使わず、削除受付後は `account_deletion_in_progress` または RLS 拒否としてアクセス停止を維持する。

### 再送と競合

- `src/availability.rs` の `create` は本人 ID を付けて一度だけ挿入する。競合時のみ本人の JWT で同じ ID を検索し、時刻・カテゴリ・公開設定が一致すれば成功を返す。他人の ID の存在は明かさない。
- 区間操作は `202609260001_availability_interval_ops.sql` に再送時の `return saved_result` がある。[pgTAP](../../../supabase/tests/availability.test.sql) と [既存の API 契約](../../../docs/architecture/api-contracts.md) は後続の変更後にも保存済みの結果を返す。今回の移植はこの再送時の挙動を維持する。要件8.4の「最新一覧」との差はタスク6に戻し、承認された要件を変更せず残している。

### 観測と検証限界

`src/availability.rs` の単体テストは合成した DB 応答による照合、`test/runtime.worker.test.ts` は Worker と Wasm の接続、`test/auth.worker.test.ts` は JWT 検証を扱う。実 DB の同時性、公開環境の JWKS、ログの秘匿は個別に確認する。OpenAPI 生成は未導入。

## Architecture Pattern Evaluation

| Option | Description | Strengths | Risks / Limitations | Notes |
|---|---|---|---|---|
| Rust と Worker ホスト | Rust → Io → Supabase REST → RLS | I/O の差し替えと特権の分離 | 実 DB の同時性は別途検証 | 採用 |
| service-role repository | Worker が service role で DB を操作 | server 側で一括制御 | RLS を迂回し privacy 境界を弱める | 不採用 |
| DB RPC for interval operations | OR統合と減算を SQL function へ集約 | 区間操作の再送・同時性・募集guardを一取引で扱える | 旧ID API は引き続き別経路 | 今回の区間APIに採用 |

## Design Decisions

### Decision: 本人 JWT + RLS の二重境界

- **Context**: 非公開の暇時間を本人限定で保存する。
- **Alternatives Considered**: Worker の owner check のみ、service role で server-side authorization、利用者 JWT と RLS。
- **Selected Approach**: JWT subject を actor として渡し、publishable key + bearer token で Supabase REST を呼ぶ。Postgres RLS を正本の最終防衛にする。
- **Rationale**: 既存 Auth/DB 方針と一致し、Worker のバグが他 actor の read/write を直ちに許可しない。
- **Trade-offs**: route と DB の検証が重複するが、制約漏れと migration 実行時の safety を別々に確認できる。
- **Follow-up**: staging で signed JWT と RLS を実接続して確認する。

### Decision: client UUID による create-only replay/conflict

- **Context**: ネットワーク再送で同じ slot が二重作成されることを防ぐ。
- **Alternatives Considered**: server UUID と無条件 upsert、Idempotency-Key テーブル、client UUID + payload 比較。
- **Selected Approach**: `PUT /availability/{id}` の client UUID を作成識別子とし、同一 payload は replay、差異は conflict、既存行を更新しない。
- **Rationale**: 現行 iOS/Worker の ID 契約を維持し、DB の PK と重複制約を利用できる。
- **Trade-offs**: 競合と既存行の読み取りは別の要求になるため、同時挿入の最終結果は DB 制約と統合テストで証明する必要がある。
- **Follow-up**: 必要なら将来 SQL RPC へ移し、同一 UUID の atomic replay を強化する。

## Risks & Mitigations

- 同一 UUID の同時 create で片方が generic `23505` になる可能性 — Supabase error mapping と実 DB concurrency test を追加する。
- `now()` の route/DB 境界がずれる可能性 — 時計境界と migration trigger を別テストにする。
- log に user ID や時間区間が混入する可能性 — structured log の allowlist と redaction test を用意する。
- OpenAPI と route validation が乖離する可能性 — Backend schema を正本にして生成契約の導入を別タスクで明記する。

## References

- [API 契約](../../../docs/architecture/api-contracts.md) — Backend 所有 HTTP schema と `/v1` 方針
- [Supabase Auth・Database CI/CD](../../../docs/operations/supabase-auth.md) — migration と RLS の運用方針
- [Cloudflare Workers Hono](https://hono.dev/) — 旧 Worker の資料（2026-09-25確認対象、未取得）

## Change Log

- 2026-12-13: [Rust 版の STG での確認](../ios-staging-test-accounts/research.md)で、2人の暇登録、ヒントからの招待、後半のみの参加OK、主催者の取消と各自の暇削除を確認した。並行再送や権限違いの検証とは区別する。

- 2026-12-13: 未リリース中の Rust 置換依頼に基づき [実装](../../../apps/backend/src/availability.rs) と [区間操作の SQL](../../../supabase/migrations/202609260001_availability_interval_ops.sql) を照合。作成順序とテスト境界を訂正し、後続操作後の再送を未検証として明示した。

- 2026-12-06: 設計とタスクの自動提案の記述を、[invitation-hints](../invitation-hints/design.md)・[notification](../notification/design.md)・[backend-safety](../backend-safety/design.md) の設計へ同期した。冒頭の第一段階での適用を改め、本文の自動提案の前提を外した。暇の API とテーブルは変えず、ヒントの照合は invitation-hints が読み取りだけで行う。完了済みタスクの意味は変わらない。
- 2026-12-06: ユーザーの決定（自動提案をお誘いのヒントに置き換え、通知とブロック・通報を独立させる。[roadmap](../../steering/roadmap.md)）に合わせて要件を同期した。根拠と新しい正本は [invitation-hints](../invitation-hints/requirements.md)、[notification](../notification/requirements.md)、[backend-safety](../backend-safety/requirements.md)。ユーザーが同期の内容を承認した。設計とタスクの自動提案の記述は未同期で、次の設計工程で扱う。

- 2026-09-26: ユーザーが暇を2値の時間集合としてOR統合し、選択した時間を複数枠から差し引く操作を確定した。旧ID指定PUTの重複拒否は互換用に残し、新しい本人区間APIで原子的な統合・減算を行う。募集中候補との削除競合はDBで拒否する。根拠は会話の計画承認と Requirement 8。

### 2026-09-25

- ユーザー依頼と現行 Worker/migration/test の調査から新規仕様を作成した。
- 既存実装を「本番証明済み」とは扱わず、実 Supabase concurrency、staging/production、OpenAPI、観測 redaction を未検証として設計・タスクへ反映した。

## 2026-10-30 第一段階への同期（置換済み。現行は [お誘いのヒント](../invitation-hints/design.md)）

ユーザーの自動提案・双方OKによる確定への変更に基づき、本人限定APIとRLS、旧shareOnHostingの入力互換性を維持する。照合専用のsecurity definer境界はAutomaticSchedulingが所有する。追加migrationのRPC wrapperとstatement hookでlock順を揃え、暇変更の完了後にpendingを再検証する。union/subtractの一時分割で誤取消しない。
新機能と関連受け入れ条件は [自動予定成立仕様](../automatic-friend-scheduling/requirements.md) を参照する。既存完了を新機能の証拠に流用せず、実装・検証証拠は同仕様のresearchへまとめる。

- 2026-12-31: ユーザーの依頼「暇は友達であれば分かるように」に合わせ、友達向けの暇の返却を invitation-hints の境界に置く（要件 2.3）。本人限定の API と RLS は変えない。正本は [invitation-hints](../invitation-hints/requirements.md) Requirement 10。
