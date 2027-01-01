---
type: Design
title: "お誘いのヒントの設計"
description: "重なる時間の計算と誘うカードへの表示、友達の暇の表示と設定、ヒント由来の記録、自動提案の削除を設計する"
status: draft
sources:
  - id: requirements
    resource: ./requirements.md
    title: お誘いのヒントの要件
  - id: research
    resource: ./research.md
    title: お誘いのヒントの調査
  - id: prototype-invite-hints
    resource: ../../../docs/prototypes/invite-suggestions.html
    title: お誘いのヒントのプロトタイプ
kiro:
  depends_on:
    - apps/backend/src/hints.rs
    - apps/backend/src/router.rs
    - apps/backend/host/index.ts
    - .kiro/specs/invitation-hints/requirements.md
    - .kiro/specs/invitation-hints/research.md
    - .kiro/steering/product.md
    - .kiro/specs/notification/design.md
    - .kiro/specs/backend-safety/design.md
    - .kiro/specs/backend-hosting/requirements.md
    - .kiro/specs/ios-first-match-flow/requirements.md
    - supabase/migrations/202610300001_automatic_scheduling.sql
    - supabase/migrations/202609250001_availability.sql
    - apps/ios/Himatch/Hosting/Domain/TimeCandidatePolicy.swift
    - apps/ios/Himatch/App/Presentation/Home/HomeSectionViews.swift
---

# Design Document

## Overview

ホームの誘うカードに、ホストの暇と友達の暇が重なる時間を「合いそう」として示す。Backend の Rust モジュール `hints`が、照合専用の DB 関数で重なりを計算し、本人宛ての投影だけを返す。iOS は既存の誘うカード、時間候補、お誘い作成画面を使い、ヒントは選択済みの初期値を作るだけにする。
同じ仕様の中で、暇の意味づけの確認を記録し、自動提案を DB・Worker・iOS から削除する。削除は notification と backend-safety の移行が適用済みであることを、migration の中で確かめてから行う。

### Goals

- ヒントから送ったお誘いは普通のお誘いと同じで、招待された側に区別がない（5.2、5.3）。
- ヒントが返すのは本人の暇と重なる時間だけ（3.1〜3.2）。友達の暇は別の取得で返す（10）。どちらも、見せない設定の友達を除く（3.3）。
- 画面の説明は短い一文と i ボタンにする（4.6、6.1、product.md「画面の簡潔さ」）。
- 自動提案のテーブル・関数・定期実行・API・画面を残さない（7）。

### Non-Goals

- ヒントのお知らせ・プッシュ、友達ごとの同意、全体のオン・オフ、3人以上の重なり、活動の推薦、予定の確定。

## Boundary Commitments

### This Spec Owns

- 重なりの計算と投影の DB 関数 `public.invitation_hints()`、意味づけの確認 `public.availability_meaning_acknowledge()`、評価の集計表とビュー。
- `user_profiles.availability_meaning_acknowledged_at` 列と、その初期値の規則。
- Worker の `hints` モジュール（`GET /v1/invitation-hints`、`POST /v1/invitation-hints/acknowledgement`）と、旧自動提案 API の撤去。
- iOS の `InvitationHints` モジュール: ヒントの取得、誘うカードの「合いそう」の区分、時間候補へのヒントの追加、意味づけの説明（i ボタンのポップオーバーと1度だけのお知らせ）、「友達に暇を見せる」の設定、デモ。
- 自動提案の削除（migration、Worker の `AutomaticScheduling` モジュール、iOS の `AutomaticScheduling` モジュールと関連の画面・状態・テスト）。

### Out of Boundary

- お誘いの作成・返事・取消の規則。ヒント由来の記録の列と作成 RPC の引数は backend-hosting（Requirement 8）が持ち、この仕様はその引数を渡すだけにする。
- 暇の正本と暇の API（backend-availability）。ヒントの計算は読み取りだけ。
- ブロックの判定（backend-safety の `private.safety_blocked`）、通知（notification）。
- iOS のブロック・通報の接続先の差し替え（ios-safety-settings）。自動提案の削除はその差し替えの後に行う。

### Allowed Dependencies

- `public.availability_slots`、`public.friendships`、`public.hostings`・`hosting_invitations`、`public.user_profiles`、`private.account_is_active`、`private.safety_blocked`。
- iOS の `TimeCandidatePolicy`・`HomeInviteSelection`・`InvitationComposerFeature`・`HimatchClient`。
- 依存の向き: ヒントは Hosting と Availability を読むが、Hosting と Availability はヒントに依存しない。iOS の Hosting の型（`TimeCandidate`）には、ヒントの種類だけを値として加える。

### Revalidation Triggers

- ヒントの応答の形、件数の上限、計算の規則（14日、15分、1時間、24時間）を変えたとき。
- `hosting_create` の origin 引数、`TimeCandidate.Kind` を変えたとき。
- 暇を見せる条件、見せる設定、お知らせの条件を変えたとき。

## Architecture

### Existing Architecture Analysis

- 自動提案の `scheduling_generate` は、友達の組ごとに `range_agg` した暇を交わらせ、15分に切り上げた現在から14日の中で最も早い区間を使っていた。ヒントの計算はこの考え方を、提案・頻度・確定なしで引き継ぐ。
- 自動提案の migration は8つの関数（`availability_union_interval`、`availability_subtract_interval`、`hosting_create`、`hosting_respond`、`hosting_cancel`、`send_friend_request`、`transition_friend_request`、`remove_friendship`）を `<name>_before_scheduling` へ改名し、直列化のラッパーを置いた。`hosting_respond` の現行の処理は改名後の名前の上で更新されている。削除ではラッパーを消して元の名前へ戻し、権限を戻す。
- iOS の誘うカード（`InviteCard`）、時間候補（`TimeCandidatePolicy`）、選択（`HomeInviteSelection`）、作成画面の初期値（`InvitationStart.home`）がすでにある。ヒントはここへ値を足すだけにする。

### Architecture Pattern & Boundary Map

```mermaid
graph TB
    HomeCard[Home invite card] --> HintState[InvitationHints state]
    HintState --> HintAdapter[Backend hint adapter]
    HintAdapter --> HintRoute[GET invitation hints]
    HintRoute --> HintFn[invitation_hints]
    HintFn --> Slots[availability slots]
    HintFn --> Friends[friendships]
    HintFn --> Hostings[recruiting hostings]
    HintFn --> Safety[safety_blocked]
    HomeCard --> Composer[Invitation composer]
    Composer --> HostingCreate[POST hostings with origin]
```

### Technology Stack

| Layer | Choice | Role |
|---|---|---|
| Data | Supabase Postgres、multirange | 重なりの計算、確認の列、評価の集計、自動提案の削除 |
| Backend | Rust/Wasm on Cloudflare Workers | ヒントと確認の API、旧経路の 404 |
| iOS | SwiftUI、TCA | 取得と状態、誘うカードと時間候補、説明、デモ |

## File Structure Plan

```
supabase/migrations/202612070004_invitation_hints.sql             # 確認の列、invitation_hints、確認 RPC、評価の表とビュー
supabase/migrations/202612070005_remove_automatic_scheduling.sql  # 前提の確認、ラッパーの撤去と改名の復元、自動提案の削除
supabase/tests/invitation_hints.test.sql
supabase/tests/remove_automatic_scheduling.test.sql
apps/backend/src/hints.rs                     # ヒント取得、確認、公開項目の検証と Rust 単体テスト
apps/backend/test/runtime.worker.test.ts       # 認証と Worker の応答
apps/ios/Himatch/InvitationHints/
├── Domain/Model/InvitationHint.swift          # InvitationHint、HintSnapshot
├── Domain/Policy/InvitationHintPolicy.swift   # 「合いそう」の3件、時間候補の2件
├── Application/Port/InvitationHintRepository.swift
├── Infrastructure/Adapter/BackendInvitationHintAdapter.swift
└── Presentation/View/
    ├── MatchHintSection.swift                 # 「合いそう」の区分
    ├── AvailabilityMeaning.swift              # 一文と i ボタン、ポップオーバーに出す説明
    └── AvailabilityMeaningPrompt.swift        # 友達に見えることの1度だけのお知らせ
apps/ios/Himatch/App/Presentation/DesignSystem/InfoButton.swift   # 汎用の i ボタン（44pt、VoiceOver）
apps/ios/HimatchTests/InvitationHints/InvitationHintTests.swift
```

### Modified Files

- Backend
  - `apps/backend/src/router.rs` は本人確認後に `hints::handle` を呼ぶ。旧自動提案の経路は登録しない。
  - `apps/backend/host/index.ts`・`cloudflare.config.ts` の定期処理は毎分の通知配送だけにする。
- iOS
  - `Hosting/Domain/TimeCandidatePolicy.swift` — `TimeCandidate.Kind.hint(friendID:)` と、ヒントを先頭に置く引数を加える。
  - `App/Presentation/Home/HomeSectionViews.swift`・`HomeDashboard.swift`・`HomeView.swift` — 「合いそう」の区分、提案の件数・予定・デモの除去。
  - `App/Presentation/Home/HomeInviteSelection.swift` — ヒントの選択（友達1人と時間）。
  - `App/Presentation/AppFeature.swift`・`AppView.swift` — ヒントの状態と再取得、自動提案の状態・操作・お知らせ・友達プロフィールの区分・設定シートの区分の除去、1度だけのお知らせ、設定シートの暇の区分。
  - `App/Domain/HimatchClient.swift`・`Hosting/Infrastructure/Adapter/BackendHostingAdapter.swift` — `HostingDraft.origin` を作成要求の `origin` として送る。
  - `App/Presentation/Plans/PlansView.swift`、`Availability/Presentation/View/AvailabilityEditorView.swift`、`AvailabilityFormatting.swift`、`TimelineSelectionViews.swift`、`AvailabilityModels.swift`、`App/Presentation/AppView.swift`（登録前の説明）— 「非公開」の表示を外し、短い一文と i ボタンにする。
  - `App/Infrastructure/Prototype/DemoScenarioClient.swift`・`HimatchPrototypeScenario.swift` — 提案のデモをヒントのデモに置き換える。
  - `App/Composition/AppRuntime.swift`・`AppCompositionRoot.swift` — ヒントの依存を組み立て、自動提案を外す。
  - 削除: `AutomaticScheduling/**`、`App/Presentation/Settings/ProposalSettingsSection.swift`・`ProposalPermissionPicker*`、`HimatchTests/AutomaticScheduling/**`・`Settings/ProposalPermissionPickerTests.swift`。

## System Flows

```mermaid
sequenceDiagram
    participant Home as Home
    participant Api as Worker
    participant Db as invitation_hints
    participant Composer as Composer
    Home->>Api: GET invitation hints
    Api->>Db: actor JWT
    Db-->>Api: acknowledged and hints
    Api-->>Home: no-store response
    Home->>Home: tap hint selects friend and time
    Home->>Composer: open with friend and time
    Composer->>Api: POST hostings origin hint
    Api-->>Home: hosting created then refetch hints
```

## Requirements Traceability

| Requirement | Summary | Components | Interfaces |
|---|---|---|---|
| 1.1–1.4 | 対象 | HintStore | `invitation_hints` |
| 2.1–2.6 | 計算 | HintStore | `invitation_hints` |
| 3.1–3.5 | 取得とプライバシー | HintStore、`hints::handle` | `GET /v1/invitation-hints` |
| 4.1–4.9 | 表示 | MatchHintSection、InvitationHintPolicy、AppFeature | `HintSnapshot` |
| 5.1–5.4 | ヒントからのお誘い | HomeInviteSelection、Composer、BackendHostingAdapter | `origin: "hint"` |
| 6.1–6.6 | 意味づけ | AvailabilityMeaning・Prompt、InfoButton、HintStore | `availability_meaning_acknowledge` |
| 7.1–7.6 | 自動提案の削除 | RemovalMigration、Worker、iOS | 削除 migration、旧経路の 404 |
| 8.1–8.3 | 評価 | HintMetrics | `invitation_hint_daily`、`invitation_hint_metrics` |
| 9.1–9.2 | デモ | HimatchPrototypeScenario | `#if DEBUG` |

## Components and Interfaces

### Data

#### HintStore

**Responsibilities & Constraints**
- `security definer`、`stable` ではなく `volatile`（評価の集計を書くため）。`search_path` を固定し、`authenticated` にだけ EXECUTE を許す。
- 暇・お誘い・友達関係を変更しない（2.6）。友達の暇は関数の中でだけ読み、応答には重なりしか出さない。

```sql
public.invitation_hints() returns jsonb
-- {"acknowledged": bool, "hints": [{"friend": {"id","nickname","iconKey"}, "start": timestamptz, "end": timestamptz}]}
public.availability_meaning_acknowledge() returns jsonb   -- {"acknowledged": true}
```

- actor は `auth.uid()`。有効なアカウントとプロフィールを要求する。
- `acknowledged` は常に true を返す（6.5）。`202612310005` で、以前の確認の条件を外した。
- 対象の友達（1.1〜1.4）: `friendships.active` の相手で、`account_is_active`、プロフィールあり、`availability_visible_to_friends`、`safety_blocked` でない。
- 計算（2.1〜2.5）
  - `window = [ceil15(now()), now()+14日)`。`ceil15` は次の15分境界（2.2）。
  - `mine = range_agg(actor の slots) * window`、`theirs = range_agg(friend の slots)`。カテゴリと `visibility` は見ない（6.6）。
  - `overlap = mine * theirs` を区間に分け、長さ1時間以上だけ残し、24時間を超える区間は開始から24時間で切る（2.3）。
  - 2人の間の `recruiting` のお誘い（どちらが主催でも、招待が `declined` でないもの）の区間と重なる候補を除く（2.5）。
  - 残りの最も早い1件を友達のヒントにする（2.4）。応答は開始の早い順。
- 応答の項目は友達の識別子・表示名・アイコンと区間だけ（3.1、3.2）。重なりは本人の暇の内側にしかないため、本人の暇と重ならない友達の時間は出ない（3.3）。
- 友達への通知や記録はしない（3.5）。評価のため、ヒントを1件以上返した回数と返した件数だけを日ごとに加算する（8.1、8.2）。

#### 友達の暇（`202612310005_friend_availability.sql`、10）

- `public.friend_availability()` は本人の JWT で動く `security definer` の関数で、対象の条件はヒントと同じ。応答は `{acknowledged, visible, friends}` で、`acknowledged` はお知らせを閉じた記録、`visible` は本人の設定。どちらも友達の暇を返す条件にしない。`availability_slots` の RLS は本人限定のまま変えない。
- `user_profiles.availability_visible_to_friends` は `not null default true` とし、既存の行も新しい行もオンで始める（10.4）。`public.availability_visibility_set(boolean)` が本人の値だけを変える。
- `public.availability_sharing_acknowledge()` は、お知らせを閉じた時刻 `availability_sharing_acknowledged_at` を、空のときだけ埋める（10.3）。

#### 参加OKした時間（`202701010001_promised_time_not_free.sql`、11）

- `private.promised_times(uuid)` が、その人の約束の時間を multirange で返す。終わっていない `recruiting` のお誘いの `accepted` の招待から、主催者なら全員分、招待された人なら本人の分の `intervals` をまとめる。相手が退会手続き中の約束は数えない。クライアントの権限では呼べない。
- `friend_availability()` は友達の暇から、`invitation_hints()` は双方の暇から、読むときに約束の時間を引く。`availability_slots` は書き換えない。取消と返事の変更で戻す行がなく、暇の削除の guard と、開始が過去の行を拒否する trigger（issue #88）にも触れない（11.2、11.4）。
- iOS は `AppSnapshot.freeAvailability` で同じ計算をし、予定タブ、カレンダー画面、時間候補の表示に使う。暇の登録と統合の判定には、登録したままの `availability` を使う。約束で分かれた暇を削除したときは、見えている部分だけを区間削除する（11.3）。

#### 意味づけの確認

- `public.user_profiles.availability_meaning_acknowledged_at` は 2026-12-06 の意味づけの確認の記録。2026-12-31 から暇を見せる条件に使わない。列と API は旧版のアプリのために残す（6.4）。
- 新規の人にも、登録前の説明（短い一文と i ボタン）に加えて、10.3 のお知らせを1度出す。
- `availability_meaning_acknowledge()` は本人の列が `null` のときだけ現在時刻を入れ、何度呼んでも成功する。

#### HintMetrics

- `private.invitation_hint_daily(day date pk, responses_with_hints int, hints_returned int)`。利用者・区間・相手を持たない（8.2）。
- `private.invitation_hint_metrics` ビュー（service role だけ）: 日ごとの「ヒントを返した回数」「返した件数」「ヒント由来のお誘い数」「通常のお誘い数」「それぞれの招待数と参加OK数」。母数は招待数で、列名に明示する（8.1）。お誘いの数は `hostings.origin` で分け、内容・相手・区間を出さない。
- 受け止めの確認（8.3）は小規模検証の運用で行い、データとして持たない。

#### RemovalMigration（7）

1. 前提の確認: `private.notification_devices` と `private.safety_blocks` が存在し、旧ガードトリガー（`scheduling_*_block_guard`）と旧通知トリガー（`scheduling_notify_hosting_invitation`）が存在しないことを確かめる。満たさなければ例外で全体を止める（7.3）。
2. `private.scheduling_lock()` を取る。
3. 8つのラッパーを消し、`<name>_before_scheduling` を元の名前へ戻して（`hosting_create` は backend-hosting が加えた `p_origin` を含む10引数）、`authenticated` への EXECUTE と `public`・`anon` からの剥奪を元の migration と同じにする（7.4）。`availability_union_interval` は、ホスティングのガードのラッパー（`availability_union_guard`）を経由する元の連鎖に戻る。
4. 自動提案のトリガー（statement lock、changed、friendship_revoked、account_deletion、user_deleting）と、`private.scheduling_*`・`public.automatic_scheduling_*` の関数を消す。
5. `private.scheduling_*` の表を全て消す（設定・許可・提案・回答・受領・操作・評価・通知・端末・配送・書き込みガード、backend-safety が書き込みを止めた旧ブロック・通報）。`DROP` で消え、バックアップの保持期間を除いて残らない（7.2、7.6）。
6. 友達・申請・招待のブロックの拒否は backend-safety のガードが持つため、削除の影響を受けない（7.4）。

### Backend

#### `hints::handle`

| Method | Endpoint | Request | Response | Errors |
|---|---|---|---|---|
| GET | /v1/invitation-hints | — | `{acknowledged: boolean, hints: [{friend: {id, nickname, iconKey}, start, end}]}` | 401、403、503 |
| POST | /v1/invitation-hints/acknowledgement | `{}` | `{acknowledged: true}` | 401、403、503 |

- 全ての応答を `Cache-Control: private, no-store` で返し、ヒントの区間と友達の識別子をログに出さない（3.4）。
- 旧自動提案の経路は消し、未定義の経路と同じ 404 を返す（7.5）。API は未公開のため専用の終了応答を置かない。旧 iOS の Adapter は 404 を「利用できません」として扱うため、異常終了しない。

- 取得時は本人 JWT で `invitation_hints` を1回だけ呼ぶ。日次集計があるため、新旧処理の比較で同じ要求を二重に送信しない。
- `project` が名前付きの項目から `Snapshot`・`Hint`・`Friend` を組み立て、UUID と区間の順序を確認する。開始・終了は UTC のミリ秒表記にそろえる。ヒントで未確認なのに候補が含まれるなどの不正な応答は 503 とし、部分的な結果も返さない。
- 確認は `availability_meaning_acknowledge` を本人の権限で呼び、`acknowledged` が true の場合だけ成功とする。

### iOS

#### InvitationHint・InvitationHintPolicy

```swift
struct InvitationHint: Equatable, Sendable, Identifiable { let friendID: UUID; let nickname: String; let iconKey: String; let range: TimeIntervalRange; var id: UUID { friendID } }
struct HintSnapshot: Equatable, Sendable { let acknowledged: Bool; let hints: [InvitationHint] }
enum InvitationHintPolicy {
  static let homeLimit = 3, timeCandidateLimit = 2
  static func homeHints(_ snapshot: HintSnapshot?, friends: [FriendProfile], now: Date) -> [InvitationHint]
  static func timeCandidates(_ snapshot: HintSnapshot?, selectedFriendIDs: [UUID], now: Date) -> [TimeCandidate]
}
```

- `homeHints` は承認済みの友達の一覧にいる相手だけを、開始の早い順に3件まで返す。終わったヒントは除く（4.1）。
- `timeCandidates` は選んだ友達のヒントを `TimeCandidate(kind: .hint(friendID:))` にして、開始の早い順に2件まで返す。`TimeCandidatePolicy` はこれを既存の候補の先頭に置き、既存の候補を残す。ヒントと同じ区間の「あなたの暇」の候補だけは重ねない（4.3）。ヒントの候補の表示は「○○さんも空いていそう」。

#### AppFeature の状態と再取得

- 状態 `invitationHints: HintSnapshot?`。取得の失敗では `nil` にし、「合いそう」を出さない（4.9）。誘うカードの他の操作は止めない。
- 再取得: `homeAppeared`、`homeRefreshed`、フォアグラウンド、暇・お誘い・友達の変更が成功したとき（4.8）、お誘いの作成の成功後（5.4）。同時に走る取得は最後の結果だけを使う。
- お知らせの件数とプッシュにヒントを含めない（4.5）。

#### MatchHintSection

- 誘うカードの「だれと遊ぶ？」の上に置く。ヒントがないときは区分ごと出さない（4.1、4.4）。代わりに出す暇の登録の案内は ios-first-match-flow の `AvailabilityCue` が決める。
- 見出し「合いそう」の横に `InfoButton` を置く。開くポップオーバーには「暇が重なっている友達です」「相手の参加OKではありません」の2行だけを書く（4.6）。区分と作成画面に説明文を常時は置かない。
- 行はアイコン、表示名、日時、「空いていそう」。行全体を44pt以上のボタンにし、VoiceOver では「○○さん、12月6日 13時から17時、空いていそう」を1つのラベルで読む（4.7）。
- 押すと `HomeInviteSelection` を「その友達だけ」「その時間（`.candidate(hint)`）」にする（4.2）。選択と時間はその後も自由に変えられる。

#### ヒントからのお誘い

- 誘う操作は既存の `inviteTapped` → `startInvitation(.home(friendIDs:time:))` を使い、作成画面に友達と時間が入った状態で開く（5.1）。
- `HostingDraft.origin` は、作成画面の時間がヒントの候補のまま送られたときに `.hint`、それ以外は `.manual`。`BackendHostingAdapter` は `.hint` のときだけ要求に `origin: "hint"` を加える（5.2、5.3）。区別は backend-hosting が主催者のお誘いにだけ記録する。

#### 意味づけの説明（6）

- `InfoButton`（DesignSystem）: `info.circle` のアイコン、44×44pt の領域、`accessibilityLabel` は「説明」。押すと、ボタンの近くに内容の大きさの小さなポップオーバー（iPhone でも `presentationCompactAdaptation(.popover)` で下からのシートにしない）を出し、見出しと行を並べる。 置ける高さに説明が収まらないときは、切らずにスクロールできるようにする。
- `AvailabilityMeaning`: 要件 10.2 の内容と、お誘いで伝わる内容の8行。
- 置き場所（6.1）
  - 登録前の説明: 「登録した暇の日時は、友達に見えます」の一文と i ボタン。
  - 暇の登録画面: 今の `InfoRow`（「暇時間は非公開」）を、同じ一文と i ボタンに置き換える。
  - 予定タブの「あなたの暇」の見出し: i ボタンだけを置く。
- 「あなたの暇（非公開）」「参加OKするまで非公開」「非公開で登録」の表示と、新規・編集の公開設定の説明を外す（6.2）。保存値の `visibility` は、既存の暇と統合するときは既存の値を、新しい範囲では既定値（`privateUntilAccepted`）を送り続け、表示しない。
- `AvailabilityMeaningPrompt`: `acknowledged == false` を受け取ったときに起動ごとに1度だけ、シートで「登録した暇は、友達に見えます」と4行の要点を知らせる。「わかった」かスワイプで閉じ、閉じたことを API へ送る。失敗しても閉じたままにし、次の起動で出す（6.3、10.3）。
- `AvailabilityVisibilitySection`: 設定シートの「友達に暇を見せる」。保存中は変えられず、失敗は元の値に戻して知らせる。値を読み込めていない間はスイッチを出さず、再読み込みを置く（10.4）。

#### 友達の暇（10）

- `HintSnapshot.friendTimes` に友達ごとの区間を持つ。`BackendInvitationHintAdapter` はヒントと友達の暇を並行して取得し、両方成功したときだけ結果を返す。`acknowledged` と `visibleToFriends` は友達の暇の応答を使う。再取得の契機はヒントと同じで、友達タブを開いたときにも取り直す。
- `InvitationHintPolicy` が、終わった暇の除外、誘える候補（残り1時間以上、最大24時間）、「いつ？」に足す候補を決める。`TimeCandidate.Kind.friendAvailability` は `origin` を付けない。
- `FriendAvailabilitySection` が友達のプロフィールの「暇」の区分を表示する。

#### 自動提案の削除（iOS、7.1）

- 削除する画面と状態: お知らせの「自動提案と予定」、設定シートの自動提案の区分と提案してよい友達の画面、友達プロフィールの許可の行、ホームとカレンダーの自動提案の予定、ホームのデモの提案の操作、`AutomaticScheduling` モジュール（push の部分は notification が先に移す）。
- 友達プロフィールのブロックと通報は、ios-safety-settings が Safety の API へ差し替えた後に、自動提案の Feature への依存を消す。

#### デモ（9）

- `HimatchPrototypeScenario` に、デモの友達の暇（ホストの暇と重なる区間）と、ヒントの応答を作る処理を加え、提案の処理を消す。ヒントからお誘いを送ると、既存の `simulateAcceptance` でデモの友達が参加OKを返す（9.1）。
- 全て `#if DEBUG` に置き、Release に含めない（9.2）。

## Data Models

- `public.user_profiles.availability_meaning_acknowledged_at timestamptz`（既存の行は null、新しい行は作成時刻）。
- `public.hostings.origin text not null default 'manual' check (origin in ('manual','hint'))`（backend-hosting Requirement 8 が持つ）。
- `private.invitation_hint_daily`（上記）。
- 計算のための索引: 暇は既存の `availability_slots(owner_user_id, start_at)` で足りる。友達の取り出しのため `friendships(user_high_id) where active` を加える（research.md）。

## Error Handling

- ヒントの取得: 認証 401、退会手続き中 403、DB 障害 503。iOS は区分を出さないだけで、エラーを表示しない（4.9）。
- お知らせ: 記録の失敗は表示せず、次の起動でもう一度出す。設定: 失敗は区分の中に短く表示し、サーバーの値を取り直す。
- 旧 API: 経路がなく 404。iOS の新しい版はこの経路を呼ばない。

## Testing Strategy

- SQL（`invitation_hints.test.sql`）
  - 承認済み友達だけ、ブロック・退会手続き中・設定がオフ・解除後は除く。
  - 15分の繰り下げ、1時間未満の除外、24時間での切り、友達1人1件、募集中のお誘いと重なる候補を飛ばす。
  - 応答の項目に暇の一覧・カテゴリ・重ならない区間がない。暇・お誘い・友達が変わらない。
  - 既存の行は未確認、新しいプロフィールは確認済み、確認の冪等性。集計に個人の値がない。
- SQL（`remove_automatic_scheduling.test.sql`）: 前提がなければ止まる。適用後に `scheduling_*` の表と関数がない。8つの関数が元の名前で動き、権限が元どおり。暇の加減算、お誘いの作成・返事・取消、申請・承認・解除の既存テストが通る。ブロックの拒否が続く。
- Rust（`src/hints.rs`）・Worker（`test/runtime.worker.test.ts`）: 応答の形と `no-store`、ログに区間がない、旧経路が 404、cron が配送だけになる。
- iOS
  - `InvitationHintPolicy`: 3件・2件の上限、開始の順、終わったヒントの除外、承認済みでない相手の除外。
  - `TimeCandidatePolicy`: ヒントが先頭で既存の候補が残る。ヒントと同じ区間のあなたの暇は出ない。ヒントがなければ従来どおり。
  - AppFeature: ヒントを押すと友達1人と時間が選ばれる、送信で `origin: hint`、時間を変えると `manual`、作成後の再取得、取得失敗で区分が消える、お知らせを1度だけ出す。
  - 「非公開」の文言が残っていないこと（文字列の検査）。
  - デモ: ヒント → お誘い → デモの友達の参加OK までを Prototype シナリオで完了する。
- Simulator: 誘うカードの「合いそう」、i ボタンのシート、VoiceOver の読み上げを確かめる。

- 友達の暇: SQL（`friend_availability.test.sql`）で、確認なしで見えること、設定のオフ・ブロック（両向き）・退会手続き中・解除後・友達以外の除外、区間の統合、返す項目を確かめる。Rust で項目の限定と設定の入力、Swift Testing で候補・表示の判断、お知らせ、設定の保存と失敗を確かめる。
- 参加OKした時間: SQL（`promised_time_not_free.test.sql`）で、主催者と参加OKした人の双方、一部と全部、複数人、返事待ち、返事の変更、取消、退会手続き中、暇の行が変わらないことを確かめる。Swift Testing（`PromisedTimeTests`）で、表示する暇、候補、分かれた暇の削除を確かめる。

## Security Considerations

- 既知の限界: 同じお誘いを受けたほかの友達は、主催者の暇が減ったことから、だれかが参加OKしたと推測できる。だれかは分からず、別の約束の場合とも区別できない（11.5）。
- 友達の暇は `invitation_hints` と `friend_availability` の中でだけ読み、クライアントの権限では直接読めない。後者は、見せる設定の承認済みの友達の区間だけを返す。
- 既知の限界: 本人が自分の暇を出し入れすると、友達の暇を探れる。MVP では許容し、説明で隠さない（research.md）。
- ヒント由来の記録は主催者のお誘いの列にだけあり、招待先と第三者の投影に含めない（5.3）。

## Migration Strategy

- 参加OKした時間: migration（202701010001）は 202612310005 の後に当てる。応答の形は変わらず、Worker の変更はない。旧版の iOS でも友達に見える暇からは外れ、本人の画面には登録したままの暇が残る。
- 友達の暇: migration（202612310005）→ Worker → iOS の順に出す。設定は最初からオンのため、旧版のアプリだけを使う人の暇も、配備した時点から新しい版を使う友達に見える。旧版にはお知らせと設定がない。
- 適用順: notification（202612070001）→ backend-safety（202612070002）→ お誘いの origin（backend-hosting、202612070003）→ ヒント（202612070004）→ 自動提案の削除（202612070005）。Worker は notification の migration の後に新しい配送を、削除の migration の後に自動提案のない版を配備する。
- iOS は、ヒントと通知と Safety の API が使える Backend に対して、自動提案のない版を出す。旧 TestFlight の版は、削除の後は自動提案の画面で「利用できません」になる（7.5）。
