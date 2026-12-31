---
type: Research
title: "iOS 募集・招待調査"
description: "時間照合、プライバシー projection、状態競合の設計判断"
status: stable
sources:
  - id: user-ios-first-release
    resource: conversation://2026-09-20/ios-first-release
    title: iOS 初版の必要要件・画面仕様案
kiro:
  depends_on:
    - docs/architecture/api-contracts.md
    - .kiro/specs/ios-availability/design.md
    - .kiro/specs/ios-friendship/design.md
---

# 調査と設計判断

## Summary

- 暇枠、参加回答、確定予定は異なる意思表示・整合性境界である。
- ホスト向け response 自体から配信人数・辞退者・登録有無を除く必要がある。
- iOS は operationID / expectedVersion を扱えるが、冪等性・認可の保証は Backend が所有する。

## Design Decisions

### Decision: 作成と返事を入力専用の子 Reducer に分ける

- **Selected Approach**: `InvitationComposerFeature` と `InvitationReplyFeature` が入力・検証・送信中表示を所有し、Root の `AppFeature` が API、operationID、expectedVersion、owner 照合を所有する。
- **Rationale**: 作成者と受信者の入力を混ぜず、通信とアカウント境界を Root に一元化して遷移ずれを避ける。

### Decision: Host detail は参加 OK の投影だけを受け取る

- **Alternatives Considered**: 全 invitee 状態、UI だけで非表示。
- **Rationale**: API に不要情報を含めず、推測と実装事故を減らす。

### Decision: Prototype と本番保証を分離する

- **Rationale**: 単一端末 fixture はサーバーのアクセス制御、並行性、Push を検証できない。

## Risks & Mitigations

- 複数機能の fixture 不整合 — Composition が単一 actor store を各 Prototype Adapter へ注入する。
- 交差計算とサーバー候補のずれ — Domain tests を共有契約へ反映し、最終確定は server preflight を正本にする。
- 辞退通知から漏えい — 初回見送りを host projection へ含めない。

## Change Log

- 2026-12-31: TestFlight 版へのフィードバックにより、お誘いの内容を自由に書けるようにした（1.2、3.1）。作成画面の構成は [ios-first-match-flow](../ios-first-match-flow/research.md) に記録した。
- 2026-12-06: 設計とタスクの自動提案の記述を、[invitation-hints](../invitation-hints/design.md)・[notification](../notification/design.md)・[backend-safety](../backend-safety/design.md) の設計へ同期した。冒頭の第一段階での適用を改め、本文の自動提案の前提を外した。通知の開封と設定の区分を notification のモジュールへ移した。タスク5は旧構成の説明文（自動提案を含む）での完了だったため、Requirement 6.8 を証明しないとして未完了に戻した。6.5〜6.7 の確認済みの記録は残す。
- 2026-12-06: ユーザーの決定（自動提案をお誘いのヒントに置き換え、通知とブロック・通報を独立させる。[roadmap](../../steering/roadmap.md)）に合わせて要件を同期した。根拠と新しい正本は [invitation-hints](../invitation-hints/requirements.md)、[notification](../notification/requirements.md)、[backend-safety](../backend-safety/requirements.md)。ユーザーが同期の内容を承認した。設計とタスクの自動提案の記述は未同期で、次の設計工程で扱う。

- 2026-12-06: Simulator（iPhone 17、デモの友達がいる状態、通知許可は検証用の一時変更で取得）で `simctl push` のお誘いの通知を開いたところ、アプリが異常終了した。原因は `SchedulingAppDelegate` の async 版 `userNotificationCenter(_:didReceive:)` で、UIKit の完了処理がメインスレッド外で再開され assertion で落ちていた（自動提案の通知の開封も同じ経路）。completion handler 版に替え、メインスレッドで開封を知らせてから完了を返すよう直した。修正後、バックグラウンドからの開封でお知らせが開き「要対応」にお誘いが出ること、終了状態からの開封で異常終了しないことを確認し、タスク5を完了にした。ログイン済みの実アカウントで終了状態から開いたときの表示、実 APNs・実機・STG での受信は未実施。
- 2026-12-06: タスク5を実装した。通知の開封を `AppFeature.notificationOpened` にまとめ（暇・お誘い・自動提案を取り直してからお知らせを開く）、通知設定の説明に自動提案とお誘いの両方を示した。Swift Testing 267件（新規4件：新しいお誘いの表示、取消済みに返事を出さない、ログイン前は開かない、説明文）が通過した。Backend は backend-hosting タスク4。実 APNs・実機・STG での受信は未実施。
- 2026-12-06: 要件 6.5–6.8 をユーザーが承認した。設計に、通知を開いたときの再取得とお知らせ表示、通知設定の説明を追記し、タスク5を追加した。設計・タスクは承認待ち。
- 2026-12-06: お誘いの宛先になった人への通知を調べた。アプリ内（ホームの「やること」、お知らせの件数、お知らせの「要対応」）は Requirement 6.1 を満たしていたが、プッシュは自動提案だけで、手動のお誘いは対象外だった。ユーザーの指示（2026-12-06「はい、お願いします。iOSのみのスコープで良い」）を受け、お誘いが届いたことの iOS へのプッシュを Requirement 6.5–6.8 として範囲に入れた。返事・取消・期限切れのプッシュ、アイコンのバッジ、Android は対象外のまま。要件の意味が変わったため要件以降の承認を外し、設計・タスクの同期を待つ。影響先は [backend-hosting](../backend-hosting/requirements.md) Requirement 7 と自動提案の通知基盤。
- 2026-12-05: ユーザーが旧ベースのホームの見直しを採用した決定（[ios-first-match-flow](../ios-first-match-flow/requirements.md) Requirement 2.2・2.5・2.9・7.1・7.8・13）に合わせ、同仕様タスク 11.1 として Requirement 6.1 のホーム表示を、返事が必要なお誘いは「やること」、自分のお誘いは参加OKの人数とともにお誘い中、参加者の名前と時間・全員そろう時間・取消はお誘いの詳細、返事の変更・撤回は予定タブの返事したお誘い、に改めた。同じ根拠で、廃止された「自分で誘う」と時間候補の区分を指す Introduction・1.1 の入口を誘うカードと予定タブの暇に、2.2 の送信結果の説明をお誘い中と詳細に直した。同日先に行った、ホームの見直しを自動提案が主軸の構成へ統合する案での同期は、この決定で置き換わった。手動のお誘いの表示はその案と同じ置き場所のため本文の意味は変えず、区分名を「返事したお誘い」に揃え、設計の返事の入口にお知らせを加えた。要件・設計・タスクの承認は変更前から未承認のまま。設計は「画面の責務」の節、brief は同じ構成で同期済み。タスク2・3は新しい入口と表示を旧検証が証明しないため未完のままとし、ios-first-match-flow タスク 11.3・11.4・11.6・11.7 の完了後に再評価する。再承認はユーザーの判断を待つ。
- 2026-11-08: `ios-first-match-flow` 統合の意味照合で、Introduction・Requirement 1.1/1.7・設計本文に旧「ホームと同じ時間軸」と未実装の `HostingCreationFeature` / `HostingDetailFeature` が現行指示として残っていたため、二次カレンダーからの範囲引継ぎ、友達プロフィールから composer への直接遷移、`InvitationComposerFeature` / `InvitationReplyFeature`、Root の owner 照合に置換した。
- 2026-11-08: [ios-first-match-flow](../ios-first-match-flow/requirements.md) の要件改訂（自動提案を主軸、手動のお誘いを副経路）に伴い、作成の開始経路・会い方の初期値・送信結果の文言・返事の選択肢・画面上の名称の受け入れ条件と設計の補足を更新した。要件の意味が変わったため要件以降の承認を外し、再承認を待つ。
- 2026-11-08: 独立レビューで、実Backendで参加OK後の時間変更・取消（Requirement 3.4）が `hosting_conflict`（HTTP 409）になる不具合を確認した。原因は `hosting_respond_before_scheduling` が参加OK済みの招待の変更を版に関係なく拒否していたこと。版一致時は受け付ける migration `202611080001_hosting_response_change.sql` で修正し、pgTAP で変更・取消・再参加と版不一致の拒否を確認した。既存要件を満たすためのバグ修正で、要件は変えていない。
- 2026-09-27: 実 Backend の募集・招待・部分回答・取消を追加した事実へ Brief を同期した。回答期限は候補開始時刻 `start` から導出し、専用 DTO フィールドを持たない契約として設計と要件を揃えた。STG 2アカウント検証は未実施。
- 2026-09-27: 共通時間軸からの作成、友達プロフィール選択、15分単位の明示回答、募集中表示と取消導線、失敗時の入力保持を実装。Debug Swift Testing 121件と Release Simulator build が通過した。STG 実送受信は未実施。
- 2026-09-26: ユーザーが時間軸と同じUIによる招待、選んだ友達全員への実送信、一部時間の回答、予定確定の後続移管を確定した。旧 Prototype 専用作成・暇重複による配信選別・必要時間指定・この工程での予定確定は現行契約から外す。根拠は会話の計画承認と backend-hosting 要件。
- 2026-09-20: ユーザー提示の募集、回答、確定、漏えい防止、受信箱要件を新規仕様へ反映。

- 2026-10-04: Siri統合に伴いHostingDraftの明示availabilityMetadataを現行設計へ反映した。category=nilを開催カテゴリへfallbackさせず、本人暇未選択と募集カテゴリを分離する。AppRuntimeの本人束縛Siri Clientはmutation後の暇GETを省略し、通常RootのGETを維持する。根拠はHimatchClient/BackendHostingAdapter/AppRuntimeとAdapter回帰テスト。業務要件と既存完了タスク1–3は維持し、実STG検証のタスク4は未完を維持する。今回のシステム操作検証はios-siri-actionsタスクへ集約した。

## 再承認（2026-12-05）

ユーザーの指示（2026-12-05「未解決事項も解消してください」）を受け、同日のホームの見直しへの同期内容を要件・設計・タスクの本文、main（8894069）の実装、検証結果と照合した。古い置き場所（ホームの提案行、設定タブ、友達ごとのスイッチ）の記述が残っていないことを確認し、要件・設計・タスクを承認した。未完了のタスクは未完了のまま残し、承認は実装完了や実機・STG での確認を示さない。
