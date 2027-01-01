---
type: Design
title: "iOS 募集・招待設計"
description: "手動のお誘い作成、実Backendへの返事、取消の責務設計"
status: stable
sources:
  - id: ios-hosting-research
    resource: ./research.md
    title: iOS 募集・招待・予定調査
kiro:
  depends_on:
    - .kiro/specs/ios-hosting/requirements.md
    - .kiro/specs/ios-availability/design.md
    - .kiro/specs/ios-friendship/design.md
    - .kiro/specs/invitation-hints/design.md
    - .kiro/specs/notification/design.md
    - .kiro/specs/backend-safety/design.md
---

> 適用範囲（2026-12-06 改訂）: お誘いは第一段階の主導線である。ヒントから開いた作成画面は友達と時間を選択済みにし、`HostingDraft.origin` を送る（[invitation-hints](../invitation-hints/design.md)）。通知の許可・端末登録・開封は [notification](../notification/design.md) が持つ。既存タスクのチェックは記載された既存契約の証拠であり、通知・ヒントの新しい達成を示さない。


# Design Document

## Overview

Hosting Domain が手動のお誘いと受信者別の返事を所有し、Root の `AppFeature` が実 Backend との再送・競合・アカウント照合を扱う。Presentation は `InvitationComposerFeature` と `InvitationReplyFeature` に入力と検証を分け、作成はホームの誘うカード・予定タブの暇・カレンダー範囲・友達から、返事はホームの「やること」、予定タブの返事したお誘い、お知らせから開く。予定確定は AutomaticScheduling が所有し、手動 Hosting の Release 契約には含めない。

## Boundary Commitments

### This Spec Owns

- iOS の募集・回答状態、漏えいしない表示 DTO、受信箱、お誘いのプッシュ通知を開いたときの導線と通知設定の説明（Requirement 6.5–6.8）。

### Out of Boundary

- 最終予定確定、お誘いの受信以外のプッシュ、アイコンのバッジ、Android、レート制限、運営処理、お誘いの内容以外の自由投稿。招待の認可と通知の依頼は backend-hosting、通知の許可・端末登録・APNs 送信・開封の処理は notification が所有する。

### Allowed Dependencies

- AppFoundation、Availability の区間とカレンダー選択結果、Friendship の friend ID。認可は Backend が所有し、Safety へ静的依存しない。

### Revalidation Triggers

- Hosting API、状態 enum、公開レスポンス、回答者公開範囲、Availability 契約の変更。

## Architecture

```mermaid
graph LR
    InvitationComposerView --> InvitationComposerFeature
    InvitationReplyView --> InvitationReplyFeature
    HomeView --> AppFeature
    PlansView --> AppFeature
    HostingDetailView --> AppFeature
    InboxView --> AppFeature
    InvitationComposerFeature -->|delegate| AppFeature
    InvitationReplyFeature -->|delegate| AppFeature
    AppFeature --> HimatchClient
    HimatchClient --> BackendHostingAdapter
    HimatchClient -->|DEBUG demo only| DemoScenarioClient
    BackendHostingAdapter --> BackendContract
```

BackendContract は backend-hosting の実 API とし、通常Debug/Release Composition は `BackendHostingAdapter` を `HimatchClient` へ接続する。Prototype の手動お誘いは `DemoScenarioClient.business` として明示デモだけに使う。Backend response は invited count、non-responder identity、availability reason を持たない。

## File Structure Plan

```text
apps/ios/Himatch/Hosting/
├── Domain/HostingModels.swift
├── Domain/{TimeCandidatePolicy,ReplyChoicePolicy,ParticipationNoticeDetector}.swift
├── Infrastructure/Adapter/BackendHostingAdapter.swift
└── Presentation/
    ├── Reducer/{InvitationComposerFeature,InvitationReplyFeature}.swift
    └── View/{InvitationComposerView,InvitationReplyView,InvitationSentView}.swift
apps/ios/Himatch/App/Presentation/AppFeature.swift
apps/ios/Himatch/App/Presentation/Home/{HomeDashboard,HomeSectionViews,HostingDetailView}.swift
apps/ios/Himatch/App/Presentation/Plans/{PlansDashboard,PlansView}.swift
apps/ios/Himatch/App/Infrastructure/Prototype/DemoScenarioClient.swift  # DEBUG only
apps/ios/HimatchTests/Hosting/
```

## Domain Model

- `Hosting`: id、hostID、mode、category、activity（自由に書いた内容。categoryと同時に持たない）、area、candidateRange、status、version。回答期限は `candidateRange.end` から導出する。
- `HostingArea`: 定義済みエリアまたは `discussLater`。online では nil、offline では必須。
- `ParticipationResponse`: hostingID、responderID、approvedIntervals、status、version。
- すべての時間は半開区間。回答の approvedIntervals は候補期間内かつ本人の選択だけ。

```mermaid
stateDiagram-v2
    [*] --> Draft
    Draft --> Recruiting
    Recruiting --> Cancelled
    Recruiting --> Expired
```

## Application Contracts

`HimatchClient` の Hosting 操作は `loadHostings`、`createHosting`、`respondInvitation(operationID, expectedVersion)`、`cancelHosting(operationID, expectedVersion)` を提供する。`AppFeature` は書き込み開始時の owner を結果 Action に付け、アカウント切替後の結果を破棄する。お誘い作成は選択区間と暇属性を渡し、Backend が暇OR統合と全送信先への送信を一度に確定する。

`HostingDraft.availabilityMetadata` は本人暇のcategoryとvisibilityを明示する。metadataのcategoryがnilなら未選択として送信し、募集カテゴリへフォールバックしない。`HostingDraft.activity` は自由に書いた内容で、表示は `Hosting.activityTitle` が activity、category の順に選ぶ。画面の作成とSiriの作成は明示metadataを渡す。旧呼出しのmetadata未指定と明示未選択を区別する。

Siriの作成・取消はAppRuntimeの本人束縛Clientでセッションの本人を検証し、同じtokenで既存Adapterへ送る。Siri経路はmutation応答で成功判定し、後続の暇GETを省略する。通常Rootのsnapshot取得は維持する。入力補完・確認・結果不明の保護記録はios-siri-actions、表示更新・認証後復帰はApp Integrationの責務とする。operationIDと同じpayloadの再送、expectedVersionの契約は変更しない。

Privacy response rules:

- create response は hosting ID / status / 候補区間 / deadline / version を返し、配信人数を返さない。
- host detail は参加 OK の回答者とその回答区間だけを含み、非公開招待者・未回答・初回見送りを列挙しない。
- invitee detail は本人が回答可能な候補だけを含む。
- 受信者の参加OKは本人の一般的な暇を増やさない。

カレンダー画面のタップ・長押しドラッグ・調整ハンドルから誘う場合は、Availability が正規化した範囲を `InvitationComposerFeature` へ渡す。友達プロフィールからはカレンダーを経由せず、友達を選択済みにして composer を開く。お誘い中表示は Hosting の候補区間を Availability の表示へ重ね、暇枠全体へ状態を広げない。お誘い中区間の削除可否は Backend を正本とする。

## Requirements Traceability

| Requirement | Components | Validation |
|---|---|---|
| 1.1-1.7 | InvitationComposerFeature / InvitationStart | interval / selection / validation tests |
| 2.1-2.5 | privacy response contracts | contract-shape tests |
| 3.1-3.7 | InvitationReplyFeature / ReplyChoicePolicy | reducer / expiry / choice tests |
| 5.1-5.5 | transition policy, detail | state transition tests |
| 6.1-6.4 | HomeDashboard, PlansDashboard, HostingDetailView, Inbox, AppFeature | projection tests, push-independent smoke |
| 6.5-6.6 | backend-hosting Requirement 7、通知基盤の配送 Worker | DB / Worker tests |
| 6.7 | NotificationAppDelegate（notification）, AppFeature | 通知を開いたときの再取得とお知らせ表示の reducer test、Simulator での通知の開封 |
| 6.8 | NotificationSettingsSection（notification） | i ボタンのシートの説明 |
| 7.1-7.4 | HimatchClient commands, AppFeature | idempotency / ambiguity / owner tests |

## Error and Testing Strategy

- business errors: expired、notFriend、blockedCombination、versionConflict、hostingUnavailable。
- permission lost は詳細を破棄して一覧へ戻す。transport ambiguous は operationID を保持する。
- Domain: 半開区間、15分境界、取消・期限切れ遷移。
- Application: privacy DTO、operationID、version競合。
- Presentation: 誘うカードを含む各開始経路からの作成、全部・前半・後半・時間指定の返事、ホーム・予定タブ・お知らせの投影、お誘いの詳細。
- Integration: 暇の選択 → 実募集 → 別アカウントで回答 → 取消。

## Security Considerations

UIで隠すだけでは Q-01/Q-02 を満たさない。API 実装時は認可済み projection を返し、iOS は内部モデルや他人の暇枠を受け取らない。通常ログへ候補時間や credential を出さない。

## 画面の責務
- お誘いの作成入力は `InvitationComposerFeature`、返事は `InvitationReplyFeature` と `ReplyChoicePolicy` が持つ（旧 `InvitationResponseSelection` は廃止）。作成・回答・取消の API 呼び出し、operationID、expectedVersion、競合時の再取得は `AppFeature` が担い、結果には開始時の所有者を付けて別アカウントの結果を捨てる。送信中は作成画面を閉じられない。開催形態の表示名は「会い方」（rawValue は不変）。
- ホーム（`HomeDashboard`）は、返事が必要な届いたお誘いを「やること」の1行に、自分の募集中のお誘いを返事待ちまたは参加OKの人数とともに「お誘い中」の1行に出す。誘うカードで選んだ友達と時間は `InvitationStart.home` で作成画面へ渡す。
- 参加者の名前と参加できる時間、候補時間の帯、全員そろう時間、予定の持ち出し（カレンダーへの追加と共有）、取消（確認付き）は `HostingDetailView`（`showHostingDetail`）に置き、ホームと予定タブの両方から開く。取消が成功したら詳細を閉じる。
- 予定タブ（`PlansDashboard`）は、お誘い中と、返事した届いたお誘い（参加OKまたは見送りで終了前のもの）を出し、募集中で期限前なら返事画面から変更・撤回できる。
- お知らせは Push に依存しない一覧として、要対応・進行中・終了の区分を維持する。
- お誘いのプッシュ通知は notification の端末登録で届く。通知を開くと notification の開封の処理が受信者と現在の本人を照合し、ios-app-integration の対応表（`hosting_invitation` → お知らせ）に従って、暇・お誘いを再取得してからお知らせを開く（Requirement 6.7）。
- 設定シートの「通知」の区分はトグルと i ボタンだけを置き、i ボタンのシートで、お誘いが届いたときに通知することと、通知に相手の名前と遊ぶ内容が出ることを示す（Requirement 6.8）。お誘い専用の許可は置かない。

区分、遷移、表示の詳細は [ios-first-match-flow の設計](../ios-first-match-flow/design.md)「HomeDashboard」「PlansDashboard」「HostingDetailView」に従う。
