---
type: Design
title: "iOS はじめてのお誘い動線の設計"
description: "ホームと予定タブの投影、誘うカード、タブ構成、お誘い作成と返事の子機能、お誘いの詳細、参加OK検出、端末内記録、自動提案の置き場所と提案してよい友達の選択画面、アカウント境界、DEBUGデモの接続"
status: draft
sources:
  - id: requirements
    resource: ./requirements.md
    title: iOS はじめてのお誘い動線要件
  - id: research
    resource: ./research.md
    title: はじめてのお誘い動線の調査記録
  - id: ios-architecture
    resource: ../../../docs/architecture/ios-architecture.md
    title: iOS の設計方針
kiro:
  depends_on:
    - .kiro/specs/ios-first-match-flow/requirements.md
    - .kiro/specs/ios-hosting/requirements.md
    - .kiro/specs/ios-availability/requirements.md
    - .kiro/specs/ios-app-integration/requirements.md
    - .kiro/specs/automatic-friend-scheduling/requirements.md
    - .kiro/specs/automatic-friend-scheduling/design.md
    - docs/architecture/ios-architecture.md
    - apps/ios/Himatch/App/Presentation/AppFeature.swift
    - apps/ios/Himatch/App/Presentation/Screens/HomeView.swift
    - apps/ios/Himatch/App/Presentation/AppView.swift
    - apps/ios/Himatch/App/Presentation/Home/HomeDashboard.swift
    - apps/ios/Himatch/Hosting/Presentation/Reducer/InvitationComposerFeature.swift
    - docs/prototypes/home-redesign.html
    - apps/ios/Himatch/App/Composition/AppCompositionRoot.swift
    - apps/ios/Himatch/App/Infrastructure/Prototype/HimatchPrototypeScenario.swift
    - apps/ios/Himatch/Hosting/Domain/HostingModels.swift
    - apps/ios/Himatch/AutomaticScheduling/Presentation/Reducer/AutomaticSchedulingFeature.swift
    - apps/ios/Himatch/AutomaticScheduling/Presentation/View/AutomaticSchedulingView.swift
    - apps/ios/Himatch/AutomaticScheduling/Presentation/Dependency/AutomaticSchedulingEffects.swift
---

# Design Document

## Overview
**Purpose**: 初回利用者が起動から最初の参加OKまでを画面の案内だけで進められるよう、ホームの構成、お誘いの開始経路、作成入力、返事の操作、参加OKの受け取り表示を作り直す。2026-11-23 の見直しで、ホームを「やること」と誘うカード（だれと → いつ）に絞り、暇・お誘い・予定の一覧を予定タブへ移す。
**Users**: ホストとして友達を誘う利用者、招待されて返事をする利用者、DEBUG デモで動線を確認する開発者・評価者。
2026-12-05 に、自動提案を主軸にした main（PR #20）の上へこの見直しを載せる。自動提案は機能として残すが、ホームと予定タブには出さず、提案と回答はお知らせ、全体設定は設定シートに置く。友達ごとのスイッチで許可する UI をやめ、提案してよい友達をまとめて選んで保存する選択画面にする。
**Impact**: タブをホーム・予定・友達に変え、設定をホーム上部の自分のアイコンから開くシートにする。`HomeDashboard` の区分を「やること」・決まった予定・誘うカード（友達0人では友達をつなげる案内）・お誘い中に置き換え、予定タブの投影 `PlansDashboard` を追加する。main の3段階の案内（`FirstMatchProgress.evaluate`・`FirstMatchStep`）と、固定の主操作、ホームの時間候補区分・暇の区分を削除する。お誘い作成画面の順番を「だれと → いつ」にし、誘うカードから開いたときは要約表示にする。自分のお誘いの詳細を独立した画面にする。main のホームにある提案・決まった予定・自動提案オフの区分をなくし、設定シートと友達プロフィールの友達別スイッチ（`SchedulingPermissionView`）を選択画面 `ProposalPermissionPickerFeature` に置き換える。Backend API、`HimatchClient` と `AutomaticSchedulingEffects` の業務契約、Backend の保存形式は変えない。

### Goals
- 要件 1〜14 を、既存の Automatic Friend Scheduling・Hosting・Availability・Friendship の UseCase と Backend 契約のまま満たす。
- 純粋な判定（時間候補、返事の選択肢、全員そろう時間、ホームと予定タブの区分、誘うカードの不足項目）を Domain / 投影関数に置き、Swift Testing で単体検証できるようにする。
- `AppFeature` の肥大化を止める。お誘い作成と返事は子機能のまま、誘うカードの選択は小さな値型と少数の Action に限る。

### Non-Goals
- 友達の暇の公開・照合、予定確定（plan-confirmation が所有）、Push、Backend の新 API、サーバー側の既読管理。
- 自動提案の対象判定・共通時間検出と、提案カード（`SchedulingProposalCard`）の回答・取消・通報・ブロックの振る舞い。友達別の許可を一括で保存する Backend API は作らず、既存の `permission` 命令を友達ごとに送る。
- 時間軸（`HomeTimelineView` と配下）の操作仕様の変更。置き場所だけを予定タブへ変える。
- 設定画面の項目と挙動（ios-safety-settings が所有）。開き方だけを変える。
- Siri・ショートカットの Intent 名と語句。
- Android。

## Boundary Commitments

### This Spec Owns
- タブの構成（ホーム・予定・友達）と、設定をホームの自分のアイコンから開く経路（13.1）。
- ホーム投影 `HomeDashboard`：区分の有無と順序、「やること」の行、お知らせ件数（2.1、2.2、2.5、2.6、2.9、3.1、3.3）。
- 予定タブの投影 `PlansDashboard`：区分の有無と順序（13.2〜13.4）。
- 誘うカードの選択状態 `HomeInviteSelection` と不足項目（4.1、4.2、4.5〜4.7）。
- 友達がいないときの案内とコード共有済みの記録（3.1〜3.5）。
- 時間候補の生成規則 `TimeCandidatePolicy`（4.2〜4.4）。
- お誘い作成の画面状態 `InvitationComposerFeature`：入力、要約表示、検証メッセージ、会い方の前回値、暇の属性競合の確認（5.x、4.5、4.8、4.9）。
- 自分のお誘いの詳細画面 `HostingDetailView`（2.5、6.3、6.4、8.2〜8.4）。
- 返事の画面状態 `InvitationReplyFeature` と選択肢の規則 `ReplyChoicePolicy`（7.2〜7.7、7.10）。
- 参加OKの新着検出 `ParticipationNoticeDetector` と既読記録（8.1）。
- 全員そろう時間の算出 `HostingPolicy.everyoneAvailable`（8.3）。
- アプリ内のお誘い関連の文言（9.1）。
- DEBUG デモの開始状態の選択、デモ友達の参加OK、デモの自動提案の操作の置き場所、Prototype シナリオの Release 除外（10.x）。
- 自動提案の置き場所（お知らせ、設定シート、友達プロフィール）と、提案してよい友達の選択画面 `ProposalPermissionPickerFeature`（14.x）。
- アカウント境界での画面状態の破棄と、境界をまたいだ結果の破棄（12.x）。

### Out of Boundary
- 募集の作成・回答・取消の API 呼び出し、operationID と expectedVersion、競合時の再取得は既存の `AppFeature` のハンドラと `HimatchClient` のまま（ios-hosting 7.x）。子機能は `HostingDraft` と回答内容を delegate で返すだけにする。
- 自動提案の許可の保存、提案の生成・回答・確定・取消、提案カードと `SchedulingStatusView` の中身（automatic-friend-scheduling）。この仕様は置き場所と、友達別の許可を送る順序・失敗の扱いだけを持つ。
- 決まった予定の表示内容、「予定を決める」の行と画面（plan-confirmation）。この仕様は区分の置き場所と、投影に区分を足せる形だけを用意する。plan-confirmation の実装前は該当区分と行を作らない。
- 暇の OR 統合・検証・区間削除は Availability の既存 Policy と Adapter。
- 招待コードの表示・共有・入力・申請は Friendship の既存画面（`AddFriendView`）を再利用する。
- 設定画面 `SettingsView` の中身は ios-safety-settings と ios-app-foundation のまま。
- 非公開表示の契約（配信人数・未回答者・見送りを出さない）は ios-hosting 2.x の既存契約に従い、この仕様で新しい情報を取得しない。

### Allowed Dependencies
- Presentation → Application / Domain（既存方針）。新しい子 Reducer は `AppFeature` から Scope で合成し、delegate Action で結果を返す。
- `FirstMatchLocalStore` は Application の Port とし、UserDefaults 実装を Infrastructure、注入を Composition に置く。
- Domain の新規型は Foundation だけに依存する。

### Revalidation Triggers
- `Hosting`・`Participation`・`HostingInvitation` の形や `isHostedByMe` の意味が変わったとき（ホーム・予定タブの区分と参加OK検出が依存）。
- plan-confirmation が `Hosting` に予定（`plan`）と結果（`outcome`）を加えたとき（決まった予定の区分と「予定を決める」の行を投影に足す）。
- `HostingDraft` の項目や `availabilityMetadata` の扱いが変わったとき（作成子機能が依存）。
- `SchedulingCommand.permission`・`SchedulingSnapshot.permits`・`AutomaticSchedulingEffects.execute` の形や意味が変わったとき、または友達別の許可を一括で保存する API が加わったとき（選択画面が依存）。
- `AvailabilityPolicy` の14日・15分境界の規則が変わったとき（時間候補と日時選択が依存）。
- ios-hosting 2.x の非公開表示契約が変わったとき。

## Architecture

### Existing Architecture Analysis
- main（98310ff）は 2026-11-08 の実装に自動提案を加えている。ホームは提案・決まった予定・自動提案オフの区分と3段階の案内（友達とつながる → 暇と許可 → 提案に参加OK）を持ち、お知らせの「自動提案と予定」に提案カードを並べる。全体設定は設定タブの `SchedulingSettingsView`、友達別の許可は友達プロフィールの `SchedulingPermissionView`（1人ずつのスイッチ）にある。DEBUG のホームには提案の到着と相手の参加OKのデモ操作がある。
- 2026-11-08 の実装で、ホームは `HomeDashboard.make` の区分（友達申請、届いたお誘い、案内、自分のお誘い、時間候補、自分の暇）を `HomeView` が描画し、固定の「友達を誘う」を `safeAreaInset` に置いている。時間軸は `AvailabilityCalendarView` として `HomeView` の `navigationDestination` にある。
- タブは `AppFeature.State.Tab`（home・friends・settings）で、`MainTabView`（AppView.swift）が描画する。暇の登録・お誘い作成・返事のシートはすべて `HomeView` に付いている。
- 自分のお誘いは `MyInvitationCard` がホームに帯・参加者・全員そろう時間・取消をすべて表示する。
- 案内は `FirstMatchProgress.evaluate` と `FirstMatchRecord.guide` で段階を決め、`dismissGuide` で閉じる。
- お誘い作成は `InvitationComposerFeature`（いつ → だれと → 会い方 → なにする）。開始は `InvitationStart`（blank・customTime・candidate・range・friend）。

### Architecture Pattern & Boundary Map

```mermaid
graph TD
    AppView --> MainTabView
    MainTabView --> HomeView
    MainTabView --> PlansView
    MainTabView --> FriendsView
    HomeView --> HomeDashboard
    HomeView --> HostingDetailView
    HomeView --> SettingsSheet
    SettingsSheet --> ProposalPermissionPicker
    FriendsView --> ProposalPermissionPicker
    MainTabView --> InboxView
    InboxView --> SchedulingProposalCard
    PlansView --> PlansDashboard
    PlansView --> HostingDetailView
    PlansView --> AvailabilityCalendarView
    AvailabilityCalendarView --> HomeTimelineView
    MainTabView --> InvitationComposerView
    MainTabView --> InvitationReplyView
    AppFeature --> HomeInviteSelection
    AppFeature --> InvitationComposerFeature
    AppFeature --> InvitationReplyFeature
    AppFeature --> HomeTimelineFeature
    AppFeature --> ParticipationNoticeDetector
    AppFeature --> FirstMatchLocalStore
    AppFeature --> HimatchClient
    AppFeature --> DemoScenarioClient
    AppFeature --> AutomaticSchedulingFeature
    AppFeature --> ProposalPermissionPickerFeature
    ProposalPermissionPickerFeature --> AutomaticSchedulingEffects
    HomeDashboard --> TimeCandidatePolicy
    HomeDashboard --> HostingPolicy
    PlansDashboard --> HostingPolicy
    InvitationComposerFeature --> TimeCandidatePolicy
    InvitationReplyFeature --> ReplyChoicePolicy
```

- 採用パターン：既存の TCA 親子合成と Domain の純粋関数。ホームと予定タブは状態を持たない投影関数（`HomeDashboard.make`、`PlansDashboard.make`）で描画データを作る。
- 子 Reducer は作成と返事の2つのまま。誘うカードの選択は Reducer を作らず、`AppFeature` の値型 `HomeInviteSelection` と3つの Action で扱う。選択は送信成功で消え、永続化しない。
- 作成・返事・暇の登録のシートは `MainTabView` に移し、どのタブからでも同じシートを開けるようにする（予定タブの暇から誘う、Siri からの暇の登録）。
- 自動提案の状態は main の子機能 `AutomaticSchedulingFeature` のまま。選択画面は新しい子機能 `ProposalPermissionPickerFeature` とし、保存が終わったら親が `AutomaticSchedulingFeature` を再取得する。友達別の許可を1人ずつ送る main の流れ（`send(.permission)`）は使わない。
- 自分のお誘いの詳細は `AppFeature.State.hostingDetailID` で開く push 画面とし、ホームと予定タブの両方の NavigationStack から同じ View を使う。
- Steering 準拠：入力の再要求をしない（誘うカード・候補・友達・範囲の引き継ぎ）、安全な初期値（非公開・未選択）、意思が変わる項目だけ確認（会い方、属性競合）。

### Technology Stack

| Layer | Choice / Version | Role in Feature | Notes |
|-------|------------------|-----------------|-------|
| UI | SwiftUI（iOS 17+） | ホーム、予定タブ、作成、返事、お誘いの詳細、カレンダー画面 | 既存 `HimatchTheme` のトークンと部品を使う |
| 状態 | TCA 1.26.1 | 子 Reducer の合成、TestStore 検証 | 既存バージョンを維持し依存を追加しない |
| 端末内記録 | UserDefaults | コード共有済み、会い方の前回値、参加OKの既読キー | アカウント別キー。時刻や名前は保存しない |
| テスト | Swift Testing | Policy、投影、Reducer、デモ経路 | XCTest を使わない |

## File Structure Plan

### Directory Structure
```
apps/ios/Himatch/
├── App/
│   ├── Domain/
│   │   └── FirstMatchRecord.swift              # FirstMatchProgress.swift から改名。記録の値型だけを残し、段階判定と guide を削除
│   ├── Application/Port/
│   │   └── FirstMatchLocalStore.swift          # 端末内記録の Port（変更なし）
│   ├── Infrastructure/
│   │   ├── Store/UserDefaultsFirstMatchStore.swift   # Port の UserDefaults 実装（変更なし）
│   │   └── Prototype/
│   │       ├── HimatchPrototypeScenario.swift  # #if DEBUG。seed 2種、デモの自動提案（main のまま。connectDemoFriends を削除）
│   │       └── DemoScenarioClient.swift        # DEBUG のデモ専用 client（申請の承認で申請者1人だけをつなぐ）
│   └── Presentation/
│       ├── Home/
│       │   ├── HomeDashboard.swift             # ホーム区分の投影、やることの行、お知らせ件数（作り直し）
│       │   ├── HomeInviteSelection.swift       # 新規：誘うカードの選択と不足項目（値型）
│       │   ├── HomeSectionViews.swift          # やること、誘うカード、友達をつなげる案内、お誘い中の行（作り直し）
│       │   ├── HostingDetailView.swift         # 新規：自分のお誘いの詳細（帯、参加者、全員そろう時間、取消）
│       │   ├── CandidateTimeBar.swift          # 候補の帯と参加時間の重ね表示（変更なし）
│       │   └── AvailabilityCalendarView.swift  # 時間軸の二次画面（予定タブから開く）
│       ├── Settings/
│       │   ├── ProposalPermissionPickerFeature.swift  # 新規：提案してよい友達の選択と一括保存
│       │   ├── ProposalPermissionPickerView.swift     # 新規：選択画面
│       │   └── ProposalSettingsSection.swift          # 新規：設定シートの自動提案の区分（全体設定と選択画面への行）
│       ├── Plans/
│       │   ├── PlansDashboard.swift            # 新規：予定タブの区分の投影
│       │   └── PlansView.swift                 # 新規：予定タブ（お誘い中、返事したお誘い、あなたの暇、カレンダーへの入口）
│       └── Screens/HomeView.swift              # 新しい区分の描画、上部の自分のアイコンとお知らせ
└── Hosting/
    ├── Domain/
    │   ├── TimeCandidatePolicy.swift           # 時間候補の生成（変更なし）
    │   ├── ReplyChoicePolicy.swift             # 返事の選択肢（変更なし）
    │   ├── ParticipationNoticeDetector.swift   # 参加OKの新着判定（変更なし）
    │   └── HostingModels.swift                 # HostingPolicy.everyoneAvailable（変更なし）
    └── Presentation/
        ├── Reducer/
        │   ├── InvitationComposerFeature.swift # だれと → いつ、要約表示、InvitationStart.home
        │   └── InvitationReplyFeature.swift    # 返事の状態（変更なし）
        └── View/
            ├── InvitationComposerView.swift    # だれと・いつの順、要約と「変える」
            ├── InvitationSentView.swift        # 送信結果の文言（6.1）
            └── InvitationReplyView.swift       # 返事画面（変更なし）
```

### Modified Files
- `App/Presentation/AppFeature.swift`
  - `Tab` を `home`・`plans`・`friends` に変える。
  - `settingsPresented`、`hostingDetailID`、`homeInvite: HomeInviteSelection` を追加する。
  - Action に `showSettings(Bool)`、`showHostingDetail(UUID?)`、`inviteFriendToggled(UUID)`、`inviteTimeSelected(HomeInviteSelection.Time)`、`inviteTapped` を追加する。
  - `primaryActionTapped`・`dismissGuide` と、`FirstMatchProgress` による案内完了の保存を削除する。
  - `startInvitation` は開いたタブを変えない。`hostingCreated` で `homeInvite` を空に戻す。
  - `cancelHosting` 成功時に、詳細画面が取り消したお誘いを指していれば閉じる。
- `App/Presentation/AppFeature.swift`（自動提案と境界）
  - `@Presents var permissionPicker: ProposalPermissionPickerFeature.State?` と、開いた場所 `permissionPickerOrigin`（settings・friendProfile）を追加する。Action に `showPermissionPicker(origin)` と子の Action を加える。
  - 子の delegate `.saved` で `automaticScheduling(.refresh)` を送り、`.enableProposals` で `automaticScheduling(.send(.settings(true)))` を送る。
  - `resetAccountScopedState` に `homeInvite`、`hostingDetailID`、`settingsPresented`、`permissionPicker` を加える。
  - 暇の登録シートを開くとき `usesDemoScenario = isDemo` を設定する（10.1）。
- `App/Presentation/AppView.swift`
  - `MainTabView` をホーム・予定・友達の3タブにする。
  - 作成・返事・暇の登録・お知らせ・送信結果のシートを `HomeView` から移す。
  - 設定は `settingsPresented` のシートで `SettingsView` を開く。`SchedulingSettingsView` を `ProposalSettingsSection` に置き換える。
  - 友達プロフィールの `SchedulingPermissionView` を、提案してよい友達に入っているかの文と選択画面への行に置き換える。
  - お知らせの「自動提案と予定」の区分は main のまま使う。
- `App/Presentation/Screens/HomeView.swift`
  - 新しい `HomeDashboard` の区分を描画する。
  - `safeAreaInset` の主操作と、時間軸の `navigationDestination` を削除する。
  - 上部の先頭に自分のアイコンと表示名（設定を開く）、末尾にお知らせを置く。
  - `hostingDetailID` の `navigationDestination` を加える。
- `Hosting/Presentation/Reducer/InvitationComposerFeature.swift`
  - `InvitationStart.home(friendIDs:time:)` を追加する。
  - State に `summary: Summary?` を追加し、`Action.editWhoTapped`・`editWhenTapped` で要約を解く。
- `Hosting/Presentation/View/InvitationComposerView.swift`
  - 区分の順を「だれと」「いつ」にする。
  - 要約表示中は、選んだ友達と時間を1枚のカードで示し、項目ごとに「変える」を置く。
- `Availability/Presentation/Reducer/AvailabilityEditorFeature.swift`：`usesDemoScenario` が真なら DEBUG でデモの client へ保存する。
- `AutomaticScheduling/Presentation/View/AutomaticSchedulingView.swift`：`SchedulingPermissionView` を削除する。`SchedulingSettingsView` は使わなくなるため削除し、説明文は `ProposalSettingsSection` へ移す。
- 削除：`FirstMatchProgress`・`FirstMatchStep`・`FirstMatchRecord.guide`（ファイルは `FirstMatchRecord.swift` へ改名）、`HomeSectionViews.swift` 内の `FirstMatchGuideCard`・`MyInvitationCard`・`MyAvailabilitySection`。案内の段階のテスト（`FirstMatchProgressTests` 相当）も削除する。
  - `MyInvitationCard` の中身は `HostingDetailView` へ、`MyAvailabilitySection` の中身は `PlansView` へ移す。
- `HimatchTests/`：下記「Testing Strategy」のテストを追加・更新する。

## System Flows

### 誘うカードから参加OKの受け取りまで

```mermaid
sequenceDiagram
    participant H as ホスト HomeView
    participant A as AppFeature
    participant C as InvitationComposerFeature
    participant B as HimatchClient
    participant S as FirstMatchLocalStore
    H->>A: inviteFriendToggled(friendID)
    H->>A: inviteTimeSelected(.candidate)
    H->>A: inviteTapped
    A->>A: homeInvite.missingItem == nil を確認
    A->>S: lastMeeting(userKey)
    A->>C: present(.home(friendIDs, time), lastMeeting)
    C-->>A: delegate.submit(HostingDraft)
    A->>B: createHosting(draft)
    B-->>A: AppSnapshot
    A->>S: saveLastMeeting(mode, area)
    A->>A: homeInvite を空に戻す
    A-->>H: InvitationSentView
    Note over A: ホーム表示・前面復帰・お知らせ表示で reloadHostings
    A->>B: loadHostings()
    B-->>A: hostings, invitations
    A->>A: ParticipationNoticeDetector.newNotices
    A-->>H: バナー、件数、お誘い中の行の参加OK人数
    H->>A: showHostingDetail(hostingID)
    A-->>H: HostingDetailView（名前、時間、帯、全員そろう時間）
```

- 参加OKの検出は Push を使わず、既存の取得経路の結果を差分判定する。取得のきっかけは、ホームが表示されたとき（`task`）とアプリが前面に戻ったとき。
- 既読キーの保存はバナーを表示したとき、またはお知らせを開いたときに行う。
- 「ほかの日時」を選んで誘うと、作成画面は日時の選択欄を開いた状態で始まる（4.5）。

### ホームの区分の切り替わり

```mermaid
stateDiagram-v2
    [*] --> connect: 承認済み友達0人
    connect --> connectWaiting: 招待コードを共有した
    connectWaiting --> invite: 友達が1人以上
    connect --> invite: 友達が1人以上
    invite --> invite: お誘いを送った（お誘い中の行が増える）
```

- `connect` と `connectWaiting` は誘うカードの位置に案内を出す（3.1、3.2）。共有済みかは端末内の `inviteCodeShared` で判定し、共有シートを開いた時点で記録する。
- 段階数や完了数の表示、閉じる操作、完了の記録はない（3.4）。

## Requirements Traceability
| Requirement | Summary | Components | Interfaces | Flows |
|-------------|---------|------------|------------|-------|
| 1.1–1.3 | 登録前の3段階と非公開の説明 | OnboardingView（AppView） | — | — |
| 2.1, 2.2, 2.7 | ホームの区分順とやることの行 | HomeDashboard、HomeSectionViews | `HomeDashboard.make`、`TodoItem` | — |
| 2.3 | 時間軸と暇の一覧を予定タブへ | PlansView、AvailabilityCalendarView | `showCalendar`、既存 HomeTimelineFeature | — |
| 2.4 | 誘う入口をホームで1か所に | HomeDashboard、HomeView | — | — |
| 2.5 | お誘い中の行と詳細 | HomeSectionViews、HostingDetailView | `showHostingDetail` | 誘うカードのフロー |
| 2.6 | お知らせ件数 | HomeDashboard | `noticeCount` | — |
| 2.8 | 引き下げ更新 | HomeView、PlansView、AppFeature | `homeRefreshed` | — |
| 2.9, 3.4 | 自動提案をホームと予定タブに出さない | HomeDashboard、PlansDashboard | — | — |
| 3.1–3.3 | 友達がいないときの案内と待機 | HomeDashboard、HomeSectionViews、FirstMatchLocalStore | `Section.connectFriends(codeShared:)` | 区分の切り替わり |
| 3.5 | 非公開項目を出さない | HomeDashboard | — | — |
| 4.1, 4.6 | 友達の選択と不足項目 | HomeInviteSelection、HomeSectionViews | `inviteFriendToggled`、`missingItem` | 誘うカードのフロー |
| 4.2–4.4, 4.7 | 時間候補と暇の候補の区別 | TimeCandidatePolicy、HomeSectionViews | `TimeCandidatePolicy.candidates` | — |
| 4.5 | 選択を引き継いで作成画面を開く | AppFeature、InvitationComposerFeature | `InvitationStart.home` | 誘うカードのフロー |
| 4.8, 4.9 | 友達・範囲からの開始 | AppFeature、InvitationComposerFeature | `InvitationStart.friend`、`.range` | — |
| 5.1 | だれと → いつ、要約表示 | InvitationComposerFeature、InvitationComposerView | `State.summary`、`editWhoTapped` | — |
| 5.12 | 送信中は閉じず同じ操作IDで再送 | InvitationComposerFeature、AppFeature | `isSubmitting`、`operationID` | — |
| 5.2–5.11 | 作成入力 | InvitationComposerFeature、InvitationComposerView | `State.missingItem`、delegate `.submit` | 誘うカードのフロー |
| 6.1, 6.2 | 送信結果 | InvitationSentView | — | 誘うカードのフロー |
| 6.3, 6.4 | 返事待ちと取消 | HomeSectionViews、HostingDetailView、CandidateTimeBar | 既存 `cancelHosting` | — |
| 6.5 | 作成失敗 | AppFeature、InvitationComposerFeature | `.submissionFailed` | — |
| 7.1 | 届いたお誘いをやることに | HomeDashboard、HomeSectionViews | `TodoItem.answer` | — |
| 7.2–7.7 | 選択肢と1回の送信 | ReplyChoicePolicy、InvitationReplyFeature | `ReplyChoicePolicy.choices`、delegate `.submit` | — |
| 7.8, 7.9 | 返事したお誘いの変更・終了状態 | PlansDashboard、PlansView、InvitationReplyFeature | 既存 `openReply`、`respondToInvitation` | — |
| 7.10 | 返事の失敗 | InvitationReplyFeature | `.submissionFailed` | — |
| 8.1 | 新着の一時表示と件数 | ParticipationNoticeDetector、ParticipationNoticeBanner | `newNotices` | 誘うカードのフロー |
| 8.2–8.5 | 人数・参加者・全員そろう時間・案内 | HomeSectionViews、HostingDetailView、HostingPolicy | `everyoneAvailable` | — |
| 9.1–9.3 | 用語とタイムゾーン | 文言変更の対象ファイル、HostingMode.displayName | — | — |
| 10.1–10.4 | DEBUG デモ | DemoScenarioClient、HimatchPrototypeScenario、AppFeature | `DemoScenarioClient` | — |
| 10.5, 10.6 | デモの自動提案 | DemoScenarioClient、HomeView のデモ操作、InboxView | `simulateProposal`、`routingDemo` | — |
| 11.1–11.4 | アクセシビリティと読み込み | HomeSectionViews、PlansView、CandidateTimeBar | `accessibilityLabel` 文言 | — |
| 12.1–12.3 | アカウント境界 | AppFeature | `resetAccountScopedState`、結果の `owner` | — |
| 13.1 | 3タブと設定の開き方 | MainTabView、HomeView、AppFeature | `Tab`、`showSettings` | — |
| 13.2–13.4 | 予定タブの区分、暇、詳細と返事 | PlansDashboard、PlansView | `PlansDashboard.make`、`showHostingDetail`、`openReply` | — |
| 14.1 | 提案と予定をお知らせに | InboxView、SchedulingProposalCard | main の既存 | — |
| 14.2 | 設定シートの自動提案の区分 | ProposalSettingsSection | `showPermissionPicker(.settings)` | 選択画面の保存 |
| 14.3–14.6, 14.8, 14.9 | 選択画面 | ProposalPermissionPickerFeature、ProposalPermissionPickerView | `toggled`、`saveTapped`、delegate | 選択画面の保存 |
| 14.7 | 友達プロフィールの表示と入口 | FriendProfileView（AppView） | `showPermissionPicker(.friendProfile)` | — |

## Components and Interfaces

| Component | Domain/Layer | Intent | Req Coverage | Key Dependencies | Contracts |
|-----------|--------------|--------|--------------|------------------|-----------|
| TimeCandidatePolicy | Hosting/Domain | 時間候補の生成 | 4.2–4.4 | AvailabilityPolicy (P0) | Service |
| ReplyChoicePolicy | Hosting/Domain | 返事の選択肢と範囲検証 | 7.2, 7.3 | — | Service |
| ParticipationNoticeDetector | Hosting/Domain | 参加OKの新着判定 | 8.1 | — | Service |
| HostingPolicy.everyoneAvailable | Hosting/Domain | 全員そろう時間 | 8.3 | — | Service |
| FirstMatchLocalStore | App/Application Port | 端末内記録 | 3.2, 5.5, 8.1 | UserDefaults (P0) | Service, State |
| HomeDashboard | App/Presentation | ホーム区分の投影 | 2.1, 2.2, 2.4–2.7, 3.1–3.5, 7.1 | TimeCandidatePolicy (P0) | State |
| HomeInviteSelection | App/Presentation | 誘うカードの選択 | 4.1, 4.2, 4.5, 4.6 | TimeCandidate (P0) | State |
| PlansDashboard | App/Presentation | 予定タブの区分の投影 | 2.3, 2.9, 7.8, 13.2–13.4 | — | State |
| HostingDetailView | App/Presentation | 自分のお誘いの詳細 | 2.5, 6.3, 6.4, 8.2–8.4 | HostingPolicy (P0) | — |
| InvitationComposerFeature | Hosting/Presentation | お誘い作成 | 4.5, 4.8, 4.9, 5.x, 6.5 | TimeCandidatePolicy (P0), AvailabilityPolicy (P0) | State |
| InvitationReplyFeature | Hosting/Presentation | 返事 | 7.2–7.8, 7.10 | ReplyChoicePolicy (P0) | State |
| DemoScenarioClient | App/Infrastructure（DEBUG） | デモ client と操作 | 10.1–10.6 | HimatchPrototypeScenario (P0) | Service |
| ProposalPermissionPickerFeature | App/Presentation | 提案してよい友達の選択と一括保存 | 14.3–14.6, 14.8, 14.9 | AutomaticSchedulingEffects (P0) | State, Service |
| タブとホーム・予定タブ・設定の View 群 | Presentation | 表示 | 1.x, 2.x, 6.x, 8.x, 9.x, 11.x, 13.1, 14.1, 14.2, 14.7 | 上記 | — |

### Hosting / Domain

#### TimeCandidatePolicy

| Field | Detail |
|-------|--------|
| Intent | 現在時刻と本人の暇から、ホームと作成画面の時間候補を生成する |
| Requirements | 4.2, 4.3, 4.4 |

**Contracts**: Service [x]

```swift
struct TimeCandidate: Equatable, Identifiable, Sendable {
    enum Kind: Equatable, Sendable { case tonight, tomorrowNight, saturdayAfternoon, availability(UUID) }
    var id: String          // kind から決まる安定 ID
    var kind: Kind
    var range: QuarterRange
}

enum TimeCandidatePolicy {
    static func candidates(
        now: Date,
        calendar: Calendar,
        availability: [AvailabilitySlot],
        activeHostingRanges: [TimeIntervalRange]
    ) -> [TimeCandidate]
}
```
- 固定候補：今夜と明日の夜は 19:00〜22:00、土曜は当日を含む直近の土曜 13:00〜17:00。ローカル時刻で組み立て、絶対時刻で返す。
- 開始が `now` 以前なら `AvailabilityPolicy.nextQuarterHour(after: now)` へ繰り下げる。終了までが1時間未満、または `AvailabilityPolicy.latestEnd` を超える候補は除外する。今夜と土曜が同じ範囲になった場合は今夜だけを残す。
- 暇候補：終了が `now` より後で、`activeHostingRanges` と重ならない暇を開始順に最大2件。開始が過去なら同じ繰り下げを行う。
- 「ほかの日時」は候補ではなく View の固定項目とする（`HomeInviteSelection.Time.custom`、作成画面の時間の指定）。
- 暇から作った候補（`Kind.availability`）は、View で「あなたの暇」の文字と印をつけて表示する（4.7）。

#### ReplyChoicePolicy

| Field | Detail |
|-------|--------|
| Intent | 候補範囲から返事の選択肢を作り、指定範囲を検証する |
| Requirements | 7.2, 7.3 |

```swift
enum ReplyChoice: Equatable, Hashable, Sendable { case whole, firstHalf, secondHalf, custom }

enum ReplyChoicePolicy {
    static func presets(for candidate: TimeIntervalRange) -> [(ReplyChoice, TimeIntervalRange)]
    static func midpoint(of candidate: TimeIntervalRange) -> Date   // 15分境界へ丸めた中点
    static func customStarts(in candidate: TimeIntervalRange) -> [Date]
    static func customEnds(in candidate: TimeIntervalRange, after start: Date) -> [Date]
}
```
- 2時間以上の候補で前半・後半を返す。中点は候補開始から `round(長さ / 2 / 15分) × 15分`。
- 指定範囲は候補内の15分境界で、開始 < 終了。初期選択は呼び出し側が持たない（`nil`）。
- 既存の `InvitationResponseSelection` と「この範囲で回答」の確認状態は廃止する。

#### ParticipationNoticeDetector

| Field | Detail |
|-------|--------|
| Intent | 前回までに表示した参加OKとの差分を求める |
| Requirements | 8.1 |

```swift
struct ParticipationNotice: Equatable, Sendable {
    var hostingID: UUID
    var friend: FriendProfile
    var interval: TimeIntervalRange
    var isChange: Bool       // 同じ参加者の時間変更
}

enum ParticipationNoticeDetector {
    static func key(hostingID: UUID, participationID: UUID, intervals: [TimeIntervalRange]) -> String
    static func newNotices(hostings: [Hosting], seenKeys: Set<String>) -> [ParticipationNotice]
    static func activeKeys(hostings: [Hosting]) -> Set<String>
}
```
- 対象は `isHostedByMe` かつ `status == .recruiting` の参加者だけ。
- キーは ID と区間のエポック秒から作り、名前や時刻の文字列を保存しない。保存時は現在の募集中のキーだけに絞る。
- 初回のアカウントでは既存の参加OKも新着として扱う。サインイン直後に過去分を大量に出さないよう、バナーは最新1件と「ほかn件」の表記にする。

#### HostingPolicy.everyoneAvailable

```swift
extension HostingPolicy {
    /// 参加OKが2人以上のとき、候補と全参加者の時間が重なる最初の区間。無ければ nil。
    static func everyoneAvailable(candidate: TimeIntervalRange, participants: [Participation]) -> TimeIntervalRange?
}
```
- 既存の `commonCandidates(host:responses:requiredDuration:)` を `requiredDuration = 15分` で使い、先頭を返す。1人以下なら `nil`。

### App / Domain・Application

#### FirstMatchRecord と FirstMatchLocalStore

| Field | Detail |
|-------|--------|
| Intent | アカウント別の端末内記録の読み書き |
| Requirements | 3.2, 5.5, 8.1 |

**Contracts**: Service [x] / State [x]

```swift
struct FirstMatchRecord: Equatable, Codable, Sendable {
    var inviteCodeShared = false
    var lastMeeting: LastMeeting?
    var seenParticipationKeys: Set<String> = []
}

struct LastMeeting: Equatable, Codable, Sendable {
    var mode: HostingMode
    var area: HostingArea?
}

struct FirstMatchLocalStore: Sendable {
    var load: @Sendable (_ accountKey: String) -> FirstMatchRecord
    var save: @Sendable (_ accountKey: String, FirstMatchRecord) -> Void
    var remove: @Sendable (_ accountKey: String) -> Void
}
```
- `guide` を削除する。既存端末の JSON に残る `guide` キーは、合成された `Decodable` が無視するため移行処理は不要。ほかの項目は従来どおり読める。
- `accountKey` は認証済みの内部 userID、デモは固定値 `demo`。表示名を鍵にしない。
- UserDefaults のキーは `firstMatch.<accountKey>`、値は JSON。ログアウトでは消さず、アカウント削除受付時に `remove` する。
- 読み書きは同期で軽量なため Effect にせず Reducer から依存として呼ぶ（テストではメモリ実装を注入）。

### App / Presentation

#### HomeDashboard

| Field | Detail |
|-------|--------|
| Intent | ホームの区分、やることの行、お知らせ件数を作る |
| Requirements | 2.1, 2.2, 2.4–2.7, 3.1–3.5, 7.1 |

**Contracts**: State [x]

```swift
struct HomeDashboard: Equatable {
    enum TodoItem: Equatable, Identifiable {
        case friendRequest(FriendRequest)       // 受信した申請
        case answer(Hosting)                    // 返事が必要な届いたお誘い
        var id: String
    }
    enum Section: Equatable {
        case todo([TodoItem])
        case invite(candidates: [TimeCandidate])
        case connectFriends(codeShared: Bool)
        case openInvitations([Hosting])
    }
    var sections: [Section]
    var noticeCount: Int

    static func make(
        snapshot: AppSnapshot,
        scheduling: SchedulingSnapshot?,
        record: FirstMatchRecord,
        now: Date,
        calendar: Calendar
    ) -> HomeDashboard
}
```
- 区分順は `todo`、（plan-confirmation が加える決まった予定）、`invite` または `connectFriends`、`openInvitations`（2.1）。該当がない区分は入れない。
- `todo` の順は、友達申請（受信順）、返事が必要なお誘い（候補の開始が近い順）。返事が必要の判定は既存の `needsAnswer`（募集中・期限前・未回答）を使う。回答済み・終了済みの届いたお誘いはホームに出さず、`PlansDashboard` に回す（7.8）。
- plan-confirmation は `TodoItem` に「予定を決める」を、`Section` に決まった予定を追加する。この仕様では作らない（Out of Boundary）。
- 友達0人なら `connectFriends(codeShared: record.inviteCodeShared)`、1人以上なら `invite(candidates:)`（3.1〜3.3）。候補は `TimeCandidatePolicy.candidates` に、自分の募集中のお誘いの候補範囲を `activeHostingRanges` として渡す。
- `openInvitations` は自分が主催の募集中のお誘いを候補開始の順に並べる（2.5）。
- `noticeCount` = 受信申請数 + 自分が未回答の自動提案数（`pending` かつ `myResponse == .pending` で開始前）+ 未回答の募集中お誘い数 + 未読の参加OK数（2.6）。提案は件数にだけ数え、区分と行は作らない（2.9）。そのため `make` は `scheduling: SchedulingSnapshot?` を受け取る。
- 投影は友達の暇・配信人数・未回答者・見送りを参照しない（3.5）。
- 読み込み中・失敗は区分ではなく既存の `isAvailabilityLoading`・`hostingLoadError` 等で区分ごとに表示する（11.4）。

#### HomeInviteSelection

| Field | Detail |
|-------|--------|
| Intent | 誘うカードで選んだ友達と時間、不足項目 |
| Requirements | 4.1, 4.2, 4.5, 4.6 |

**Contracts**: State [x]

```swift
struct HomeInviteSelection: Equatable, Sendable {
    enum Time: Equatable, Sendable { case candidate(TimeCandidate), custom }
    enum MissingItem: Equatable { case friends, time }

    var friendIDs: [UUID] = []            // 選んだ順を保つ
    var time: Time?

    var missingItem: MissingItem? { friendIDs.isEmpty ? .friends : (time == nil ? .time : nil) }
    var invitationStart: InvitationStart? // missingItem == nil のときだけ .home(friendIDs:time:)

    /// 友達が外れた・候補が無くなったときに選択を整える。
    mutating func reconcile(friends: [FriendProfile], candidates: [TimeCandidate])
}
```
- `AppFeature.State.homeInvite` に置き、Action は `inviteFriendToggled(UUID)`、`inviteTimeSelected(Time)`、`inviteTapped` の3つにする。
- 友達を全員外したら `time` も外す。「いつ？」は友達が1人以上のときだけ表示する（4.2）。
- `reconcile` は snapshot の更新時に呼ぶ。友達解除・ブロックで外れた ID を除き、選択中の候補が時刻の経過で消えたら `time` を外す。
- `inviteTapped` は `missingItem == nil` のときだけ `startInvitation(.home(...))` を送る。不足時はボタンを無効にし、「いつにするか選んでください」などを文で出す（4.6）。
- 送信成功（`hostingCreated`）で空に戻す。作成画面を閉じただけでは選択を残す。

#### PlansDashboard

| Field | Detail |
|-------|--------|
| Intent | 予定タブの区分を作る |
| Requirements | 2.3, 2.9, 7.8, 13.2–13.4 |

**Contracts**: State [x]

```swift
struct PlansDashboard: Equatable {
    enum Section: Equatable {
        case openInvitations([Hosting])                 // 自分のお誘い（募集中）
        case answeredInvitations([Hosting])             // 返事した届いたお誘い
        case availability([AvailabilitySlot], busyIDs: Set<UUID>)
    }
    var sections: [Section]                              // 常に3区分。空は View が文で示す

    static func make(snapshot: AppSnapshot, now: Date) -> PlansDashboard
}
```
- 区分順は、（plan-confirmation が加える決まった予定）、`openInvitations`、`answeredInvitations`、`availability`（13.2）。自動提案の提案・回答済みの提案・確定予定は入れない（2.9）。この仕様の区分は空でも常に含め、View が「ありません」と文で示す。
- `answeredInvitations` は他人主催で、自分の返事が `accepted` か `declined`、候補の終了が `now` より後のもの。募集中で期限前のものは返事画面で変更・取消でき（7.8）、それ以外は状態だけを示す（7.9）。
- `availability` は終了が `now` より後の暇を開始順に並べ、募集中のお誘いと重なる暇を `busyIDs` に入れる（従来の `MyAvailabilitySection` の判定を移す）。
- View：区分見出し「あなたの暇（非公開）」の横に「カレンダー」（`showCalendar(true)`）と追加。各暇の行に「この時間で誘う」（`startInvitation(.range)`）を置く（13.3）。お誘いの行は `showHostingDetail`、返事したお誘いの行は `openReply` を送る（13.4）。予定タブにもホームと同じ引き下げ更新 `homeRefreshed` を付ける（2.8）。

#### タブと設定（AppFeature・MainTabView）

| Field | Detail |
|-------|--------|
| Intent | 3タブと、設定・シートの置き場所 |
| Requirements | 13.1, 2.3, 4.9, 14.2 |

- `AppFeature.State.Tab` は `home`・`plans`・`friends`。既定は `home`。タブの記号はホーム（house）、予定（calendar）、友達（person.2）。
- `settingsPresented: Bool` と `showSettings(Bool)` を加え、`HomeView` 上部の自分のアイコンと表示名のボタンから、`SettingsView` を NavigationStack 付きのシートで開く。設定の項目と挙動は、自動提案の区分を除いて変えない（ios-safety-settings）。ログアウトとアカウント削除の完了時は `settingsPresented = false` にする。
- 設定シートの自動提案の区分 `ProposalSettingsSection` は、全体の有効・無効のスイッチ（`automaticScheduling(.send(.settings))`、main の説明文を引き継ぐ）と、「提案してよい友達」の行（選んでいる人数「N人中M人」）を置き、行で `showPermissionPicker(.settings)` を送る（14.2）。選択画面は設定シートの NavigationStack に push する。
- `calendarPresented` は予定タブの NavigationStack の遷移に使う。カレンダーで範囲を選んで誘うと、予定タブのまま作成シートが開く（4.9）。
- 作成・返事・暇の登録・お知らせ・送信結果のシートは `MainTabView` に付け、どのタブからも開けるようにする。`startInvitation` で `selectedTab` を変えない。
- お知らせの返事（`inboxReplyTapped`）は従来どおりシートを閉じてから返事画面を開く。返事画面はタブに関係なく開く。

#### HostingDetailView

| Field | Detail |
|-------|--------|
| Intent | 自分のお誘いの詳細と取消 |
| Requirements | 2.5, 6.3, 6.4, 8.2–8.4 |

- `AppFeature.State.hostingDetailID: UUID?` を `showHostingDetail(UUID?)` で設定し、ホームと予定タブの NavigationStack が `navigationDestination` で開く。表示する `Hosting` は毎回 snapshot から引くため、再取得や参加OKの到着がそのまま反映される。
- 内容は従来の `MyInvitationCard`：日時と内容、返事待ちまたは参加OKの人数、候補時間の帯と参加時間の重ね表示、各参加者の名前と時間、全員そろう時間、いつもの連絡手段の案内、取消（確認ダイアログ）。
- 取消の成功で詳細を閉じる。対象のお誘いが snapshot から消えた・募集中でなくなったときは状態を文で示し、取消を出さない。
- plan-confirmation はこの画面に「予定を決める」を加える。

#### InvitationComposerFeature

| Field | Detail |
|-------|--------|
| Intent | お誘い作成画面の入力状態と検証 |
| Requirements | 4.5, 4.8, 4.9, 5.1–5.12, 6.5 |

**Contracts**: State [x]

```swift
enum InvitationStart: Equatable, Sendable {
    case blank
    case customTime                                         // 「ほかの日時」：日時の選択欄を開いて始める
    case candidate(TimeCandidate)
    case range(QuarterRange)                               // 時間軸・暇から
    case friend(UUID)                                      // 友達一覧・プロフィールから
    case home(friendIDs: [UUID], time: HomeInviteSelection.Time)   // 誘うカードから
}

@Reducer
struct InvitationComposerFeature {
    @ObservableState
    struct State: Equatable {
        struct Summary: Equatable { var showsWho: Bool; var showsWhen: Bool }
        var summary: Summary?                  // 誘うカードから開いたときだけ。nil は全項目を展開
        var range: QuarterRange?
        var selectedCandidateID: String?
        var isCustomTime: Bool
        var friends: [FriendProfile]
        var selectedFriendIDs: Set<UUID>
        var mode: HostingMode?
        var area: HostingArea?
        var category: ActivityCategory?
        var availabilityConflict: AvailabilityConflict?
        var operationID: UUID
        var isSubmitting: Bool
        var errorMessage: String?
        var missingItem: MissingItem?           // 計算プロパティ
    }
    enum MissingItem: Equatable { case friends, time, mode, area, availabilityMetadata }
    enum Action {
        case editWhoTapped
        case editWhenTapped
        case candidateSelected(TimeCandidate)
        case customTimeSelected
        case daySelected(Date)
        case startChanged(Date)
        case endChanged(Date)
        case friendToggled(UUID)
        case allFriendsToggled
        case modeSelected(HostingMode)
        case areaSelected(HostingArea)
        case categoryToggled(ActivityCategory)
        case availabilityMetadataChosen(ActivityCategory?, AvailabilityVisibility)
        case submitTapped
        case submissionFailed(String)
        case closeTapped
        case delegate(Delegate)
        enum Delegate: Equatable { case submit(HostingDraft), close }
    }
}
```
- 画面の順は「だれと」「いつ」「会い方」「なにする（任意）」（5.1）。`MissingItem` の判定順も friends → time に揃え、不足の文はこの順で最初の1つを出す（5.9）。
- `.home` で開いたときは友達と時間を設定し、`summary = Summary(showsWho: true, showsWhen: true)` とする。要約カードに選んだ友達の名前と日時の文を出し、それぞれの「変える」（`editWhoTapped`・`editWhenTapped`）で該当の区分を展開する（5.1）。`time == .custom` のときは `showsWhen = false` にして日時の選択欄を開いた状態で始める（4.5）。
- 初期化 `State(start:friends:availability:candidates:lastMeeting:now:operationID:)` は従来どおり `mode` と `area` を `lastMeeting` から設定する（初回は `nil`）。
- `availabilityConflict` は既存の `availabilityClosure` と同じ判定で作る。競合がないときの暇メタデータは「未選択・参加OKするまで非公開」（5.7）。競合時は `availabilityMetadataChosen` まで `missingItem == .availabilityMetadata`（5.8）。範囲が変わったら競合を再判定し選択を解除する。
- 入力が変わるたびに `operationID` を新しくする（既存の冪等性契約を維持）。送信中は閉じる操作と下にスワイプして閉じる操作を受け付けず、失敗後の再送は同じ `operationID` を使う（5.12、main の実装のまま）。`submitTapped` は `missingItem == nil` かつ `!isSubmitting` のときだけ `delegate(.submit(draft))` を返す。
- `HostingDraft.mode` は `mode!`、`area` は `.offline` のときだけ設定する。`HostingMode.offline` の表示名を「会う」とする。
- 日付は今後14日、開始は `now` 以降の15分境界、終了は開始より後で `AvailabilityPolicy.latestEnd` 以内。日付をまたぐ範囲は既存の時間軸からの開始時だけ保持し、作成画面の日時選択では同日内の終了までを選択肢にする。

#### InvitationReplyFeature

| Field | Detail |
|-------|--------|
| Intent | 届いたお誘いへの返事の状態 |
| Requirements | 7.2–7.8, 7.10 |

```swift
@Reducer
struct InvitationReplyFeature {
    @ObservableState
    struct State: Equatable, Identifiable {
        var id: UUID { invitation.id }
        var invitation: Hosting
        var choice: ReplyChoice?                 // 初期 nil。参加OK済みなら custom で現在の時間
        var customRange: TimeIntervalRange
        var isSubmitting: Bool
        var errorMessage: String?
        var selectedRange: TimeIntervalRange?    // 計算プロパティ
        var canRespond: Bool                     // 募集中かつ期限前
    }
    enum Action {
        case choiceSelected(ReplyChoice)
        case customStartChanged(Date)
        case customEndChanged(Date)
        case acceptTapped
        case declineTapped
        case withdrawTapped
        case submissionFailed(String)
        case closeTapped
        case delegate(Delegate)
        enum Delegate: Equatable {
            case respond(HostingInvitation.Status, [TimeIntervalRange])
            case close
        }
    }
}
```
- `acceptTapped` は `selectedRange` があるときだけ `respond(.accepted, [range])` を返す。確認段階を挟まない（7.6）。
- `withdrawTapped` は既存契約の撤回として `respond(.declined, [])` を返す。初回の見送りと同様にホストへ通知しない（ios-hosting 3.5）。
- `AppFeature` は delegate を既存の `respondToInvitation` に変換し、成功時に返事画面を閉じ、失敗時に `submissionFailed` を子へ返して選択を保持する。成功後に既存実装が行っている受信箱の自動表示はやめる。

#### DemoScenarioClient（DEBUG）

```swift
#if DEBUG
struct DemoScenarioClient: Sendable {
    enum Seed: Sendable { case noFriends, withFriends }
    var business: HimatchClient
    var reset: @Sendable (Seed) async -> AppSnapshot
    var simulateFriendRequest: @Sendable () async -> AppSnapshot            // コード共有後のデモ友達の申請
    var simulateAcceptance: @Sendable (_ hostingID: UUID) async -> AppSnapshot  // デモ友達の参加OK
    var scheduling: AutomaticSchedulingEffects                                 // デモの自動提案（main のまま）
    var simulateProposal: @Sendable () async -> SchedulingSnapshot             // 共通の暇が見つかり提案が届く
    var simulatePeerAcceptance: @Sendable (_ proposalID: UUID) async -> SchedulingSnapshot  // 相手の参加OK
}
#endif
```
- `HimatchPrototypeScenario` 全体と `DemoScenarioClient` を `#if DEBUG` で囲む。`seed(now:)` を `Seed` で分岐し、`withFriends` では友達3人、本人の暇1件、他人からの未回答のお誘い1件を持つ。`noFriends` は友達・お誘いなし。
- `AppFeature` は `isDemo` のとき `demoScenarioClient.business` を、それ以外は `himatchClient` を使う（`business(for: state)`）。現在 `himatchClient` を直接使っている全 Effect をこの関数経由に置き換える。
- 自分で保存する子 Reducer（暇の登録シート `AvailabilityEditorFeature`）も同じ切り替えに従う。`AppFeature` が開くときに `usesDemoScenario` を `isDemo` に合わせ、子は DEBUG でその値が真なら `demoScenarioClient.business` へ保存する。
- デモ開始は `startDemo(Seed)` とし、`reset(seed)` の結果を snapshot に入れてプロフィール画面へ進む。表示名は seed の仮名を初期値にする（foundation 2.1）。
- デモ用の操作（友達の申請、参加OK）は DEBUG のホームにだけ「デモ操作」として表示し、Release の View からは参照しない。
- デモ友達の申請を承認したときは、申請した1人だけを友達に加える。操作と友達の人数を一致させるため、ほかのデモ友達を同時に加えない。
- デモの自動提案は main の実装（`routingDemo` で所有者 `demo` だけをデモへ振り分ける、10.6）を使う。提案の到着と相手の参加OKの操作は DEBUG のホームの「デモ操作」に置き、提案への参加OKと確定はお知らせの提案カードで確認する（10.5）。提案を到着させる操作は、全体設定オン・今後の暇・提案してよい友達がそろい、未確定の提案がないときだけ表示する。

#### ProposalPermissionPickerFeature

| Field | Detail |
|-------|--------|
| Intent | 提案してよい友達をまとめて選び、変更分だけを保存する |
| Requirements | 14.3–14.6, 14.8, 14.9 |

**Contracts**: State [x] / Service [x]

```swift
@Reducer
struct ProposalPermissionPickerFeature {
    @ObservableState
    struct State: Equatable {
        var owner: String                       // 開いた時点の自動提案の所有者（userID または demo）
        var friends: [FriendProfile]            // 承認済み友達（表示名順）
        var saved: Set<UUID>                    // 保存済みの許可（snapshot.permits から作る）
        var selected: Set<UUID>                 // 画面上の選択
        var operationIDs: [UUID: UUID] = [:]    // 友達ごとの操作ID。再試行で同じ値を使う
        var isSaving = false
        var failedIDs: Set<UUID> = []
        var latestSnapshot: SchedulingSnapshot?  // 1人でも保存できたら最後の snapshot
        var proposalsEnabled: Bool              // 全体設定。親が自動提案の Action ごとに同期する
        var hasChanges: Bool { selected != saved }
        var allSelected: Bool
    }
    enum Action: Equatable {
        case toggled(UUID)
        case allToggled
        case saveTapped
        case saved(UUID, enabled: Bool, SchedulingSnapshot)  // 1人分の保存成功
        case saveFailed(UUID, SchedulingFailure)             // 1人分の失敗
        case saveFinished
        case enableTapped                              // 全体設定オフのときの「オンにする」
        case closeTapped
        case delegate(Delegate)
        enum Delegate: Equatable { case saved(SchedulingSnapshot?), enableProposals, authenticationInvalidated, close }
    }
}
```
- 開くとき：親が `automaticScheduling.snapshot` と `snapshot.friends` から `saved = friends.filter(snapshot.permits)` を作り、`selected = saved` で初期化する。snapshot がまだない場合は行を無効にして開かない。
- `toggled`・`allToggled` は `selected` だけを変える。保存中は受け付けない（14.3）。
- `saveTapped`：`hasChanges` かつ保存中でないときだけ、`selected` と `saved` の差分を `.permission(id, enabled)` の命令列にし、`AutomaticSchedulingEffects.execute` を友達ごとに順に呼ぶ（14.4）。並列にしないのは、Backend の自動処理が許可の変更ごとに走るため、途中の失敗で残りを止めずに結果を数えやすくするため。各命令の操作IDは `operationIDs[id]` を使い、成功したら削除する。
- 1人分が成功するたびに `saved` を更新する。全員成功したら `delegate(.saved(lastSnapshot))` を返して閉じ、親が `automaticScheduling(.refresh)` を送る。一部が失敗したら `failedIDs` に入れて画面を開いたまま「保存できなかった友達があります」と再試行を出し、選択は保持する（14.6）。`conflict`・`rejected` の友達は操作IDを捨て、再試行で新しい操作にする。`unauthorized` は `delegate(.authenticationInvalidated)` で親の既存の認証失効処理に任せて閉じる。
- `closeTapped`・戻る操作：保存せずに閉じ、未保存の選択を破棄する（14.4）。保存中は閉じず、戻るボタンも隠す。一部が保存済み（`latestSnapshot` あり）なら、親が閉じるときに `automaticScheduling(.refresh)` を送って設定の人数を最新にする。
- 全体設定がオフのとき（`proposalsEnabled == false`。開くときに snapshot から作り、親が自動提案の Action のたびに同期するため、「オンにする」の成功ですぐ消える）、View は選択の上に「自動提案がオフのため、オンにするまで提案は届きません」と「オンにする」を出す。「オンにする」は `delegate(.enableProposals)` で親が既存の `settings(true)` を送る（14.5）。
- View：`List` の各行はアイコン・表示名・選択の印（`checkmark.circle.fill` と「選択中」の読み上げ）で、行全体を44pt以上のボタンにする（14.3、14.9）。上部に「全員を選ぶ／全員を外す」、下部に固定の「保存」（変更がない間は無効）。フッターに、双方が選んだときだけ提案の対象になること、提案日時から共通の暇を推測される可能性があることを置く。相手の許可状態・暇・相手が自分を選んでいるかは表示しない（14.8）。
- 友達プロフィール：`SchedulingPermissionView` の代わりに「提案してよい友達に入っています／入っていません」と「提案してよい友達を選ぶ」の行を置き、`showPermissionPicker(.friendProfile)` で同じ選択画面を友達タブの NavigationStack に push する（14.7）。選択画面はどちらから開いても同じ State を使い、`permissionPickerOrigin` が一致する NavigationStack だけが表示する。

#### アカウント境界（AppFeature）
- `resetAccountScopedState` は、作成・返事・暇の編集画面、送信結果、参加OKのバナーと表示済みキー、操作IDの対応表、カレンダー・お知らせ・友達追加の表示、時間軸の選択に加え、`homeInvite`、`hostingDetailID`、`settingsPresented`、`permissionPicker` を消し、`hostingRevision` と `availabilityRevision` を進め、タブをホームに戻す。別アカウントへの切替、サインアウト、セッション失効、削除の受付、デモ開始で呼ぶ（12.1）。自動提案は main の既存処理で revision を進めて初期化する。
- お誘いの作成・返事・取消の Effect は開始時の `accountKey`（userID または `demo`）を結果 Action の `owner` に載せ、現在の `accountKey` と異なる結果は捨てる（12.2、main の実装のまま）。選択画面の保存結果は、画面が閉じられると TCA の Presentation が破棄し、開いていても `owner` が現在の自動提案の所有者と異なれば捨てる。
- 引き下げ更新 `homeRefreshed` は本番で友達・暇・お誘いの再読み込みと自動提案の `refresh` を、デモで Prototype の投影と自動提案の再取得をまとめて送る（2.8）。

## Data Models
- 業務データ（`AppSnapshot`、`Hosting` など）と Backend 契約は変更しない。
- 永続データは `FirstMatchRecord` だけで、端末内・アカウント別。`guide` を削除し、`inviteCodeShared`・`lastMeeting`・`seenParticipationKeys` を残す。個人の時刻、表示名、友達 ID を平文で保存しない（参加OKの既読キーは ID と区間から作る識別子）。
- 誘うカードの選択 `HomeInviteSelection` と選択画面の未保存の選択は画面状態で、保存しない。
- `HostingMode` の `displayName`（オンライン／会う）は既存のまま。rawValue（「オンライン」「オフライン」）は変えない。

## Error Handling
- お誘いの作成失敗：`hostingCreationFailed` で子の `submissionFailed` を送り、作成画面を開いたまま入力を保持してエラーを画面下部に表示する（6.5）。誘うカードの選択も残す。
- 返事の失敗：返事画面に表示して選択を保持する（7.10）。競合（version 不一致）は既存どおり再取得し、最新状態で画面を作り直す。
- お誘い一覧の取得失敗：ホームのやること・お誘い中、予定タブのお誘いの区分に再試行を表示する。アラートは出さない（11.4）。
- 詳細を開いているお誘いが再取得で消えた・終了した：詳細に状態を文で示し、取消を出さない。
- 選択画面の保存の失敗：保存できた友達は `saved` に反映し、失敗した友達を残して再試行を出す。版競合・拒否は既存の `AutomaticSchedulingFeature` と同じく最新状態を再取得し、選択を保持する（14.6）。
- 提案の操作の失敗：お知らせの `SchedulingStatusView` が再試行を出す（main のまま）。
- 端末内記録の読み書き失敗：既定値（`FirstMatchRecord()`）として扱う。コード共有済みの表示が戻ることは許容する。

## Testing Strategy
- Domain（Swift Testing、固定カレンダー `Asia/Tokyo`）
  - `TimeCandidatePolicy`：16:00 で3候補、19:30 で今夜が 19:45 開始、21:10 で今夜が除外、土曜当日の扱い、14日上限、暇候補が募集中と重なると除外、最大2件（既存のまま）。
  - `ReplyChoicePolicy`、`ParticipationNoticeDetector`、`HostingPolicy.everyoneAvailable`：既存のまま。
  - `FirstMatchRecord`：`guide` キーを含む旧 JSON を読めて、ほかの項目が保たれる。
- 投影
  - `HomeDashboard.make`：区分順、空区分の非表示、やることの並び（申請 → 返事の開始順）、回答済みのお誘いがホームに出ない、友達0人で `connectFriends`（共有前後）、友達ありで `invite` と候補、お誘い中の並び、件数、非公開項目を含まないこと。
  - `HomeDashboard.make`：提案は区分と行を作らず件数にだけ数え、回答済み・開始後の提案は数えない。
  - `PlansDashboard.make`：3区分の順、返事したお誘いの範囲（accepted・declined、終了前）、暇の並びと `busyIDs`。
  - `HomeInviteSelection`：不足項目の順、全員外すと時間も外れる、`reconcile` で外れた友達と消えた候補を除く、`invitationStart` の値。
- Reducer（TestStore）
  - `InvitationComposerFeature`：`.home` からの初期化と要約、`.home(custom)` で日時の選択欄を開く、「変える」で区分を展開、不足項目の順（friends → time）、友達・候補・範囲からの初期化、前回の会い方、競合時の送信無効化、入力変更で operationID 更新。
  - `InvitationReplyFeature`：既存のまま。
  - `AppFeature`
    - 誘うカードの選択から作成画面が開く（タブは変わらない）。
    - 作成成功で送信結果表示・前回値保存・選択のリセット、作成失敗で画面と選択の保持。
    - `showHostingDetail` と取消成功で詳細が閉じる。
    - `showSettings`、ログアウトでの設定シートと選択画面の終了。
    - `ProposalPermissionPickerFeature`：初期化（保存済みの許可）、選択と全員の切替、変更がないと保存しない、差分だけを友達ごとに送る、全員成功で delegate と閉じる、一部失敗で選択と失敗の保持・同じ操作IDで再試行、保存中の切替と閉じる操作の無視、全体オフのときの「オンにする」。
    - 暇の登録シートがデモで Prototype へ保存される。
    - 返事 delegate から既存 Action への変換、参加OK検出でバナーと件数。
- デモ経路（Integration）
  - `startDemo(.noFriends)` → プロフィール保存成功 → コード共有 → デモ申請承認 → 誘うカードで友達と候補を選んで作成 → デモ参加OK → お誘い中の人数と詳細の表示、までを Prototype シナリオで通す（10.1〜10.3）。
  - `startDemo(.withFriends)` でやることから返事し、予定タブの返事したお誘いに移る。
  - `startDemo(.withFriends)` で設定シートから自動提案をオンにし、選択画面で友達を選んで保存 → デモ操作で提案が届く → お知らせの件数 → 提案に参加OK → 相手の参加OK → お知らせで確定、までを通す（10.5）。
- 構成：Release 構成のビルドに `HimatchPrototypeScenario` と `DemoScenarioClient` が含まれないことをビルド設定の検査で確認する（10.4）。
- UI 確認：Simulator で友達0人・誘うカード・送信・やることからの返事・お誘いの詳細・予定タブ・設定シート・選択画面・友達プロフィールを撮影し、Dynamic Type の最大サイズと VoiceOver の読み上げ文言を確認する（11.x）。

## 既存仕様への反映
実装の最初の作業として、[調査記録](research.md#既存仕様への反映対象)の表に沿って ios-app-foundation（3.1）、ios-availability（1 の注記、2.1）、ios-hosting（6.1）、ios-app-integration（1.1、1.2、3.2）、automatic-friend-scheduling（6.4：提案と予定はお知らせ、全体設定は設定シート、友達別の許可は選択画面）の要件本文を更新し、各仕様の設計・タスクの承認状態を sync の規約で再評価する。plan-confirmation の設計の「iOS：ホームと表示」は、この設計の区分名（`TodoItem`、`HomeDashboard.Section`、`PlansDashboard.Section`、`HostingDetailView`）に合わせて同期する。

## 実装で確定した事項
旧ベース（退避ブランチ）での実装で確定した事項。main の上での作り直しでも引き継ぐ。
- `TimeCandidate.range` は Domain に置くため `TimeIntervalRange` とした（`QuarterRange` は Presentation の型）。作成画面では受け取り時に `QuarterRange` へ変換する。
- `FirstMatchLocalStore` は `firstMatchAccountKey` などのキャッシュを持たず、各アクション後に記録を読み、変化がある場合だけ State を更新する。変更は即時保存する。
- DEBUG デモでは Prototype が全体の投影を返すため、回答・取消の結果は投影全体を適用する。Prototype のお誘い作成は Backend と同じく候補区間を本人の暇へ OR 登録する。デモ開始時に端末内の記録を消す。
- `FlowLayout` は子要素をコンテナ幅に収め、最大の Dynamic Type でもチップがカードからはみ出さない。
- 誘うカードの選んだ時間は、候補を作り直すたびに `TimeCandidate.id` と開始・終了で照合する。`TimeIntervalRange` は生成ごとに別の `id` を持つため、値の比較では一致しない。
- 送信結果のボタンは「閉じる」とする。作成画面はどのタブからも開き、送信後もタブを変えないため。
- タブを切り替えると `hostingDetailID` を消し、お誘いの詳細を閉じる。詳細は開いたタブの NavigationStack に属する。
