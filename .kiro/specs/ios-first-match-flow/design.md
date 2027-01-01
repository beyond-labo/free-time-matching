---
type: Design
title: "iOS はじめてのお誘い動線の設計"
description: "ホームと予定タブの投影、誘うカード、タブ構成、お誘い作成と返事の子機能、お誘いの詳細、参加OK検出、端末内記録、お誘いのヒントと通知の区分の置き場所、アカウント境界、DEBUGデモの接続"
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
    - .kiro/specs/invitation-hints/design.md
    - .kiro/specs/notification/design.md
    - .kiro/specs/backend-safety/design.md
    - .kiro/steering/product.md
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
    - apps/ios/Himatch/Hosting/Domain/TimeCandidatePolicy.swift
---

## 第一段階での適用（2026-12-06 改訂）

自動提案（automatic-friend-scheduling）はお誘いのヒントに置き換えた。この設計は、ヒントを誘うカードの「合いそう」と「いつ？」の時間候補に、通知を設定シートの区分に置く場所だけを持つ。ヒントの対象・計算・取得・表示の部品は [お誘いのヒント](../invitation-hints/design.md)、通知の許可・登録・開封と設定の区分の中身は [通知](../notification/design.md)、ブロック・通報は [Backend ブロック・通報](../backend-safety/design.md) を正本とする。画面の説明は短い一文と i ボタンに畳む（[product.md](../../steering/product.md)「画面の簡潔さ」）。
既存タスクのチェックは記載された既存契約の証拠であり、ヒント・通知・安全の新しい達成を示さない。

# Design Document

## Overview
**Purpose**: 初回利用者が起動から最初の参加OKまでを画面の案内だけで進められるよう、ホームの構成、お誘いの開始経路、作成入力、返事の操作、参加OKの受け取り表示を作り直す。2026-11-23 の見直しで、ホームを「やること」と誘うカード（だれと → いつ）に絞り、暇・お誘い・予定の一覧を予定タブへ移す。
**Users**: ホストとして友達を誘う利用者、招待されて返事をする利用者、DEBUG デモで動線を確認する開発者・評価者。
2026-12-06 に、ホストの暇と友達の暇が重なる時間を誘うカードの中にだけ「合いそう」として示し、そこから普通のお誘いを始められるようにする。お知らせ、予定タブ、設定シート、友達プロフィールにはヒントを出さない。
**Impact**: タブをホーム・予定・友達に変え、設定をホーム上部の自分のアイコンから開くシートにする。`HomeDashboard` の区分を「やること」・決まった予定・誘うカード（友達0人では友達をつなげる案内）・お誘い中に置き換え、予定タブの投影 `PlansDashboard` を追加する。main の3段階の案内（`FirstMatchProgress.evaluate`・`FirstMatchStep`）と、固定の主操作、ホームの時間候補区分・暇の区分を削除する。お誘い作成画面の順番を「だれと → いつ」にし、誘うカードから開いたときは要約表示にする。自分のお誘いの詳細を独立した画面にする。誘うカードに invitation-hints の「合いそう」の区分とヒントの時間候補を置き、設定シートに notification の通知の区分を置く。Backend API、`HimatchClient` の業務契約、Backend の保存形式はこの仕様では変えない（ヒント由来の記録 `origin` は invitation-hints と backend-hosting が持つ）。

### Goals
- 要件 1〜13 と 15 を、既存の Hosting・Availability・Friendship の UseCase と Backend 契約、invitation-hints と notification の iOS 部品のまま満たす。
- 純粋な判定（時間候補、返事の選択肢、全員そろう時間、ホームと予定タブの区分、誘うカードの不足項目）を Domain / 投影関数に置き、Swift Testing で単体検証できるようにする。
- `AppFeature` の肥大化を止める。お誘い作成と返事は子機能のまま、誘うカードの選択は小さな値型と少数の Action に限る。

### Non-Goals
- 友達の暇の公開・照合、予定確定（plan-confirmation が所有）、Push、Backend の新 API、サーバー側の既読管理。
- お誘いのヒントの対象判定・計算・取得、`origin` の記録、暇の意味づけの説明と確認（invitation-hints）。通知の許可・端末登録・開封（notification）。ブロック・通報（backend-safety、iOS は ios-safety-settings）。
- 時間軸（`HomeTimelineView` と配下）の操作仕様の変更。置き場所だけを予定タブへ変える。
- 設定画面の項目と挙動（ios-safety-settings が所有）。開き方だけを変える。
- Siri・ショートカットの Intent 名と語句。
- Android。

## Boundary Commitments

### This Spec Owns
- タブの構成（ホーム・予定・友達）と、設定をホームの自分のアイコンから開く経路（13.1）。
- ホーム投影 `HomeDashboard`：区分の有無と順序、「やること」の行、お知らせ件数、誘うカードへのヒントの受け渡し（2.1、2.2、2.5、2.6、2.9、3.1、3.3、15.1、15.2）。
- 予定タブの投影 `PlansDashboard`：区分の有無と順序（13.2〜13.4）。
- 誘うカードの選択状態 `HomeInviteSelection` と不足項目、ヒントからの選択（4.1、4.2、4.5〜4.7、15.5）。
- 友達がいないときの案内とコード共有済みの記録（3.1〜3.5）。
- 時間候補の生成規則 `TimeCandidatePolicy`（4.2〜4.4）。
- お誘い作成の画面状態 `InvitationComposerFeature`：入力、要約表示、検証メッセージ、会い方の前回値、暇の属性競合の確認（5.x、4.5、4.8、4.9）。
- 自分のお誘いの詳細画面 `HostingDetailView`（2.5、6.3、6.4、8.2〜8.4）。
- 返事の画面状態 `InvitationReplyFeature` と選択肢の規則 `ReplyChoicePolicy`（7.2〜7.7、7.10）。
- 参加OKの新着検出 `ParticipationNoticeDetector` と既読記録（8.1）。
- 全員そろう時間の算出 `HostingPolicy.everyoneAvailable`（8.3）。
- アプリ内のお誘い関連の文言（9.1）。
- DEBUG デモの開始状態の選択、デモ友達の参加OK、デモのヒントを誘うカードで確かめる経路、Prototype シナリオの Release 除外（10.x）。
- お誘いのヒントと通知の区分の置き場所（15.x）：誘うカードの「合いそう」と時間候補、設定シートの通知の区分、ヒントと許可を置かない画面。
- アカウント境界での画面状態の破棄と、境界をまたいだ結果の破棄（12.x）。

### Out of Boundary
- 募集の作成・回答・取消の API 呼び出し、operationID と expectedVersion、競合時の再取得は既存の `AppFeature` のハンドラと `HimatchClient` のまま（ios-hosting 7.x）。子機能は `HostingDraft` と回答内容を delegate で返すだけにする。
- ヒントの取得・状態・再取得の契機、`InvitationHintPolicy`、`MatchHintSection` の表示と i ボタンの説明、`HostingDraft.origin` の判定、`AvailabilityMeaning` と1度だけの確認、自動提案の画面と状態の削除（invitation-hints）。この仕様は部品を置く場所と、選択・作成画面への受け渡しだけを持つ。
- 設定シートの通知の区分 `NotificationSettingsSection` の中身と、通知を開いたときの処理（notification、対応表は ios-app-integration）。
- 友達プロフィールの通報・ブロックの接続先（ios-safety-settings、backend-safety）。
- 決まった予定の表示内容、「予定を決める」の行と画面（plan-confirmation）。この仕様は区分の置き場所と、投影に区分を足せる形だけを用意する。plan-confirmation の実装前は該当区分と行を作らない。
- 暇の OR 統合・検証・区間削除は Availability の既存 Policy と Adapter。
- 招待コードの表示・共有・入力・申請は Friendship の既存画面（`AddFriendView`）を再利用する。
- 設定画面 `SettingsView` の中身は ios-safety-settings と ios-app-foundation のまま。
- 配信人数・未回答者・見送りを出さない表示の契約は ios-hosting 2.x の既存契約に従い、この仕様で新しい情報を取得しない。

### Allowed Dependencies
- Presentation → Application / Domain（既存方針）。新しい子 Reducer は `AppFeature` から Scope で合成し、delegate Action で結果を返す。
- `FirstMatchLocalStore` は Application の Port とし、UserDefaults 実装を Infrastructure、注入を Composition に置く。
- Domain の新規型は Foundation だけに依存する。

### Revalidation Triggers
- `Hosting`・`Participation`・`HostingInvitation` の形や `isHostedByMe` の意味が変わったとき（ホーム・予定タブの区分と参加OK検出が依存）。
- plan-confirmation が `Hosting` に予定（`plan`）と結果（`outcome`）を加えたとき（決まった予定の区分と「予定を決める」の行を投影に足す）。
- `HostingDraft` の項目や `availabilityMetadata` の扱いが変わったとき（作成子機能が依存）。
- invitation-hints の `HintSnapshot`・`InvitationHintPolicy`・`TimeCandidate.Kind.hint`・`MatchHintSection` の入出力、件数の上限が変わったとき（誘うカードと時間候補が依存）。
- notification の `NotificationSettingsSection` の置き方や依存が変わったとき（設定シートが依存）。
- `AvailabilityPolicy` の14日・15分境界の規則が変わったとき（時間候補と日時選択が依存）。
- ios-hosting 2.x の表示しない情報の契約が変わったとき。

## Architecture

### Existing Architecture Analysis
- 旧構成（2026-12-05 の実装、main）: 自動提案をお知らせの「自動提案と予定」、設定シートの自動提案の区分、提案してよい友達の選択画面、友達プロフィールの行に置き、件数に未回答の提案を数え、DEBUG のホームに提案のデモ操作を置いている。これらは invitation-hints の iOS の削除で消える（invitation-hints Requirement 7.1）。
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
    HomeView --> MatchHintSection
    HomeView --> HostingDetailView
    HomeView --> SettingsSheet
    SettingsSheet --> NotificationSettingsSection
    MainTabView --> InboxView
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
    AppFeature --> InvitationHintsState
    HomeDashboard --> InvitationHintPolicy
    HomeDashboard --> TimeCandidatePolicy
    HomeDashboard --> HostingPolicy
    PlansDashboard --> HostingPolicy
    InvitationComposerFeature --> TimeCandidatePolicy
    InvitationReplyFeature --> ReplyChoicePolicy
```

- 採用パターン：既存の TCA 親子合成と Domain の純粋関数。ホームと予定タブは状態を持たない投影関数（`HomeDashboard.make`、`PlansDashboard.make`）で描画データを作る。
- 子 Reducer は作成と返事の2つのまま。誘うカードの選択は Reducer を作らず、`AppFeature` の値型 `HomeInviteSelection` と4つの Action（ヒントの選択を含む）で扱う。選択は送信成功で消え、永続化しない。
- 作成・返事・暇の登録のシートは `MainTabView` に移し、どのタブからでも同じシートを開けるようにする（予定タブの暇から誘う、Siri からの暇の登録）。
- ヒントの状態（`invitationHints: HintSnapshot?`）と再取得は invitation-hints が `AppFeature` に加える。この仕様の投影と選択は、その状態を値として受け取るだけにする。図の `InvitationHintsState`・`InvitationHintPolicy`・`MatchHintSection`・`NotificationSettingsSection` は invitation-hints と notification の部品である。
- 自分のお誘いの詳細は `AppFeature.State.hostingDetailID` で開く push 画面とし、ホームと予定タブの両方の NavigationStack から同じ View を使う。
- Steering 準拠：入力の再要求をしない（誘うカード・ヒント・候補・友達・範囲の引き継ぎ）、安全な初期値（未選択）、意思が変わる項目だけ確認（会い方、属性競合）、常時の説明は短い一文までにし、補足は i ボタンに畳む（product.md「画面の簡潔さ」）。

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
│   │       ├── HimatchPrototypeScenario.swift  # #if DEBUG。seed 2種、デモのヒント（invitation-hints 9 が加える）
│   │       └── DemoScenarioClient.swift        # DEBUG のデモ専用 client（申請の承認で申請者1人だけをつなぐ）
│   └── Presentation/
│       ├── Home/
│       │   ├── HomeDashboard.swift             # ホーム区分の投影、やることの行、お知らせ件数（作り直し）
│       │   ├── HomeInviteSelection.swift       # 新規：誘うカードの選択と不足項目、ヒントからの選択（値型）
│       │   ├── HomeSectionViews.swift          # やること、誘うカード（「合いそう」を含む）、友達をつなげる案内、お誘い中の行（作り直し）
│       │   ├── HostingDetailView.swift         # 新規：自分のお誘いの詳細（帯、参加者、全員そろう時間、取消）
│       │   ├── CandidateTimeBar.swift          # 候補の帯と参加時間の重ね表示（変更なし）
│       │   └── AvailabilityCalendarView.swift  # 時間軸の二次画面（予定タブから開く）
│       ├── Plans/
│       │   ├── PlansDashboard.swift            # 新規：予定タブの区分の投影
│       │   └── PlansView.swift                 # 新規：予定タブ（お誘い中、返事したお誘い、あなたの暇、カレンダーへの入口）
│       └── Screens/HomeView.swift              # 新しい区分の描画、上部の自分のアイコンとお知らせ
└── Hosting/
    ├── Domain/
    │   ├── TimeCandidatePolicy.swift           # 時間候補の生成（ヒントの候補を先頭に置く引数は invitation-hints が加える）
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
- 誘うカードと設定シートに置く部品のファイルは、`InvitationHints/`（`MatchHintSection`、`InvitationHintPolicy`、`AvailabilityMeaning`）と `App/Presentation/DesignSystem/InfoButton.swift` を invitation-hints、`Notification/Presentation/View/NotificationSettingsSection.swift` を notification が作る。

### Modified Files
- `App/Presentation/AppFeature.swift`
  - `Tab` を `home`・`plans`・`friends` に変える。
  - `settingsPresented`、`hostingDetailID`、`homeInvite: HomeInviteSelection` を追加する。
  - Action に `showSettings(Bool)`、`showHostingDetail(UUID?)`、`inviteFriendToggled(UUID)`、`inviteTimeSelected(HomeInviteSelection.Time)`、`inviteHintSelected(InvitationHint)`、`inviteTapped` を追加する。
  - `primaryActionTapped`・`dismissGuide` と、`FirstMatchProgress` による案内完了の保存を削除する。
  - `startInvitation` は開いたタブを変えない。`hostingCreated` で `homeInvite` を空に戻す。
  - `cancelHosting` 成功時に、詳細画面が取り消したお誘いを指していれば閉じる。
- `App/Presentation/AppFeature.swift`（ヒント・通知と境界）
  - `resetAccountScopedState` に `homeInvite`、`hostingDetailID`、`settingsPresented` と、invitation-hints が加えるヒントの状態を加える（12.1）。
  - 暇の登録シートを開くとき `usesDemoScenario = isDemo` を設定する（10.1）。
- `App/Presentation/AppView.swift`
  - `MainTabView` をホーム・予定・友達の3タブにする。
  - 作成・返事・暇の登録・お知らせ・送信結果のシートを `HomeView` から移す。
  - 設定は `settingsPresented` のシートで `SettingsView` を開き、notification の `NotificationSettingsSection` を置く（15.3）。
  - 友達プロフィールとお知らせに、ヒントと許可の表示・操作を置かない（15.2、15.4）。
  - 登録前画面の暇の説明を、invitation-hints の一文（登録した暇の日時は友達に見える）と i ボタンに置き換え、お誘いで内容と参加OKした時間が伝わることは「友達を誘う」「参加OKで集まる」の段階の短い説明で示す（1.2）。
- `App/Presentation/Screens/HomeView.swift`
  - 新しい `HomeDashboard` の区分を描画し、誘うカードの「だれと遊ぶ？」の上に `MatchHintSection` を置く（15.1）。
  - `safeAreaInset` の主操作と、時間軸の `navigationDestination` を削除する。
  - 上部の先頭に自分のアイコンと表示名（設定を開く）、末尾にお知らせを置く。長い表示名は幅を制限して末尾を省略し、設定とお知らせが「…」に畳まれないようにする（2.6、13.1）。
  - `hostingDetailID` の `navigationDestination` を加える。
- `Hosting/Presentation/Reducer/InvitationComposerFeature.swift`
  - `InvitationStart.home(friendIDs:time:)` を追加する。
  - State に `summary: Summary?` を追加し、`Action.editWhoTapped`・`editWhenTapped` で要約を解く。
- `Hosting/Presentation/View/InvitationComposerView.swift`
  - 区分の順を「だれと」「いつ」にする。
  - 要約表示中は、選んだ友達と時間を1枚のカードで示し、項目ごとに「変える」を置く。
- `Availability/Presentation/Reducer/AvailabilityEditorFeature.swift`：`usesDemoScenario` が真なら DEBUG でデモの client へ保存する。
- 自動提案の画面・状態・デモ・テスト（お知らせの「自動提案と予定」、設定シートの自動提案の区分と選択画面、友達プロフィールの行、件数への加算、`AutomaticScheduling/**`）の削除は invitation-hints（Requirement 7.1）が行う。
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
    Note over A: ホーム表示・前面復帰・お知らせ表示・引き下げで reloadHostings
    A->>B: loadHostings()
    B-->>A: hostings, invitations
    A->>A: ParticipationNoticeDetector.newNotices
    A-->>H: バナー、件数、お誘い中の行の参加OK人数
    H->>A: showHostingDetail(hostingID)
    A-->>H: HostingDetailView（名前、時間、帯、全員そろう時間）
```

- 参加OKの検出は Push を使わず、既存の取得経路の結果を差分判定する。取得のきっかけは、ホームが表示されたとき（`task`）とアプリが前面に戻ったとき。お誘いの詳細は引き下げでも更新できる（`homeRefreshed`）。
- 友達関係も同じ2つのきっかけと、友達タブへ切り替えたときに `autoReloadFriendships` で取り直し、相手の申請と承認を手動の更新なしで出す。友達の通信は1つずつで、後の取得が前の通信を取り消すため、`isLoading` の間（申請・承認・照会などの送信中）は自動の取得をしない。友達タブは引き下げでも更新できる。
- 既読キーの保存はバナーを表示したとき、またはお知らせを開いたときに行う。
- 「ほかの日時」を選んで誘うと、作成画面は日時の選択欄を開いた状態で始まる（4.5）。
- ヒントから始めるときは、最初の2つの Action の代わりに `inviteHintSelected(hint)` を送る。その友達1人とヒントの時間が選ばれ、以降は同じ流れで作成画面が開く（15.5）。作成の成功後のヒントの再取得は invitation-hints の契機に従う。

### ホームの区分の切り替わり

```mermaid
stateDiagram-v2
    [*] --> connect: 承認済み友達0人
    connect --> connectWaiting: 招待コードを共有した
    connectWaiting --> invite: 友達が1人以上
    connect --> invite: 友達が1人以上
    invite --> invite: お誘いを送った（お誘い中の行が増える）
```

- `connect` と `connectWaiting` は誘うカードの位置に案内を出す（3.1、3.2）。共有済みかは端末内の `inviteCodeShared` で判定し、`InviteShareButton` が共有の完了を受け取ったときだけ記録する（共有をやめたときは記録しない）。届いた申請がある間は「やること」に出るため、待機の表示を出さない。
- 段階数や完了数の表示、閉じる操作、完了の記録はない（3.4）。

## Requirements Traceability
| Requirement | Summary | Components | Interfaces | Flows |
|-------------|---------|------------|------------|-------|
| 1.1–1.3 | 登録前の3段階と、暇とお誘いで伝わることの説明 | OnboardingView（AppView）、InfoButton・AvailabilityMeaning（invitation-hints） | — | — |
| 2.1, 2.2, 2.7 | ホームの区分順とやることの行 | HomeDashboard、HomeSectionViews | `HomeDashboard.make`、`TodoItem` | — |
| 2.3 | 時間軸と暇の一覧を予定タブへ | PlansView、AvailabilityCalendarView | `showCalendar`、既存 HomeTimelineFeature | — |
| 2.4 | 誘う入口をホームで1か所に | HomeDashboard、HomeView | — | — |
| 2.5 | お誘い中の行と詳細 | HomeSectionViews、HostingDetailView | `showHostingDetail` | 誘うカードのフロー |
| 2.6 | お知らせ件数 | HomeDashboard | `noticeCount` | — |
| 2.8 | 引き下げ更新（ヒントを含む） | HomeView、PlansView、AppFeature | `homeRefreshed` | — |
| 2.9, 15.2 | ヒントを誘うカードの外に出さない | HomeDashboard、PlansDashboard、InboxView、SettingsView、FriendProfileView | — | — |
| 3.1–3.3 | 友達がいないときの案内と待機 | HomeDashboard、HomeSectionViews、FirstMatchLocalStore | `Section.connectFriends(codeShared:)` | 区分の切り替わり |
| 3.6, 3.7 | 承認待ちの相手と、待つ間の暇の登録 | HomeDashboard、HomeSectionViews | `connectFriends(codeShared:requested:)`、`AvailabilityCue` | 区分の切り替わり |
| 3.8 | 招待の文 | InviteLink（ios-friendship） | `shareMessage` | — |
| 3.4 | 進み具合の案内を出さない | HomeDashboard | — | 区分の切り替わり |
| 3.5 | 友達の暇登録状況・配信人数・未回答者を出さない | HomeDashboard | — | — |
| 4.1, 4.6 | 友達の選択と不足項目 | HomeInviteSelection、HomeSectionViews | `inviteFriendToggled`、`missingItem` | 誘うカードのフロー |
| 4.2–4.4, 4.7 | 時間候補と暇の候補の区別 | TimeCandidatePolicy、HomeSectionViews | `TimeCandidatePolicy.candidates` | — |
| 4.5 | 選択を引き継いで作成画面を開く | AppFeature、InvitationComposerFeature | `InvitationStart.home` | 誘うカードのフロー |
| 4.8, 4.9 | 友達・範囲からの開始 | AppFeature、InvitationComposerFeature | `InvitationStart.friend`、`.range` | — |
| 4.10, 4.11 | ヒントがないときの暇の登録の案内 | HomeDashboard、HomeSectionViews、AppFeature | `AvailabilityCue`、`registerAvailabilityTapped`、`hasLoadedAvailability` | — |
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
| 7.12 | 参加OKの送信結果 | InvitationAcceptedView、AppFeature | `State.acceptedInvitation` | — |
| 8.1 | 新着の一時表示と件数 | ParticipationNoticeDetector、ParticipationNoticeBanner | `newNotices` | 誘うカードのフロー |
| 8.2–8.5 | 人数・参加者・全員そろう時間・予定の持ち出し | HomeSectionViews、HostingDetailView、HostingPolicy | `everyoneAvailable` | — |
| 9.1–9.3 | 用語とタイムゾーン | 文言変更の対象ファイル、HostingMode.displayName | — | — |
| 10.1–10.4 | DEBUG デモ | DemoScenarioClient、HimatchPrototypeScenario、AppFeature | `DemoScenarioClient` | — |
| 10.7 | デモのヒントから参加OKまで | DemoScenarioClient、HimatchPrototypeScenario（ヒントの処理は invitation-hints 9）、MatchHintSection | `DemoScenarioClient.hints`、`simulateAcceptance` | 誘うカードのフロー |
| 11.1–11.4 | アクセシビリティと読み込み | HomeSectionViews、PlansView、CandidateTimeBar | `accessibilityLabel` 文言 | — |
| 12.1–12.3 | アカウント境界 | AppFeature | `resetAccountScopedState`、結果の `owner` | — |
| 13.1 | 3タブと設定の開き方 | MainTabView、HomeView、AppFeature | `Tab`、`showSettings` | — |
| 13.2–13.4 | 予定タブの区分、暇、詳細と返事 | PlansDashboard、PlansView | `PlansDashboard.make`、`showHostingDetail`、`openReply` | — |
| 15.1 | 「合いそう」とヒントの時間候補 | HomeDashboard、HomeSectionViews、MatchHintSection・InvitationHintPolicy（invitation-hints）、TimeCandidatePolicy | `Section.invite(matchHints:candidates:)`、`TimeCandidate.Kind.hint(friendID:)` | — |
| 15.3 | 設定シートの通知の区分 | SettingsView（シート）、NotificationSettingsSection（notification） | — | — |
| 15.7 | 登録・ログイン直後の通知のモーダル | MainTabView、NotificationIntroSheet（notification） | `State.notificationIntro` | — |
| 15.6 | 通知を勧めるカード | HomeView、NotificationPromptCard（notification） | `State.notificationPrompt` | — |
| 15.4 | 友達プロフィールに許可を置かない | FriendProfileView（AppView） | — | — |
| 15.5 | ヒントから作成画面を開く | HomeInviteSelection、AppFeature、InvitationComposerFeature | `inviteHintSelected`、`InvitationStart.home` | 誘うカードのフロー |
| 16.1–16.6 | 最初の友達のシート | FirstFriendMoment、FirstFriendSheet、AppFeature、FirstMatchRecord | `State.firstFriend`、`FirstFriendMoment.offer` | — |
| 17.1–17.10 | 予定をカレンダーとほかのアプリへ渡す | PlanHandoffSection、CalendarEventEditor、PlanCalendarFile、HostingDetailView、InvitationReplyView、InvitationAcceptedView | `PlanHandoff` | — |

## Components and Interfaces

| Component | Domain/Layer | Intent | Req Coverage | Key Dependencies | Contracts |
|-----------|--------------|--------|--------------|------------------|-----------|
| TimeCandidatePolicy | Hosting/Domain | 時間候補の生成 | 4.2–4.4, 15.1 | AvailabilityPolicy (P0) | Service |
| ReplyChoicePolicy | Hosting/Domain | 返事の選択肢と範囲検証 | 7.2, 7.3 | — | Service |
| ParticipationNoticeDetector | Hosting/Domain | 参加OKの新着判定 | 8.1 | — | Service |
| HostingPolicy.everyoneAvailable | Hosting/Domain | 全員そろう時間 | 8.3 | — | Service |
| FirstMatchLocalStore | App/Application Port | 端末内記録 | 3.2, 5.5, 8.1 | UserDefaults (P0) | Service, State |
| HomeDashboard | App/Presentation | ホーム区分の投影 | 2.1, 2.2, 2.4–2.7, 2.9, 3.1–3.5, 4.10, 4.11, 7.1, 15.1, 15.2 | TimeCandidatePolicy (P0), InvitationHintPolicy (P0) | State |
| HomeInviteSelection | App/Presentation | 誘うカードの選択 | 4.1, 4.2, 4.5, 4.6, 15.5 | TimeCandidate (P0), InvitationHint (P0) | State |
| PlansDashboard | App/Presentation | 予定タブの区分の投影 | 2.3, 2.9, 7.8, 13.2–13.4 | — | State |
| HostingDetailView | App/Presentation | 自分のお誘いの詳細 | 2.5, 6.3, 6.4, 8.2–8.4 | HostingPolicy (P0) | — |
| InvitationComposerFeature | Hosting/Presentation | お誘い作成 | 4.5, 4.8, 4.9, 5.x, 6.5 | TimeCandidatePolicy (P0), AvailabilityPolicy (P0) | State |
| InvitationReplyFeature | Hosting/Presentation | 返事 | 7.2–7.8, 7.10 | ReplyChoicePolicy (P0) | State |
| DemoScenarioClient | App/Infrastructure（DEBUG） | デモ client と操作 | 10.1–10.4, 10.7 | HimatchPrototypeScenario (P0) | Service |
| タブとホーム・予定タブ・設定の View 群 | Presentation | 表示 | 1.x, 2.x, 6.x, 8.x, 9.x, 11.x, 13.1, 15.3, 15.4 | 上記、MatchHintSection (P0)、NotificationSettingsSection (P0) | — |

### Hosting / Domain

#### TimeCandidatePolicy

| Field | Detail |
|-------|--------|
| Intent | 現在時刻と本人の暇から、ホームと作成画面の時間候補を生成し、ヒントの候補を先頭に置く |
| Requirements | 4.2, 4.3, 4.4, 15.1 |

**Contracts**: Service [x]

```swift
struct TimeCandidate: Equatable, Identifiable, Sendable {
    enum Kind: Equatable, Sendable {
        case tonight, tomorrowNight, saturdayAfternoon, availability(UUID)
        case hint(friendID: UUID)                     // invitation-hints が加える
    }
    var id: String          // kind から決まる安定 ID
    var kind: Kind
    var range: QuarterRange
}

enum TimeCandidatePolicy {
    static func candidates(
        now: Date,
        calendar: Calendar,
        availability: [AvailabilitySlot],
        activeHostingRanges: [TimeIntervalRange],
        hints: [TimeCandidate] = []                   // InvitationHintPolicy.timeCandidates の結果
    ) -> [TimeCandidate]
}
```
- `hints` は `InvitationHintPolicy.timeCandidates`（選んだ友達のヒント、最大2件）の結果をそのまま先頭に置き、下の規則で作る既存の候補を残す（15.1、invitation-hints 4.3）。件数と並びは invitation-hints が決める。ヒントの候補は View で「○○さんも空いていそう」と表示する。`hints` が空なら従来どおり。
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
    var notificationPromptDeclined = false
    var notificationIntroShown = false
    var awaitingFirstFriend = false           // 友達0人を確認済み。次の友達が最初の友達（16.1）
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
- `guide` を削除する。既存端末の JSON に残る `guide` キーは、`Decodable` が無視するため移行処理は不要。後から加えた項目がない旧 JSON も読めるよう、`init(from:)` で欠けた項目を既定値にする。
- `accountKey` は認証済みの内部 userID、デモは固定値 `demo`。表示名を鍵にしない。
- UserDefaults のキーは `firstMatch.<accountKey>`、値は JSON。ログアウトでは消さず、アカウント削除受付時に `remove` する。
- 読み書きは同期で軽量なため Effect にせず Reducer から依存として呼ぶ（テストではメモリ実装を注入）。

### App / Presentation

#### HomeDashboard

| Field | Detail |
|-------|--------|
| Intent | ホームの区分、やることの行、お知らせ件数、誘うカードのヒントを作る |
| Requirements | 2.1, 2.2, 2.4–2.7, 2.9, 3.1–3.5, 4.10, 4.11, 7.1, 15.1, 15.2 |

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
        case invite(matchHints: [InvitationHint], candidates: [TimeCandidate])
        case connectFriends(codeShared: Bool, requested: [FriendProfile] = [])
        case openInvitations([Hosting])
    }
    enum AvailabilityCue: Equatable { case register, noMatchYet, registerWhileWaiting, readyWhileWaiting }
    var sections: [Section]
    var noticeCount: Int
    var availabilityCue: AvailabilityCue?     // 「合いそう」の代わりに出す案内

    static func make(
        snapshot: AppSnapshot,
        hints: HintSnapshot?,                 // invitation-hints の状態。取得失敗・未取得は nil
        selectedFriendIDs: [UUID],            // 誘うカードの選択（ヒントの時間候補に使う）
        availabilityKnown: Bool,              // 自分の暇を一度でも読み込めたか（デモは常に真）
        record: FirstMatchRecord,
        now: Date,
        calendar: Calendar
    ) -> HomeDashboard
}
```
- 区分順は `todo`、（plan-confirmation が加える決まった予定）、`invite` または `connectFriends`、`openInvitations`（2.1）。該当がない区分は入れない。
- `todo` の順は、友達申請（受信順）、返事が必要なお誘い（候補の開始が近い順）。返事が必要の判定は既存の `needsAnswer`（募集中・期限前・未回答）を使う。回答済み・終了済みの届いたお誘いはホームに出さず、`PlansDashboard` に回す（7.8）。
- plan-confirmation は `TodoItem` に「予定を決める」を、`Section` に決まった予定を追加する。この仕様では作らない（Out of Boundary）。
- 友達0人なら `connectFriends(codeShared: record.inviteCodeShared && 届いた申請がない)`、1人以上なら `invite(matchHints:candidates:)`（3.1〜3.3）。候補は `TimeCandidatePolicy.candidates` に、自分の募集中のお誘いの候補範囲を `activeHostingRanges` として、`InvitationHintPolicy.timeCandidates(hints, selectedFriendIDs:, now:)` を `hints` として渡す。
- `matchHints` は `InvitationHintPolicy.homeHints(hints, friends:, now:)` の結果をそのまま入れる。件数・並び・除外の規則は invitation-hints が持つ（15.1）。空なら View は「合いそう」を出さない。ヒントは `invite` の中だけに入れ、`todo`・`openInvitations`・`PlansDashboard` には入れない（2.9、15.2）。
- `requested` は自分が送った申請の相手（3.6）。友達0人で、共有後の待機中か送った申請があるときの `availabilityCue` は、今後の暇がなければ `registerWhileWaiting`、あれば `readyWhileWaiting`（3.7）。
- 友達がいるときの `availabilityCue` は、友達が1人以上で `matchHints` が空のときだけ決める。今後の暇がなければ `register`（一文と「暇を登録」。既存の `registerAvailabilityTapped` を送る）、暇があり、確認済みの利用者のヒントの取得が成功して0件なら `noMatchYet`（一文だけ）。ヒントの未取得・失敗では `noMatchYet` を出さない（4.10、4.11）。
- `availabilityKnown` は `AppFeature.State.hasLoadedAvailability`。最初の取得の成功で真、アカウントの境界で偽に戻す。新規登録の直後（`profileSaved`）にも自分の暇とヒントを取得する。再取得のたびに案内が消えて表示が動かないよう、`isAvailabilityLoading` は使わない。
- `openInvitations` は自分が主催の募集中のお誘いを候補開始の順に並べる（2.5）。
- `noticeCount` = 受信申請数 + 未回答の募集中お誘い数 + 未読の参加OK数（2.6）。ヒントは数えない（invitation-hints 4.5）。
- 投影は友達の暇登録状況・配信人数・未回答者・見送りを参照しない（3.5）。ヒントの重なりの区間は invitation-hints の応答をそのまま使い、この投影で友達の暇を読まない。
- 読み込み中・失敗は区分ではなく既存の `isAvailabilityLoading`・`hostingLoadError` 等で区分ごとに表示する（11.4）。

#### HomeInviteSelection

| Field | Detail |
|-------|--------|
| Intent | 誘うカードで選んだ友達と時間、不足項目、ヒントからの選択 |
| Requirements | 4.1, 4.2, 4.5, 4.6, 15.5 |

**Contracts**: State [x]

```swift
struct HomeInviteSelection: Equatable, Sendable {
    enum Time: Equatable, Sendable { case candidate(TimeCandidate), custom }
    enum MissingItem: Equatable { case friends, time }

    var friendIDs: [UUID] = []            // 選んだ順を保つ
    var time: Time?

    var missingItem: MissingItem? { friendIDs.isEmpty ? .friends : (time == nil ? .time : nil) }
    var invitationStart: InvitationStart? // missingItem == nil のときだけ .home(friendIDs:time:)

    /// ヒントを押したとき：その友達だけを選び、ヒントの時間を選択済みにする。
    mutating func selectHint(friendID: UUID, candidate: TimeCandidate)

    /// 友達が外れた・候補が無くなったときに選択を整える。
    mutating func reconcile(friends: [FriendProfile], candidates: [TimeCandidate])
}
```
- `AppFeature.State.homeInvite` に置き、Action は `inviteFriendToggled(UUID)`、`inviteTimeSelected(Time)`、`inviteHintSelected(InvitationHint)`、`inviteTapped` の4つにする。
- `inviteHintSelected` は `selectHint` で `friendIDs = [hint.friendID]`、`time = .candidate(c)` にする。`c` はそのヒントから作った `.hint(friendID:)` の候補で、選択後の「いつ？」の先頭に並ぶものと同じ ID を持つ（invitation-hints 4.2）。選択後は友達と時間を通常どおり変えられる。
- 友達を全員外したら `time` も外す。「いつ？」は友達が1人以上のときだけ表示する（4.2）。
- `reconcile` は snapshot とヒントの更新時に呼ぶ。友達解除・ブロックで外れた ID を除き、選択中の候補が時刻の経過やヒントの再取得で消えたら `time` を外す。
- `inviteTapped` は `missingItem == nil` のときだけ `startInvitation(.home(...))` を送る。不足時はボタンを無効にし、「いつにするか選んでください」などを文で出す（4.6）。
- 送信成功（`hostingCreated`）で空に戻す。作成画面を閉じただけでは選択を残す。

#### PlansDashboard

| Field | Detail |
|-------|--------|
| Intent | 予定タブの区分を作る |
| Requirements | 2.3, 2.9, 7.8, 13.2–13.4, 15.2 |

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
- 区分順は、（plan-confirmation が加える決まった予定）、`openInvitations`、`answeredInvitations`、`availability`（13.2）。お誘いのヒントは入れない（2.9、15.2）。この仕様の区分は空でも常に含め、View が「ありません」と文で示す。
- `answeredInvitations` は他人主催で、自分の返事が `accepted` か `declined`、候補の終了が `now` より後のもの。募集中で期限前のものは返事画面で変更・取消でき（7.8）、それ以外は状態だけを示す（7.9）。
- `availability` は終了が `now` より後の暇を開始順に並べ、募集中のお誘いと重なる暇を `busyIDs` に入れる（従来の `MyAvailabilitySection` の判定を移す）。
- View：区分見出し「あなたの暇」の横に、invitation-hints の i ボタン（`AvailabilityMeaning` の説明を開く）、「カレンダー」（`showCalendar(true)`）と追加を置く（9.2、invitation-hints 6.1）。各暇の行に「この時間で誘う」（`startInvitation(.range)`）を置く（13.3）。お誘いの行は `showHostingDetail`、返事したお誘いの行は `openReply` を送る（13.4）。予定タブにもホームと同じ引き下げ更新 `homeRefreshed` を付ける（2.8）。

#### タブと設定（AppFeature・MainTabView）

| Field | Detail |
|-------|--------|
| Intent | 3タブと、設定・シートの置き場所 |
| Requirements | 13.1, 2.3, 4.9, 15.2–15.4 |

- `AppFeature.State.Tab` は `home`・`plans`・`friends`。既定は `home`。タブの記号はホーム（house）、予定（calendar）、友達（person.2）。
- `settingsPresented: Bool` と `showSettings(Bool)` を加え、`HomeView` 上部の自分のアイコンと表示名のボタンから、`SettingsView` を NavigationStack 付きのシートで開く。設定の項目と挙動は変えない（ios-safety-settings）。ログアウトとアカウント削除の完了時は `settingsPresented = false` にする。
- 設定シートに notification の `NotificationSettingsSection`（「通知」の区分）を置く。区分の中身・許可・失敗の扱いは notification が持つ（15.3、notification 6.1）。自動提案の区分と選択画面は置かない。
- ホームの区分の上に notification の `NotificationPromptCard` を置く。`HomeDashboard` の区分とお知らせの件数には含めない（15.6）。
- 友達プロフィールとお知らせには、ヒントと許可の表示・操作を置かない（15.2、15.4）。友達プロフィールの通報・ブロックは ios-safety-settings の接続先を使う。
- `calendarPresented` は予定タブの NavigationStack の遷移に使う。カレンダーで範囲を選んで誘うと、予定タブのまま作成シートが開く（4.9）。
- 作成・返事・暇の登録・お知らせ・送信結果のシートは `MainTabView` に付け、どのタブからも開けるようにする。`startInvitation` で `selectedTab` を変えない。
- お知らせの返事（`inboxReplyTapped`）は従来どおりシートを閉じてから返事画面を開く。返事画面はタブに関係なく開く。

#### HostingDetailView

| Field | Detail |
|-------|--------|
| Intent | 自分のお誘いの詳細と取消 |
| Requirements | 2.5, 6.3, 6.4, 8.2–8.4, 17 |

- `AppFeature.State.hostingDetailID: UUID?` を `showHostingDetail(UUID?)` で設定し、ホームと予定タブの NavigationStack が `navigationDestination` で開く。表示する `Hosting` は毎回 snapshot から引くため、再取得や参加OKの到着がそのまま反映される。
- 内容は従来の `MyInvitationCard`：日時と内容、返事待ちまたは参加OKの人数、候補時間の帯と参加時間の重ね表示、各参加者の名前と時間、全員そろう時間、予定の持ち出し（`PlanHandoffSection`）、取消（確認ダイアログ）。
- 取消の成功で詳細を閉じる。対象のお誘いが snapshot から消えた・募集中でなくなったときは状態を文で示し、取消を出さない。
- plan-confirmation はこの画面に「予定を決める」を加える。

#### PlanHandoff / PlanHandoffSection

| Field | Detail |
|-------|--------|
| Intent | 参加OKがある予定を、カレンダーとほかのアプリへ渡す |
| Requirements | 17.1–17.10 |

- `PlanHandoff`（Hosting/Domain）は `Hosting` と現在時刻から作る値で、渡せる予定がなければ `nil` になる。時間の選び方（17.2〜17.4）、共有の文、Google カレンダーの URL を持ち、友達の名前を持たない。
- `PlanHandoffSection` は `PlanHandoff` だけを受け取る View で、`HostingDetailView`、`InvitationReplyView`、`InvitationAcceptedView` が使う。サーバーとの通信と Reducer の状態を持たない。
- iPhone のカレンダーへの追加は `EKEventEditViewController` を使う。iOS 17 以降はアプリの外で動くため、カレンダーの許可と Info.plist の説明文が要らない。LINE カレンダーは、利用者が LINE で端末のカレンダーとの連携をオンにしていれば、追加した予定を表示する。
- Google カレンダーの作成画面の URL は広く使われているが、公式資料で仕様を確認できていない。標準の追加画面を主な方法とする。
- ほかのカレンダーアプリへは、`PlanCalendarFile` が `PlanHandoff.calendarFile` の .ics（RFC 5545）を共有画面へ渡す。Outlook の作成画面の URL は iPhone で保存できないという報告があり、公式の仕様も見つからず、Yahoo!カレンダーは渡す方法を確認できなかったため、アプリごとの入口は置かない。同じ予定と分かるよう、UID はお誘いの ID から作る。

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
        var activityText: String                // 「なにする」の入力欄
        var category: ActivityCategory?         // 計算プロパティ。入力欄が定型カテゴリの名前と同じとき
        var availabilityConflict: AvailabilityConflict?
        var operationID: UUID
        var isSubmitting: Bool
        var errorMessage: String?
        var missingItem: MissingItem?           // 計算プロパティ
    }
    enum MissingItem: Equatable { case friends, time, activityTooLong, mode, availabilityMetadata }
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
        case activityChanged(String)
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
- 画面の順は「だれと」「いつ」「なにする（任意）」「会い方」（5.1）。誘うカードから開くと、内容の入力欄が要約のすぐ下に来る。`MissingItem` の判定順も friends → time に揃え、不足の文はこの順で最初の1つを出す（5.9）。
- `.home` で開いたときは友達と時間を設定し、`summary = Summary(showsWho: true, showsWhen: true)` とする。要約カードに選んだ友達の名前と日時の文を出し、それぞれの「変える」（`editWhoTapped`・`editWhenTapped`）で該当の区分を展開する（5.1）。`time == .custom` のときは `showsWhen = false` にして日時の選択欄を開いた状態で始める（4.5）。
- 初期化 `State(start:friends:availability:candidates:lastMeeting:now:operationID:)` は従来どおり `mode` と `area` を `lastMeeting` から設定する（初回は `nil`）。会うを選んだときのエリアの初期値は `.discussLater`（5.4）。
- 「なにする」は `ActivityText` が前後の空白を除き、改行を空白にして1行にする。定型カテゴリの名前と同じなら `category`、それ以外は `activity` として送り、両方は送らない（5.6）。
- `availabilityConflict` は既存の `availabilityClosure` と同じ判定で作る。競合がないときの暇メタデータはカテゴリ未選択とする（5.7）。公開設定の保存値は既存 API の互換として従来の値を送り、画面に出さない（invitation-hints 6.2）。競合時は `availabilityMetadataChosen` まで `missingItem == .availabilityMetadata`（5.8）。範囲が変わったら競合を再判定し選択を解除する。
- 入力が変わるたびに `operationID` を新しくする（既存の冪等性契約を維持）。送信中は閉じる操作と下にスワイプして閉じる操作を受け付けず、失敗後の再送は同じ `operationID` を使う（5.12、main の実装のまま）。`submitTapped` は `missingItem == nil` かつ `!isSubmitting` のときだけ `delegate(.submit(draft))` を返す。
- `HostingDraft.mode` は `mode!`、`area` は `.offline` のときだけ設定する。`HostingMode.offline` の表示名を「会う」とする。
- 送信前の説明（5.11）は、選んだ友達全員に届くことと、この時間があなたの暇にも入ることの短い一文にする。
- ヒントから開いたときも `.home` の初期化をそのまま使う（15.5）。`HostingDraft.origin` の判定（時間がヒントの候補のまま送られたか）は invitation-hints 5.2、5.3 に従い、作成画面は選んだ候補の `kind` を保つだけにする。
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
        var answerableRange: TimeIntervalRange   // 候補のうち、まだ終わっていない部分（7.11）
        var canRespond: Bool                     // 募集中かつ期限（候補の終了）前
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
    var hints: InvitationHintRepository                                        // デモのヒント（invitation-hints 9）
}
#endif
```
- `HimatchPrototypeScenario` 全体と `DemoScenarioClient` を `#if DEBUG` で囲む。`seed(now:)` を `Seed` で分岐し、`withFriends` では友達3人、本人の暇1件、他人からの未回答のお誘い1件を持つ。`noFriends` は友達・お誘いなし。
- `AppFeature` は `isDemo` のとき `demoScenarioClient.business` を、それ以外は `himatchClient` を使う（`business(for: state)`）。現在 `himatchClient` を直接使っている全 Effect をこの関数経由に置き換える。
- 自分で保存する子 Reducer（暇の登録シート `AvailabilityEditorFeature`）も同じ切り替えに従う。`AppFeature` が開くときに `usesDemoScenario` を `isDemo` に合わせ、子は DEBUG でその値が真なら `demoScenarioClient.business` へ保存する。
- デモ開始は `startDemo(Seed)` とし、`reset(seed)` の結果を snapshot に入れてプロフィール画面へ進む。表示名は seed の仮名を初期値にする（foundation 2.1）。
- デモ用の操作（友達の申請、参加OK）は DEBUG のホームにだけ「デモ操作」として表示し、Release の View からは参照しない。
- デモ友達の申請を承認したときは、申請した1人だけを友達に加える。操作と友達の人数を一致させるため、ほかのデモ友達を同時に加えない。
- デモのヒント（10.7）：`withFriends` の seed で、デモ友達の暇とホストの暇が重なるヒントを返す処理は invitation-hints（Requirement 9）が `HimatchPrototypeScenario` に加え、`DemoScenarioClient.hints` として渡す。`AppFeature` は `isDemo` のときヒントの取得もこの client に切り替える。ヒントから送ったお誘いへの参加OKは既存の `simulateAcceptance` で返し、お誘い中の人数と詳細で確かめる。DEBUG のホームの「デモ操作」は友達の申請と参加OKだけにする。

#### ProposalPermissionPickerFeature
削除（2026-12-06）。Requirement 14 の削除に伴い、選択画面・設定シートの自動提案の区分・友達プロフィールの行はなくなった。削除は [invitation-hints](../invitation-hints/design.md)「自動提案の削除（iOS、7.1）」が行う。

#### 最初の友達のシート（AppFeature、FirstFriendMoment）
- main のどの Action の後でも `evaluateFirstFriend` を動かす。友達の取得が1度でも成功して（`hasLoadedFriendships`、デモは常に真）0人なら `FirstMatchRecord.awaitingFirstFriend` を真で保存し、真のまま友達がいれば偽に戻して `FirstFriendMoment` を作る。これで、承認した側、申請した側、閉じている間の承認を同じ経路で扱う（16.1、16.6）。
- 段階は `waitingForHints` → `ready` → `scheduled` → `presented`。ヒントは友達になった後に始めた取得の結果（`hintRevision` より新しい revision）だけを待ち、失敗でも進む。ほかのシート（`isPresentingUserSheet`）か通知のモーダルがあれば `ready` で待ち、閉じる動きが終わるよう 450 ミリ秒後に出す（16.5）。通知のモーダルも、このシートを `isPresentingOverMain` に含めて待つ。
- 内容は純粋関数 `FirstFriendMoment.offer` が `overlap`、`friendTimes`、`register`、`chooseTime` の順に1つ決める（16.2、16.3）。誘えない時間（残り1時間未満、14日より先）は `InvitationHintPolicy.candidate` で除く。

#### アカウント境界（AppFeature）
- `resetAccountScopedState` は、作成・返事・暇の編集画面、送信結果、参加OKのバナーと表示済みキー、操作IDの対応表、カレンダー・お知らせ・友達追加の表示、時間軸の選択、`acceptedInvitation`、`firstFriend` に加え、`homeInvite`（ヒントから選んだ状態を含む）、`hostingDetailID`、`settingsPresented`、ヒントの状態を消し、`hostingRevision` と `availabilityRevision` を進め、タブをホームに戻す。別アカウントへの切替、サインアウト、セッション失効、削除の受付、デモ開始で呼ぶ（12.1）。前のアカウントのヒントの応答を捨てる規則は invitation-hints と ios-app-integration の取得の規則に従う。
- お誘いの作成・返事・取消の Effect は開始時の `accountKey`（userID または `demo`）を結果 Action の `owner` に載せ、現在の `accountKey` と異なる結果は捨てる（12.2、main の実装のまま）。
- 引き下げ更新 `homeRefreshed` は本番で友達・暇・お誘い・ヒントの再読み込みを、デモで Prototype の投影とデモのヒントの再取得をまとめて送る（2.8）。

## Data Models
- 業務データ（`AppSnapshot`、`Hosting` など）と Backend 契約は変更しない。
- 永続データは `FirstMatchRecord` だけで、端末内・アカウント別。`guide` を削除し、`inviteCodeShared`・`lastMeeting`・`seenParticipationKeys` を残し、通知の勧めを断った記録 `notificationPromptDeclined`（notification 6.9）と、モーダルを出した記録 `notificationIntroShown`（同 6.11）、最初の友達を待っている記録 `awaitingFirstFriend`（16.1）を加える。個人の時刻、表示名、友達 ID を平文で保存しない（参加OKの既読キーは ID と区間から作る識別子）。
- 誘うカードの選択 `HomeInviteSelection`（ヒントから選んだ状態を含む）は画面状態で、保存しない。ヒントの応答は invitation-hints の状態で、端末に保存しない。
- `HostingMode` の `displayName`（オンライン／会う）は既存のまま。rawValue（「オンライン」「オフライン」）は変えない。

## Error Handling
- お誘いの作成失敗：`hostingCreationFailed` で子の `submissionFailed` を送り、作成画面を開いたまま入力を保持してエラーを画面下部に表示する（6.5）。誘うカードの選択も残す。
- 返事の失敗：返事画面に表示して選択を保持する（7.10）。競合（version 不一致）は既存どおり再取得し、最新状態で画面を作り直す。
- お誘い一覧の取得失敗：ホームのやること・お誘い中、予定タブのお誘いの区分に再試行を表示する。アラートは出さない（11.4）。
- 自動の再取得（前面復帰・ホーム表示・友達タブ）の失敗：友達関係と自分の暇はアラートを出さず、表示中の内容を残す。利用者が始めた再取得（引き下げ、再読み込み）と、サインイン後の最初の取得の失敗はアラートを出す。両方が重なったときはアラートを出す。
- 詳細を開いているお誘いが再取得で消えた・終了した：詳細に状態を文で示し、取消を出さない。
- ヒントの取得失敗：「合いそう」とヒントの時間候補を出さず、誘うカードの他の操作は止めない。エラーは表示しない（invitation-hints 4.9）。
- 通知の区分の失敗：区分の中で表示し再試行できる（notification 6.7）。
- 端末内記録の読み書き失敗：既定値（`FirstMatchRecord()`）として扱う。コード共有済みの表示が戻ることは許容する。

## Testing Strategy
- Domain（Swift Testing、固定カレンダー `Asia/Tokyo`）
  - `TimeCandidatePolicy`：16:00 で3候補、19:30 で今夜が 19:45 開始、21:10 で今夜が除外、土曜当日の扱い、14日上限、暇候補が募集中と重なると除外、最大2件（既存のまま）。ヒントの候補が先頭に来て既存の候補が残ることは invitation-hints のテストで確かめる。
  - `ReplyChoicePolicy`、`ParticipationNoticeDetector`、`HostingPolicy.everyoneAvailable`：既存のまま。
  - `FirstMatchRecord`：`guide` キーを含む旧 JSON を読めて、ほかの項目が保たれる。
- 投影
  - `HomeDashboard.make`：区分順、空区分の非表示、やることの並び（申請 → 返事の開始順）、回答済みのお誘いがホームに出ない、友達0人で `connectFriends`（共有前後）、友達ありで `invite` と候補、お誘い中の並び、件数（申請・未回答のお誘い・未読の参加OKだけ）、友達の暇登録状況・配信人数・未回答者を含まないこと。
  - `HomeDashboard.make`：ヒントは `invite` の `matchHints` にだけ入り、件数に数えない。ヒントがない・取得失敗（`nil`）で `matchHints` が空。選んだ友達のヒントが候補の先頭に入る。
  - `HomeDashboard.make`：`availabilityCue` の `register`・`noMatchYet` と、友達0人・暇の読み込み前・ヒントあり・ヒントの取得失敗・未確認で出さない条件。
  - `PlansDashboard.make`：3区分の順、返事したお誘いの範囲（accepted・declined、終了前）、暇の並びと `busyIDs`、ヒントを含まないこと。
  - `HomeInviteSelection`：不足項目の順、全員外すと時間も外れる、`reconcile` で外れた友達と消えた候補を除く、`invitationStart` の値、`selectHint` で友達1人と時間が選ばれ、その後の変更ができる。
- Reducer（TestStore）
  - `InvitationComposerFeature`：`.home` からの初期化と要約、`.home(custom)` で日時の選択欄を開く、「変える」で区分を展開、不足項目の順（friends → time）、友達・候補・範囲からの初期化、前回の会い方、競合時の送信無効化、入力変更で operationID 更新。
  - `InvitationReplyFeature`：既存のまま。
  - `AppFeature`
    - 誘うカードの選択から作成画面が開く（タブは変わらない）。ヒントの選択から `.home` で作成画面が開く（15.5）。
    - 作成成功で送信結果表示・前回値保存・選択のリセット、作成失敗で画面と選択の保持。
    - `showHostingDetail` と取消成功で詳細が閉じる。
    - `showSettings`、ログアウトでの設定シートの終了。
    - アカウント切替でヒントの状態とヒントから選んだ状態が消える（12.1）。
    - 暇の登録シートがデモで Prototype へ保存される。
    - 返事 delegate から既存 Action への変換、参加OK検出でバナーと件数。
- デモ経路（Integration）
  - `startDemo(.noFriends)` → プロフィール保存成功 → コード共有 → デモ申請承認 → 誘うカードで友達と候補を選んで作成 → デモ参加OK → お誘い中の人数と詳細の表示、までを Prototype シナリオで通す（10.1〜10.3）。
  - `startDemo(.withFriends)` でやることから返事し、予定タブの返事したお誘いに移る。
  - `startDemo(.withFriends)` → 誘うカードの「合いそう」のヒントを押す → 作成画面で送る → デモ参加OK → お誘い中の人数と詳細、までを通す（10.7）。
- 構成：Release 構成のビルドに `HimatchPrototypeScenario` と `DemoScenarioClient` が含まれないことをビルド設定の検査で確認する（10.4）。
- 文言：アプリ内の表示に「非公開」が残らないことを検索で確かめる（9.2、invitation-hints 6.2）。
- UI 確認：Simulator で登録前画面・友達0人・誘うカード（「合いそう」とヒントの時間候補）・送信・やることからの返事・お誘いの詳細・予定タブ・設定シートの通知の区分・友達プロフィールを撮影し、Dynamic Type の最大サイズと VoiceOver の読み上げ文言を確認する（11.x）。

## 既存仕様への反映
ios-app-foundation（3.1）、ios-availability（1 の注記、2.1）、ios-hosting（6.1）、ios-app-integration（1.1、1.2、3.2）へのホームの見直しの反映は、[調査記録](research.md#既存仕様への反映対象)の表のとおり 2026-12-05 に済んでいる。同じ表の automatic-friend-scheduling 6.4 と ios-friendship 3.1 の提案してよい友達の行は旧構成の履歴であり、現行の指示ではない。
2026-12-06 の要件同期で、ヒントの置き場所（誘うカードだけ）、件数からの提案の除外、友達プロフィールの許可の除去、通知と安全の独立は、invitation-hints・notification・backend-safety を正本として ios-app-integration、ios-friendship ほかの要件へ反映した。この設計の区分名を参照する仕様（ios-app-integration、ios-hosting）は、`HomeDashboard.Section.invite(matchHints:candidates:)` への変更を sync の規約で確認する。plan-confirmation の設計の「iOS：ホームと表示」は、この設計の区分名（`TodoItem`、`HomeDashboard.Section`、`PlansDashboard.Section`、`HostingDetailView`）に合わせて同期する。

## 実装で確定した事項
旧ベース（退避ブランチ）での実装で確定した事項。main の上での作り直しでも引き継ぐ。
- `TimeCandidate.range` は Domain に置くため `TimeIntervalRange` とした（`QuarterRange` は Presentation の型）。作成画面では受け取り時に `QuarterRange` へ変換する。
- `FirstMatchLocalStore` は `firstMatchAccountKey` などのキャッシュを持たず、各アクション後に記録を読み、変化がある場合だけ State を更新する。変更は即時保存する。
- DEBUG デモでは Prototype が全体の投影を返すため、回答・取消の結果は投影全体を適用する。Prototype のお誘い作成は Backend と同じく候補区間を本人の暇へ OR 登録する。デモ開始時に端末内の記録を消す。
- `FlowLayout` は子要素をコンテナ幅に収め、最大の Dynamic Type でもチップがカードからはみ出さない。
- 誘うカードの選んだ時間は、候補を作り直すたびに `TimeCandidate.id` と開始・終了で照合する。`TimeIntervalRange` は生成ごとに別の `id` を持つため、値の比較では一致しない。
- 送信結果のボタンは「閉じる」とする。作成画面はどのタブからも開き、送信後もタブを変えないため。
- タブを切り替えると `hostingDetailID` を消し、お誘いの詳細を閉じる。詳細は開いたタブの NavigationStack に属する。
