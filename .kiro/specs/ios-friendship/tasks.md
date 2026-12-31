---
type: Implementation Plan
title: "iOS 友達関係実装計画"
description: "友達状態、Adapter、一覧、追加、プロフィール、解除、検証の計画"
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

- [ ] 3. 友達一覧と追加画面を実装する
- [x] 3.1 共有した招待からアプリを開けるようにする
  - 共有文を1つにしてリンクを含め、URL スキームで開いたコードをシートに入れて照会し、サインイン前に開いたコードはメイン画面に入るまで保持する。
  - _Requirements: 2.1, 2.2, 2.5_
  - _Boundary: InviteLink, AppFeature_
  - _Depends: 3.2_

- [x] 3.2 一覧、コードの表示・入力、確認、申請を利用できるようにする
  - 3区分、コードの表示・共有・再発行、コードの入力、プロフィール確認、申請操作が利用できる。旧タスク3の完了分で、1.3 は 3.3、照会中に入力を変えた場合の 2.2 は 3.4 へ移した。
  - _Requirements: 1.1, 1.2, 1.4, 1.5, 2.1, 2.2, 2.3, 2.4, 5.1, 5.2, 5.3, 5.4, 5.5_
  - _Boundary: AppFeature, FriendsView, AddFriendView_
  - _Depends: 2_

- [ ] 3.3 友達の読込の失敗を、空の一覧と区別して表示する
  - 初回の読込に失敗すると3区分に空の文言が出ず、失敗と再読み込みが出る。一度読み込めた後の失敗では最後の一覧が残る。成功後の空の区分にだけ空の文言が出る。Reducer test で状態を、Simulator で表示を確認できる。
  - _Requirements: 1.3_
  - _Boundary: AppFeature, FriendsView_
  - _Depends: 3.2_

- [x] 3.4 確認した相手にだけ申請できるようにする
  - 照会中に入力を別のコードへ変える、またはシートを閉じると、古い照会の候補が表示されず申請もできないことを Reducer test で確認できる。
  - _Requirements: 2.2_
  - _Boundary: AppFeature_
  - _Depends: 3.2_

- [ ] 4. プロフィールと解除の案内を仕上げる
- [ ] 4.1 友達解除の確認で、お誘いが残ることを伝えて案内する
  - 確認に、新しいお誘いとヒントでの共有が止まることが出る。`FriendRemovalNotice` が設計の5つの場合を判定し、招待したかどうか分からない場合に招待済みと書かない。案内を選ぶと解除せずに、お誘いの詳細・返事・予定タブのうち設計どおりの画面が開く。Domain / Reducer test と Simulator で確認できる。
  - _Requirements: 3.3, 3.4_
  - _Boundary: FriendRemovalNotice, FriendDetailView, AppFeature_
  - _Depends: 2_

- [ ] 4.2 プロフィールの委譲と権限喪失を検証する
  - 実装済みの、選択済みでのお誘い作成（既存テストあり）、通報・ブロックの委譲、暇の表示（invitation-hints 6.2）、友達の友達を出さないことを確認する。解除・ブロック・相手からの解除の反映でプロフィールが閉じて一覧へ戻ることを確認し、不足するテストを加える。
  - _Requirements: 3.1, 3.2, 3.5, 3.6_
  - _Boundary: FriendDetailView, AppFeature_
  - _Depends: 4.1_

- [ ] 5. 友達フローとプライバシー文書の検証を完了する
- [ ] 5.1 友達の操作と競合の自動テストを揃える
  - 申請・承認・拒否・取消・解除・再発行の成功と、409 での再取得、再試行時の operation ID、二重操作の防止を Reducer test で、全操作の path・body と 404・409 の扱いを Adapter test で確認できる。
  - _Requirements: 1.4, 1.5, 2.3, 4.1, 4.2, 5.1, 5.2, 5.3, 5.4, 5.5, 5.6_
  - _Boundary: FriendshipValidation_
  - _Depends: 3.3, 3.4, 4.2_

- [ ] 5.2 友達グラフの申告の引継ぎを文書に残す
  - `docs/operations/ios-first-release-readiness.md` の Privacy Label の項目に、友達グラフを Contacts / linked to user / App Functionality として申告することが書かれている（ios-safety-settings 4.4 と同じ内容で、記載は1か所にする）。
  - _Requirements: 4.3_
  - _Boundary: FriendshipValidation_

- [ ] 5.3 STG と実機で友達フローを確認する
  - 2アカウントで共有・照会・申請・承認・拒否・取消・解除・再発行・競合を、実機で招待リンクからの起動を確認し、DEBUG デモが Backend に接続しないことを確かめて結果を research.md に記録する。
  - _Requirements: 1.1, 1.3, 1.4, 1.5, 2.1, 2.2, 2.3, 2.5, 3.1, 3.3, 3.4, 3.5, 4.2, 5.1, 5.2, 5.3, 5.4, 5.5, 5.6, 5.7_
  - _Boundary: FriendshipValidation_
  - _Depends: 5.1_
