---
type: Requirements
title: "iOS 暇時間要件"
description: "予定タブから開く時間軸と、重なる時間として友達に伝わる暇時間の登録・編集要件"
status: stable
sources:
  - id: user-ios-first-release
    resource: conversation://2026-09-20/ios-first-release
    title: iOS 初版の必要要件・画面仕様案
  - id: user-direct-selection
    resource: conversation://2026-09-24/availability-direct-selection
    title: タップと長押しドラッグによる最小操作の暇時間入力
kiro:
  depends_on:
    - .kiro/specs/ios-first-match-flow/requirements.md
    - .kiro/specs/invitation-hints/requirements.md
    - .kiro/specs/ios-availability/brief.md
    - .kiro/specs/ios-app-foundation/requirements.md
---

## 第一段階での適用（2026-12-06 改訂）

暇は予定を入れたい時間であり、登録した日時は、設定でオフにしない限り友達に見える（[invitation-hints](../invitation-hints/requirements.md) Requirement 10、2026-12-31 改訂）。カテゴリは友達に見せない。カレンダー画面とリストに自動提案と自動提案の確定予定を表示しない。既存Hostingの募集中削除guardは維持する。

第一段階の方針は [ロードマップ](../../steering/roadmap.md) の「誘いの後押し」とし、自動提案（automatic-friend-scheduling）は置換済みである。新しい受け入れ条件は [お誘いのヒント](../invitation-hints/requirements.md)、[通知](../notification/requirements.md)、[Backend ブロック・通報](../backend-safety/requirements.md) を正本とする。既存タスクのチェックは記載された既存契約の証拠であり、ヒント・通知・安全の新しい達成を示さない。


# Requirements Document

## Introduction

利用者が今後14日間をリストで確認し、必要に応じてカレンダーへ切り替えて、予定を入れたい時間を15分単位で登録・編集・区間削除する。登録した暇の日時は友達に見える。同じ時間へ重ねて登録した場合はORで暇の和集合にする。

## Boundary Context

- **In scope**: 自分の時間軸、暇枠、定型カテゴリ、暇の伝わり方の説明、日時検証、空・失敗状態。
- **Out of scope**: 友達の暇の表示（invitation-hints Requirement 10 が所有）、サーバー認可の実装、募集照合、確定予定の変更。Release Adapter は本人限定 Backend API を利用する。
- **Adjacent expectations**: Hosting は暇枠を参照するが、参加回答と確定予定を別に所有する。

## Requirements

### Requirement 1: カレンダー画面のリストとカレンダー

リストとカレンダーはホームに置かず、予定タブのあなたの暇の区分の見出しから1回の操作で開くカレンダー画面に置く（[ios-first-match-flow](../ios-first-match-flow/requirements.md) Requirement 2.3、13.3）。以下の操作仕様は置き場所によらず変えない。

**Objective:** As a 利用者, I want 今後の自分の暇と予定を時系列で見たい, so that 登録する日時を直感的に選べる

#### Acceptance Criteria

1. The iOS app shall カレンダー画面をリストで初期表示し、明示的な「リスト／カレンダー」操作で今日の0時を起点とする14日間の日・週カレンダーへ切り替えられるようにする
2. The iOS app shall Release のカレンダー画面で自分の暇枠、募集中候補、自分が参加OKした時間を表示し、参加OKした時間を暇枠から除く（[invitation-hints](../invitation-hints/requirements.md) Requirement 11.3）。友達の暇、オンライン状態、最終アクセスを表示しない。旧Hostingの確定予定fixtureはDEBUGに限定する
3. When 利用者が日表示の時間軸をタップした, the iOS app shall その位置を含む15分枠を画面内で選択し、編集シートを自動で開かない
4. If 暇枠がない, the iOS app shall 通信失敗と区別して登録を促す空状態を表示する
5. When 利用者が日表示の時間軸を長押しして上下へドラッグした, the iOS app shall 開始位置と現在位置を含む連続範囲を15分境界へ合わせて選択する
6. When 長押し成立前に利用者が縦方向へ移動した, the iOS app shall 範囲選択を開始せず時間軸のスクロールを優先する
7. While 範囲を選択または調整している, the iOS app shall 15分の区切り、選択範囲、開始・終了時刻、長さ、調整ハンドルを即時表示する
8. The iOS app shall リストを日付別かつ開始時刻順に並べ、暇と募集中のお誘いを文字で区別し、DEBUGの予定は互換性表示として分け、終了済み項目を除外する
9. When リストとカレンダーを切り替えた, the iOS app shall 選択日、未保存の時間範囲、カレンダーのスクロール位置を同じカレンダー画面のセッション内で保持する。表示形式の設定を再起動後へ永続化しない
10. The iOS app shall リストから既存の項目詳細、暇登録、お誘いの作成へ進めるようにし、暇を参加OKや最終確定へ読み替えない
11. When 時間範囲を選択する操作モードへ移った, the iOS app shall カレンダーへ切り替える。Siri と外部 focus の日時引継ぎでは既存の表示形式と入力保持の経路を維持する
12. While 保存中である, the iOS app shall 表示形式の切替を無効にする

### Requirement 2: 暇枠の入力と検証

**Objective:** As a 利用者, I want 最小操作で正確な暇時間を登録したい, so that 詳細な予定表を作らず照合へ使える

#### Acceptance Criteria

1. When 予定タブのあなたの暇の区分の追加（[ios-first-match-flow](../ios-first-match-flow/requirements.md) Requirement 13.3）、カレンダー画面から新規登録、または詳細調整を開始した, the iOS app shall 時間軸から引き継いだ表示日時を15分境界へ丸め、位置指定がない場合は現在の次の15分境界を開始とし、2時間後の終了と未選択カテゴリを初期値にする
2. The iOS app shall 開始と終了を15分単位で調整し、日付またぎを許可する
3. If 終了が開始以前、開始が過去、または14日範囲外である, the iOS app shall 保存を止めて理由を表示する
4. If 新規範囲が既存の暇と重複または接する, the iOS app shall 連続する暇時間の和集合として登録し、属性が異なる場合は統合後のカテゴリを保存前に選ばせる
5. The iOS app shall ゲーム、ご飯、通話、作業など定義済みカテゴリだけを送信し、未選択も許可する
6. When 時間軸上の有効な選択を確認した, the iOS app shall 明示的な登録操作だけで未選択カテゴリの暇枠を保存し、詳細調整を選んだ場合は選択範囲を変更せず編集シートへ引き継ぐ
7. If 選択が過去または14日範囲外である, the iOS app shall 選択を保持して理由をその場に表示し、登録操作を無効にする。既存暇との重複だけを理由に無効化しない

### Requirement 3: 暇の伝わり方と意思の分離

**Objective:** As a 利用者, I want 暇が友達にどう伝わるかを理解して登録したい, so that 暇登録と参加承認を混同しない

#### Acceptance Criteria

1. When 新規枠を作成した, the iOS app shall 登録した暇の日時が友達に見えることを示す短い一文と i ボタンを登録画面に置き、i ボタンから見える範囲を説明する（[invitation-hints](../invitation-hints/requirements.md) Requirement 6.1、10.2）
2. The iOS app shall 新規・編集画面で公開設定の選択を提供せず、保存済みの公開設定の値（旧 shareOnHosting・privateUntilAccepted）を既存APIの互換性として扱い、ヒントへの使用を区別しない（invitation-hints Requirement 6.6）
3. The iOS app shall 「あなたの暇（非公開）」「参加OKするまで非公開」など、暇が友達に一切伝わらないと読める表示を使わない（invitation-hints Requirement 6.2）
4. The iOS app shall 暇登録を参加 OK または予定確定として表示しない

### Requirement 4: 編集と関連状態

**Objective:** As a 利用者, I want 暇枠を後から直せる, so that 予定変更を正確に反映できる

#### Acceptance Criteria

1. When 既存枠を選択した, the iOS app shall 日時とカテゴリを編集して保存できる
2. When 暇枠を削除した, the iOS app shall 関連する回答や確定予定を暗黙に削除しない
3. Where 関連する回答または予定がある, the iOS app shall 暇編集とは別の変更・離脱導線を表示する
4. If 保存または削除に失敗した, the iOS app shall 成功扱いせず入力を保持して再試行を提供する
5. When 暇削除モードで時間範囲を選択した, the iOS app shall 重なる複数の暇枠から選択範囲だけを差し引き、残った左右の区間と属性を保持する
6. If 選択した削除範囲が募集中の候補時間と重なる, the iOS app shall 削除を止めて募集取消へ案内し、取消だけで暇を自動削除しない

### Requirement 5: 日時とアクセシビリティ

**Objective:** As a 利用者, I want タイムゾーンや文字サイズが変わっても誤解なく操作したい, so that 実際と異なる日時を共有しない

#### Acceptance Criteria

1. The iOS app shall 保存・比較用の絶対時刻と表示用タイムゾーンを区別し、画面に現在のタイムゾーンを表示する
2. When 端末タイムゾーンが変わった, the iOS app shall 同じ絶対時刻を新しいローカル表示へ変換する
3. The iOS app shall 15分枠を小さなマスへのタップだけに依存させず、44×44ptを一般基準とするハンドル、ボタン、VoiceOver代替操作を提供する
4. The iOS app shall タップ、長押し成立、15分境界の変更、登録成功、登録失敗を視覚表示と触覚フィードバックで区別し、色だけを状態の手掛かりにしない

### Requirement 6: Release の暇時間永続化

**Objective:** As a 利用者, I want TestFlight で登録した自分の暇が保存され再表示される, so that アプリを再起動しても入力を失わない

#### Acceptance Criteria

1. The iOS app shall Releaseで認証済み本人の暇登録・参照・削除をBackend APIへ送り、固定のPrototypeエラーを返す Adapter を使用しない
2. When 登録APIが成功した, the iOS app shall サーバーが返した枠を表示し、再起動後も本人の枠を取得する
3. If APIが失敗した, the iOS app shall 成功状態へ遷移せず、入力を保持して再試行可能にし、通信・認証・競合の失敗を区別する
4. The iOS app shall access token、個人の暇日時、エラー応答本文を計測ログへ記録しない
5. The iOS app shall Release のOR登録・区間削除を本人限定 Backend API へ送り、操作結果の暇一覧を反映する

### Requirement 7: 暇と募集の画面上の区別

**Objective:** As a 利用者, I want 自分の予定候補と募集中の候補を区別したい, so that 既に誘った時間を誤って編集しない

#### Acceptance Criteria

1. The iOS app shall 一般の暇と、自分がホストとして招待中の範囲だけを「募集中」として文字と視覚表現で区別する。画面上の名称は「お誘い中」とする（ios-first-match-flow Requirement 9.1）
2. The iOS app shall 一つの暇枠の一部だけを誘った場合、その部分だけを募集中として表示する
3. The iOS app shall 暇の登録を招待への参加OKや予定確定として扱わない
