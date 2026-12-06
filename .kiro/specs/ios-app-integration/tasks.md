---
type: Implementation Plan
title: "iOS アプリ統合実装計画"
description: "共有シナリオ、投影、Composition、統合検証の計画"
status: stable
sources:
  - id: ios-app-integration-design
    resource: ./design.md
    title: iOS アプリ統合設計
kiro:
  depends_on:
    - .kiro/specs/invitation-hints/design.md
    - .kiro/specs/notification/design.md
    - .kiro/specs/backend-safety/design.md
    - .kiro/specs/ios-app-integration/requirements.md
    - .kiro/specs/ios-app-integration/design.md
---

## 第一段階での適用（2026-12-06 改訂）

通知（notification の `NotificationEffects`）、ヒント（invitation-hints）、安全（ios-safety-settings）の Client を共通認証へ注入し、起動・フォアグラウンド・ホーム表示で再取得する。通知を開いたときの種類と画面の対応表（`hosting_invitation` → お知らせ）を `NotificationRouting` として渡す。自動提案の Client、お知らせの提案カード、提案してよい友達の画面は置かない。

第一段階の方針は [ロードマップ](../../steering/roadmap.md) の「誘いの後押し」とし、自動提案（automatic-friend-scheduling）は置換済みである。新しい設計と実装計画は [お誘いのヒント](../invitation-hints/design.md)、[通知](../notification/design.md)、[Backend ブロック・通報](../backend-safety/design.md) を正本とする。既存タスクのチェックは記載された既存契約の証拠であり、ヒント・通知・安全の新しい達成を示さない。

# Implementation Plan

- [ ] 1. 共有 Prototype scenario と feature facets を実装する
  - actor transaction、revision、既知 seed / reset、block/delete 横断更新を単体検証できる。
  - _Requirements: 2.1, 2.2, 2.3, 2.4, 2.5_
  - _Boundary: HimatchPrototypeScenario_

- [ ] 2. 横断読み取り投影を実装する
  - `AppFeature` の所有機能別 State から `HomeDashboard`、`PlansDashboard`、統合受信箱を投影し、変更操作を Store の Action で所有機能へ route する。旧Hostingの確定fixtureはDEBUGに限定し、お誘いのヒントは誘うカードにだけ投影し、お知らせ件数に数えない（invitation-hints）。ホームと予定タブの投影の実装は ios-first-match-flow タスク 11.4 が行う。
  - _Requirements: 1.1, 1.2, 1.3, 1.4, 1.5_
  - _Boundary: HomeDashboard, PlansDashboard, AppFeature, AppView_
  - _Depends: 1_

- [ ] 3. Root Composition と Navigation を接続する
  - 全Adapter / UseCase / Reducerを注入し、通常Debug/Releaseでは認証・プロフィール・削除・Friendship・本人の暇時間・Hostingを実Backendへ固定し、ホーム・予定・友達の3タブ、ホーム上部から開く設定シート、設定シートの通知・安全の区分、お誘いの詳細をdelegate actionで遷移できる（実装は ios-first-match-flow タスク 11.5・11.8）。暇OR登録と招待の成功・失敗をBackend応答で判定する。
  - プロフィール確定後の友達・暇時間の取得を並行し、領域別の読み込み・失敗・再試行を実装して、全画面の操作を塞がないことを検証する。
  - _Requirements: 3.1, 3.2, 3.6, 3.8, 3.9, 3.10, 3.11, 3.12_
  - Siriの実依存共有、認証後FIFO復帰、本人変更時失効の実装と検証は ios-siri-actions タスク3/5/6へ集約する。既存の本仕様全体の未完了状態は維持する。
  - 部分進捗（0.1.7、2026-11-08同期）: 明示DEBUGデモだけに `DemoScenarioClient` を依存として注入し、Root は `isDemo` のときだけ `business` を選ぶ。通常Debug/Release・実アカウント・Siriの実依存を維持する（当時は自動提案のデモも所有者 `"demo"` で振り分けていた。ヒントのデモへの置き換えは invitation-hints が行う）。デモ保存・通常依存・招待遷移の回帰テストを含む168件成功とDebug/Releaseビルド成功を確認した。領域別読み込み等の残件は維持する。
  - _Boundary: AppCompositionRoot, AppRuntime, AppFeature_
  - _Depends: 1, 2_

- [ ] 4. repository verify と全機能統合テストを完了する
  - project構造、TCA pin、Supabase pin、entitlements、Swift Testing専用検査、STG接続設定、セッション復元・logout・削除後停止に加え、実Backendの暇OR・招待・回答と主要デモ経路を別々に検証する。旧Hostingの確定fixtureを実予定と混同せず、通知・ヒント・安全の Client の注入と MCP 回帰検証を別の証拠にする。
  - _Requirements: 3.3, 3.4, 3.5, 3.7, 3.8, 3.11, 3.12_
  - _Boundary: AppIntegrationValidation_
  - _Depends: 1, 2, 3_
