---
type: Design
title: "iOS 友達関係設計"
description: "友達・申請状態機械と招待コード画面の責務設計"
status: stable
sources:
  - id: ios-friendship-research
    resource: ./research.md
    title: iOS 友達関係調査
kiro:
  depends_on:
    - .kiro/specs/invitation-hints/design.md
    - .kiro/specs/notification/design.md
    - .kiro/specs/backend-safety/design.md
    - .kiro/specs/ios-friendship/requirements.md
    - .kiro/specs/ios-app-foundation/design.md
---

## 第一段階での適用（2026-12-06 改訂）

友達プロフィールに自動提案の許可の表示と入口を置かない。通報とブロックは ios-safety-settings を経由して backend-safety を使う。「自分で誘う」は既存の作成画面を開く。

第一段階の方針は [ロードマップ](../../steering/roadmap.md) の「誘いの後押し」とし、自動提案（automatic-friend-scheduling）は置換済みである。新しい設計と実装計画は [お誘いのヒント](../invitation-hints/design.md)、[通知](../notification/design.md)、[Backend ブロック・通報](../backend-safety/design.md) を正本とする。既存タスクのチェックは記載された既存契約の証拠であり、ヒント・通知・安全の新しい達成を示さない。

# Design Document

## Overview

Friendship が関係と申請のクライアント状態を所有し、一覧、コード入力、プロフィールを TCA 状態として構成する。Release は build-time configuration が指す Backend Friendship API（最初の内部 TestFlight は STG）、DEBUG デモは共有 Prototype scenario を利用する。安全操作は所有機能へIDを渡して委譲する。既存手動募集のNavigation delegateは互換性として維持する。

## Boundary Commitments

### This Spec Owns

- 友達、受信・送信申請、招待コード、プロフィール、解除の iOS 契約と状態、および実 Backend Adapter。最初の Release build は STG を接続先とする。

### Out of Boundary

- ブロックの適用、通報保存、募集、コード生成の安全性、友達グラフのサーバー認可。

### Allowed Dependencies

- ios-app-foundation の Navigation / common UI、backend-friendship の公開 HTTP 契約。

### Revalidation Triggers

- 友達状態、コード契約、プロフィール公開項目、Safety / Hosting delegate の変更。

## Architecture

```mermaid
graph LR
    FriendsListView --> FriendsListFeature
    AddFriendView --> AddFriendFeature
    FriendProfileView --> FriendProfileFeature
    Features --> FriendshipUseCase
    Features --> FriendshipClient
    FriendshipClient --> BackendAdapter
    FriendshipClient --> PrototypeAdapter
    Features --> DelegateActions
```

## File Structure Plan

```text
apps/ios/Himatch/Friendship/
├── Domain/Model/{Friendship,FriendRequest,InviteCode}.swift
├── Domain/Policy/FriendshipPolicy.swift
├── Application/Port/FriendshipClient.swift
├── Application/Port/FriendPlanProjection.swift
├── Infrastructure/Adapter/BackendFriendshipAdapter.swift
└── Presentation/
    ├── Reducer/{FriendsList,AddFriend,FriendProfile}Feature.swift
    └── View/{FriendsList,AddFriend,FriendProfile}View.swift
apps/ios/HimatchTests/Friendship/
```

## State and Contracts

- `FriendshipStatus`: friends / incoming / outgoing は別コレクションではなく1状態の投影とする。
- `FriendshipClient`: snapshot、resolveCode、sendRequest、accept、reject、cancel、remove、rotateCode。実 Backend 操作は access token を明示的に受け取る。
- 変更入力は operationID と expectedVersion を持つ。
- `FriendshipError`: unavailableCode、conflict、permissionLost、transport。コードの詳細理由は外へ出さない。
- `InviteLink`: 共有文と招待リンクを作り、開いた URL からコードを読む。共有文はホーム・友達タブ・友達を招待シートで同じにし、リンク `https://<invite host>/i/<code>` とコードを含む。招待ホストは API と別で、ビルド設定 `INVITE_BASE_URL`（`AppConfiguration.inviteBaseURL`、未設定ならリンクなしでコードだけ）から取る。リンクは [backend-friendship](../backend-friendship/design.md) の招待ページを開き、ページが `aimano://invite?code=<code>` でアプリへ渡す。アプリは URL スキーム `aimano`（`Config/Himatch-Info.plist`）を登録し、`AppFeature.inviteLinkOpened` で受ける。メイン画面ならコード入りの友達を招待シートを開いて照会し、それ以前なら `pendingInviteCode` に保持してメイン画面に入った時点（プロフィール読込・登録の後）で開く。照会後の確認と申請は手入力と同じ（2.2）。ユニバーサルリンクは Associated Domains（`Himatch.entitlements` の `applinks:invite.beyond-labo.com`・`applinks:invite-staging.beyond-labo.com`）で受け、招待ホストが `apple-app-site-association` を配信する。アプリがあれば https のリンクがページを経ずに開き、`onOpenURL` で同じ `inviteLinkOpened` に届く（`InviteLink.code(from:)` は https のリンクも読む）。アプリがなければ招待ページが受け皿になる。
- `InviteCodePolicy`: コード入力を送信前に正規化する。全角を半角に、大文字に、「ー」「－」などのダッシュ類をハイフンに揃え、届いた文面から `HIMA-XXXX-XXXX-XXXX-XXXX`（接頭辞なしの16文字も可）を取り出す。読み取れない入力は通信せず、書式を確かめる案内を出す。書式の案内は相手の存在や状態を含まないため、2.3 の共通エラーと両立する。入力欄は英数字キーボード・大文字・自動修正なしとし、入力中の文字は書き換えない（日本語入力の変換を壊さないため）。照会・申請の失敗はコード入力のシート内に表示し、シートと入力を残す。

FriendProfile の delegate は `invite(friendID)`、`report(target)`、`block(userID)` と DEBUG Prototype 専用の `openPlan(planID)`。他機能の View や Adapter を import しない。
`FriendPlanProjection` は旧HostingのDEBUG fixture用として維持する。Friendshipはお誘いと予定の正本を持たず、確認・取消は Hosting へ委譲する。

## Requirements Traceability

| Requirement | Components | Validation |
|---|---|---|
| 1.1-1.5 | FriendsListFeature | state / conflict tests |
| 2.1-2.5 | AddFriendFeature, InviteCode, InviteLink | privacy / reducer / link tests |
| 3.1-3.5 | FriendProfileFeature | delegate / permission tests |
| 4.1-4.3 | Repository, docs handoff | idempotency / review |
| 5.1-5.7 | BackendFriendshipAdapter, AppFeature, Composition | adapter / reducer / integration tests |

## Testing Strategy

- Domain: 状態遷移、自己申請・重複申請の拒否。
- Application: code 共通エラー、operationID、version conflict。
- Presentation: 3区分、空・失敗、プロフィール delegate、入力保持。
- Integration: code → profile → request → accept → friend。
- Infrastructure: HTTP DTO、Bearer token、共通 code error、409 conflict の変換。

## はじめての予定動線による変更
友達一覧の各行の「誘う」と友達プロフィールの「自分で誘う」は、その友達を選択済みにした `InvitationComposerFeature` を開く（時間軸の選択モードには入らない）。友達プロフィールには、ヒントや自動提案の許可の表示と操作を置かない。詳細は [ios-first-match-flow の設計](../ios-first-match-flow/design.md)。
