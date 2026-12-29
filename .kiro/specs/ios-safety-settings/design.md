---
type: Design
title: "iOS 安全機能・設定設計"
description: "通報、ブロック、通知設定、サポート、退会状態の責務設計"
status: stable
sources:
  - id: ios-safety-settings-research
    resource: ./research.md
    title: iOS 安全機能・設定調査
kiro:
  depends_on:
    - .kiro/specs/invitation-hints/design.md
    - .kiro/specs/notification/design.md
    - .kiro/specs/backend-safety/design.md
    - .kiro/specs/ios-safety-settings/requirements.md
    - .kiro/specs/ios-hosting/design.md
    - .kiro/specs/ios-friendship/design.md
---

## 第一段階での適用（2026-12-06 改訂）

友達プロフィールとお誘いからの定型の通報、ブロック・解除・一覧を backend-safety の `/v1/safety` へ接続する。通知の許可は notification の設定の区分が持つ。提案・自動確定への影響の表示は置かない。

第一段階の方針は [ロードマップ](../../steering/roadmap.md) の「誘いの後押し」とし、自動提案（automatic-friend-scheduling）は置換済みである。新しい設計と実装計画は [お誘いのヒント](../invitation-hints/design.md)、[通知](../notification/design.md)、[Backend ブロック・通報](../backend-safety/design.md) を正本とする。既存タスクのチェックは記載された既存契約の証拠であり、ヒント・通知・安全の新しい達成を示さない。

# Design Document

## Overview

Safety、ReminderSettings、AccountDeletion を Application 境界として分け、Settings はそれらと notification の通知の区分への Navigation を合成する。通報とブロックは独立コマンド、ブロックは固定効果の説明 → confirm → server最新状態適用、削除は accepted → processing → completed / actionRequired の長期状態として表す。

## Boundary Commitments

### This Spec Owns

- iOS の通報、ブロック確認、通知設定、設定、文書導線、削除受付・状況表示。

### Out of Boundary

- 運営是正、APNs、Backend内部のApple token revoke・Auth user削除、バックアップ墓石、法的保持。

### Allowed Dependencies

- AppFoundation の suspension、Friendship / Hosting の対象 ID と Navigation contract、UserNotifications の OS 設定導線。

### Revalidation Triggers

- UGCガイド、削除ガイド、匿名ブロック効果、report/受付番号、deletion status、通知許可の変更。

## Architecture

```mermaid
graph LR
    SettingsView --> SettingsFeature
    ReportView --> ReportFeature
    BlockView --> BlockFeature
    DeleteView --> AccountDeletionFeature
    Features --> SafetyUseCases
    Features --> DeletionUseCase
    SafetyUseCases --> SafetyRepository
    DeletionUseCase --> AccountDeletionRepository
    PrototypeAdapters --> SafetyRepository
    AccountDeletionAPIAdapter --> AccountDeletionRepository
    DebugPrototypeAdapters --> AccountDeletionRepository
```

## File Structure Plan

```text
apps/ios/Himatch/Safety/
├── Domain/Model/{Report,BlockImpact}.swift
├── Application/Port/SafetyRepository.swift
├── Application/UseCase/{SubmitReport,ManageBlock}.swift
├── Infrastructure/Adapter/PrototypeSafetyAdapter.swift
├── Infrastructure/Adapter/BackendSafetyAdapter.swift   # backend-safety の /v1/safety
└── Presentation/{Reducer,View}/
apps/ios/Himatch/AccountDeletion/
├── Domain/Model/AccountDeletionStatus.swift
├── Application/{Port,UseCase}/
├── Infrastructure/Adapter/{API,Prototype}AccountDeletionAdapter.swift
└── Presentation/{Reducer,View}/
apps/ios/Himatch/Settings/Presentation/{Reducer,View}/
apps/ios/HimatchTests/{Safety,AccountDeletion,Settings}/
```

通知の設定の区分と端末登録は notification の `apps/ios/Himatch/Notification/` が持ち、この仕様の Settings は区分を並べるだけにする。暇登録のリマインダー（Requirement 3.2）はローカルの設定として Settings に残す。

## State and Contracts

- `ReportTarget`: user(userID, contextID?) / hosting(hostingID, userID?)。
- `ReportReason`: 新しい実契約はspam/harassment/other。成功したoperationIDを受付番号としてDB行と一意に対応付ける。任意補足は旧Prototypeだけに残し、実保存されたと表示しない。
- `BlockImpact`: 旧Prototypeの件数/version previewモデル。実契約では使用せず、定型の効果説明だけを確認表示する。
- `BlockResult`: 旧Prototypeの影響IDモデル。実契約は backend-safety の `{blocked}` だけを返し、完了後にFriendship/Hosting投影とヒントを再取得する。
- `AccountDeletionStatus`: idle、confirmingImpact、reauthenticating、submitting、accepted(reference, estimate)、processing、completed、actionRequired(reference, message)。fresh Apple再認証からauthorization codeを取得し、UUIDの冪等キーとともにBackendへ送る。
- `NotificationSettingsRepository`: 暇登録リマインダー（Requirement 3.2）のローカル設定だけを load・save する。端末の通知のオン・オフ、OS の許可、端末登録、失敗の表示は notification の `NotificationEffects`・`NotificationSettingsFeature` が持つ（Requirement 3.1、3.3、3.4、3.6）。
- ブロック・解除・通報は operationID を持ち、`SafetyEffects` が `SafetyRepository`（`BackendSafetyAdapter`）を通して backend-safety の `/v1/safety` を呼ぶ。固定効果のブロックへ旧preview versionを要求しない。ambiguous transportは同じoperationID/内容で再送する。お誘いからの通報は `hostingId` を付ける。ブロック一覧と解除は設定シートの安全の区分から開く。

設定とサインイン画面の文書 URL は `PublicPage`（`App/Domain/PublicPage.swift`）の1か所に置き、環境で切り替えない。到達先は `apps/site/` の公開ページ（`https://aimano.beyond-labo.com`）で、バックエンドと別の静的配信だけの Worker から配る。問い合わせはフォームへ直接つながず `support` ページを経由させ、フォームを替えてもアプリの更新を要らなくする。`scripts/verify-site.mjs` が、アプリの開くページの不足、未記入の箇所、フォーム URL の欠落を失敗にし、架空 URL を有効と見せない。

## Requirements Traceability

| Requirement | Components | Validation |
|---|---|---|
| 1.1-1.5 | ReportFeature | target / retry tests |
| 2.1-2.6 | BlockFeature, BlockImpact, BlockResult | fixed impact / privacy / idempotency / projection reload tests |
| 3.1-3.6 | notification の NotificationSettingsFeature（3.1、3.3、3.4、3.6）, NotificationSettingsRepository（3.2）, 本文の検査（3.5） | permission-independent / persistence tests |
| 4.1-4.4 | SettingsFeature, docs | navigation / content review |
| 5.1-5.7 | AccountDeletionFeature | lifecycle / failure tests |
| 6.1-6.4 | value validation, safety adapter | enum / suspension tests |

## Testing Strategy

- Domain/Application: 旧Prototypeの補足上限、実定型reason、固定ブロック効果、deletion lifecycle、ambiguous retry。
- Presentation: 対象自動設定、通報成功・失敗、ブロック影響再確認、設定一覧、削除受付。
- Integration: 招待詳細から通報、プロフィールからブロック、設定から削除、利用停止中の許可画面。
- Backend integration: Apple本人照合、token revoke、Supabase hard delete、actionRequired。
- Manual required: 実Apple/Supabase staging、APNs、運営是正、通知本文。

## Security Considerations

- 通報補足、暇、credential を通常ログへ出さない。
- Push は opaque な更新通知だけを使い、詳細は認証・認可後に取得する。
- アクセス停止と削除完了を別状態にし、外部処理失敗で再ログインを許さない。
