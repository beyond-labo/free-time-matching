---
type: Design
title: "iOS 友達関係設計"
description: "友達・申請の状態、招待コード、プロフィール、解除の責務設計"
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
    - .kiro/specs/backend-friendship/requirements.md
    - .kiro/specs/backend-hosting/requirements.md
    - .kiro/specs/ios-app-foundation/design.md
---

## 第一段階での適用（2026-12-06 改訂）

友達プロフィールに自動提案の許可の表示と入口を置かない。通報とブロックは ios-safety-settings を経由して backend-safety を使う。「自分で誘う」は既存の作成画面を開く。

第一段階の方針は [ロードマップ](../../steering/roadmap.md) の「誘いの後押し」とし、自動提案（automatic-friend-scheduling）は置換済みである。新しい設計と実装計画は [お誘いのヒント](../invitation-hints/design.md)、[通知](../notification/design.md)、[Backend ブロック・通報](../backend-safety/design.md) を正本とする。既存タスクのチェックは記載された既存契約の証拠であり、ヒント・通知・安全の新しい達成を示さない。

# Design Document

## Overview

Friendship は友達関係・申請・招待コードの iOS 側の契約（Domain、Port、Backend Adapter）を所有する。関係の正本は [backend-friendship](../backend-friendship/design.md) が返す snapshot で、アプリは応答のたびに丸ごと置き換える。画面の状態と操作は `AppFeature` が合成し、一覧・追加・プロフィールの View は `AppView.swift` に置く。Release は build-time configuration が指す Backend（最初の内部 TestFlight は STG）、DEBUG デモは共有 Prototype scenario を使う。通報・ブロックは Safety、お誘いは Hosting へ委譲する。

現在の実装で要件を満たしていない箇所は、本文で「未実装」と記し、[実装計画](tasks.md)の未完了タスクに対応させる。

## Boundary Commitments

### This Spec Owns

- 友達、受信・送信申請、招待コード、招待リンク、プロフィール、解除の iOS 契約と状態、および実 Backend Adapter。
- 友達解除の確認で、募集中のお誘いが残ることを説明し、お誘いの画面へ案内すること。

### Out of Boundary

- ブロックの適用と通報の保存（backend-safety、ios-safety-settings）、お誘いの作成・返事・取消（ios-hosting）。
- コード生成の安全性、友達グラフの認可、招待ページの配信（backend-friendship、backend-ci-cd）。
- ホームの構成と、ホームでの申請・友達の見せ方（ios-first-match-flow）。
- 友達関係の自動更新と申請・承認の通知。現行の要件に含まれない。

### Allowed Dependencies

- ios-app-foundation の Navigation / common UI、backend-friendship の公開 HTTP 契約。
- 解除の確認に限り、Root State が持つお誘いの投影（`AppSnapshot.hostings`、`invitations`）を読む。変更はしない。
- 依存方向は View → `AppFeature` → `FriendshipClient`（Port）← `BackendFriendshipAdapter`。接続先は `AppCompositionRoot` だけが選ぶ。

### Revalidation Triggers

- 友達状態、コード契約、プロフィール公開項目の変更。
- お誘いの投影（ホストに見える参加者の範囲）、お誘いの詳細・返事への遷移 Action、Safety の Action の変更。

## Architecture

```mermaid
graph LR
    FriendsView --> AppFeature
    AddFriendView --> AppFeature
    FriendDetailView --> AppFeature
    AppFeature --> InviteCodePolicy
    AppFeature --> InviteLink
    AppFeature --> FriendshipClient
    FriendshipClient --> BackendFriendshipAdapter
    AppFeature --> DemoScenarioClient
    AppFeature --> SafetyFeature
    AppFeature --> InvitationComposerFeature
```

友達の操作はサインイン、メイン画面への遷移、ヒントの再取得、お誘い作成と同じ Root State を使うため、独立した Reducer へは分けず `AppFeature` に置く。

## File Structure Plan

```text
apps/ios/Himatch/Friendship/
├── Domain/FriendshipModels.swift        # FriendProfile, FriendRequest, InviteCode, FriendshipSnapshot, FriendRequestTransition
├── Domain/InviteCodePolicy.swift        # コードの正規化
├── Domain/InviteLink.swift              # 共有文、共有リンク、開いた URL の読み取り
├── Domain/FriendRemovalNotice.swift     # 新規：解除の確認で案内するお誘いの判定
├── Application/Port/FriendshipClient.swift
└── Infrastructure/Adapter/BackendFriendshipAdapter.swift
apps/ios/Himatch/App/Presentation/
├── AppFeature.swift                     # 友達の State / Action / Effect
└── AppView.swift                        # FriendsView, AddFriendView, FriendDetailView, onOpenURL
apps/ios/HimatchTests/
├── Friendship/                          # InviteCodeInputTests, InviteLinkTests。新規：FriendshipFlowTests, FriendRemovalNoticeTests
├── Infrastructure/BackendAdapterTests.swift
└── Presentation/{AppFeatureTests,AppFeatureDemoDependencyTests}.swift
docs/operations/ios-first-release-readiness.md  # 友達グラフの申告の引継ぎ（4.3）
```

## State and Contracts

### Snapshot と操作

- `FriendshipSnapshot`: `inviteCode`、`friends`、`requests`（`direction` が incoming / outgoing）。サーバーの応答で全体を置き換え、端末側で関係の遷移を計算しない。自己申請・重複申請の拒否と状態遷移の正しさは Backend が保証する。
- `FriendshipClient`: `load`、`rotateCode`、`resolveCode`、`sendRequest`、`transitionRequest`（accept / reject / cancel）、`removeFriend`。すべて access token を明示的に受け取る。`resolveCode` は `FriendProfile`、ほかは更新後の `FriendshipSnapshot` を返す。
- 申請・承認・拒否・取消・解除は operation ID を持つ。承認・拒否・取消・解除は expectedVersion も持つ。同じ操作（種類・対象・version）の再試行は同じ operation ID を使い、成功か競合で破棄する。
- 処理中は操作ボタンを無効にし、同時に進む友達の通信は1つにする（`CancelID.friendship`）。応答は要求時の利用者 ID を照合し、別のセッションの応答は捨てる。
- メイン画面に入ったとき（プロフィール読込・登録の後）に `load` を呼ぶ。有効なコードがなければ Backend が発行して返す。
- 前面復帰・ホーム表示・友達タブへの切替では `autoReloadFriendships` で取り直す。送信中は行わず、失敗してもアラートを出さない。きっかけと失敗時の扱いは [ios-first-match-flow の設計](../ios-first-match-flow/design.md) に従う。友達タブは引き下げでも更新できる。
- 招待コードの無効化は再発行（`rotateCode`）で行う。Backend は以前のコードの失効と新しいコードの発行を同じトランザクションで行う（backend-friendship 1.2）。コードを持たない状態にする単独の操作は設けない。

### 失敗の扱い

| 失敗 | 判定 | 表示と次の動作 |
|---|---|---|
| コード利用不可 | 404 | Backend の共通文言をそのまま出し、理由を加えない（2.3、5.4） |
| 書式の誤り | 端末で判定 | 通信せず、シート内に書式の案内を出す |
| 競合 | 409 | 文言を出して snapshot を取り直し、operation ID を破棄する。自動で再実行しない（4.2、5.5） |
| 認証の拒否 | 401 / 403 | サインアウトして友達の状態を消す |
| そのほかの操作の失敗 | 上記以外 | 文言を出し、入力と表示中の一覧を残す |
| 一覧の読込の失敗 | `load` の失敗 | 下の「一覧の読込状態」に従う |

操作の失敗は、友達を招待シートが開いていればシート内、それ以外はアラートに出す。

### 一覧の読込状態（1.3、未実装）

- 一度も読み込めていない間は、3区分とも空の文言を出さない。読込中は進行表示、失敗時は「友達情報を読み込めませんでした」と再読み込みを出す。
- 一度読み込めた後の失敗では、最後の一覧を残し、失敗と再読み込みを一覧の先頭に出す。
- 読込の成功後に空の区分だけ、空の文言を出す。
- 判定のため、`AppFeature.State` に読込済みかどうかを持つ。`friendshipsLoaded` と `friendshipMutationCompleted` で立て、アカウントの境界で消す。DEBUG デモは読込済みとして扱う。
- 現在の実装は、失敗時にも3区分へ空の文言を出し、失敗の表示は招待コードの区分にしかない。

### 招待コードと招待リンク

- `InviteLink`: 共有文と招待リンクを作り、開いた URL からコードを読む。共有文はホーム・友達タブ・友達を招待シートで同じにし、リンク `https://<invite host>/i/<code>` とコードを含む。招待ホストは API と別で、ビルド設定 `INVITE_BASE_URL`（`AppConfiguration.inviteBaseURL`、未設定ならリンクなしでコードだけ）から取る。リンクは [backend-friendship](../backend-friendship/design.md) の招待ページを開き、ページが `aimano://invite?code=<code>` でアプリへ渡す。アプリは URL スキーム `aimano`（`Config/Himatch-Info.plist`）を登録し、`AppFeature.inviteLinkOpened` で受ける。メイン画面ならコード入りの友達を招待シートを開いて照会し、それ以前なら `pendingInviteCode` に保持してメイン画面に入った時点（プロフィール読込・登録の後）で開く。照会後の確認と申請は手入力と同じ（2.2）。ユニバーサルリンクは Associated Domains（`Himatch.entitlements` の `applinks:invite.beyond-labo.com`・`applinks:invite-staging.beyond-labo.com`）で受け、招待ホストが `apple-app-site-association` を配信する。アプリがあれば https のリンクがページを経ずに開き、`onOpenURL` で同じ `inviteLinkOpened` に届く（`InviteLink.code(from:)` は https のリンクも読む）。アプリがなければ招待ページが受け皿になる。
- `InviteCodePolicy`: コード入力を送信前に正規化する。全角を半角に、大文字に、「ー」「－」などのダッシュ類をハイフンに揃え、届いた文面から `HIMA-XXXX-XXXX-XXXX-XXXX`（接頭辞なしの16文字も可）を取り出す。読み取れない入力は通信せず、書式を確かめる案内を出す。書式の案内は相手の存在や状態を含まないため、2.3 の共通エラーと両立する。入力欄は英数字キーボード・大文字・自動修正なしとし、入力中の文字は書き換えない（日本語入力の変換を壊さないため）。照会・申請の失敗はコード入力のシート内に表示し、シートと入力を残す。
- 確認した相手と申請先の一致（2.2、未実装）: 照会の結果は、照会に使ったコードと一緒に `inviteCodeResolved` で受ける。その時点の入力を正規化したコードと一致しない場合、またはシートが閉じている場合は候補を表示せず、処理中の表示だけを解く。入力の変更は候補を消すため、表示中の候補と申請に使うコードは常に同じになる。現在の実装は照会中に入力を変えても古い候補を表示するので、確認した相手と別の相手へ申請し得る。
- DEBUG デモではコードの照会と申請を行わず、共有の Prototype snapshot を使う。

### 友達プロフィール

- 表示名、プリセットアイコン、「自分で誘う」、通報、ブロック、友達の解除を置く。暇の一覧、友達の友達、ヒントや自動提案の許可は置かない。
- 一覧の行の「誘う」とプロフィールの「自分で誘う」は `inviteFriendFromProfile(friendID)` を送り、その友達を選択済みにした `InvitationComposerFeature` を開く。時間軸の選択モードには入らず、タブも切り替えない。詳細は [ios-first-match-flow の設計](../ios-first-match-flow/design.md)。
- 通報は `safety(.reportTapped)`、ブロックは `safety(.blockTapped)` を送る。確認、結果、再試行は ios-safety-settings が持つ。
- snapshot からその友達が外れたら（解除、ブロック、相手からの解除の反映）、プロフィールを閉じて一覧へ戻す。

### 友達解除の確認（3.3、3.4、未実装）

確認には、新しいお誘いとヒントでの時間の共有が止まることを必ず書く。現在の文言はお誘いだけに触れている。

ホストに見えるのは参加OKした人だけで、未回答と辞退は返らない（backend-hosting 3.3）。このため、自分のお誘いにその友達を招待したかどうかは、参加OKの場合しか分からない。Backend の公開範囲は広げず、`FriendRemovalNotice` が Root State のお誘いから次のように決める。募集中とは、取り消されておらず、開始前のものを指す。

| 分かっていること | 説明 | 案内先 |
|---|---|---|
| その友達が主催する募集中のお誘いを受けていて、辞退していない | お誘いは取り消されない | 1件ならお誘いの返事画面（`openReply`） |
| 自分の募集中のお誘いに、その友達が参加OKしている | 同上 | 1件ならお誘いの詳細（`showHostingDetail`） |
| 上の2つの合計が2件以上 | 同上 | 予定タブ |
| 上の2つがなく、その友達の参加OKがない自分の募集中のお誘いがある、またはお誘いを読み込めていない | 「募集中のお誘いがあれば、取り消されません」。その友達を招待済みとは書かない | 予定タブ |
| 募集中のお誘いがない | 説明を出さない | なし |

- 案内を選んだときは解除しない。お誘いの詳細は予定タブへ切り替えてから開く（詳細はタブに属し、タブの切替で消えるため）。
- 解除でお誘いは変更しない。取消は Hosting の操作で行う。

## Requirements Traceability

| Requirement | Components | Validation |
|---|---|---|
| 1.1, 1.2 | FriendsView, FriendshipSnapshot | adapter tests / Simulator |
| 1.3 | AppFeature, FriendsView（読込状態） | reducer tests / Simulator |
| 1.4, 1.5 | AppFeature, FriendshipClient | reducer tests |
| 2.1 | FriendsView, AddFriendView, InviteLink, rotateCode | link / reducer tests |
| 2.2, 2.3 | AddFriendView, AppFeature, InviteCodePolicy | reducer / policy tests |
| 2.4 | AddFriendView（カメラと連絡先を使わない） | 権限の宣言の確認 |
| 2.5 | InviteLink, AppFeature | link / reducer tests、実機 |
| 3.1, 3.2 | FriendDetailView, SafetyFeature | safety tests / Simulator |
| 3.3, 3.4 | FriendDetailView, FriendRemovalNotice, AppFeature | domain / reducer tests / Simulator |
| 3.5 | FriendDetailView | reducer tests / Simulator |
| 3.6 | AppFeature, InvitationComposerFeature | reducer tests |
| 4.1, 4.2 | FriendshipClient, BackendFriendshipAdapter, AppFeature | adapter / reducer tests |
| 4.3 | ios-first-release-readiness.md | 文書の確認 |
| 5.1-5.5 | BackendFriendshipAdapter, AppFeature | adapter / reducer tests、STG |
| 5.6 | DemoScenarioClient, AppFeature | reducer tests |
| 5.7 | AppConfiguration, AppCompositionRoot | configuration tests |

## Testing Strategy

- Domain: `InviteCodePolicy` の正規化、`InviteLink` の読み取りと共有文、`FriendRemovalNotice` の5つの場合。
- Reducer: 読込の成功・失敗・別セッションの応答、照会中の入力の変更、承認・拒否・取消・解除の成功と競合、再試行時の operation ID、招待リンクのメイン画面とサインイン前、選択済みでのお誘い作成、解除の確認からの案内。
- Infrastructure: 全操作の path・method・body、Bearer token、snapshot の変換、404 と 409 の扱い。
- Simulator / STG: 2アカウントで、コードの共有 → 照会 → 申請 → 承認 → 解除と、拒否・取消・再発行・競合。DEBUG デモは Backend に接続しないこと。
- 実機: 招待リンクからユニバーサルリンクでアプリが開くこと。
