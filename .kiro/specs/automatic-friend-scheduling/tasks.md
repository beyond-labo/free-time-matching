---
type: Implementation Plan
title: "自動提案・予定成立の実装計画"
description: "DB、Backend、iOS、通知を契約で分けて統合検証する"
status: deprecated
sources:
  - id: user-stage-one
    resource: conversation://2026-10-29/automatic-friend-scheduling
    title: 第一段階方針と具体条件の回答
kiro:
  depends_on:
    - .kiro/specs/automatic-friend-scheduling/requirements.md
    - .kiro/specs/automatic-friend-scheduling/design.md
---

# Implementation Plan

> この仕様は 2026-12-06 のユーザーの決定で置き換えられた（deprecated）。お誘いのヒントは [invitation-hints](../invitation-hints/requirements.md)、通知は [notification](../notification/requirements.md)、ブロック・通報は [backend-safety](../backend-safety/requirements.md) を現行の正本とする。自動提案のデータと実装は invitation-hints の移行で削除する。以下は置換前の記録として残す。

- [x] 1. 永続化とサーバー業務契約を追加する
  - private table、RPC、相互許可、最早15分〜24h区間、頻度、匿名/OK共有投影、原子的な確定、取消、feedbackを追加する。
  - 既存暇・友達・退会とのwrapper/trigger、ブロック・通報・通知/配送leaseを接続する。
  - 実DBで他者参照、片側許可・片側OK、双方OK、期限、上限、再送、安全変更と旧API互換性を検証する。
  - _Requirements: 1.1–1.6, 2.1–2.5, 3.1–3.5, 4.1–4.6, 5.1–5.6, 6.1, 7.1–7.3, 8.2, 8.5–8.6_
  - _Boundary: Supabase migration/RPC/tests_
- [x] 2. (P) 認証済みBackend APIと自動実行を追加する
  - 型付きPort/Adapter/Route、入力検証、公開DTO、安定エラー、本人JWTを接続する。
  - Cronを設定し非起動時の生成と通知dispatchを実行する。個人情報をログへ出さない。
  - Route/Adapter/型検査/buildでHTTPとRPC契約を検証する。
  - _Requirements: 1.1–1.6, 2.5, 3.1–3.5, 4.1–4.6, 5.1–5.6, 6.1–6.3, 7.1–7.3, 8.2, 8.5–8.6_
  - _Boundary: apps/backend/AutomaticScheduling, Composition, EntryPoint, wrangler_
- [x] 3. (P) iOSの主要体験と安全・通知の入口を接続する
  - 独立Featureのモデル/Port/UseCase/Adapter/Reducer/Viewを追加し、Home/Inbox/友達/設定へ統合する。
  - 初期off・友達別許可、任意のOK共有、1回回答、実確定予定/取消/feedback、非公開登録と安全APIを接続する。
  - APNs許可/登録/無効化、失敗時再試行、session/revision、Swift Testingを検証する。
  - _Requirements: 1.1–1.6, 2.1, 3.1–3.5, 4.1–4.6, 5.1–5.6, 6.1–6.3, 6.5, 8.1–8.6_
  - 再評価（2026-12-05）: 6.4 の改訂（提案と確定予定はお知らせ、ホームは件数だけ、全体許可は設定シート、友達別許可は選択画面、友達プロフィールは表示と入口）は旧検証（ホームの区分、設定タブ、友達ごとのスイッチ）では証明されないため、タスク6へ分けた。このタスクのその他の受け入れ条件の検証は配置に依存しないため完了を維持する。
  - _Boundary: apps/ios_
- [x] 4. (P) 永続配送キューからAPNsへ通知する
  - leaseした配送をES256認証で送り、成功・無効token・一時失敗を分ける。未設定で成功扱いにしない。
  - 通知本文とログに相手名・暇を含めず、二重実行や障害でも業務状態を失わない。
  - Fake HTTPと配送RPCで署名・宛先・再送・無効tokenを検証する。
  - _Requirements: 6.1–6.3, 8.6_
  - _Boundary: apps/backend/Notification_
- [x] 5. 統合、独立レビュー、仕様同期とローカル受け入れを完了する
  - DB/Backend/iOSの契約を照合し、独立レビューの重要指摘を修正する。
  - 構造検査、Backend test/typecheck/build、DB test、iOS Simulator test/buildを実施し、旧Home/Siri/手動契約の回帰を確認する。
  - 関連仕様と実装証拠を同期する。実APNs/実機/STG/配布と小規模ユーザー検証は未実施として引き継ぐ。
  - _Requirements: 1.1–1.6, 2.1–2.5, 3.1–3.5, 4.1–4.6, 5.1–5.6, 6.1–6.3, 6.5, 7.1–7.3, 8.1–8.6_
  - _Boundary: integration/spec sync/evidence_
  - _Depends: 1, 2, 3, 4_
- [x] 6. ホームの見直しに合わせて iOS の提案・確定予定・許可の入口を配置する（2026-12-05）
  - 自分が未回答・回答済みの提案と確定予定をお知らせに既存の `SchedulingProposalCard` で出し、ホームと予定タブには行を出さず、ホームのお知らせ件数に未回答の提案を数える。全体許可を設定シートの自動提案の区分、友達別許可を設定シートと友達プロフィールから開く提案してよい友達の選択画面（選んでまとめて保存）から操作でき、友達プロフィールに選択の有無を表示する。友達ごとのスイッチ（`SchedulingPermissionView`）と設定タブの `SchedulingSettingsView` を置き換える。
  - このFeatureの状態・Action・Backend契約は変えない。実装と検証は ios-first-match-flow タスク 11.4・11.5・11.8・11.10 が行い、その完了を確認してこのタスクを完了にする。
  - 完了条件：件数・遷移・選択画面の保存（全員成功、一部失敗と同じ操作IDでの再試行、変更なし、全体オフ）の Swift Testing、デモでの選択画面の保存から提案の到着・お知らせでの確定までの Simulator 確認、既存の自動提案テストの回帰なし。
  - 完了の根拠（2026-12-05）：ios-first-match-flow タスク 11 の実装（PR #21、main 8894069）。Swift Testing 263件（選択画面13件と選択画面経由のデモ統合テストを含む）が成功。iPhone 17 Simulator のデモで、設定シートから選択画面を開いて「オンにする」と1人の保存（3人中1人）、提案の到着でお知らせ件数が増えてホームと予定タブに行が出ないこと、お知らせでの参加OK、相手の参加OK後にお知らせで「確定した予定」と取消を確認した。
  - _Requirements: 6.4_
  - _Boundary: apps/ios/App/Presentation_
  - _Depends: 3, 5_
