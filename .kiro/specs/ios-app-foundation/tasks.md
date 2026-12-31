---
type: Implementation Plan
title: "iOS アプリ基盤実装計画"
description: "TCA 導入から起動・認証・プロフィール・3タブと設定シート・統合検証までの計画"
status: stable
sources:
  - id: ios-app-foundation-design
    resource: ./design.md
    title: iOS アプリ基盤設計
kiro:
  depends_on:
    - .kiro/specs/invitation-hints/design.md
    - .kiro/specs/notification/design.md
    - .kiro/specs/backend-safety/design.md
    - .kiro/specs/ios-app-foundation/requirements.md
    - .kiro/specs/ios-app-foundation/design.md
---

## 第一段階での適用（2026-12-06 改訂）

登録前説明は、暇が重なる時間だけ友達に伝わることを短い一文と i ボタンで示し、暇の登録・お誘い・参加OKを区別する。設定シートの通知の区分は notification が持ち、自動提案の区分は置かない。認証と3タブは既存実装を再利用する。

第一段階の方針は [ロードマップ](../../steering/roadmap.md) の「誘いの後押し」とし、自動提案（automatic-friend-scheduling）は置換済みである。新しい設計と実装計画は [お誘いのヒント](../invitation-hints/design.md)、[通知](../notification/design.md)、[Backend ブロック・通報](../backend-safety/design.md) を正本とする。既存タスクのチェックは記載された既存契約の証拠であり、ヒント・通知・安全の新しい達成を示さない。

# Implementation Plan

- [x] 0. Production認証・プロフィール境界を実装する
  - Apple identity token＋nonceをSupabaseへ交換し、session復元・更新・logout、`/v1/me`によるroute分岐をSwift Testingで検証する。
  - Release CompositionがPrototype認証を注入せず、構成値不足を明示する。
  - _Requirements: 1.3, 1.4, 1.5, 2.2, 2.3, 2.4, 3.3, 4.1, 4.2, 5.1, 5.2, 5.3, 5.4, 5.5_
  - _Boundary: Authentication, Profile, AppComposition_

- [ ] 1. TCA と Xcode プロジェクト構造を導入する
  - TCA 1.26.1 を固定し、app/test フォルダの同期、entitlements、Package.resolved を build 可能にする。
  - _Requirements: 1.3, 3.1, 4.5_
  - _Boundary: AppCompositionRoot_

- [ ] 2. 認証とプロフィールの内側境界を実装する
  - Domain 値、Application Port / UseCase、DEBUG Prototype Adapter が Apple 型や TCA に依存せず検証できる。
  - _Requirements: 1.3, 1.4, 1.5, 2.1, 2.2, 2.3, 2.4_
  - _Boundary: Authentication, Profile_
  - _Depends: 1_

- [ ] 3. Onboarding と ProfileSetup の画面状態を実装する
  - 説明、外部文書導線、Apple 標準ボタン、デモ導線、プロフィール検証、失敗・再試行を操作できる。
  - _Requirements: 1.1, 1.2, 1.3, 1.4, 1.5, 2.1, 2.2, 2.3_
  - _Boundary: OnboardingFeature, ProfileSetupFeature_
  - _Depends: 2_

- [ ] 4. 3タブと共通異常状態を合成する
  - AppFeature が排他的 route と suspension を所有し、ホーム・予定・友達のタブ、ホーム上部から開く設定シート、logout を表示する。タブと設定シートの実装は ios-first-match-flow タスク 11.5 で行う。
  - _Requirements: 3.1, 3.2, 3.3, 4.1, 4.2, 4.3, 4.4, 4.5_
  - _Boundary: AppFeature, MainTabView, SettingsSheet_
  - _Depends: 3_

- [ ] 5. 基盤の単体・Reducer・起動検証を完了する
  - Domain/Application テスト、TestStore、Simulator build/test、既存 repository verify が成功する。
  - _Requirements: 1.1, 1.3, 1.4, 2.2, 2.3, 3.1, 3.3, 4.1, 4.2, 4.5_
  - _Boundary: AppFoundationValidation_
  - _Depends: 1, 2, 3, 4_

- [ ] 6. iOS CI/CD と技術文書を再検証する
  - TCA package 解決後の20分 CI、Sign in with Apple entitlement と provisioning profile preflight、archive 影響を確認し、TCA 未導入という現行文書を同期する。
  - _Requirements: 1.3, 3.1, 4.5_
  - _Boundary: IOSCICDRevalidation, ProjectDocs_
  - _Depends: 1, 5_

- [ ] 7. アイコンの色と写真、プロフィールの編集を加える
  - テンプレートと色、写真の選択と縮小、設定からの編集、各画面での表示を実装し、単体・Reducer テストと、STG に接続した2アカウントでの写真の表示を確かめる。
  - _Requirements: 2.2, 2.3, 2.5, 2.6, 2.7, 2.8_
  - _Boundary: Profile, AppFeature_
  - _Depends: 3_
