---
type: Implementation Plan
title: "iOS 友達関係実装計画"
description: "友達状態、Repository、一覧、追加、プロフィール、検証の計画"
status: stable
sources:
  - id: ios-friendship-design
    resource: ./design.md
    title: iOS 友達関係設計
kiro:
  depends_on:
    - .kiro/specs/invitation-hints/design.md
    - .kiro/specs/notification/design.md
    - .kiro/specs/backend-safety/design.md
    - .kiro/specs/ios-friendship/requirements.md
    - .kiro/specs/ios-friendship/design.md
---

## 第一段階での適用（2026-12-06 改訂）

友達プロフィールに自動提案の許可の表示と入口を置かない。通報とブロックは ios-safety-settings を経由して backend-safety を使う。「自分で誘う」は既存の作成画面を開く。

第一段階の方針は [ロードマップ](../../steering/roadmap.md) の「誘いの後押し」とし、自動提案（automatic-friend-scheduling）は置換済みである。新しい設計と実装計画は [お誘いのヒント](../invitation-hints/design.md)、[通知](../notification/design.md)、[Backend ブロック・通報](../backend-safety/design.md) を正本とする。既存タスクのチェックは記載された既存契約の証拠であり、ヒント・通知・安全の新しい達成を示さない。

# Implementation Plan

- [x] 1. 友達関係の Domain / Application 契約を実装する
  - snapshot、operationID、version、コード共通エラー、実 Backend / Prototype 両方から利用する Client を検証できる。
  - _Requirements: 1.4, 1.5, 2.3, 3.3, 4.1, 4.2, 5.1, 5.3_
  - _Boundary: FriendshipDomain, FriendshipApplication_

- [x] 2. Backend Adapter と DEBUG Prototype を実装する
  - Backend のコード解決、申請、承認・拒否・取消・解除、競合を DTO 変換し、DEBUG は fixture で再現する。
  - _Requirements: 1.1, 1.4, 1.5, 2.1, 2.2, 2.3, 3.3, 4.1, 4.2, 5.1, 5.2, 5.3, 5.4, 5.5, 5.6, 5.7_
  - _Boundary: BackendFriendshipAdapter, PrototypeFriendshipAdapter_
  - _Depends: 1_

- [x] 3. 友達一覧と追加画面を実装する
  - 3区分、原因別空状態、コード表示・入力、プロフィール確認、申請操作が利用できる。
  - _Requirements: 1.1, 1.2, 1.3, 1.4, 1.5, 2.1, 2.2, 2.3, 2.4, 5.1, 5.2, 5.3, 5.4, 5.5_
  - _Boundary: FriendsListFeature, AddFriendFeature_
  - _Depends: 2_

- [x] 3.1 共有した招待からアプリを開けるようにする
  - 共有文を1つにしてリンクを含め、URL スキームで開いたコードをシートに入れて照会し、サインイン前に開いたコードはメイン画面に入るまで保持する。
  - _Requirements: 2.1, 2.2, 2.5_
  - _Boundary: InviteLink, AppFeature_
  - _Depends: 3_

- [ ] 4. プロフィールと隣接機能 delegate を実装する
  - 誘う操作が友達IDを渡し、`InvitationComposerFeature` をその友達が選択済みの状態で直接開くこと、通報、ブロック、解除、権限喪失を検証できる。旧Hostingの確定fixtureはDEBUG専用とし、お誘いの確認・取消は Hosting へ委譲する。
  - _Requirements: 3.1, 3.2, 3.3, 3.4, 3.5_
  - _Boundary: FriendProfileFeature_
  - _Depends: 2, 3_

- [ ] 5. 友達フローとプライバシー文書の検証を完了する
  - Adapter・Reducer・Simulator の STG 実 Backend 契約と DEBUG デモが成功し、social graph の申告引継ぎが文書に残る。
  - _Requirements: 1.1, 1.4, 2.2, 2.3, 3.1, 3.3, 3.5, 4.1, 4.2, 4.3, 5.1, 5.2, 5.3, 5.4, 5.5, 5.6, 5.7_
  - _Boundary: FriendshipValidation_
  - _Depends: 1, 2, 3, 4_
