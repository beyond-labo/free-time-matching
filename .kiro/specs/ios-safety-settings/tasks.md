---
type: Implementation Plan
title: "iOS 安全機能・設定実装計画"
description: "通報、ブロック、通知、設定、削除、統合検証の計画"
status: stable
sources:
  - id: ios-safety-settings-design
    resource: ./design.md
    title: iOS 安全機能・設定設計
kiro:
  depends_on:
    - .kiro/specs/invitation-hints/design.md
    - .kiro/specs/notification/design.md
    - .kiro/specs/backend-safety/design.md
    - .kiro/specs/ios-safety-settings/requirements.md
    - .kiro/specs/ios-safety-settings/design.md
---

## 第一段階での適用（2026-12-06 改訂）

友達プロフィールとお誘いからの定型の通報、ブロック・解除・一覧を backend-safety の `/v1/safety` へ接続する。通知の許可は notification の設定の区分が持つ。提案・自動確定への影響の表示は置かない。

第一段階の方針は [ロードマップ](../../steering/roadmap.md) の「誘いの後押し」とし、自動提案（automatic-friend-scheduling）は置換済みである。新しい設計と実装計画は [お誘いのヒント](../invitation-hints/design.md)、[通知](../notification/design.md)、[Backend ブロック・通報](../backend-safety/design.md) を正本とする。既存タスクのチェックは記載された既存契約の証拠であり、ヒント・通知・安全の新しい達成を示さない。

# Implementation Plan

- [ ] 1. Safety と削除の Domain / Application 境界を実装する
  - Report、BlockImpact、NotificationSettings、DeletionStatus と operationID / version 契約を単体検証できる。
  - _Requirements: 1.2, 1.5, 2.1, 2.2, 2.4, 2.5, 2.6, 3.1, 3.2, 3.6, 5.4, 5.5, 5.6, 6.1, 6.2, 6.3_
  - _Boundary: SafetyApplication, AccountDeletionApplication_

- [ ] 2. Prototype Safety / Deletion / NotificationSettings Adapter を実装する
  - 通報受付、重複抑止、固定ブロック効果と更新投影、リマインダー設定の保存失敗、削除 accepted / processing / completed / actionRequired を再現する。
  - _Requirements: 1.4, 1.5, 2.2, 2.3, 2.5, 2.6, 3.6, 5.4, 5.5, 5.6, 6.4_
  - _Boundary: PrototypeSafetyAdapter, PrototypeAccountDeletionAdapter, PrototypeNotificationSettingsAdapter_
  - _Depends: 1_

- [ ] 3. 通報とブロック画面を実装する
  - 対象自動設定、定型理由、成功後の操作ID受付番号、成功・失敗、独立操作、匿名の固定効果確認を操作できる。
  - _Requirements: 1.1, 1.2, 1.3, 1.4, 1.5, 2.1, 2.2, 2.3, 2.4, 2.5, 2.6_
  - _Boundary: ReportFeature, BlockFeature_
  - _Depends: 2_

- [ ] 4. 設定・通知・サポート画面を実装する
  - 設定一覧、notification の通知の区分、初期オフのリマインダー、規約・問い合わせ、利用停止中の許可導線を表示する。
  - 規約・プライバシーポリシー・コミュニティルール・問い合わせのリンク（4.1、4.3 の一部）は `PublicPage` と `apps/site/` で実装した。残りは未完了。
  - _Requirements: 3.1, 3.2, 3.3, 3.4, 3.5, 3.6, 4.1, 4.2, 4.3, 4.4_
  - _Boundary: SettingsFeature, NotificationSettingsFeature_
  - _Depends: 1_

- [x] 5. アカウント削除画面とProduction Adapterを実装する
  - 削除影響、fresh Apple再認証、冪等なBackend要求、session停止、完了、actionRequiredを区別し、主催予定や追加連絡先を削除の障害にしない。
  - _Requirements: 5.1, 5.2, 5.3, 5.4, 5.5, 5.6, 5.7_
  - _Boundary: AccountDeletionFeature_
  - _Depends: 2, 4_

- [x] 7. Backend Safety Adapter へ通報とブロックを接続する
  - `SafetyEffects`（`SafetyRepository` を owner 付きで呼ぶ依存）と `BackendSafetyAdapter` を作り、backend-safety の `/v1/safety/blocks`（作成・解除・一覧）と `/v1/safety/reports`（友達・お誘いからの通報）を operationID 付きで呼ぶ。友達プロフィールの通報・ブロックを自動提案の Feature（`SchedulingCommand.blockFriend`・`reportFriend`）から差し替え、完了後に友達・お誘い・ヒントを再取得する。
  - 完了条件: Adapter の URLProtocol テストで要求と応答・エラーの対応を、Reducer テストで再送と再取得を確認する。自動提案の Feature に安全の操作が残らないこと。
  - _Requirements: 1.1, 1.4, 1.5, 2.1, 2.2, 2.4, 2.5, 2.6_
  - _Boundary: SafetyEffects, SafetyFeature, BackendSafetyAdapter, AppFeature_
  - _Depends: backend-safety（API）_

- [ ] 6. 安全・設定の統合検証と審査引継ぎを完了する
  - 単体・Reducer・Simulator フロー、公開文書導線、Privacy Label / Backend / 運営の未実装境界を検証・文書化する。
  - _Requirements: 1.1, 1.4, 1.5, 2.1, 2.2, 2.5, 3.3, 3.4, 3.5, 4.1, 4.2, 4.3, 4.4, 5.1, 5.4, 5.5, 5.6, 6.1, 6.2, 6.3, 6.4_
  - _Boundary: SafetySettingsValidation_
  - _Depends: 1, 2, 3, 4, 5_
