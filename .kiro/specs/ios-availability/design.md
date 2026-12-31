---
type: Design
title: "iOS 暇時間設計"
description: "時間区間ポリシーと、予定タブから開くカレンダー画面・編集画面の責務設計"
status: stable
sources:
  - id: ios-availability-research
    resource: ./research.md
    title: iOS 暇時間調査
kiro:
  depends_on:
    - .kiro/specs/invitation-hints/design.md
    - .kiro/specs/notification/design.md
    - .kiro/specs/backend-safety/design.md
    - .kiro/specs/ios-availability/requirements.md
    - .kiro/specs/ios-app-foundation/design.md
---

## 第一段階での適用（2026-12-06 改訂）

新規・編集で公開設定を選ばせず、保存値は既存APIの互換性として送る。暇の伝わり方は短い一文と i ボタン（invitation-hints の `AvailabilityMeaning`）で示し、「非公開」の表示を使わない。カレンダーとリストに自動提案と確定予定を出さない。

第一段階の方針は [ロードマップ](../../steering/roadmap.md) の「誘いの後押し」とし、自動提案（automatic-friend-scheduling）は置換済みである。新しい設計と実装計画は [お誘いのヒント](../invitation-hints/design.md)、[通知](../notification/design.md)、[Backend ブロック・通報](../backend-safety/design.md) を正本とする。既存タスクのチェックは記載された既存契約の証拠であり、ヒント・通知・安全の新しい達成を示さない。

# Design Document

## Overview

Availability を独立機能として、Domain の `AvailabilitySlot` と `AvailabilityPolicy`、Presentation の HomeTimeline / AvailabilityEditor、DEBUG 用 Prototype、Release 用 Backend Adapter を使う。Application の独立 Repository / UseCase は後続タスクで分離する。時間は `Date` の半開区間 `[start, end)` として扱う。

## Boundary Commitments

### This Spec Owns

- 自分の暇枠、公開ポリシー、入力検証、予定タブから開くカレンダー画面のリスト・時間軸と編集シート。Release は本人暇とお誘い中の候補を投影し、旧Hostingの確定fixtureはDEBUGに限定する。

### Out of Boundary

- 他人への開示可否の最終判定、参加回答、確定予定のライフサイクル。

### Allowed Dependencies

- ios-app-foundation の Navigation / common UI、Foundation Calendar / TimeZone。

### Revalidation Triggers

- API の日時表現、対象期間、入力粒度、公開ポリシー、Hosting 参照契約の変更。

## Architecture

```mermaid
graph LR
    HomeTimelineView --> HomeTimelineFeature
    EditorView --> AvailabilityEditorFeature
    Features --> AvailabilityUseCase
    AvailabilityUseCase --> AvailabilityRepository
    PrototypeAdapter --> AvailabilityRepository
    BackendAvailabilityAdapter --> AvailabilityRepository
    AvailabilityPolicy --> AvailabilityUseCase
```

`AvailabilityPolicy` は15分境界と範囲を検証し、重なる・接する暇をOR統合候補として計算する。Reducer は入力中の表示状態と属性の統合確認を所有する。

保存は App の `HimatchClient` を Reducer の Effect から呼ぶ。明示的に開始した DEBUG デモは Prototype、通常 Debug と Release は `BackendAvailabilityAdapter` が本人限定の GET、区間OR、区間減算を使う。認証SDKから現在のsessionを取得し、利用者JWTでBackendへ送る。成功後は一覧 GET で本人枠を再取得し、古い読み込み応答が保存後の枠を上書きしないよう利用者IDと更新番号で制御する。失敗は空一覧へ変換せず、入力を保持する。サーバー認可は backend-availability が所有する。

### Domain ポリシー

`AvailabilityPolicy` は次の純粋関数を持ち、Presentation の初期値と入力補正はすべてこれを通す。

- `quarterHour`（15分）、`window`（14日）、`defaultDuration`（2時間）。
- `isQuarterHourAligned`：分が15の倍数で、秒とナノ秒が0。`validate` の `notQuarterHour` 判定に使う。
- `floorToQuarterHour`、`nextQuarterHour(after:)`（現在位置からの開始）、`latestEnd(now:)`（`now + 14日` を15分境界へ切り下げた登録可能な最終終了）。
- `draftInterval(anchor:now:)`：時間軸の位置を切り下げて開始とし、次の15分境界より前なら引き上げる。終了は `min(開始 + 2時間, latestEnd)`。15分も取れなければ nil。

### 予定タブから開くカレンダー画面（HomeTimelineFeature）

- ホームには時間軸と暇の一覧を置かない。今後の本人の暇は予定タブのあなたの暇の区分（見出しに i ボタン）に並べ、区分の見出しの「カレンダー」から予定タブの NavigationStack で `AvailabilityCalendarView` を開く。型名の `Home` は旧配置の名残で、契約は変えない。`HomeTimelineFeature.State.presentation`（`.list` / `.calendar`、初期値 `.list`）はこの二次画面内の明示的な切替で変更し、日・週表示モードと独立させ、保存中は切替を無効にする。
- リストは表示範囲内の終了前項目を日付別・開始時刻順にまとめ、各行に種別ラベルと時刻を表示する。日付またぎは対象日ごとに投影し、タップは既存の項目詳細へ渡す。Releaseは本人暇とお誘い中を表示し、既存の手動募集中とDEBUG fixtureを互換性として区別する。
- 切替は選択日、未保存範囲、操作モードをリセットしない。両表示のコンテナを ZStack 内に保持し、非表示側はタッチとアクセシビリティの対象から除外する。カレンダーのスクロール位置は同じ View セッションで保持し、表示形式の永続設定は追加しない。
- 選択範囲の確認バーはカレンダー表示中だけ表示する。リストとカレンダーからは登録・お誘いの既存 delegate を使う。友達プロフィールからのお誘いはこの画面を経由せず、対象の友達を選択済みにした `InvitationComposerFeature` へ直接進む。Siri と外部 focus は既存の表示形式と日時引継ぎ処理を維持する。

- 今日の0時を起点とする14日（index 0〜13）を日表示と週表示で切り替える。週表示は今日から7日と次の7日の2ページとし、範囲外の日を表示しない。
- State は表示形式、カレンダーの日・週表示モード、起点日、選択日 index、選択中の項目、15分境界へ正規化済みの選択範囲と検証・保存状態を持つ。生の指位置と長押し進行状態は View の `@GestureState` に限定する。項目データは親の snapshot から読み取り専用の `HomeScheduleItem`（本人暇、募集中候補、DEBUG fixture の予定）として受け取る。これが現行の `HomeScheduleProjection` にあたる。
- 日付変更・タイムゾーン変更・表示時に `refreshWindow` で起点日を再計算し、選択中の日付を維持する。
- 日表示は1時間を44pt以上の行とする。タップは位置を含む15分だけを画面内で選択し、シートを開かない。時間軸上の透明な `UIViewRepresentable` が `UITapGestureRecognizer` と `UILongPressGestureRecognizer`（0.3秒・許容移動10pt）を1組だけ所有する。長押し成立後に上下へドラッグすると、開始位置と現在位置を含む範囲を `TimelineSelection.normalized` で15分境界へ合わせる。長押し前に動いた場合は祖先 `UIScrollView.panGestureRecognizer` が先に成立してタップと長押しを失敗させ、通常の縦スクロールを所有する。既存ブロックと選択ハンドルは透明面より上に配置する。
- 選択中は15分補助線、半透明の範囲、開始・終了ハンドル、開始・終了時刻と長さを重ねて表示する。ハンドルのドラッグも最寄りの15分境界へ合わせ、最低15分と1日境界を越えない。選択開始と境界変更に異なる触覚フィードバックを出す。
- 親は選択のたびに日時と範囲を検証する。過去・14日範囲外は選択を消さず理由を表示して登録を無効にする。既存暇との重複・接続はOR統合候補として示し、属性が異なる場合はカテゴリを保存前に選ばせ、公開設定は選ばせず既定値（`privateUntilAccepted`）を互換性のために送る。
- 有効な選択では下部確認バーに範囲と長さを表示する。「この時間を登録」はカテゴリ nil・`privateUntilAccepted`（保存値の互換。表示しない）で保存し、「詳細を調整」は同じ範囲を編集シートへ渡す。選択だけでは保存せず、成功時だけ選択を消し、失敗時は再試行用に保持する。
- VoiceOver では行ごとの :00 を既定アクション、:15/:30/:45 をカスタムアクションとして提供し、選択範囲には開始・終了を15分ずつ調整するアクション、登録、詳細調整、取消を提供する。週表示の時刻セルは該当日の日表示へ移り15分を選択する。アクセシビリティ文字サイズでは週表示を日ごとの一覧へ切り替える。
- 予定タブのあなたの暇の区分の追加とカレンダー画面の常設「暇を登録」は delegate `startAvailability(anchor: nil)` で親へ通知し、次の15分境界から2時間の編集状態を作る。
- 既存の暇をタップすると詳細（範囲・暇の伝わり方の一文と i ボタン・招待・削除）を表示する。削除モードは時間軸の範囲選択を共用し、重なる複数枠から選択範囲だけを差し引く。削除のボタンは赤で示し、確認の後に実行する。選択範囲に登録した暇がなければ理由を示して押せなくする。新しく範囲を選んだとき、選択を取り消したとき、保存や削除を終えたときは「暇を登録」に戻し、端の調整だけは削除モードを保つ。募集中の候補と重なる削除は止めて Hosting の取消へ案内する。
- 日付をまたぐ枠は日ごとに半開区間で切り分け、重なる暇と予定は横に並べる（`TimelineLayout`）。

### 暇の編集シート（AvailabilityEditorFeature）

- 開始と終了を絶対時刻で保持し、上部の要約（開始→終了、日付、長さ、日付またぎ、表示タイムゾーン）を入力のたびに更新する。
- 開始・終了それぞれに ±15分ボタンと15分刻みの日時ピッカー（`UIDatePicker.minuteInterval = 15`）を置き、受け取った値は Reducer で15分境界へ切り下げる。開始の移動は長さを保ち、終了は `開始 + 15分` から `latestEnd` の範囲に収める。
- 長さプリセットは15分・30分・1時間・2時間・3時間・6時間。`latestEnd` を超えるものは無効にする。
- 検証結果は日時と範囲を毎回評価して表示し、無効な間は保存しない。既存暇との重複・接続は統合後の範囲と属性を示す。開始が過ぎた場合は次の15分へ合わせる操作を出す。
- 時計は `@Dependency(\.date)` から取得し、各操作と保存直前に再評価する。新規枠の id は `@Dependency(\.uuid)` で作る。
- 新規・編集で公開設定の選択UIを提供せず、旧shareOnHosting・privateUntilAcceptedの値は既存API互換性として保持し、表示しない。編集シートには「暇は、重なる時間だけ友達に伝わります」の一文と i ボタン（`AvailabilityMeaning`）を置き、暇登録が参加OKではないことは i ボタンのポップオーバーで示す（Requirement 3.1〜3.3）。
- 保存失敗時は入力を保持し、理由を表示して再試行できる。

## File Structure Plan

```text
apps/ios/Himatch/Availability/
├── Domain/AvailabilityModels.swift              # 実装済み：モデルと AvailabilityPolicy
├── Application/Port/AvailabilityRepository.swift # 未実装（タスク1）
├── Application/UseCase/ManageAvailability.swift  # 未実装（タスク1）
├── Infrastructure/Adapter/PrototypeAvailabilityAdapter.swift # 未実装（タスク2）
└── Presentation/
    ├── Reducer/HomeTimelineFeature.swift
    ├── Reducer/AvailabilityEditorFeature.swift
    ├── Component/{TimelineLayout,TimelineSelection,AvailabilityFormatting,QuarterHourDatePicker}.swift
    └── View/{HomeTimelineView,TimelineGridViews,TimelineSelectionViews,AvailabilityEditorView}.swift
apps/ios/Himatch/App/Presentation/Screens/HomeView.swift  # snapshot → HomeScheduleItem の写像（HomeView.scheduleItems）
apps/ios/Himatch/App/Presentation/Home/AvailabilityCalendarView.swift # リストと時間軸の画面（予定タブから開く）
apps/ios/Himatch/App/Presentation/Plans/{PlansDashboard,PlansView}.swift  # あなたの暇の区分とカレンダー画面への遷移
apps/ios/HimatchTests/Availability/
apps/ios/HimatchTests/Domain/AvailabilityPolicyTests.swift
```

`TimelineLayout.swift` は `HomeScheduleItem`（HomeScheduleProjection の現行形）を定義する。共通の色・余白・ボタン部品は `App/Presentation/DesignSystem/` を使う。

## Data Model and Contracts

- 現行の `AvailabilitySlot`: id、start、end、optional category、visibility。端末間の内容編集を導入する際に version を追加する。
- `AvailabilityVisibility`: `privateUntilAccepted` / `shareOnHosting`。
- 現行Backend契約: 本人の list、UUID指定の create と同内容の再送、delete。異なる内容で同じUUIDを再利用すると競合。将来の Repository 契約では create(command,idempotencyKey)、update(id,version,command)、delete(id,version) を提供する。
- `AvailabilityError`: invalidInterval、past、outsideWindow、hostingConflict、transport。
- `HomeScheduleProjection` は Availability と Hosting の表示用項目を Integration から受け取る読み取り契約で、確定予定の変更を提供しない。

OR統合は重なるか端点が接する区間を連鎖的にまとめ、減算は選択範囲との半開区間差を残す。募集中の範囲は Hosting の候補区間を時間軸へ重ねて投影し、暇枠全体へ状態を広げない。

## Requirements Traceability

| Requirement | Components | Validation |
|---|---|---|
| 1.1-1.12 | HomeTimelineFeature, TimelineLayout, TimelineSelection, AvailabilityCalendarView, PlansView | reducer / selection / layout tests, list/calendar retention inspection |
| 2.1-2.7 | AvailabilityPolicy, AvailabilityEditorFeature, PlansView, AppFeature | policy / TestStore |
| 3.1-3.4 | Visibility, AvailabilityEditorFeature | state / copy tests |
| 4.1-4.4 | ManageAvailability, AvailabilityEditorFeature | repository conflict tests, save failure TestStore |
| 5.1-5.4 | AvailabilityFormatting, day/week controls, selection overlay | timezone / accessibility / feedback inspection |

## Error and Testing Strategy

- 入力エラーは項目近傍、競合は最新取得後の再確認、通信失敗は入力保持。
- Domain: 15分境界（秒を含む）、最短15分、日付またぎ、14日境界、半開区間のORと差、属性、タイムゾーン変更。
- Application: Repository 成功・競合・再送。
- Presentation: タップで15分、上下ドラッグの正規化、日境界、ハンドル調整、長押し閾値、保存直前の再検証、直接登録、詳細への同一範囲引継ぎ、失敗時の選択保持、日／週の移動範囲、公開説明、削除と Hosting 導線。
- Integration: 予定タブからカレンダー画面を開いてOR登録、区間削除、お誘い作成への範囲引継ぎ、保存後の該当日とお誘い中部分を表示する（AppFeature TestStore）。友達プロフィールは友達選択済みの composer へ直接進む。実ドラッグ、スクロール競合、VoiceOver は Simulator 手動確認の対象とする。

## 配置と表示名
リストとカレンダー（`HomeTimelineView` と選択バー）は `AvailabilityCalendarView` に置き、予定タブのあなたの暇の区分の見出しから開く。カレンダーで範囲を選んで誘うと、予定タブのまま作成シートが開く。常設の新規登録は予定タブのあなたの暇の区分の追加とカレンダー画面に置き、ホームには暇の登録の行や主操作を置かない。暇の行の「この時間で誘う」は予定タブに置き、ホームには置かない。`HomeTimelineFeature` の操作仕様と表示形式の保持は変えない。表示名「募集中」は「お誘い中」とする。区分と遷移の詳細は [ios-first-match-flow の設計](../ios-first-match-flow/design.md)「PlansDashboard」「タブと設定（AppFeature・MainTabView）」に従う。
