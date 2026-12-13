---
type: Design
title: "Backend 友達関係設計"
description: "友達 aggregate、Supabase RPC、公開 API、iOS Adapter の責務設計"
status: stable
sources:
  - id: backend-friendship-research
    resource: ./research.md
    title: Backend 友達関係調査
kiro:
  depends_on:
    - apps/backend/src/router.rs
    - apps/backend/host/io.ts
    - apps/backend/src/friendship.rs
    - .kiro/specs/invitation-hints/design.md
    - .kiro/specs/notification/design.md
    - .kiro/specs/backend-safety/design.md
    - .kiro/specs/backend-friendship/requirements.md
    - docs/architecture/api-contracts.md
    - docs/architecture/ios-architecture.md
    - supabase/migrations/202609210001_auth_profile_and_deletion.sql
---

## 第一段階での適用（2026-12-06 改訂）

友達承認APIの意味を変えない。ブロック中の申請・成立の拒否と招待コードの解決は backend-safety のガードと判定に従う。ヒントの対象は承認済み友達全員とする。自動提案が加えた送信・遷移・解除のラッパーは invitation-hints の削除 migration で外し、元の関数へ戻す。

第一段階の方針は [ロードマップ](../../steering/roadmap.md) の「誘いの後押し」とし、自動提案（automatic-friend-scheduling）は置換済みである。新しい設計と実装計画は [お誘いのヒント](../invitation-hints/design.md)、[通知](../notification/design.md)、[Backend ブロック・通報](../backend-safety/design.md) を正本とする。既存タスクのチェックは記載された既存契約の証拠であり、ヒント・通知・安全の新しい達成を示さない。

# Design Document

## Overview

Backend Friendship を友達コード、申請、成立済み関係の正本とする。Rust のルーターが検証済みの本人 ID と入力を `friendship::handle` に渡し、`Io` を通して利用者 JWT 付き RPC を呼ぶ。RPC は `auth.uid()` を actor として複数行の遷移を原子的に実行する。iOS は FriendshipClient を介して snapshot を AppFeature へ投影する。

## Goals / Non-Goals

- Goal: 初回 snapshot でコードを確実に発行し、コードから承認済み友達までの実 Backend フローを STG で完成する。
- Goal: 再送、競合、相手存在の秘匿を API・DB の両境界で維持する。
- Non-Goal: Safety、Hosting、Availability の本番実装を Friendship へ取り込まない。

## Boundary Commitments

### This Spec Owns

- Friendship の Backend Domain / Application / Presentation / Infrastructure。
- 招待コード、申請、成立済み友達の DB schema と transactional RPC。
- Friendship 公開 API と iOS Backend Adapter の接続契約。最初の Release build は既存 TestFlight 設定により STG を向く。

### Out of Boundary

- ブロック・通報・募集・暇時間・通知。
- 既存プロフィール編集とアカウント削除 orchestration。

### Allowed Dependencies

- Auth の `AccessTokenVerifier` と bearer token 抽出。
- User profile の保存済み最小表示情報。
- Shared の Supabase REST client と API error envelope。

### Revalidation Triggers

- プロフィール公開項目、削除状態 gate、JWT actor、Safety block、Hosting の friend ID 契約の変更。

## Architecture

`src/router.rs` が本人認証後に `src/friendship.rs` を呼ぶ。コードの正規化、発行規則、操作の選択と公開項目の投影を Rust に置き、乱数生成・ハッシュ計算・ネットワーク要求は `Io` 経由で Worker ホストに委ねる。iOS へ DB の行型を公開しない。

## File Structure Plan

```text
apps/backend/src/router.rs
apps/backend/src/friendship.rs
apps/backend/host/io.ts
apps/backend/test/runtime.worker.test.ts
supabase/migrations/202609230001_friendship.sql
supabase/tests/friendship.test.sql
apps/ios/Himatch/Friendship/
├── Application/Port/FriendshipClient.swift
└── Infrastructure/Adapter/BackendFriendshipAdapter.swift
apps/ios/HimatchTests/Infrastructure/BackendAdapterTests.swift
```

`AppCompositionRoot`、`AppDependencies`、`AppFeature`、`AppView` は実 Backend の注入と画面操作を追加する。接続先は `API_BASE_URL` / `SUPABASE_URL` で選び、最初の内部 TestFlight は STG を使う。Prototype scenario は同じ表示 snapshot を供給し続ける。

## System Flows

```mermaid
sequenceDiagram
    participant App as iOS App
    participant API as Friendship API
    participant UseCase as friendship.rs
    participant DB as Supabase RPC
    App->>API: GET friendships
    API->>UseCase: snapshot actor token
    UseCase->>DB: read snapshot
    alt active code absent
        UseCase->>UseCase: generate random code and hash
        UseCase->>DB: ensure_friend_invite_code
    end
    DB-->>UseCase: snapshot
    UseCase-->>API: project public fields
    API-->>App: code friends incoming outgoing
```

承認 RPC は pending/version/actor を検証し、申請更新と unordered pair の友達作成を一つのトランザクションで行う。

## Components and Interfaces

| Component | Domain/Layer | Intent | Req Coverage | Key Dependencies | Contracts |
|---|---|---|---|---|---|
| `friendship::handle` | Application | 発行、解決、遷移、再送を調整 | 1.1-4.5 | Io P0 | Service |
| `friendship::snapshot` | Infrastructure | RPC DTO と Domain を変換 | 1.1-4.5 | Supabase REST P0 | Service |
| `router.rs` | Presentation | JWT、HTTP schema、error envelope | 1.4, 2.1-4.5 | Auth P0 | API |
| Friendship RPC | Data | actor 認可と原子的遷移 | 1.2, 2.2-4.5 | auth.uid P0 | State |
| BackendFriendshipAdapter | iOS Infrastructure | API と iOS model を変換 | 5.1-5.6 | URLSession P0 | Service |

### コードの発行と解決

- `friendship::handle` は `friendship_snapshot` に有効なコードがなければ `ensure_friend_invite_code` を呼ぶ。DB がロック取得後に再確認し、同時初回取得でコードが上書きされることを防ぐ。明示的な再発行時だけ `rotate_friend_invite_code` を使う。
- コードは `HIMA-` に続けて英数字の候補32文字から選んだ4文字を4組、ハイフンで区切る。入力は前後の空白を取り大文字にし、SHA-256 を解決キーとする。

- code の有効期限は発行から7日。snapshot は有効コードがなければ発行してから返す。
- operation ID は各 mutation の idempotency key とし、operation kind と対象・expected version に拘束する。同一 actor / operation ID は advisory lock で直列化し、別対象への再利用を競合にする。version は optimistic concurrency token とする。

### HTTP API

| Method | Endpoint | Request | Success | Business errors |
|---|---|---|---|---|
| GET | `/v1/friendships` | Bearer | snapshot | 401, 403, 503 |
| POST | `/v1/friendship-invite-code/rotate` | Bearer | snapshot | 401, 403, 503 |
| POST | `/v1/friendship-invite-code/resolve` | `{ code }` | candidate | 404 common unavailable |
| POST | `/v1/friendship-requests` | `{ code, operationId }` | snapshot | 404, 409 |
| POST | `/v1/friendship-requests/{id}/{accept|reject|cancel}` | `{ operationId, expectedVersion }` | snapshot | 404, 409 |
| DELETE | `/v1/friendships/{friendId}` | `{ operationId, expectedVersion }` | snapshot | 404, 409 |
| GET | `/i/{code}` | なし（公開） | HTML 招待ページ | 404 書式不正 |

`/i/{code}` は [ios-friendship](../ios-friendship/requirements.md) 2.5 の招待リンクの受け口で、書式だけを確かめ、コードを照会しない。所有者や有効性は返さず、アプリへ渡すボタンと、手入力用のコードを表示する。ボタンは iOS などでは `aimano://invite?code=<code>`、User-Agent が Android のときは同じスキームの intent URL（`package=com.beyondlabo.aimano`）にし、Android Chrome ではアプリ未インストールなら Play ストアのページへ移る。User-Agent で本文が変わるため `Vary: User-Agent` を付ける。招待ページは API と別のホスト（staging `invite-staging.beyond-labo.com`、production `invite.beyond-labo.com`）で配信する。Worker は binding `INVITE_HOST` のホストでは `/i/` 以外を、API のホストでは `/i/` を 404 にする（`INVITE_HOST` のないローカルとテストではどちらも返す）。招待ホストは `/.well-known/apple-app-site-association` も返し、`3AR6NX434Z.com.beyond-labo.aimano` に `/i/*` を割り当てる（iOS のユニバーサルリンク）。ホストと Custom Domain は [backend-ci-cd](../backend-ci-cd/design.md) の `cloudflare.config.ts` が持つ。`Cache-Control: no-store`、`noindex`、`Referrer-Policy: no-referrer`、スクリプトを許さない CSP を付ける。

snapshot は `inviteCode`、`friends`、`incomingRequests`、`outgoingRequests` を持つ。profile は `userId`、`nickname`、`presetIconKey` のみ。公開 error envelope は既存 `{ error: { code, message, fields? } }` を維持する。

### Friendship RPC and State

**Contracts**: Service [ ] / API [ ] / Event [ ] / Batch [ ] / State [x]

- `friend_invite_codes`: owner、code、code_hash、expires_at、revoked_at。owner ごとに有効コードは最大一件。
- `friendship_requests`: requester、addressee、status、version、last_operation_id。二者間の pending は最大一件。
- `friendships`: unordered user pair、active、単調増加する version、last_operation_id。一組につき tombstone を含め最大一件とし、解除は inactive 化、再成立は version を増やして再活性化する。
- `friendship_operations`: actor、operation ID、kind、対象 fingerprint を保持し、同じ key の同時実行と別 payload への再利用を拒否する。
- authenticated role へ table の直接権限を与えず、許可した RPC だけを公開する。
- security-definer 関数は `search_path = ''`、`auth.uid()`、active account、profile existence を検証する。

## Requirements Traceability

| Requirement | Summary | Components | Interfaces | Flows |
|---|---|---|---|---|
| 1.1-1.5 | コード発行と秘匿 | UseCase, RPC | snapshot, rotate | initial snapshot |
| 2.1-2.5 | 解決と申請 | Routes, UseCase, RPC | resolve, send | code to pending |
| 3.1-3.5 | 申請遷移 | UseCase, RPC | accept, reject, cancel | pending transition |
| 4.1-4.5 | 一覧と解除 | Repository, RPC | snapshot, remove | relation lifecycle |
| 5.1-5.6 | STG iOS 接続 | iOS Adapter, AppFeature | FriendshipClient | staging load and mutations |

## Error Handling

- `invite_code_unavailable`: 404。コードの具体的理由を返さない。
- `friendship_conflict`: 409。iOS は snapshot を再取得する。
- `friendship_unavailable`: 404。当事者でない対象や存在しない対象を区別しない。
- `invalid_friendship_request` は UUID・version、`invalid_invite_code` はコード形式の不正を400で返す。
- 認証・削除中・一時障害は既存 envelope を再利用する。

## Testing Strategy

- Domain / Application: 初回自動発行、再発行、コード共通エラー、operation ID 再送、version conflict。
- Backend route: JWT actor、公開 DTO、送信・承認・拒否・取消・解除、エラー status。
- SQL: 直接 table 権限の不在、自己操作拒否、他者操作で状態・versionを推測できないこと、operation target binding、承認の原子性、unique pair、解除・再成立時の単調 version。
- iOS Adapter / Reducer: token header、DTO mapping、初回コード表示、確認後送信、競合 reload。
- Build / integration: Backend typecheck/test/build、iOS test/build、友達フロー smoke。

## Security Considerations

- code plaintext は所有者への応答と入力時だけ扱い、ログ・error・他者 snapshot へ出さない。
- code hash lookup、actor authorization、profile join は DB 関数内で行う。
- API は request body の user ID を受け取らない。
- Safety のブロック条件が変わる場合は resolve/send RPC を再検証する。
