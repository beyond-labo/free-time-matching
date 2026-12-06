---
type: Design
title: "iOS アプリ統合設計"
description: "Composition、横断読み取り投影、共有 Prototype scenario の設計"
status: stable
sources:
  - id: ios-app-integration-research
    resource: ./research.md
    title: iOS アプリ統合調査
kiro:
  depends_on:
    - .kiro/specs/invitation-hints/design.md
    - .kiro/specs/notification/design.md
    - .kiro/specs/backend-safety/design.md
    - .kiro/specs/ios-app-integration/requirements.md
    - .kiro/specs/ios-app-foundation/design.md
    - .kiro/specs/ios-availability/design.md
    - .kiro/specs/ios-friendship/design.md
    - .kiro/specs/ios-hosting/design.md
    - .kiro/specs/ios-safety-settings/design.md
---

## 第一段階での適用（2026-12-06 改訂）

通知（notification の `NotificationEffects`）、ヒント（invitation-hints）、安全（ios-safety-settings）の Client を共通認証へ注入し、起動・フォアグラウンド・ホーム表示で再取得する。通知を開いたときの種類と画面の対応表（`hosting_invitation` → お知らせ）を `NotificationRouting` として渡す。自動提案の Client、お知らせの提案カード、提案してよい友達の画面は置かない。

第一段階の方針は [ロードマップ](../../steering/roadmap.md) の「誘いの後押し」とし、自動提案（automatic-friend-scheduling）は置換済みである。新しい設計と実装計画は [お誘いのヒント](../invitation-hints/design.md)、[通知](../notification/design.md)、[Backend ブロック・通報](../backend-safety/design.md) を正本とする。既存タスクのチェックは記載された既存契約の証拠であり、ヒント・通知・安全の新しい達成を示さない。

# Design Document

## Overview

`AppRuntime` が実Adapterと操作Clientを一度組み立て、`AppCompositionRoot` がそれらをTCA Storeへ注入する。Siriも同じ runtime を利用する。認証・プロフィール・削除・Friendship・本人の暇時間・Hosting は実Backend Adapterを標準とし、最初の内部TestFlightではSTGへ接続する。`HimatchPrototypeScenario` actorはDEBUGの明示的なデモと未接続機能だけに限定する。

起動時は削除受付状態とセッションを先に判定し、プロフィールの有無でメイン画面か初期設定画面を決める。プロフィール確定後はメイン画面を表示し、友達と本人の暇時間を独立した Effect で並行取得する。各取得状態は専用フラグでホーム・予定タブ・友達タブの領域に表示し、共通 `isLoading` の全面オーバーレイは読み取りに使わない。失敗時は各領域から再試行でき、片方の失敗で他方の表示を消さない。

## Boundary Commitments

### This Spec Owns

- Root Composition、横断 read model、共有 Prototype scenario、fixture reset、全機能統合テスト。

### Out of Boundary

- 個別機能の業務規則、暇と募集の実Backendトランザクション・API自体、Push。通常Debug/Release Adapter の注入は本仕様が所有する。明示デモだけPrototypeを利用する。

### Allowed Dependencies

- 新規5仕様の Domain / Application / Presentation 契約。Composition だけが Infrastructure 実装を参照できる。

### Revalidation Triggers

- 機能 Port、projection DTO、Root Navigation、fixture schema、TCA/Xcode の変更。

## Architecture

```mermaid
graph LR
    AppCompositionRoot --> RootStore
    AppCompositionRoot --> AppRuntime
    AppRuntime --> SystemActionService
    SystemActionService --> ProtectedJournal
    AppView --> RootStore
    HomeView --> HomeDashboard
    HomeDashboard --> RootStore
    PlansView --> PlansDashboard
    PlansDashboard --> RootStore
    UnifiedInbox --> RootStore
    FriendProfile --> RootStore
    AppCompositionRoot --> ProductionAccountAdapters
    AppCompositionRoot --> BackendFriendshipAdapter
    AppCompositionRoot --> BackendAvailabilityAdapter
    AppCompositionRoot --> BackendHostingAdapter
    AppCompositionRoot --> NotificationEffects
    AppCompositionRoot --> InvitationHintClient
    AppCompositionRoot --> SafetyClient
    DemoScenarioClient --> PrototypeScenario
    RootStore -->|DEBUG explicit demo| DemoScenarioClient
```

## File Structure Plan

```text
apps/ios/Himatch/App/Composition/AppCompositionRoot.swift
apps/ios/Himatch/App/Composition/AppRuntime.swift
apps/ios/Himatch/App/Presentation/SystemActionHandoff.swift
apps/ios/Himatch/App/Presentation/SystemActionReviewView.swift
apps/ios/Himatch/App/Infrastructure/Prototype/HimatchPrototypeScenario.swift
apps/ios/Himatch/App/Infrastructure/Prototype/DemoScenarioClient.swift
apps/ios/Himatch/App/Presentation/AppFeature.swift
apps/ios/Himatch/App/Presentation/AppView.swift  # MainTabView（3タブと共有シート）、SettingsView（シート）
apps/ios/Himatch/App/Presentation/Home/HomeDashboard.swift
apps/ios/Himatch/App/Presentation/Plans/PlansDashboard.swift
apps/ios/HimatchTests/AppIntegration/
```

## Contracts

`AppFeature` は各所有機能の取得結果を Root State に合成し、`HomeDashboard`（やること＝友達申請と返事が必要な届いたお誘い、誘うカードまたは友達をつなげる案内、お誘い中、お知らせ件数）と `PlansDashboard`（お誘い中、返事したお誘い、あなたの暇）はその状態から同期的に投影する。お誘いのヒントは `HomeDashboard` の誘うカードにだけ投影し、お知らせ件数に数えない。決まった予定の区分は plan-confirmation の実装時に両方へ加える。ホーム・予定タブ・Inbox・FriendProfile の変更操作は Store の Action を所有機能へ route し、横断投影専用 Repository や変更 API を設けない。旧Hostingの確定予定と `friendPlans` fixtureはDEBUG専用とする。設定シートの通知の区分は `NotificationSettingsFeature`、安全の区分と友達プロフィールの通報・ブロックは ios-safety-settings の State と Action を参照する。通知を開いたときの種類と画面の対応表 `NotificationRouting`（`hosting_invitation` → お知らせ）は Root が notification へ渡す。

`HimatchPrototypeScenario` は actor 内で全 fixture を保持し、feature adapter factory と reset(seed) を提供する。block/delete は actor メソッド一回で関連状態と revision を更新する。各 Adapter は自機能 Port だけを実装する facade である。

DEBUG の明示デモでは Root が `@Dependency(\.demoScenarioClient)` の `business` を `isDemo` のときだけ選択し、デモのプロフィール保存と手動のお誘いを Prototype で処理する。デモのヒントは `DemoScenarioClient` の Prototype シナリオが返す。通常 Debug/Release と Siri の実Backend Client は維持する。`DemoScenarioClient`、`HimatchPrototypeScenario` は `#if DEBUG` で Release から除外する。

## Siri 操作との統合契約

システムからの入力・補完・再送は ios-siri-actions が所有し、Rootは入力を保持した認証後の復帰と表示を所有する。AppViewの初回起動、scene active、認証後のmain遷移、システム操作通知で、注入済みHandoff Clientを通じて未完了記録を検査する。JournalのcreatedAt順で一件ずつ表示し、完了後に次を取得する。再通知で表示中の入力を上書きしない。

本人識別はプロフィール通信の成功と分離し、復元済みsessionのuserIDへ引継ぎを束縛する。プロフィールGETが失敗しても本人不明の記録へ変換しない。本人変更・サインアウト・退会受付では旧本人のownerUserIDまたはentityOwnerUserIDに一致する準備済み操作とnil-ownerの未送信操作を失効させ、未送信記録を破棄する。送信済み不明結果は旧本人別に隔離して別アカウントに再送しない。成功後の暇・募集一覧はRootの独立した再取得を使う。Siri用の本人束縛Clientは募集作成・取消のmutation後GETを省略し、通常Root Clientは従来のsnapshot取得を維持する。

この実装と検証のタスクは [Siri実装計画](../ios-siri-actions/tasks.md) 2–7に集約し、本仕様へ重複した完了チェックを増やさない。実機SiriとSTG実アカウント検証の未実施を構造検査や単体テスト成功で代替しない。

## Requirements Traceability

| Requirement | Components | Validation |
|---|---|---|
| 1.1-1.5 | HomeDashboard, PlansDashboard, AppFeature, Root route | projection / navigation tests |
| 2.1-2.5 | HimatchPrototypeScenario, facets | actor / reset / cross-effect tests |
| 3.1-3.5 | AppCompositionRoot, MainTabView, SettingsView（シート）, NotificationSettingsFeature, integration tests | build / Swift Testing / Simulator smoke |
| 3.6-3.12 | ProductionAccountAdapters, BackendFriendshipAdapter, BackendAvailabilityAdapter, BackendHostingAdapter, AppFeature | composition / staging config / restore / invite response tests |

## Testing Strategy

- iOS テストは Swift Testing に統一し、repository verify で XCTest の再混入を拒否する。
- actor: reset、block/delete 原子的更新、revision。
- projection: owner ID、privacy-safe DTO、順序と区分。
- Root: delegate action が所有機能へ遷移する。
- Simulator: デモの主要経路。Backend安全性は MANUAL/BACKEND_REQUIRED として別判定する。

## Root Navigation と投影
- タブは `home`・`plans`・`friends` の3つ。設定はホーム上部の自分のアイコンから `settingsPresented` のシートで開き、ログアウトと削除受付で閉じる。
- 作成・返事・暇の登録・お知らせ・送信結果・友達追加・設定のシートは `MainTabView` に付け、どのタブからも開く。`startInvitation` はタブを変えない。
- お誘いの詳細（`hostingDetailID`）は、ホームと予定タブの NavigationStack の遷移先とし、選択中のタブだけが表示する。タブの切替と取消の成功で閉じる。カレンダー画面は予定タブの遷移先とする。
- お知らせには友達申請とお誘いだけを出す。お誘いのヒントはお知らせに出さない（invitation-hints Requirement 4.5）。
- 設定シートには、アカウント、通知（notification の `NotificationSettingsSection`）、安全（ブロック一覧と解除への入口）、サポート、アプリ情報の区分を置く。自動提案の区分と提案してよい友達の選択画面は置かない。
- DEBUG デモは `DemoScenarioClient` 経由で Prototype シナリオを使い、`HimatchPrototypeScenario` と共に `#if DEBUG` で Release から除外した（この設計の 3.6 の意図どおりに修正）。デモのヒントとお誘いは Prototype シナリオで処理し、実アカウントの Adapter は変えない。アカウント境界ではお誘いの画面状態、誘うカードの選択、お誘いの詳細、設定シート、選択画面と未保存の選択も破棄し、作成・返事・取消の結果を開始時の所有者で照合する。

区分、遷移、表示の詳細は [ios-first-match-flow の設計](../ios-first-match-flow/design.md)「HomeDashboard」「PlansDashboard」「タブと設定（AppFeature・MainTabView）」「アカウント境界（AppFeature）」に従う。
