---
type: Implementation Plan
title: "iOS 募集・招待実装計画"
description: "手動のお誘い作成、選択肢からの返事、取消と受信箱"
status: stable
sources:
  - id: ios-hosting-design
    resource: ./design.md
    title: iOS 募集・招待設計
kiro:
  depends_on:
    - .kiro/specs/ios-hosting/requirements.md
    - .kiro/specs/ios-hosting/design.md
    - .kiro/specs/invitation-hints/design.md
    - .kiro/specs/notification/design.md
    - .kiro/specs/backend-safety/design.md
---

> 適用範囲（2026-12-06 改訂）: お誘いは第一段階の主導線である。ヒントから開いた作成画面は友達と時間を選択済みにし、`HostingDraft.origin` を送る（[invitation-hints](../invitation-hints/design.md)）。通知の許可・端末登録・開封は [notification](../notification/design.md) が持つ。既存タスクのチェックは記載された既存契約の証拠であり、通知・ヒントの新しい達成を示さない。


# Implementation Plan

- [x] 1. Hosting のドメインと Backend Adapter を実装する
  - 型付き招待先、候補半開区間、募集中・取消・期限切れ、回答の区間、operationID/version と役割別 DTO を扱う。
  - _Requirements: 1.2, 2.1, 2.2, 2.3, 2.4, 3.6, 5.1, 7.1, 7.3_
  - _Boundary: HostingDomain, BackendHostingAdapter_
  - _Depends: backend-hosting_

- [ ] 2. 各入口から手動のお誘いを作る
  - ホームの誘うカード（選んだ友達と時間）、予定タブの暇の「この時間で誘う」、既存暇の詳細、カレンダーの選択範囲、友達一覧・友達プロフィールから `InvitationComposerFeature` を開き、引き継いだ範囲または友達と会い方を保持して実Backendへ送る。未登録範囲はお誘い作成と原子的に暇へ登録する。
  - 再評価（2026-12-05）: 改訂した 1.1 の入口のうち、誘うカード（`InvitationStart.home`）と予定タブの暇からの開始は旧検証（「自分で誘う」と時間候補の区分）では証明されないため未完に戻した。カレンダー範囲・暇の詳細・友達プロフィールからの開始、送信と暇の原子的登録の既存の検証は再利用できる。新しい入口の実装と検証は ios-first-match-flow タスク 11.3・11.6・11.7 が行う。
  - _Requirements: 1.1, 1.2, 1.3, 1.4, 1.5, 1.6, 1.7, 7.2_
  - _Boundary: InvitationComposerFeature, InvitationComposerView, InvitationStart, AppFeature_
  - _Depends: 1, ios-availability_

- [ ] 3. お誘い受信・選択肢からの返事・見送り・取消を実装する
  - ホーム・予定タブ・お知らせで最新状態を取得し、候補全体・前半・後半・15分単位の時間指定から1つを選んで参加OKまたは見送りを送る。ホストは参加OKだけを確認でき、お誘い中の部分を一般の暇と区別する。
  - _Requirements: 2.1, 2.2, 2.3, 2.4, 2.5, 3.1, 3.2, 3.3, 3.4, 3.5, 3.6, 3.7, 5.1, 5.2, 5.3, 5.4, 5.5, 6.1, 6.2, 6.3, 6.4_
  - 再評価（2026-12-05）: 改訂した 6.1 のホーム表示（やることの返事が必要なお誘い、お誘い中の参加OKの人数、名前と時間・全員そろう時間・取消はお誘いの詳細、変更・撤回は予定タブの返事したお誘い）は旧検証（ホームのカードに名前と時間を出す構成）では証明されないため未完に戻した。返事の選択肢・見送り・取消・競合の既存の検証は再利用できる。新しい表示の実装と検証は ios-first-match-flow タスク 11.4・11.6・11.7 が行い、その完了を確認してから完了にする。
  - _Boundary: InvitationReplyFeature, InvitationReplyView, ReplyChoicePolicy, HomeDashboard, PlansDashboard, HostingDetailView, AppFeature_
  - _Depends: 1, 2_

- [ ] 4. 実Backend経路を検証する
  - Release CompositionがPlaceholderではなくBackendを注入すること、失敗時に入力を保持すること、2アカウントの送信・回答・取消を確認する。実STG未実施は成功と記録しない。
  - _Requirements: 1.5, 2.1, 2.3, 3.2, 3.7, 5.3, 6.2, 7.1, 7.2, 7.3, 7.4_
  - _Boundary: HostingValidation_
  - _Depends: 1, 2, 3_

- [ ] 5. お誘いのプッシュ通知を開いたときの導線と設定の説明を整える
  - お誘いの通知を開くと、最新状態を取り直してからお知らせを開き、返事が必要なお誘いを「要対応」に出す。取消・期限切れのお誘いには返事の操作を出さない。
  - 設定シートの通知の区分（notification の `NotificationSettingsSection`）の i ボタンのシートで、お誘いが届いたときに通知することと、通知に内容が出ないことを示す。
  - 完了条件: Swift Testing で通知の開封から再取得とお知らせ表示までを確認し、Simulator で通知の開封からお知らせが開くことを確かめる。実 APNs・実機での受信は未実施として区別する。
  - 完了（2026-12-06）: `AppFeature.notificationOpened` と通知設定の説明を実装し、Swift Testing（新規4件を含む）が通過した。Simulator（iPhone 17、デモ）で、ホームの「やること」、鈴の件数、お知らせの「要対応」にお誘いが出ること、設定シートの新しい説明文を確認した。通知の開封で異常終了する不具合（`SchedulingAppDelegate` の async 版 `didReceive`）を completion handler 版へ直し、`simctl push` の通知をバックグラウンドから開くとお知らせが開いて「要対応」にお誘いが出ること、終了状態から開いても異常終了しないことを確認した。デモは通知の許可を求めないため、許可は検証用の一時変更で取得した（コミットしていない）。ログイン済みの実アカウントで終了状態から開いたときの表示、実 APNs・実機での受信は未実施。
  - _Requirements: 6.5, 6.6, 6.7, 6.8_
  - 再評価（2026-12-06）: 上の完了の記録は旧構成（`SchedulingAppDelegate`・`SchedulingNotificationSettingsView`、自動提案を含む説明文）での証拠である。6.5〜6.7 の振る舞いは確認済みだが、Requirement 6.8 の説明文を改め、通知の処理を notification のモジュールへ移すため、未完了に戻した。notification の実装後に、開封からお知らせまでと i ボタンのシートを再確認する。
  - _Boundary: AppFeature, NotificationAppDelegate・NotificationSettingsSection（notification）_
  - _Depends: notification（iOS）_
  - _Depends: backend-hosting task 4_

旧タスクの予定確定・離脱は今回の実装完了条件から外す。現行Releaseで提供しているとは報告しない。
