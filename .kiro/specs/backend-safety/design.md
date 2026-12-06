---
type: Design
title: "Backend ブロック・通報の設計"
description: "ブロックと通報を独立した Backend モジュールにし、友達・申請・お誘い・ヒントの判定を一本化する"
status: draft
sources:
  - id: requirements
    resource: ./requirements.md
    title: Backend ブロック・通報の要件
  - id: research
    resource: ./research.md
    title: Backend ブロック・通報の切り出しの調査
kiro:
  depends_on:
    - .kiro/specs/backend-safety/requirements.md
    - .kiro/specs/backend-safety/research.md
    - .kiro/specs/backend-friendship/requirements.md
    - .kiro/specs/backend-hosting/requirements.md
    - .kiro/specs/backend-user-account-management/design.md
    - supabase/migrations/202610300001_automatic_scheduling.sql
    - supabase/migrations/202609230001_friendship.sql
    - supabase/migrations/202609260002_hosting.sql
---

# Design Document

## Overview

ブロックと通報を `Safety` モジュールとして、自動提案から独立させる。保存先は `private.safety_blocks`・`safety_reports`・`safety_operations`、API は `/v1/safety`。友達関係・申請・お誘いのブロックの判定は、自動提案の `scheduling_blocked` からこの仕様の `private.safety_blocked` へ切り替える。
既存のブロックと通報は同じ migration の中で移し、判定のトリガーの差し替えも同じトランザクションで行うため、ブロックが外れる時間はない（8.1）。

### Goals

- ブロックの作成・解除・一覧と通報を、自動提案の有無に関係なく使える（1〜5）。
- 2人の間の処理を、自動提案のグローバルな lock ではなく2人単位の lock で直列化する（6.3）。

### Non-Goals

- 運営の通報処理、理由の自由入力、期限付きのブロック、iOS の画面（ios-safety-settings）、確定した予定への影響。

## Boundary Commitments

### This Spec Owns

- `private.safety_blocks`・`safety_reports`・`safety_operations` と、判定・効果・2人の lock の DB 関数。
- `public.safety_block`・`safety_unblock`・`safety_blocks`・`safety_report` RPC と `/v1/safety` の API。
- 友達関係・申請・招待のブロックのガードトリガー（`friendships`・`friendship_requests`・`hosting_invitations` に置く）。
- 旧ブロック・通報の RPC（`automatic_scheduling_block`・`_block_proposal`・`_report`・`_report_friend`）を、自動提案の削除までこの仕様の処理へ委ねる互換。

### Out of Boundary

- 友達関係・申請・お誘いの業務規則。ブロックの効果は、それぞれの行の状態を通常の解除・取消・見送りと同じ値へ変えるだけにする。
- ヒントの計算（invitation-hints が `private.safety_blocked` を読む）。
- iOS の画面と Adapter の差し替え（ios-safety-settings）。

### Allowed Dependencies

- `public.friendships`・`friendship_requests`・`friend_invite_codes`（backend-friendship）、`public.hostings`・`hosting_invitations`（backend-hosting）の行の更新と参照。
- `private.account_is_active`、`public.user_profiles`（表示名・アイコン）。
- Auth・Shared（Worker）。
- 友達・お誘い・ヒントは `private.safety_blocked(a, b)` と `private.safety_pair_lock(a, b)` だけに依存してよい。Safety の表を直接読まない。

### Revalidation Triggers

- `safety_blocked`・`safety_pair_lock` の意味、ブロックの効果の範囲、通報の理由の値が変わったとき。
- 友達・申請・お誘いの状態の値（`active`、`cancelled`、`declined` など）が変わったとき。

## Architecture

### Existing Architecture Analysis

- 今のブロックは `private.scheduling_blocks`（日時なし）にあり、作成時の効果は `scheduling_apply_block`、ガードは `scheduling_guard_relationship`・`scheduling_guard_invitation` のトリガーにある。全ての操作が自動提案のグローバルな advisory lock を取る。
- 招待コードの解決（`resolve_friend_invite_code`）はブロックを見ておらず、ブロック中の相手からの申請は申請の挿入時のトリガーで拒否される。要件 2.4 は解決そのものを無効なコードと同じエラーにするため、解決の関数に判定を加える。
- 通報は提案への参照（`proposal_id`）を持つ。提案の表は invitation-hints で消えるため、移行で参照を外す（8.2）。

### Architecture Pattern & Boundary Map

```mermaid
graph TB
    SafetyRoutes[Safety routes] --> SafetyRpc[safety RPCs]
    SafetyRpc --> Blocks[safety_blocks]
    SafetyRpc --> Reports[safety_reports]
    SafetyRpc --> Effects[apply block effects]
    Effects --> Friendship[friendships and requests]
    Effects --> Hosting[hosting invitations]
    Guards[block guard triggers] --> Blocked[safety_blocked]
    Friendship --> Guards
    Hosting --> Guards
    InviteCode[resolve invite code] --> Blocked
    Hints[invitation hints] --> Blocked
    OldRpc[old scheduling block and report RPCs] --> SafetyRpc
```

- 2人の lock: `private.safety_pair_lock(a, b)` は、2人の識別子を小さい順に並べた値から作る64ビットの鍵で `pg_advisory_xact_lock` を取る。ブロックの作成・解除と、3つのガードトリガー、招待コードの解決が同じ鍵を取る。
  - ブロックが先なら、後から来た友達・申請・招待の書き込みは lock を待ち、ブロックの確定後に判定して拒否される。
  - 書き込みが先なら、ブロックは lock を待ち、確定した行に効果を適用する。どちらの順でも関係や有効な招待は残らない（6.3）。
- Worker は Domain → Application(Port) → Infrastructure → Presentation の順に依存する。

### Technology Stack

| Layer | Choice | Role |
|---|---|---|
| Data | Supabase Postgres | 表、判定・効果・lock の関数、ガードトリガー、RPC |
| Backend | Hono on Cloudflare Workers | `/v1/safety` の API |

## File Structure Plan

```
supabase/migrations/202612070002_safety.sql   # 表・関数・RPC、データ移行、ガードの差し替え、旧 RPC の委譲、招待コード解決の判定
supabase/tests/safety.test.sql
apps/backend/src/Safety/
├── Domain/Safety.ts                           # ReportReason、入力の型、SafetyUnavailable・Conflict・Invalid エラー
├── Application/Port/SafetyRepository.ts
├── Infrastructure/Repository/SupabaseSafetyRepository.ts
└── Presentation/SafetyRoutes.ts
apps/backend/test/safety.worker.test.ts
```

### Modified Files

- `apps/backend/src/Composition/createApp.ts` — Safety の route を `/v1` に載せる。
- `apps/backend/src/Shared/Presentation/ApiError.ts` — Safety のエラーを共通の応答へ対応づける。
- 既存の migration は書き換えない。差し替えは新しい migration で行う。

## System Flows

```mermaid
sequenceDiagram
    participant Api as Safety route
    participant Rpc as safety_block
    participant Lock as pair lock
    participant Rows as friendship request invitation rows
    Api->>Rpc: actor target operationId
    Rpc->>Rpc: replay check and contact check
    Rpc->>Lock: lock pair
    Rpc->>Rows: deactivate friendship cancel requests decline invitations
    Rpc-->>Api: blocked true
```

## Requirements Traceability

| Requirement | Summary | Components | Interfaces |
|---|---|---|---|
| 1.1–1.5 | 作成と接点の検査 | SafetyStore | `safety_block`、`safety_has_contact` |
| 2.1–2.6 | 効果と拒否 | SafetyStore、Guards | `safety_apply_block`、ガードトリガー、`resolve_friend_invite_code` |
| 3.1–3.4 | 秘匿 | SafetyStore、SafetyRoutes | 効果は通常の状態値、`no-store` |
| 4.1–4.5 | 解除と一覧 | SafetyStore、SafetyRoutes | `safety_unblock`、`safety_blocks` |
| 5.1–5.6 | 通報 | SafetyStore、SafetyRoutes | `safety_report` |
| 6.1–6.3 | 冪等性と直列化 | SafetyStore | `safety_operations`、`safety_pair_lock` |
| 7.1–7.3 | 退会 | SafetyStore | 外部キー、actor の検査 |
| 8.1–8.4 | 移行 | Migration | 移行 SQL、旧 RPC の委譲 |

## Components and Interfaces

### Data

#### SafetyStore

**Responsibilities & Constraints**
- actor は `auth.uid()`。`private.account_is_active(actor)` とプロフィールの存在を要求し、満たさなければ `42501 safety_unavailable`。退会手続き中は `account_deletion_in_progress` を返す（7.2）。
- 接点の判定 `private.safety_has_contact(actor, other)`: 2人の `friendships` の行（解除済みを含む）、`friendship_requests` の行、または一方が主催で他方が招待先の `hosting_invitations` の行がある（1.2、5.2）。
- 判定 `private.safety_blocked(a, b) returns boolean`: どちらかの向きのブロックがある。`stable`、`security definer`。

##### Service Interface

```sql
public.safety_block(p_target uuid, p_operation_id uuid) returns jsonb          -- {"blocked": true}
public.safety_unblock(p_target uuid, p_operation_id uuid) returns jsonb        -- {"blocked": false}
public.safety_blocks() returns jsonb                                           -- [{"userId","nickname","iconKey"}] 新しい順
public.safety_report(p_target uuid, p_reason text, p_hosting_id uuid, p_operation_id uuid) returns jsonb  -- {"reported": true}
private.safety_blocked(p_a uuid, p_b uuid) returns boolean
private.safety_pair_lock(p_a uuid, p_b uuid) returns void
private.safety_apply_block(p_actor uuid, p_target uuid) returns void
```

- `safety_block`
  - 操作IDの再送の検査（6.1、6.2）→ 自分自身・接点なし・存在しない相手は保存せず `P0002 safety_unavailable`（1.3）→ 2人の lock → 既にあれば何もせず成功（1.4）→ 保存と `safety_apply_block` を同じトランザクションで行う（1.5）。
- `safety_apply_block` は通常の操作と同じ状態値だけを書く（3.3）。
  - `friendships` を `active=false`、`version+1`（2.1）。
  - `pending` の `friendship_requests` を双方向とも `cancelled`、`version+1`（2.2）。
  - `recruiting` のお誘いで一方が主催・他方が招待先の `pending`・`accepted` の招待を `declined`、`intervals='[]'`、`version+1`（2.3）。
  - 暇は触らない（2.6）。
- `safety_unblock`: 本人のブロックがなければ `P0002 safety_unavailable`（4.4）。削除だけ行い、関係・申請・招待を戻さない（4.2）。解除後の判定は通常に戻る（4.3）。
- `safety_blocks`: `user_profiles` と結合し、相手が削除済み（プロフィールなし）の行を返さない（4.5）。ブロックの日時は並び順にだけ使い、応答に含めない（4.1）。
- `safety_report`
  - 理由は `spam`・`harassment`・`other` のみ（5.1）。値の誤りと接点なしは、相手の有無を区別せず `P0002 safety_unavailable`（5.6）。
  - `p_hosting_id` があるときは、actor がそのお誘いの招待先で、相手が主催者である場合だけ受け付け、お誘いを記録する（5.3）。
  - ブロックや関係を変更しない（5.4）。
- 応答は本人の結果だけで、相手側の状態や第三者の情報を含めない（3.1、3.2、5.5）。

##### Guards（友達・申請・招待・招待コード）

- `private.safety_guard_relationship()`: `friendships`（`new.active`）と `friendship_requests`（`new.status in ('pending','accepted')`）の BEFORE INSERT OR UPDATE で、2人の lock を取ってから `safety_blocked` を判定し、ブロック中は今と同じ `friendship_unavailable` を返す（2.4）。
- `private.safety_guard_invitation()`: `hosting_invitations` の同じ契機で、主催者と招待先について判定し、今と同じ `hosting_unavailable` を返す（2.4）。
- `resolve_friend_invite_code` は、コードの所有者と actor がブロック関係のとき、無効なコードと同じエラーを返す。関数は `create or replace` で、判定を加える以外の振る舞いを変えない（2.4）。lock の後の判定が確定したブロックを読むよう、`stable` から `volatile` にする。
- ヒントの対象外（2.5）は invitation-hints が `safety_blocked` を使って満たす。

#### Migration

1. 1つのトランザクションで、`private.scheduling_lock()` を取ってから行う。
2. 新しい表と関数を作る。
3. `scheduling_blocks` を全て `safety_blocks` へ移す（日時は移行の時刻）。
4. `scheduling_reports` を `safety_reports` へ移す。`proposal_id` は持たず、相手・理由・日時・通報者・操作IDを残す（8.2）。
5. 旧ガードトリガー（`scheduling_friendship_block_guard`・`scheduling_request_block_guard`・`scheduling_invitation_block_guard`）を消し、新しいガードを置く。招待コードの解決を置き換える（8.3）。
6. 自動提案の関数を、自動提案を削除するまでの互換に置き換える。
   - `private.scheduling_blocked` は `safety_blocked` を返す。
   - `scheduling_apply_block` は `safety_block` の処理を呼んでから、自動提案の許可のオフと再評価だけを行う。
   - `automatic_scheduling_report`・`_report_friend` は `safety_reports` へ保存する（提案からの通報は相手を解決して保存する、8.4）。
7. `scheduling_blocks`・`scheduling_reports` は残し、以後は書き込まない。表の削除は破壊的な変更のため、自動提案の表と一緒に invitation-hints の contract migration で消す。

### Backend

#### SafetyRoutes

| Method | Endpoint | Request | Response | Errors |
|---|---|---|---|---|
| POST | /v1/safety/blocks | `{userId, operationId}` | `{blocked: true}` | 400 `safety_invalid`、404 `safety_unavailable`、409 `safety_conflict` |
| DELETE | /v1/safety/blocks/:userId | `{operationId}` | `{blocked: false}` | 400、404、409 |
| GET | /v1/safety/blocks | — | `{blocks: [{userId, nickname, iconKey}]}` | — |
| POST | /v1/safety/reports | `{userId, reason, hostingId?, operationId}` | `{reported: true}` 201 | 400、404、409 |

- 全ての応答を `Cache-Control: private, no-store` で返す（3.4）。共通のエラーは 401、403 `account_deletion_in_progress`、503。
- 404 の本文は相手の有無と理由を区別しない（1.3、4.4、5.6）。

```typescript
type ReportReason = "spam" | "harassment" | "other";
interface SafetyRepository {
  block(actorId: string, token: string, input: { userId: string; operationId: string }): Promise<{ blocked: true }>;
  unblock(actorId: string, token: string, input: { userId: string; operationId: string }): Promise<{ blocked: false }>;
  list(actorId: string, token: string): Promise<readonly { userId: string; nickname: string; iconKey: string }[]>;
  report(actorId: string, token: string, input: { userId: string; reason: ReportReason; hostingId?: string; operationId: string }): Promise<{ reported: true }>;
}
```

## Data Models

| Table | Columns | Keys and Constraints |
|---|---|---|
| `private.safety_blocks` | user_id → auth.users cascade、blocked_user_id → auth.users cascade、created_at | pk(user_id, blocked_user_id)、check(user_id <> blocked_user_id)、index(blocked_user_id) |
| `private.safety_reports` | id、reporter_id → auth.users set null、target_user_id → auth.users set null、hosting_id → public.hostings set null、reason、operation_id、created_at | check(reason in spam・harassment・other) |
| `private.safety_operations` | user_id → auth.users cascade、operation_id、kind、digest、created_at | pk(user_id, operation_id) |

- 3つの表は RLS を有効にし、クライアントの権限を外す。
- `safety_operations` は今の `scheduling_operations` と同じく、入力の digest だけを持ち、相手の識別子を残さない。
- 退会: ブロックはどちらのアカウントの削除でも cascade で消える（7.1）。通報は、削除された人の識別子を `null` にし、理由・日時・お誘いの参照を運営の確認のために残す（7.3）。

## Error Handling

| 状況 | DB | HTTP |
|---|---|---|
| 入力の形式の誤り（Worker は通報の理由の値もここで拒否する） | `23514 safety_invalid` | 400 |
| 自分・接点なし・存在しない・解除対象なし・通報の条件外 | `P0002 safety_unavailable` | 404 |
| 操作IDの異なる内容での再利用 | `23505 safety_conflict` | 409 |
| 退会手続き中 | `account_deletion_in_progress` | 403 |
| セッションなし・プロフィールなし | `42501 safety_unavailable` | 404 |

## Testing Strategy

- SQL（`supabase/tests/safety.test.sql`）
  - 接点の条件と共通のエラー。友達の解除後もブロックと通報ができる。
  - 効果: 友達の解除、申請の双方向の取消、主催・招待の両方向の招待の見送り、暇の不変。
  - ブロック中の拒否: 申請・友達の成立・招待・招待コードの解決（無効なコードと同じエラー）。
  - 解除で関係が戻らない、解除後は通常に扱う、一覧から削除済みの相手が消える。
  - 通報: お誘いからは招待先だけ、理由の値、関係の不変。
  - 冪等性と競合、退会時の cascade と通報の匿名化。
  - 移行: 既存のブロックと通報（提案からの通報を含む）が移り、旧 RPC がこの仕様の処理になる。
  - 2つのセッションでブロックと友達の承認・招待を並行に実行し、関係や有効な招待が残らない。
- Worker（`safety.worker.test.ts`）: 入力の検証、`no-store`、エラーの対応、一覧の項目。
- 既存の `friendship.test.sql`・`hosting.test.sql`・`automatic_scheduling.test.sql` を回帰として流す。

## Security Considerations

- ブロックの存在は、本人の一覧と本人の操作の応答にしか出さない。相手と第三者には、通常の解除・取消・見送りと同じ状態だけが見える（3.1〜3.3）。
- 通報の対象や結果を、通報された人に返す経路を持たない（5.5）。
