---
type: Design
title: "通知の設計"
description: "通知の依頼・端末登録・配送・iOS の許可と開封を、業務から独立したモジュールとして設計する"
status: draft
sources:
  - id: requirements
    resource: ./requirements.md
    title: 通知の要件
  - id: research
    resource: ./research.md
    title: 通知の切り出しの調査
kiro:
  depends_on:
    - apps/backend/src/notification.rs
    - apps/backend/src/router.rs
    - apps/backend/host/index.ts
    - apps/backend/host/apns.ts
    - apps/backend/host/io.ts
    - .kiro/specs/notification/requirements.md
    - .kiro/specs/notification/research.md
    - .kiro/steering/product.md
    - .kiro/specs/backend-hosting/requirements.md
    - .kiro/specs/backend-user-account-management/design.md
    - supabase/migrations/202610300001_automatic_scheduling.sql
    - supabase/migrations/202612060001_hosting_invitation_notification.sql
    - apps/ios/Himatch/Notification/Infrastructure/Adapter/PushRegistrationAdapter.swift
---

# Design Document

## Overview

通知を、自動提案から独立した Backend と iOS のモジュールにする。依頼元の機能は DB 関数 `private.notification_request` を自分のトランザクションの中で呼ぶだけで、端末・配送・本文・再送は通知モジュールが受け持つ。
旧通知基盤から移行したデータと RPC を継続利用する。端末の入力と配送の段取りは Rust、Workers のイベント・設定値と APNs の署名・送信は TypeScript のホストに置く。Rust への切り替えに伴う新たなデータ移行はない。

### Goals

- 依頼元は「受信者・種類・対象」だけを渡し、通知の内部構造を知らない（1.1）。
- 既存の端末登録とお誘いの受信通知を、再登録なしで引き継ぐ（8.1、8.2）。
- 自動提案を削除しても通知が動き続ける（invitation-hints Requirement 7.3 の前提）。

### Non-Goals

- 種類ごとの購読設定、バッジ、Android、メール、お知らせ一覧の内容。
- 通知を作る業務規則（お誘いの受信通知をいつ作るかは backend-hosting が持つ）。

## Boundary Commitments

### This Spec Owns

- `private.notification_kinds`・`notifications`・`notification_devices`・`notification_deliveries` と、依頼・取り下げ・端末・配送の DB 関数。
- `PUT /v1/notifications/device` と、配送の Worker（定期実行の配送部分、APNs アダプター、種類ごとの文）。
- iOS の `Notification` モジュール: 通知許可、端末登録と停止、AppDelegate、通知を開いたときの処理、設定シートの通知の区分。
- 旧通知基盤からのデータ移行と、旧端末登録の経路の互換。

### Out of Boundary

- 通知を依頼する条件と時点（各依頼元の仕様）。お誘いの受信通知のトリガーは backend-hosting が持つ。
- 通知を開いた後に表示する各画面の中身。種類から画面への対応は ios-app-integration が登録する。
- 自動提案の通知の種類と旧テーブルの削除（invitation-hints が自動提案と一緒に消す）。

### Allowed Dependencies

- `private.account_is_active`、`public.account_deletion_requests`（backend-user-account-management）。
- 共通ルーターの本人確認、`src/lib.rs` の `rpc`・`admin`、イベントごとの `Io`。ホストは HTTP 要求から配送専用の権限と APNs を利用できないようにする。
- iOS の認証セッション（現在の本人の取得）と `AppConfiguration`。
- 依頼元は通知に依存してよいが、通知は依頼元のテーブル・型・モジュールに依存しない。例外は、文に差し込む内容を読む `private.notification_content` から依頼元の関数を呼ぶことだけとする。

### Revalidation Triggers

- `private.notification_request` の引数、種類の登録方法、取り下げの契約が変わったとき（依頼元の再確認）。
- 端末 API の形、APNs ペイロードの独自キー（`kind`・`recipientId`）が変わったとき（iOS の再確認）。
- 定期実行の間隔、配送の lease の長さが変わったとき。

## Architecture

### 切り出し前の構成（履歴）

以下は移行前の背景。現行の Worker は次節の構成を使う。

- 端末の所有者の移転、古いセッションからの停止、退会の除外、5分の lease、無効なトークンの停止、delivery id を APNs の collapse id に使う重複表示の回避は、すでに今の基盤で動いている。挙動は保ったまま、名前と依存だけを入れ替える。
- 配送の取り出しは自動提案のグローバルな advisory lock（`scheduling_lock`）を取っている。新しい関数は `for update skip locked` と lease だけで重複を防ぎ、自動提案の lock を使わない。
- お誘いの受信通知は `public.hosting_invitations` の AFTER INSERT トリガーが、通知の行を直接書いている（PR #23）。この書き込みを `private.notification_request` の呼び出しに置き換える。

### Architecture Pattern & Boundary Map

```mermaid
graph TB
    HostingTrigger[Hosting invitation trigger] --> Request[notification_request]
    Request --> Notifications[notifications]
    Request --> Deliveries[notification_deliveries]
    Devices[notification_devices] --> Request
    DeviceApi[PUT notifications device] --> Devices
    Cron[Worker cron] --> Delivery[Rust notification delivery]
    Delivery --> Claim[notification_delivery_claim]
    Claim --> Deliveries
    Delivery --> Apns[APNs adapter]
    Apns -->|outcome| Delivery
    Delivery --> Finish[notification_delivery_finish]
    IosModule[iOS Notification module] --> DeviceApi
    IosModule --> AppRouting[ios-app-integration routing]
```

- 依存の向き: Backend は HTTP と定期実行の各入口から Rust の通知モジュールを呼ぶ。通知モジュールからホストへの呼び出しは `Io` を介す。iOS は Domain → Application(Port) → Infrastructure → Presentation(Dependency・Reducer・View)。
- 依頼元から通知への依存は DB 関数の呼び出しだけにする。Worker の通知モジュールは他の業務モジュールを import しない。

### Technology Stack

| Layer | Choice | Role | Notes |
|---|---|---|---|
| Data | Supabase Postgres | 通知・端末・配送、依頼と配送の関数 | 既存。advisory lock を使わない |
| Backend | Rust/Wasm on Cloudflare Workers | 端末 API、配送の制御 | APNs の署名はホストの `jose`（ES256） |
| Runtime | Workers Cron Triggers | 通知配送だけを毎分実行 | `controller.cron` の値を検証 |
| iOS | SwiftUI、TCA、UserNotifications | 許可、端末登録、開封の処理、設定の区分 | iOS 17+ |

## File Structure Plan

### Directory Structure

```
supabase/migrations/202612070001_notification.sql      # 新テーブル・関数・RPC、データ移行、お誘いトリガーの置換、旧 device RPC の委譲
supabase/tests/notification.test.sql                   # 依頼・端末・配送・移行・権限
apps/backend/src/notification.rs                       # 端末の検証・登録、配送、文の作成、結果の記録、単体テスト
apps/backend/src/wasm.rs                               # HTTP・cron の Wasm 入口
apps/backend/host/io.ts                                # イベントごとの RPC と APNs の権限
apps/backend/host/apns.ts                              # APNs の認証、送信、結果の分類
apps/backend/test/apns.worker.test.ts                  # 署名、本文、独自キー、送信結果
apps/backend/test/runtime.worker.test.ts               # 実行時の認証と cron
apps/ios/Himatch/Notification/
├── Domain/Model/NotificationModels.swift              # PushEnvironment、NotificationKind、OpenedNotification、NotificationFailure
├── Application/Port/NotificationDeviceRepository.swift
├── Infrastructure/Adapter/PushRegistrationAdapter.swift   # 旧 SchedulingPushAdapter（許可・トークン・保存）
├── Infrastructure/Adapter/NotificationAppDelegate.swift   # 旧 SchedulingAppDelegate
├── Infrastructure/Adapter/NotificationDeviceWriter.swift  # 端末書き込みの直列化 actor
├── Infrastructure/Adapter/BackendNotificationDeviceAdapter.swift
├── Presentation/Dependency/NotificationEffects.swift
├── Presentation/Reducer/NotificationSettingsFeature.swift
├── Presentation/View/NotificationSettingsSection.swift
├── Presentation/View/NotificationPromptCard.swift
└── Presentation/View/NotificationIntroSheet.swift
apps/ios/HimatchTests/Notification/NotificationTests.swift
```

### Modified Files

- `apps/backend/src/router.rs` で端末 API に本人の認証を適用する。
- `apps/backend/host/index.ts`・`cloudflare.config.ts` では毎分の配送だけを受け付ける。自動提案の定期実行は invitation-hints の移行で削除した。
- `apps/ios/Himatch/HimatchApp.swift` — `@UIApplicationDelegateAdaptor(NotificationAppDelegate.self)`。
- `apps/ios/Himatch/App/Composition/AppRuntime.swift`・`AppCompositionRoot.swift` — `notificationEffects` を組み立て、`schedulingEffects` から通知の処理を外す。
- `apps/ios/Himatch/App/Presentation/AppFeature.swift`・`AppView.swift` — 設定シートの通知の区分を差し替え、サインアウト・失効・切替・削除で停止する。開封の処理は ios-app-integration の対応表を使う。
- 旧 `AutomaticScheduling` の push 関連ファイルは移動で消える。モジュールの残りの削除は invitation-hints が行う。

## System Flows

```mermaid
sequenceDiagram
    participant Owner as Requester transaction
    participant Req as notification_request
    participant Cron as Worker cron
    participant Db as notification_deliveries
    participant Apns as APNs
    Owner->>Req: recipient kind subject
    Req->>Db: notification and pending deliveries
    Cron->>Db: claim with lease
    Cron->>Apns: title and body with collapse id
    Apns-->>Cron: outcome
    Cron->>Db: finish sent or retry or invalid_token
```

- 依頼は依頼元のトランザクションの中で行う。依頼元が失敗すれば通知も残らない。通知の関数は例外を投げない（2.1）。ただし未知の種類だけは開発時の誤りとして拒否する（1.5）。
- 取り出しは `pending`、または lease が切れた `leased` を最大50件、`for update skip locked` で取る。

## Requirements Traceability

| Requirement | Summary | Components | Interfaces |
|---|---|---|---|
| 1.1–1.7 | 依頼の契約 | NotificationStore | `notification_request`、`notification_withdraw`、`notification_kinds` |
| 2.1–2.3 | 業務から独立 | NotificationStore、`notification::scheduled` | 例外を投げない依頼、業務テーブルを書かない |
| 3.1–3.7 | 端末 | NotificationStore、`notification::handle` | `notification_device`、`PUT /v1/notifications/device` |
| 4.1–4.7 | 配送 | DeliveryRpc、`notification::scheduled`、ApnsNotificationAdapter | `notification_delivery_claim`・`finish` |
| 5.1–5.5 | 文と説明 | `invitation_text`、`private.notification_content`、NotificationSettingsSection、NotificationIntroSheet、NotificationPromptCard | 取り出しの `content` |
| 6.11 | 登録・ログイン直後のモーダル | NotificationIntroSheet、AppFeature | `State.notificationIntro`、`FirstMatchRecord.notificationIntroShown` |
| 6.8–6.10 | ホームでの勧めと状態の読み直し | NotificationPromptCard、NotificationSettingsFeature、AppFeature | `State.notificationPrompt`、`FirstMatchRecord.notificationPromptDeclined` |
| 6.1–6.7 | iOS の許可と登録 | NotificationSettingsFeature、NotificationEffects、PushRegistrationAdapter | `NotificationEffects` |
| 7.1–7.4 | iOS の開封 | NotificationAppDelegate、NotificationEffects | `OpenedNotification`、`NotificationRouting` |
| 8.1–8.5 | 移行 | Migration | 移行 SQL、旧 device RPC の委譲、配備順 |

## Components and Interfaces

| Component | Layer | Intent | Req | Contracts |
|---|---|---|---|---|
| NotificationStore | Data | 依頼・取り下げ・端末の DB 関数とテーブル | 1, 2, 3, 4.6 | Service, State |
| DeliveryRpc | Data | 取り出しと結果の記録（service role） | 4 | Batch |
| `notification::handle` | Backend Presentation | 端末 API | 3 | API |
| `notification::scheduled` | Backend Application | 取り出し→送信→記録 | 2, 4 | Batch |
| ApnsNotificationAdapter | Backend Infrastructure | APNs ES256、送信、独自キー | 4, 5 | Service |
| PushRegistrationAdapter・NotificationAppDelegate | iOS Infrastructure | OS の許可とトークン、開封 | 6, 7 | Service |
| NotificationEffects | iOS Presentation | 本人に結びついた登録・停止・同期 | 6 | Service |
| NotificationSettingsFeature・Section | iOS Presentation | 設定シートの通知の区分 | 6 | State |
| Migration | Data | 旧基盤からの移行と互換 | 8 | Batch |

### Data

#### NotificationStore

**Responsibilities & Constraints**
- 種類の登録表 `private.notification_kinds(kind text pk, subject_type text not null)` に、依頼元の仕様が定めた種類だけを置く。最初の行は `('hosting_invitation','hosting')`。
- 通知は依頼元のテーブルへの外部キーを持たない。対象は `subject_type` と `subject_id` で表す（1.1）。
- 依頼・取り下げ・端末の関数は `security definer`、`search_path` を固定し、`public`・`anon`・`authenticated` から EXECUTE を外す。依頼の関数は依頼元の DB 関数・トリガーからだけ呼ばれる（1.7）。

##### Service Interface

```sql
-- 依頼元のトランザクションの中で呼ぶ。未知の種類・種別の不一致は例外、それ以外は何もしないで戻る
private.notification_request(p_recipient uuid, p_kind text, p_subject_type text, p_subject_id uuid) returns void
-- 対象の削除時に依頼元が呼ぶ。未配信の配送を stopped にする
private.notification_withdraw(p_subject_type text, p_subject_id uuid) returns void
-- 本人の端末の登録・停止。actor は auth.uid()
public.notification_device(p_token text, p_environment text, p_enabled boolean) returns jsonb  -- {"enabled": bool}
```

- `notification_request` の事前条件: 種類が登録済みで、`subject_type` が登録と一致する（1.5）。違えば `23514 notification_kind_invalid`。
- 受信者が `private.account_is_active` でなければ何もしない（1.4）。
- 通知を `on conflict (recipient_id, kind, subject_type, subject_id) do nothing` で1件保存し、新しく保存できたときだけ、受信者の `enabled` な端末ごとに `pending` の配送を作る（1.2、1.3）。依頼より後に登録された端末には配送しない（3.5）。
- 依頼元のデータを読み書きしない（2.3）。配送の失敗・端末なしは依頼元へ伝えない（2.1、2.2）。
- `notification_device` は本人のセッション（`auth.uid()`、`account_is_active`、プロフィールあり）を要求し、入力の形式を検査する（トークンは64桁の16進、環境は sandbox・production）。不正は `23514 notification_invalid`（3.6）。
  - 有効化: トークンの行を `for update` で取り、別の所有者がいれば、その所有者宛ての `pending`・`leased` の配送を `stopped` にしてから所有者・環境・有効を書き換える（3.1、3.2）。
  - 停止: `user_id = actor` の行だけを無効にし、その端末への本人の未配信を `stopped` にする。別の利用者へ移った端末は触らない（3.3、3.4）。
  - 応答は `{"enabled": bool}` だけで、他の機能の状態を含めない（3.7）。

#### DeliveryRpc

##### Batch / Job Contract

- `public.notification_delivery_claim() returns jsonb`: `service_role` にだけ EXECUTE を許し、関数内でも `auth.role()` を確かめる（4.1）。
  - 先に、受信者が有効でない、端末が無効・別の所有者・別の環境である `pending`・`leased` を `stopped` にする（4.6）。
  - `pending`、または `lease_until <= now()` の `leased` を `order by created_at limit 50 for update skip locked` で取り、`leased`、`lease_until = now()+5分` にする（4.2）。
  - 返すのは `[{id, token, environment, kind, recipientId, content}]`。`content` は取り出しのたびに `private.notification_content(kind, subject_id, recipient)` で読み、通知・配送の行に保存しない（5.2）。この関数だけが種類と依頼元の関数を対応させ、お誘いでは backend-hosting の `private.hosting_notification_content` を呼ぶ。見せられないときは null（5.4）。
- `public.notification_delivery_finish(p_id uuid, p_outcome text) returns void`: `leased` の行だけを更新する。`sent`→`sent`、`retry`→`pending`（4.3）、`invalid_token`→`stopped` にし、そのトークンの端末を所有者にかかわらず無効にして、未配信を全て `stopped` にする（4.4）。
- 配送は `unique(notification_id, token)`。同じ通知の再送は同じ delivery id を APNs の `apns-collapse-id` に使い、重複表示を避ける（4.7）。

### Backend

#### `notification::handle`

##### API Contract

| Method | Endpoint | Request | Response | Errors |
|---|---|---|---|---|
| PUT | /v1/notifications/device | `{token: string(64 hex), environment: "sandbox"\|"production", enabled: boolean}` | `{device: {enabled: boolean}}` | 400 `notification_invalid`、401、403 `account_deletion_in_progress`、413 `payload_too_large`（本文が128 KiB超）、503 |

- 全ての応答に `Cache-Control: private, no-store` を付ける。トークンは小文字にして送る。`src/router.rs` が本人を確認する。端末登録には本人 JWT を使い、応答は DB の `enabled` だけから組み立てる。

#### `notification::scheduled` と ApnsNotificationAdapter

- ホストは定期実行からだけ、配送用の `notification_delivery_claim`・`notification_delivery_finish` と APNs 送信を許可する。通常の端末登録からこの経路は利用できない。
- Rust の `notification::scheduled` はまとめて取り出した最大50件を送信前に全件検証する。識別子・トークン・環境の不正や未知の種類が1件でもあれば、その回は何も送らずに失敗する（1.5）。各行は lease 切れで再度対象になる。
- 題と本文は `notification.rs` の `invitation_text` が `content` から作る。例: 題「はるさんからお誘い」、本文「新しいボドゲ」と「アプリで返事できます。」の2行。`content` がないときは題「アイマノ」、本文「新しいお誘いが届きました。アプリで確認してください。」にする（5.1、5.3、5.4）。日時・会い方・場所は DB が渡さない。
- iPhone の「プレビューを表示」の設定に従い、ロック画面での表示は OS が決める。アプリ独自の切り替えは置かない。
- `Delivery::send` が APNs の送信結果を `sent`・`retry`・`invalid_token` のいずれかで記録する。送信例外は `retry`、結果記録の失敗は lease 切れで回復する。一部が失敗しても残りの結果記録まで待ってから、再送や記録失敗を含む回の失敗を報告する。
- ペイロードは `aps.alert {title, body}`、`sound` に、独自キー `kind` と `recipientId` を加える。独自キーはロック画面に表示されない。iOS が開封時の本人照合に使う（7.2）。
- 資格情報が全て未設定なら取り出さない。一部だけ設定されていれば構成エラーにする。配送の行は `pending` のまま残る（4.5）。
- 通常ログにはトークンの全体、受信者、対象を出さない（5.2）。
- 定期処理は `* * * * *` の配送だけ。未知の cron は取り出し前に拒否する。

### iOS

#### PushRegistrationAdapter・NotificationAppDelegate・NotificationDeviceWriter

- `SchedulingPushAdapter`・`SchedulingAppDelegate`・`SchedulingDeviceWriter` を名前と型だけ変えて移す。許可の要求、32バイトのトークンの16進化、15秒の待ち、`Info` の `HIMATCH_APNS_ENVIRONMENT` から環境を決める処理は変えない。
- UserDefaults のキーは `notification.apnsToken`・`notification.enabled` にし、初回に旧キー（`automaticScheduling.*`）の値を移して旧キーを消す。
- `userNotificationCenter(_:didReceive:withCompletionHandler:)` は今と同じく nonisolated で受け、`Task { @MainActor }` の中で `OpenedNotification(kind:recipientId:)` を通知し、`completionHandler()` をメインスレッドで呼ぶ（7.3）。

#### NotificationEffects

```swift
struct NotificationEffects: Sendable {
  var status: @Sendable (_ owner: UUID) async -> NotificationSettingStatus      // .off / .on / .deniedBySystem
  var enable: @Sendable (_ owner: UUID) async throws(NotificationFailure) -> NotificationSettingStatus
  var disable: @Sendable (_ owner: UUID) async throws(NotificationFailure) -> Void
  var synchronize: @Sendable (_ owner: UUID) async -> Void
  var openedNotifications: @Sendable () -> AsyncStream<OpenedNotification>
}
enum NotificationFailure: Error, Equatable { case unauthorized, unavailable, rejected }
```

- 全ての書き込みは `NotificationDeviceWriter` で直列化し、送る直前に「現在のセッションの本人が `owner` と同じか」を確かめる。違えば送らない（6.4）。
- `enable` は利用者の操作からだけ呼ばれ、そのときだけ OS の許可を求める（6.2）。拒否済みなら許可を求めず `.deniedBySystem` を返す（6.3）。
- `synchronize` は起動・サインイン・フォアグラウンドで呼ぶ。ローカルの設定がオンで OS も許可していれば登録し直し、オフなら保存済みトークンで停止を送る（6.5）。
- `disable` はサインアウト、セッション失効、別アカウントへの切替、アカウント削除の受付で呼ぶ（6.4）。失効でトークンが使えないときはローカルの設定だけを消す。端末に残った前の所有者の登録は、次の本人の登録で所有者が移るときに止まる（3.2）。
- Push の許可は、ログイン・お知らせ・お誘いの操作の条件にしない（6.6）。

#### NotificationSettingsFeature と NotificationSettingsSection

- 状態: `status`、`isWorking`、`failure`。操作: `appeared`、`toggled(Bool)`、`openSystemSettingsTapped`、`retryTapped`。
- 表示は設定シートの1つの区分「通知」で、トグル1行と i ボタンだけを置く。i ボタンのシートに「お誘いが届いたときに知らせる」「相手の名前と遊ぶ内容が出る」を短く書く（product.md「画面の簡潔さ」）。OS で拒否されているときだけ「iPhone の設定で許可」の行を出す（6.3）。
- 失敗はトグルを戻さずに行内に短く表示し、再試行の操作を置く。OS の許可の状態とアプリの設定を別々に持つ（6.7）。
- 自動提案や特定の機能の区分に含めない（6.1）。

#### ホームで通知を勧めるカード（NotificationPromptCard）

- 表示の条件は `AppFeature.State.notificationPrompt` が状態から求める。友達が1人以上、`status == .off`、`FirstMatchRecord.notificationPromptDeclined == false` のときに勧める。デモと、状態を読み終える前には出さない（6.8）。
- シートではなくホームの区分の上のカードにし、ほかの操作を止めない（6.6）。答えるまで残し、時間や起動の回数では消さない。
- 「通知をオンにする」は設定と同じ `toggled(true)` を送る。失敗したらカードに残して再試行できるようにする（6.7）。
- 「今はしない」、OS の拒否、設定でのオフで `notificationPromptDeclined` を保存し、以後は勧めない（6.9）。オンにした場合は記録しない。ログアウトで通知が止まった人が同じアカウントで戻ったときは、もう一度勧める。
- カードからオンにして OS に拒否されていたときは、閉じるか、アプリを終了するまで、iPhone の設定を開く案内に変える（6.3）。設定シートでの操作では、設定の行だけに出す。
- `profileSaved` とフォアグラウンドへの復帰でも `appeared` を送る（6.10）。

#### 登録・ログイン直後のモーダル（NotificationIntroSheet）

- `profileSaved` と `authenticationSucceeded` を契機にする。起動時のセッションの復元では出さない。表示した時点で `FirstMatchRecord.notificationIntroShown` をアカウント別に保存し、2回目以降は出さない（6.11）。
- 状態は `AppFeature.State.notificationIntro`（`waitingForHints` → `ready` → `scheduled` → `presented`）。ヒントの説明（invitation-hints 6.3）が先に出るかが決まるまで待ち、ほかのシートやアラートがある間は待つ。閉じる動きと重ならないよう 450 ミリ秒おいて出す。
- 表示中に招待リンクや通知の開封で別のシートを開くときは、モーダルを閉じて譲る。モーダルが終わるまで、ホームのカードは出さない。
- 操作は「通知をオンにする」「今はしない」。「今はしない」は6.9の断りとして扱う。下へスワイプして閉じただけなら断りとせず、友達ができたときにホームのカードで勧める。OS に拒否されていたら、設定を開く案内に変える（6.3）。

#### 開封の処理

- AppFeature は `openedNotifications` を購読し、`recipientId` が現在の本人と一致し、認証が有効なときだけ、最新の状態を取り直してから対応表の画面を開く。一致しない・未サインインのときは通常の起動の画面のままにする（7.1、7.2）。
- 種類から画面への対応表（`hosting_invitation` → お知らせ）は ios-app-integration が `NotificationRouting` として渡す。通知モジュールは各機能の画面を知らない（7.4）。

## Data Models

### Physical Data Model

| Table | Columns | Keys and Constraints |
|---|---|---|
| `private.notification_kinds` | kind, subject_type | pk(kind) |
| `private.notifications` | id uuid, recipient_id uuid → auth.users cascade, kind → notification_kinds, subject_type, subject_id uuid, created_at | unique(recipient_id, kind, subject_type, subject_id)、index(subject_type, subject_id) |
| `private.notification_devices` | token text pk (64 hex), user_id → auth.users cascade, environment, enabled, registered_at, updated_at | index(user_id) where enabled |
| `private.notification_deliveries` | id uuid, notification_id → notifications cascade, token, environment, recipient_id → auth.users cascade, status (pending・leased・sent・stopped), lease_until, created_at, updated_at | unique(notification_id, token)、index(status, lease_until) where status in (pending, leased) |

- 4つの表は全て RLS を有効にし、`public`・`anon`・`authenticated` の権限を外す。業務の内容とトークン以外の個人情報を持たない（5.2）。
- 退会の受付（`account_deletion_requests` への挿入）で、その人の端末を無効にし未配信を `stopped` にするトリガーを置く（4.6）。アカウントの削除では外部キーの cascade で消える。

## Migration Strategy

以下は通知の切り出し時に行う順序（要件8）。Rust 版は切り出しと自動提案の削除を適用済みの DB で動かす。同じ環境に新旧2つの配送用 cron は設置しない。

```mermaid
flowchart TB
    M1[Create tables functions RPCs] --> M2[Copy devices and invitation notifications]
    M2 --> M3[Replace hosting trigger with notification_request]
    M3 --> M4[Delegate old device RPC]
    M4 --> W[Deploy Worker using new claim]
```

1. migration（1トランザクション、`private.scheduling_lock()` を取って旧 Worker の取り出しと直列化する）。
   - 新しい表・関数・RPC を作り、種類 `hosting_invitation` を登録する。
   - `scheduling_devices` を全て移す（所有者・環境・有効、8.1）。
   - `kind = 'invitation'` の通知を `hosting_invitation`・`hosting` として id を保って移し、その `pending`・`leased` の配送を id・状態・lease を保って移す。その後、旧表の端末を無効にし、旧表の未配信を全て `stopped` にする（8.2）。旧表の行は消さず、自動提案の削除の migration で表ごと消す（破壊的な変更を contract の migration に分ける運用、`docs/operations/supabase-auth.md`）。
   - 自動提案の種類（proposal・confirmed・cancelled）は移さない（8.3）。
   - トリガー `scheduling_notify_hosting_invitation` を消し、backend-hosting のトリガー `hosting_invitation_notify`（`private.notification_request(invitee, 'hosting_invitation', 'hosting', hosting_id)`）と、`hostings` の削除時の `private.notification_withdraw('hosting', id)` を置く。
   - `public.automatic_scheduling_device` を、`notification_device` と同じ処理を呼んでから自動提案の snapshot を返す形に置き換える（8.5）。
2. Worker を配備し、`notification_delivery_claim` から取り出す。migration から配備までに作られた招待の通知は新しい表で待ち、配備後に届く。旧 Worker は旧表から取り出し続けるが、旧表の未配信は全て `stopped` なので二重に送らない。移行の直前に旧 Worker が lease を取った行は、新しい表でも同じ id の `leased` として残り、lease 切れの再送は同じ collapse id で重複表示にならない（8.4）。
3. 自動提案の通知は、この migration の後は配送されない。旧表・旧 RPC・自動提案の種類は invitation-hints の削除で消す。

Rust 版を切り戻す場合は、同じ通知 RPC を使う直前の Worker に戻す。DB の migration は戻さない。自動提案の旧テーブルを前提とする版は使わない。

## Error Handling

- 依頼: 未知の種類だけ例外。受信者が無効・端末なし・重複は例外を出さずに戻る（1.3、1.4、2.1）。
- 端末 API: 形式の誤りは 400、認証は 401、退会手続き中は 403、DB の障害は 503。
- 配送: APNs 200 は sent、410 と 400 の `BadDeviceToken`・`DeviceTokenNotForTopic` は invalid_token、それ以外と例外は retry。資格情報なしは取り出さない（4.5）。
- iOS: 登録・停止の失敗は区分の中で表示し再試行できる。OS の拒否は失敗として扱わない（6.7）。

## Testing Strategy

- SQL（`supabase/tests/notification.test.sql`）
  - 依頼: 有効な受信者だけ、同じ依頼の重複なし、未知の種類の拒否、無効な受信者で何もしない、依頼より後の端末へ配送しない、取り下げで未配信が止まる。
  - 端末: 所有者の移転で前の所有者の配送が止まる、古いセッションの停止が新しい所有者を止めない、不正な形式の拒否、`authenticated` から依頼と取り出しを呼べない。
  - 配送: lease 中は重複して取り出さない、retry で戻る、invalid_token で端末と未配信が止まる、退会の受付で止まる。
  - 移行: 端末と招待の通知・配送が id を保って移り、自動提案の種類は移らない。お誘いの作成で通知が1件でき、作成の失敗では残らない。旧 device RPC で登録した端末が新しい表に入る。
- Rust（`src/notification.rs`）と Worker（`test/runtime.worker.test.ts`・`test/apns.worker.test.ts`）で、配送 RPC 名、未知の種類を送らないこと、本文と独自キー、毎分の cron と失敗時の扱い、端末 API の入力・認証・`no-store` を確認する。
- iOS（`NotificationTests.swift`）: 旧キーの移し替え、操作からだけ許可を求める、拒否時に許可を求めない、本人が違えば書き込まない、サインアウト・失効・切替・削除で停止、開封で受信者が違えば画面を開かない、完了処理をメインスレッドで呼ぶ。ホームの勧めは、表示の条件、オン・断る・OS の拒否・失敗、設定でのオフ、次の起動、新規登録直後の状態の読み込みを確かめる。モーダルは、登録とログインの直後の表示、一度だけの表示、復元・オン・断りの後に出さないこと、ほかのシートを待つこと、閉じ方ごとの記録を確かめる。
- Staging: 2つのアカウントでお誘いを送り、実機で通知を受け取り、開いてお知らせが表示されることを確かめる。未実施なら成功と記録しない。

## Security Considerations

- 依頼と取り出しをクライアントから呼べないことを、権限の剥奪と関数内の役割の確認の両方で守る（1.7、4.1）。
- 独自キー `recipientId` は利用者の識別子で、表示されない。相手や対象の情報はペイロードに入れない。
