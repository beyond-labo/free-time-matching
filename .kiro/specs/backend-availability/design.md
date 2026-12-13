---
type: Design
title: "Backend 暇時間 API 設計"
description: "Cloudflare Worker、Supabase REST/Postgres、RLS の本人限定 Availability 境界"
status: draft
sources:
  - id: availability-research
    resource: ./research.md
    title: Backend 暇時間 API 調査
  - id: availability-requirements
    resource: ./requirements.md
    title: Backend 暇時間 API 要件
  - id: current-api-contracts
    resource: ../../../docs/architecture/api-contracts.md
    title: API 契約方針
kiro:
  depends_on:
    - .kiro/specs/invitation-hints/design.md
    - .kiro/specs/notification/design.md
    - .kiro/specs/backend-safety/design.md
    - apps/backend/src/availability.rs
    - apps/backend/src/router.rs
    - supabase/migrations/202609250001_availability.sql
    - supabase/tests/availability.test.sql
---

## 第一段階での適用（2026-12-06 改訂）

本人限定APIとRLS、旧shareOnHostingの入力互換性を維持する。ヒントの照合は invitation-hints の `public.invitation_hints()` が暇を読み、該当時だけ日次集計を更新する。暇の変更は行わない。自動提案用のラッパーは削除済み。

第一段階の方針は [ロードマップ](../../steering/roadmap.md) の「誘いの後押し」とし、自動提案（automatic-friend-scheduling）は置換済みである。新しい設計と実装計画は [お誘いのヒント](../invitation-hints/design.md)、[通知](../notification/design.md)、[Backend ブロック・通報](../backend-safety/design.md) を正本とする。既存タスクのチェックは記載された既存契約の証拠であり、ヒント・通知・安全の新しい達成を示さない。

# Backend 暇時間 API 設計

## Overview

Cloudflare Workers 上の Rust ルーターがホストの JWT 検証を呼び出し、利用者の access token を付けた Supabase REST 呼出しへ委譲する。所有者判定は Worker の JWT subject と Postgres RLS の二重境界に置き、Worker の検証漏れだけで他人のデータへ到達できない構成にする。

旧ID指定PUTの登録は client UUID による create-only 契約とし、同じ payload の再送だけを replay として成功させる。新しい区間OR/減算は専用 endpoint と操作IDを用いる。募集時共有の判定や友達の暇の読み取りはこの境界へ入れない。

### Goals

- 実認証下で本人の slot だけを CRUD できる固定 HTTP 契約。
- API と DB の双方で時間・公開値・所有者を検証する。保存後の本人暇は非重複とし、OR/減算はDBトランザクションで正規化する。
- アカウント削除状態と cascade を含むプライバシー境界を維持する。
- 再送、競合、依存障害を安全な error envelope と観測へつなぐ。

### Non-Goals

- 友達への公開判定、募集・回答・予定確定。
- service role を使った通常 Availability 操作。
- 非同期削除 Queue、管理者画面、Push、OpenAPI 配布基盤の実装。

## Boundary Commitments

### This Spec Owns

- `availability_slots` の公開データモデルと制約。
- `/v1/availability` の認証、validation、replay/conflict、DTO、error code。
- Rust の `availability::handle` と共通の `Io` を通した DB 操作。
- RLS、アカウント状態、cascade、関連テストの受け入れ証拠。

### Out of Boundary

- Supabase Auth の issuer/JWKS 検証方式そのものは `backend-user-account-management` が所有する。
- 削除受付・Apple token revoke は `backend-user-account-management` が所有し、本仕様はその active 判定を利用する。
- iOS の画面・TCA・Adapter は `ios-availability` が所有する。
- Hosting が承認済み利用者へ候補を投影する契約は `backend-hosting` が所有し、本仕様は区間統合と募集中削除guardを提供する。

### Allowed Dependencies

- `SupabaseJwtVerifier` による JWT 検証。
- `supabaseFetch`、publishable key、利用者 access token。
- `public.is_account_active()` と `auth.users` の cascade。
- 既存の `ApiError` envelope と Cloudflare tracing/structured logging。

### Revalidation Triggers

- slot DTO、visibility/category、status code、認証 header の変更。
- owner/RLS、削除状態、重複制約の変更。
- PUT の replay/conflict semantics の変更。
- Supabase key、JWT issuer、Worker Composition の変更。
- iOS Availability または Hosting が共有データを要求する変更。

## Architecture

### Worker と DB の責務

`host/index.ts` が受け取った HTTP 要求を Wasm に渡す。`src/router.rs` は本文を読み込む前に `host/auth.ts` を通じて Bearer JWT を検証する。本人 ID は検証済み subject のみを使い、外部から送られた owner ID は採用しない。

```mermaid
flowchart LR
  C[Client] --> W[Worker host]
  W --> R[Rust router]
  R --> J[JWT verifier]
  R --> A[availability.rs]
  A --> I[Io]
  I --> S[Supabase REST / RPC]
  S --> P[PostgreSQL]
```

`src/availability.rs` が入力、再送、競合、公開 DTO の投影を扱う。`src/lib.rs` の `db` と `rpc` が `Io` 経由で `host/io.ts` を呼び、`host/supabase.ts` が publishable key と利用者 JWT を送る。通常の API は特権キーを取得しない。DB 側は本人を RLS と RPC 内で判定し、時間制約、重複の排除と削除受付後の停止を強制する。

## File Structure Plan

- `apps/backend/src/availability.rs` で日時・カテゴリ・公開設定の検証、一覧、作成、削除、区間操作、エラー変換を行う。モジュール内のテストは `Io` を差し替える。
- `apps/backend/src/router.rs` と `apps/backend/host/index.ts` が共通の認証・HTTP 応答・計測を接続する。
- `apps/backend/test/runtime.worker.test.ts` で Worker と Wasm の結合を確認する。
- `supabase/migrations/202609250001_availability.sql`、`202609260001_availability_interval_ops.sql` と `202609260002_hosting.sql` が DB 契約を定義する。`supabase/tests/availability.test.sql` と `hosting.test.sql` で確認する。

## System Flows

```mermaid
sequenceDiagram
  participant C as Client
  participant W as Worker
  participant J as JWT verifier
  participant S as Supabase REST
  participant P as Postgres/RLS
  C->>W: PUT /v1/availability/{uuid}
  W->>J: verify Bearer
  J-->>W: actor sub
  W->>W: validate UTC, quarter-hour, 14-day, enum
  W->>S: create request with actor JWT
  S->>P: RLS + constraints
  alt absent and valid
    P-->>S: created row
    S-->>W: representation
    W-->>C: 200 slot
  else same payload
    W->>S: conflict後に同じIDを本人JWTで照会
    W-->>C: 200 replayed slot
  else changed payload or overlap
    P-->>S: conflict
    W-->>C: 409 availability_conflict
  end
```

通常の作成は1回のSupabase呼出しとし、競合した場合だけ同一 UUID を actor の RLS 結果で照会して同内容再送を識別する。存在が別 actor の場合はその存在を明示しない。真の同時挿入では DB 制約の conflict を勝者判定に使い、adapter は Supabase の制約コードを安定 error に変換する。

## Requirements Traceability

| Requirement | Summary | Design elements | Evidence |
|---|---|---|---|
| 1 | 認証・本人境界 | JWT verifier, user JWT, RLS | auth/route tests, pgTAP |
| 2 | 本人一覧・本人限定 | list DTO, owner policy, sort | route test, RLS test |
| 3 | validation | route parser, DB CHECK/trigger | route test, pgTAP |
| 4 | replay/conflict | UUID create-only, exclusion | route test, adapter/DB test |
| 5 | delete/account state | DELETE, active policy, cascade | route test, pgTAP |
| 6 | errors/observability | error envelope, redacted logs | worker test, log review |
| 7 | contract/evidence | HTTP schema ownership, evidence matrix | typecheck/build/test/OKF |
| 8 | 区間統合と減算 | `change`、本人 RPC、募集のガード | Rust 単体テスト、pgTAP、再送検証 |

## Components and Interfaces

| Component | Layer | Intent | Req | Contract |
|---|---|---|---|---|
| `router.rs` + `availability.rs` | Presentation | JWT、入力、HTTP DTO/error | 1,2,3,4,5,6 | API |
| `Io` | Application | actor付き persistence port | 2,4,5 | Service |
| `host/io.ts` + `host/supabase.ts` | Infrastructure | user JWT で REST 呼出し | 1,4,5,6 | Service |
| `availability_slots` | Data | owner、区間、公開値の正本 | 2,3,4,5 | State |
| `AvailabilityValidation` | Test/ops | 実装証拠と限界を記録 | 6,7 | Batch |

### HTTP 契約

```text
GET    /v1/availability
PUT    /v1/availability/:id
DELETE /v1/availability/:id
```

Response は list が `{ slots: AvailabilitySlot[] }`、create/replay が `{ slot: AvailabilitySlot }`、delete が empty `204`。`AvailabilitySlot` は `id`, `start`, `end`, `category`, `visibility` のみとする。

### Supabase REST / RPC

一覧・作成・削除は `availability_slots` に対する GET・POST・DELETE で行う。新しい操作は利用者JWTを付けた Supabase RPC を呼び、所有者単位で直列化する。Supabase error body は code だけを使い、ログへ保存しない。

### Data Model

`availability_slots(id uuid PK, owner_user_id uuid FK auth.users ON DELETE CASCADE, start_at timestamptz, end_at timestamptz, category nullable enum-like text, visibility enum-like text, created_at, updated_at)`。`owner_user_id` と `[start_at,end_at)` の GiST exclusion で同一 actor の重複を防ぐ。`is_account_active()` を全 RLS policy に含め、削除受付後は通常アクセスを止める。

### 本人区間のORと減算

`POST /v1/availability/intervals:union` は start/end/category/visibility/operationId を、`POST /v1/availability/intervals:subtract` は start/end/operationId を受け、更新後の `{slots}` を返す。半開区間の重なりと接続を連鎖的に統合し、統合後の属性はリクエスト値に統一する。減算では重なる全枠を対象にし、残る左右へ元の属性を引き継ぐ。旧ID指定APIとその競合応答は維持する。

DB RPC は actor の操作IDを記録し、同じIDの再送が後続の別操作を巻き戻さないようにする。所有者単位の直列化、JWT/RLS、アカウント削除停止を維持する。減算が有効な Hosting 候補へ触れる場合は同一トランザクション内で拒否する。

単一枠の PUT は Worker で現在から14日以内かを検証する。区間操作の Worker は時刻の順序と15分境界を検証し、DB は操作IDによる再送照合の後に新規操作の14日制限を適用する。後続の変更後に再送した場合の最新一覧の返却は要件8.4の未検証事項である。

Requirement 8 は Worker route test、区間の純粋テスト、pgTAP の所有者・同時性・募集中削除を証拠とする。

### Observability

`host/index.ts` は `X-Request-ID` を付け、固定イベント名、request ID、method、status、経過時間だけを記録する。token、header、本文、user ID、区間、Supabase 応答本文は記録しない。エラー分類・版の付記とログ内容の検証はタスク4で扱う。

## Risks & Limitations

- 同一 UUID の同時 create は DB 制約を勝者判定に使う。競合後の再読込で replay/conflict を区別するため、実 DB で並行テストが必要である。
- pgTAP は migration/RLS を検証できるが、Cloudflare 実 runtime、JWT JWKS、staging/production secrets を証明しない。
- 現在の `now()` window は実行時に評価されるため、境界時刻の route と DB の差を時計依存テストで確認する必要がある。
