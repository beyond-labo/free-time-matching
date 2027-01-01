---
type: Implementation Plan
title: "お誘いのヒントの実装計画"
description: "ヒントの計算と表示、意味づけの確認、評価、自動提案の削除"
status: draft
sources:
  - id: design
    resource: ./design.md
    title: お誘いのヒントの設計
kiro:
  depends_on:
    - .kiro/specs/invitation-hints/requirements.md
    - .kiro/specs/invitation-hints/design.md
    - .kiro/specs/notification/tasks.md
    - .kiro/specs/backend-safety/tasks.md
    - .kiro/specs/backend-hosting/tasks.md
    - .kiro/specs/ios-safety-settings/tasks.md
    - .kiro/specs/ios-first-match-flow/tasks.md
---

# Implementation Plan

- [x] 1. ヒントの DB を作る
- [x] 1.1 意味づけの確認を記録する
  - migration `202612070004_invitation_hints.sql` で `user_profiles.availability_meaning_acknowledged_at` を加え（既存の行は null、その後に既定値を `now()`）、`public.availability_meaning_acknowledge()` を作る。
  - 完了条件: pgTAP で、既存の行が未確認、新しいプロフィールが確認済み、確認の冪等性、本人以外の行を変えないことが通る。
  - _Requirements: 6.3, 6.4_
- [x] 1.2 重なる時間を計算して返す
  - `public.invitation_hints()` を作る。対象（承認済み、有効、確認済み、ブロックなし）、14日・15分・1時間・24時間・友達1人1件、募集中のお誘いと重なる候補を飛ばす規則、応答の項目を設計どおりにする。
  - 完了条件: pgTAP で、対象外の各条件、計算の各規則、応答に暇の一覧・カテゴリ・重ならない区間がないこと、本人の未確認で空と `acknowledged: false`、暇・お誘い・友達が変わらないことが通る。`explain` で索引の要否を確かめ、結果を research.md に記録する。
  - _Requirements: 1.1, 1.2, 1.3, 1.4, 2.1, 2.2, 2.3, 2.4, 2.5, 2.6, 3.1, 3.2, 3.3, 3.5, 6.5, 6.6_
  - _Depends: 1.1, backend-safety 1.1_
- [x] 1.3 評価の集計を作る
  - `private.invitation_hint_daily` と、ヒント由来・通常のお誘い数と参加OK数を母数つきで出す `private.invitation_hint_metrics` ビュー（service role だけ）を作り、ヒントの取得で日ごとに加算する。
  - 完了条件: pgTAP で、加算、ビューの数、個人の値（利用者・区間・相手・内容）がないこと、クライアントから読めないことが通る。
  - _Requirements: 8.1, 8.2_
  - _Depends: 1.2, backend-hosting 5_

- [x] 2. ヒントの API を作る
  - `src/router.rs` から `src/hints.rs` を呼び、`GET /v1/invitation-hints` と `POST /v1/invitation-hints/acknowledgement` を提供する。
  - 完了条件: Rust と Worker のテストで、応答の形、`no-store`、認証と退会中の扱い、ログに区間と友達の識別子が出ないことが通る。
  - _Requirements: 3.1, 3.4, 6.3_
  - _Depends: 1.2_

- [x] 3. iOS でヒントを表示し、お誘いにつなげる
- [x] 3.1 ヒントの取得と方針を作る (P)
  - `InvitationHints` の Domain・Policy・Port・Backend Adapter と、`TimeCandidate.Kind.hint(friendID:)`、ヒントを候補の先頭に置く `TimeCandidatePolicy` の引数を作る。
  - 完了条件: Swift Testing で、3件・2件の上限、開始の順、終わったヒントと承認済みでない相手の除外、ヒントが先頭で既存の候補が残ること、Adapter の要求と応答が通る。
  - _Requirements: 4.1, 4.3, 4.4_
  - _Boundary: InvitationHintPolicy, BackendInvitationHintAdapter, TimeCandidatePolicy_
  - _Depends: 2_
- [x] 3.2 i ボタンと暇の意味づけの説明を置く (P)
  - DesignSystem の `InfoButton`、`AvailabilityMeaning` を作り、登録前の説明・暇の登録画面・予定タブのあなたの暇の見出しに短い一文と i ボタンを置く。「非公開」の表示（`あなたの暇（非公開）`、`参加OKするまで非公開`、`非公開で登録`、作成画面の説明、`AvailabilityFormatting` の説明）を外す。
  - 完了条件: アプリの文字列に「非公開」の表示が残らないことを検査するテストが通り、i ボタンの44pt と VoiceOver のラベルを確かめる。Simulator で3か所を確かめる。
  - _Requirements: 6.1, 6.2_
  - _Boundary: InfoButton, AvailabilityMeaning_
- [x] 3.3 誘うカードの「合いそう」とヒントの選択を作る
  - `MatchHintSection`（i ボタンのシートを含む）、ヒントを押したときの選択、AppFeature のヒントの状態と再取得（ホーム表示・引き下げ・フォアグラウンド・暇・お誘い・友達の変更・お誘いの作成後）、取得失敗で区分を出さない処理を作る。ホームの配置は ios-first-match-flow タスク12.1・12.2 と同じ変更として行う。
  - 完了条件: Reducer テストで、ヒントを押すと友達1人と時間が選ばれること、選択の変更、再取得の契機、失敗で区分が消えること、お知らせの件数に数えないことが通る。Simulator で区分、i ボタンのシート、VoiceOver の読み上げを確かめる。
  - _Requirements: 4.1, 4.2, 4.4, 4.5, 4.6, 4.7, 4.8, 4.9, 5.4_
  - _Depends: 3.1, 3.2_
  - 進捗（2026-12-13）: 変更前の Worker でのローカル確認と STG の2アカウントでのヒント・お誘い・参加OK・通報・ブロックを確認した（[検証記録](research.md)）。Rust 版の STG でもヒント・お誘い・部分回答を確認した。ブロック後のヒント除外、VoiceOver と実機配信の確認は未完了。
- [x] 3.4 ヒントから送ったお誘いに origin を付ける
  - `HostingDraft.origin` を作り、作成画面の時間がヒントの候補のまま送られたときだけ `BackendHostingAdapter` が `origin: "hint"` を送る。
  - 完了条件: Swift Testing で、ヒントのまま送ると `hint`、時間を変えると付けないこと、作成画面が友達と時間を選択済みで開くことが通る。
  - _Requirements: 5.1, 5.2, 5.3_
  - _Depends: 3.3, backend-hosting 5_
- [x] 3.5 既存の利用者に1度だけ意味づけを確認する
  - `AvailabilityMeaningPrompt` を作り、`acknowledged == false` のときに1度だけ出して確認の API を呼ぶ。失敗は再試行できる。
  - 完了条件: Reducer テストで、未確認で1度だけ出ること、成功で閉じること、失敗で閉じずに再試行できることが通る。
  - _Requirements: 6.3_
  - _Depends: 3.3_
- [x] 3.6 デモでヒントからお誘いまでを体験できるようにする
  - `HimatchPrototypeScenario` にデモの友達の暇とヒントの応答を加え、提案の処理を消す。ホームのデモの提案の操作を外す。
  - 完了条件: Prototype シナリオのテストで、ヒント → お誘い → デモの友達の参加OK までが完了し、Release ビルドにデモが含まれないことを確かめる。
  - _Requirements: 9.1, 9.2_
  - _Depends: 3.4_

- [ ] 4. 自動提案を削除する
- [x] 4.1 自動提案の DB を削除する
  - migration `202612070005_remove_automatic_scheduling.sql` で前提を確かめ、8つのラッパーを外して元の関数名と権限を戻し、自動提案のトリガー・関数・表を消す。
  - 完了条件: pgTAP で、前提がないと止まること、適用後に `scheduling_*` の表と関数がないこと、8つの関数の権限が元どおりであることが通る。暇・お誘い・友達・ブロックの既存の pgTAP が全て通る。`automatic_scheduling.test.sql` は削除する。
  - _Requirements: 7.2, 7.3, 7.4, 7.6_
  - _Depends: notification 1.3, backend-safety 1.3_
- [x] 4.2 Worker から自動提案を削除し、旧 API に終了を返す
  - `AutomaticScheduling` モジュールと tick、`*/15` の cron を消す。旧経路 `/v1/automatic-scheduling/*` は残さず、未定義の経路と同じ 404 にする。
  - 完了条件: Worker テストで、旧経路が 404 になること、cron が配送だけになることが通る。
  - _Requirements: 7.2, 7.5_
  - _Depends: 4.1, notification 2.3_
- [x] 4.3 iOS から自動提案を削除する
  - `AutomaticScheduling` モジュール、設定シートの自動提案の区分と提案してよい友達の画面、お知らせの提案、友達プロフィールの許可の行、ホームとカレンダーの自動提案の予定、自動提案のテストを消す。
  - 完了条件: ビルドとテストが通り、アプリに自動提案の型・画面・文字列が残らないことを検索で確かめる。
  - _Requirements: 7.1_
  - _Depends: notification 3.4, ios-safety-settings 7, 3.6_

- [ ] 5. 通しで確認し、評価と文書を整える
  - ローカル DB に全 migration を順に当てて全 pgTAP、Worker のテスト、iOS のテストを流す。Simulator のデモでヒントからお誘い・参加OKまでを確かめ、「合いそう」の行と i ボタンの VoiceOver の読み上げを確かめる（タスク3.3から移した）。
  - 小規模検証で、暇が重なる時間として伝わることへの受け止めを確かめる質問と、評価のビューの読み方を `docs/` に書く。`docs/architecture/api-contracts.md` を更新する。
  - STG と実機での確認は配備の許可を得てから行い、未実施なら成功と記録しない。
  - 完了条件: 文書が更新され、検証結果が research.md に記録されている。
  - _Requirements: 8.1, 8.3_
  - 進捗（2026-12-13）: 変更前の Worker でのローカル確認と STG の2アカウントでのヒント・お誘い・参加OK・通報・ブロックを確認した（[検証記録](research.md)）。Rust 版の STG でもヒント・お誘い・部分回答を確認した。ブロック後のヒント除外、VoiceOver と実機配信の確認は未完了。
  - _Depends: 1.3, 4.2, 4.3_

- [x] 6. 友達の暇を最初から見えるようにする
- [x] 6.1 友達の暇と設定の DB・API を作る
  - `202612310005_friend_availability.sql` と `src/hints.rs` に、友達の暇の取得、見せる設定、お知らせの記録を作り、ヒントから以前の確認の条件を外す。
  - 完了条件: pgTAP と Rust のテストで、対象の条件、返す項目、確認なしで見えること、オフで見えなくなることが通る。
  - _Requirements: 1.3, 3.3, 6.4, 6.5, 6.6, 10.1, 10.4, 10.5, 10.10_
- [x] 6.2 iOS で友達の暇を表示し、その時間で誘えるようにする
  - お知らせのシート、設定のスイッチ、友達タブとプロフィールの表示、時間候補への追加、説明の文を作る。
  - 完了条件: Swift Testing が通り、Simulator のデモで表示とお誘い作成画面への引き継ぎを確かめる。
  - _Requirements: 6.1, 6.3, 10.2, 10.3, 10.4, 10.6, 10.7, 10.8, 10.9_
  - _Depends: 6.1_
- [x] 6.3 STG の2アカウントで確かめる
  - 登録済みの暇が最初から双方に見えること、一方がオフにしたとき、ブロックと解除の後の見え方を確かめる。
  - 完了（2027-01-01）: STG の2アカウントで全項目を確認した（[検証記録](research.md)）。
  - _Requirements: 10.1, 10.3, 10.4, 10.10_
  - _Depends: 6.2_

- [x] 7. 参加OKした時間を暇から外す
- [x] 7.1 友達の暇とヒントから外す
  - `202701010001_promised_time_not_free.sql` に約束の時間の計算を加え、友達の暇とヒントから引く。
  - 完了条件: pgTAP で、主催者と参加OKした人の双方、取消と返事の変更、退会手続き中、暇の行が変わらないことが通る。
  - _Requirements: 11.1, 11.2, 11.4, 11.5_
  - _Depends: 6.1_
- [x] 7.2 本人の画面の暇から外す
  - 予定タブ、カレンダー画面、時間候補の暇から約束の時間を引き、カレンダー画面に参加OKした時間を出す。説明に1行加える。
  - 完了条件: Swift Testing が通り、Simulator のデモで、参加OKの前後と取消の後の表示を確かめる。
  - _Requirements: 11.3_
  - _Depends: 6.2_
- [x] 7.3 STG の2アカウントで確かめる
  - 参加OKの後に双方の暇からその時間が外れ、取消の後に戻ることを、3人目の友達か、互いの画面で確かめる。
  - _Requirements: 11.1, 11.2_
  - _Depends: 7.2, 6.3_
