# API 契約

2026-12-13 の Worker 置換後もクライアントの API 経路は維持する。本人 API の応答は失敗時も `Cache-Control: private, no-store`。認証後に JSON 本文を読み込む操作は 128 KiB を上限とし、超過時は HTTP 413（`payload_too_large`）を返す。JWT の有効期限は必須。STG の DEBUG ログインも同じ検証を受ける。


第一段階の主フローは、お誘い（Hosting）と、それを後押しする [お誘いのヒント](../../.kiro/specs/invitation-hints/requirements.md) である。自動提案の API（`/v1/automatic-scheduling/*`）は 2026-12-06 に削除した。API は未公開のため、削除した経路に専用の終了応答は置かない。

## 所有者と生成方向

公開契約は生成処理の実装時に `apps/backend/openapi/openapi.yaml` へ配置します。
Backend が HTTP スキーマ、OpenAPI の生成、実装との整合性、互換性、成果物の公開を所有します。
iOS と他 Backend は、公開契約から自身のクライアントを生成し、自身の内部モデルへ変換します。

```text
Backend HTTP Schema
        ↓ export-openapi
Backend 所有の OpenAPI
        ↓ 利用側が生成
Swift / TypeScript / Kotlin のクライアント
        ↓ Mapper
利用側の内部モデル
```

HTTP スキーマを正本とし、OpenAPI は生成物としてレビューします。
OpenAPI とリクエスト検証を別々に手動管理しません。
利用側が生成元の TypeScript コードを直接参照することは禁止します。

## 更新手順

1. Backend の HTTP スキーマとルートを変更する。
2. Backend が所有するエクスポート処理で OpenAPI を生成する。
3. 生成差分とサンプルレスポンスをレビューする。
4. 構文、規約、既存契約との互換性を検証する。
5. 利用側の契約更新 PR でクライアントを再生成する。
6. Backend のテストと iOS の Adapter テスト、ビルドを実行する。

生成物はコミットし、CI で再生成して差分と未追跡ファイルを検出する方針です。
生成ツール、設定、入力契約のバージョンを固定し、時刻などの非決定的な出力を避けます。
これらの生成と検証処理は今回まだ実装していません。

## 内部型の非公開

DB のキー、ビットマスク、TTL などを公開 DTO にそのまま流出させません。
たとえば暇時間を日時の区間として公開する場合は、各機能の Presentation のレスポンス Mapper で明示的に変換します。
具体的なフィールド、状態値、認可条件は各機能の仕様で決めます。
iOS では各機能の Infrastructure に API DTO と内部モデルの変換を置きます。
生成型は通信基盤と API Adapter / Mapper のみに制限し、Application、Domain、TCA の State と Action へ流しません。

## 契約の配布

同じモノレポでは、コード生成時だけ Backend の OpenAPI ファイルを参照できます。
生成されたクライアントを利用側に保持し、Backend の変更だけで iOS の通常ビルドを最新契約へ更新しません。
独立更新が必要になったら、公開した不変のバージョン付き契約を入力にします。

公開契約は、たとえば `himatch-api-openapi-v1.3.0.yaml` のように識別します。
公開したバージョンの内容は上書きしません。
GitHub Releases、オブジェクトストレージ等の配布先と保存期間は未決定です。
稼働中の `/openapi.json` を毎回取得する方式は、再現可能なビルドの主経路にしません。

## 互換性

初版の業務 API は `/v1` を接頭辞とする方針です。
`/v1/me`は本人プロフィールのGET/PUT、`/v1/account-deletion-requests`はApple再認証を伴う削除受付・状況照会として定義します。
保護APIは`Authorization: Bearer <Supabase access token>`を要求し、本人IDはJWTのsubjectからのみ確定します。
友達の`/v1/friendships`と関連 mutation、本人限定の`/v1/availability`、実招待の`/v1/hostings`は下記の固定契約とする。
古い iOS が残る前提で、既存クライアントの動作を維持します。

フィールド削除、名前変更、意味変更、リクエストの必須項目追加、レスポンス形状変更は互換性を検討します。
optional から required への変更は、リクエストとレスポンスで影響が異なるため、方向と生成クライアントの挙動を確認します。
optional フィールド追加も、利用側が未知フィールドを受け入れることを確認します。
enum 値追加は、未知値を扱えない生成クライアントを壊す可能性があるため、自動的に安全とは扱いません。

CI の比較対象は PR のベース契約とし、リリース時にはサポート中の公開契約も確認します。
構造差分ツールだけでは認可や意味の互換性は判断できないため、契約テストとレビューを併用します。
破壊的変更には旧 API の併存や非推奨期間を設けます。
サポート期間と廃止条件は未決定です。

## イベント契約

Outbox、SQS、通知 Worker を導入する場合は、単一 Backend 内部のデプロイ単位として扱う方針です。
別 Backend が購読する公開イベントを導入するときは、Producer 所有の JSON Schema または AsyncAPI としてバージョン管理します。
Producer と Consumer で TypeScript interface を直接共有しません。

## ユーザーアカウント契約

- `GET /v1/me` → `{ userId, profile: null | { nickname, presetIconKey } }`
- `PUT /v1/me` ← `{ nickname, presetIconKey }`、または新しい画像を保存する`{ nickname, iconImage }`。nicknameはtrim後1〜20 grapheme。`presetIconKey`は定義済み4値、色付きの`<値>#<色>`、本人が使用中の`image:<uuid>`のいずれか。友達・お誘い・ヒント・ブロック一覧のアイコンも同じ形式で返す。`iconImage`は64 KiB以下・縦横1024px以下のJPEGのbase64。不適切な語や運営を装うnicknameは文字数違反と同じ`400 invalid_profile`で拒否し、理由を`fields.nickname`で返す。
- `GET /v1/profile-images/{id}` → `{ image }`（JPEGのbase64）。`image:<uuid>`の識別子で取得し、差し替え後や不明な識別子は404。
- `POST /v1/account-deletion-requests` ← `Idempotency-Key` headerと`{ appleAuthorizationCode }`。
- 削除応答は`{ reference, status, statusToken, message? }`。`status`は`accepted`、`processing`、`completed`、`actionRequired`を区別する。
- `GET /v1/account-deletion-requests/{reference}`は`Authorization: Deletion <statusToken>`で削除後も状況を取得する。

生のApple credential、Supabase token、secretを応答・ログへ含めません。

## 友達関係契約

すべての endpoint は `Authorization: Bearer <Supabase access token>` を要求し、本人 ID を JWT subject から確定します。最初の内部 TestFlight は build-time variable により staging API / Supabase へ接続します。

- `GET /v1/friendships` → `{ inviteCode, friends, incomingRequests, outgoingRequests }`。有効コードがなければ7日有効のコードを発行して返す。
- `POST /v1/friendship-invite-code/rotate` → 旧コードを失効し、新しい code を含む snapshot を返す。
- `POST /v1/friendship-invite-code/resolve` ← `{ code }` → `{ candidate: { userId, nickname, presetIconKey } }`。
- `POST /v1/friendship-requests` ← `{ code, operationId }` → mutation 後の snapshot。
- `POST /v1/friendship-requests/{requestId}/accept|reject|cancel` ← `{ operationId, expectedVersion }` → mutation 後の snapshot。
- `DELETE /v1/friendships/{friendId}` ← `{ operationId, expectedVersion }` → mutation 後の snapshot。

`friends` は `{ profile, version, createdAt }`、申請は `{ id, profile, version, createdAt }` を要素とします。profile は `userId`、`nickname`、`presetIconKey` だけです。コードの無効・期限切れ・失効・自己所有・不存在は `invite_code_unavailable` に統一し、version 競合は `friendship_conflict` として返します。mutation の operation ID は利用者ごとの再送安全性、version は楽観的競合検出に使用します。

## 暇時間契約

すべての endpoint は `Authorization: Bearer <Supabase access token>` を要求し、本人IDは検証済みJWT subjectから決める。Supabaseへの処理は publishable key と利用者JWTで行い、RLSを通す。削除受付後の利用者はRLSで読み書きを止める。

- `GET /v1/availability` → `{ slots: AvailabilitySlot[] }`。本人の枠だけを開始順で返す。
- `PUT /v1/availability/{id}` ← `{ start, end, category, visibility }` → `{ slot: AvailabilitySlot }`。`id` はクライアント生成UUIDで、新規作成と同じ入力の再送に限る。既存IDへ異なる入力を送ると `409 availability_conflict`。編集APIとしては使わない。
- `DELETE /v1/availability/{id}` → `204`。存在しない本人枠の削除は冪等に成功する。他人の枠はRLSにより変更されない。
- `POST /v1/availability/intervals:union` ← `{ start, end, category, visibility, operationId }` → `{ slots: AvailabilitySlot[] }`。重なる・接する本人暇を連鎖的に統合し、指定属性を統合後の全区間に適用する。
- `POST /v1/availability/intervals:subtract` ← `{ start, end, operationId }` → `{ slots: AvailabilitySlot[] }`。重なる全枠から選択区間を差し引き、残りに元の属性を引き継ぐ。募集中候補に触れる場合は一件も変更せず競合を返す。

`AvailabilitySlot` は `{ id, start, end, category, visibility }`。日時はISO 8601で送信し、サーバーはUTCへ正規化する。時刻は絶対時刻で15分境界、開始が未来、終了は開始より後かつ現在から14日以内。カテゴリは `game`、`meal`、`call`、`work`、`null`。共有設定は `privateUntilAccepted` または `shareOnHosting` で、未指定時は前者。DBには所有者ごとに重ならない暇区間を保存する。`shareOnHosting` を保存しても、今回の招待配信条件や友達向け暇公開には使わない。

Availability の応答は `Cache-Control: private, no-store` とし、端末や中間キャッシュへ本人の暇を残さない。

旧ID指定APIの内容編集には version と条件付き更新・削除の公開契約を別途追加する。新しい区間OR/減算は選択範囲の操作であり、既存IDの内容編集とは区別する。

## 友達招待契約

すべての endpoint は Bearer access token を要求する。招待先は `{ type: "friend", id: UUID }` の配列とし、将来のグループは別 variant を追加してサーバーで個人へ展開する。現時点では承認済み友達のみ受け、選んだ全員へ暇登録の有無に関係なく送る。

- `POST /v1/hostings` ← `{ start, end, mode, area?, category?, activity?, targets, availabilityMetadata: { category, visibility }, origin?, operationId }`。本人暇のOR登録と募集・全招待を同一トランザクションで保存し、募集ID、状態、候補区間、versionを返す。回答期限は候補終了時刻 `end` と一致する。`activity` は自由に書いた内容で、1〜40文字の1行とし、`category` と同時に指定できない。投影はホストと招待された人の両方に `activity`（なければ `null`）を返す。`origin` はお誘いのヒントから作ったときだけ `"hint"` を送り、省略は通常のお誘いとする。それ以外の値は `400`。`origin` は評価の集計だけが読み、どの投影にも含めない。
- `GET /v1/hostings` と `GET /v1/hostings/{id}` → 本人の役割に応じた募集・招待投影。ホストには参加OKした相手と回答区間だけを返し、未回答・辞退・既読・友達の暇登録状況を返さない。
- `PUT /v1/hostings/{id}/response` ← `{ status: "accepted"|"declined", intervals, operationId, expectedVersion }`。参加OKには候補内の15分単位の一部区間を要求し、回答だけでは受信者の一般的な暇を増やさない。
- `POST /v1/hostings/{id}/cancel` ← `{ operationId, expectedVersion }`。ホスト本人だけが募集中を取り消す。暇は残り、取消後は候補範囲の区間削除が可能になる。

募集投影の共通項目は `{ id, start, end, mode, area, category, status, version }`。公開 `status` は `open`、`cancelled`、`expired`。ホスト向けは `acceptedParticipants: [{ userId, nickname, presetIconKey, intervals }]` のみを追加し、受信者向けは `host: { userId, nickname, presetIconKey }` と本人の `myInvitation: { status, version, intervals }` のみを追加する。`status` の DB 内部表現は公開しない。

募集の構造不正は `400 invalid_hosting`、DB 制約違反は `400 hosting_invalid`、本人に見せられない募集や招待先は `404 hosting_unavailable`、操作IDの異なる内容への再利用・version競合は `409 hosting_conflict` とする。区間削除が募集中に触れる場合は `409 availability_hosting_conflict` を返す。区間 API の構造不正は `400 invalid_availability`、DB 制約違反は `400 availability_unavailable`、操作IDの異なる内容への再利用は `409 availability_conflict` とする。

候補終了が回答期限で、開始後も終了までは回答・変更・取消を受け付ける。すでに終わった区間の参加OKは拒否する。各操作は actor と操作IDで冪等にし、既存状態の変更は version で競合を検出する。第三者には募集の存在を明かさず、全応答は `Cache-Control: private, no-store` とする。予定の最終確定とPush配信はこの契約に含めない。

## 通知契約

- `PUT /v1/notifications/device` ← `{ token, environment, enabled }` → `{ device: { enabled } }`。Bearer access token の本人の端末を登録・停止する。`token` は 64 桁の16進（大文字は小文字にして保存）、`environment` は `sandbox` または `production`。

所有者は JWT の subject だけで決め、要求に所有者 ID を含めない。登録で別の所有者からトークンが移るときは、前の所有者宛ての未配信を止める。停止は本人が所有するトークンだけを止め、別の利用者へ移ったトークンには何もしない。応答に他の機能の状態を含めない。入力の誤りは `400 notification_invalid`、認証は `401`、退会手続き中は `403 account_deletion_in_progress`、DB の障害は `503`。全ての応答は `Cache-Control: private, no-store` とする。

通知の依頼・配送の取り出し・結果の記録は DB 関数と service role の RPC で、クライアント向けの API を持たない。APNs のペイロードは、主催者の表示名と遊ぶ内容を差し込んだ題と本文、表示されない独自キー `kind`・`recipientId` だけを持つ。日時・会い方・エリアは含めない。取り消し・終了・退会・ブロックで見せられないときは、名前のない固定の文にする。

## ブロック・通報契約

- `POST /v1/safety/blocks` ← `{ userId, operationId }` → `{ blocked: true }`
- `DELETE /v1/safety/blocks/:userId` ← `{ operationId }` → `{ blocked: false }`
- `GET /v1/safety/blocks` → `{ blocks: [{ userId, nickname, iconKey }] }`（新しい順、日時なし、削除済みの相手を含めない）
- `POST /v1/safety/reports` ← `{ userId, reason, hostingId?, operationId }` → `201 { reported: true }`。`reason` は `spam`・`harassment`・`other`。`hostingId` は、そのお誘いの招待先が主催者を通報するときだけ受け付ける。

本人は JWT の subject だけで決める。ブロックと通報は、友達関係（解除済みを含む）・友達申請・お誘いのいずれかで接点のある相手だけを対象にする。ブロックは友達の解除、未処理の申請の取消、募集中のお誘いの招待の見送りを、通常の操作と同じ状態で同じトランザクションに適用し、解除しても戻さない。ブロック中は申請・友達の成立・招待を拒否し、相手の招待コードは無効なコードと同じ `invite_code_unavailable` にする。

同じ `operationId` の同じ内容の再送は保存済みの結果を返し、異なる内容は `409 safety_conflict`。入力の誤りは `400 safety_invalid`。自分・接点なし・存在しない相手・解除の対象なし・通報の条件外は、理由を区別しない `404 safety_unavailable`。認証は `401`、退会手続き中は `403 account_deletion_in_progress`、DB の障害は `503`。全ての応答は `Cache-Control: private, no-store` とする。

## お誘いのヒント契約

- `GET /v1/invitation-hints` → `{ acknowledged, hints: [{ friend: { id, nickname, iconKey }, start, end }] }`。本人と承認済みの友達の暇が重なる時間を、友達1人につき最も早い1件、開始の早い順に返す。
- `POST /v1/invitation-hints/acknowledgement` ← `{}` → `{ acknowledged: true }`。旧版のアプリのために残す。記録するだけで、ヒントを返す条件には使わない。何度呼んでも成功する。

ヒントは現在から14日以内の、1時間以上の重なりだけを返し、24時間を超える重なりは開始から24時間で切る。2人の間の募集中のお誘いと重なる候補は飛ばす。ヒントの応答には、友達の暇の一覧、重ならない時間、カテゴリと公開設定を含めない。友達が暇を見せない設定、退会手続き中、またはブロックがある場合は、その友達のヒントを返さない。`acknowledged` は常に true で、旧版のアプリのために残す。認証は `401`、退会手続き中は `403 account_deletion_in_progress`、DB の障害は `503`。全ての応答は `Cache-Control: private, no-store` とし、区間と友達の識別子をログに出さない。

## 友達の暇の契約

- `GET /v1/friend-availability` → `{ acknowledged, visible, friends: [{ friendId, intervals: [{ start, end }] }] }`。承認済みの友達の暇を、現在の15分枠から14日以内で、開始の早い順に返す。接する・重なる暇は1つにまとめ、カテゴリ、公開設定、暇の ID は返さない。`acknowledged` は本人がお知らせを閉じたか、`visible` は本人の暇を友達に見せているかを示す。
- `POST /v1/friend-availability/acknowledgement` ← `{}` → `{ acknowledged: true }`。本人が、暇が友達に見えるというお知らせを閉じたと記録する。何度呼んでも成功する。
- `PUT /v1/friend-availability/visibility` ← `{ visible: boolean }` → `{ visible }`。本人の暇を友達に見せるかを変える。真偽値でない入力は `400 availability_visibility_invalid`。

暇は最初から友達に見える。本人の `acknowledged` と `visible` は、友達の暇を返す条件にしない。友達が見せない設定、暇なし、退会手続き中、ブロック（どちら向きでも）の場合は、理由を区別せずその友達を含めない。旧版のアプリだけを使う人の暇も見える。参加OKした時間は、主催者と参加OKした人の双方の暇から除いて返し、お誘いや返事の取消で戻る。ヒントの計算でも同じく除く。本人の `GET /v1/availability` は登録したままの暇を返す。エラー、`Cache-Control`、ログの扱いはヒントと同じ。

## 現在の配置

HTTP実装は存在しますが、OpenAPI生成スクリプトと生成クライアントはまだ存在しません。初版iOS Adapterはプロフィール、友達関係、削除の固定契約を局所DTOへ変換し、生成経路導入時に置き換えます。

### システム操作からの同一操作再送

暇union/subtractは本人・操作種別・operationIdで保存済みpayloadとresultを照合し、同じ入力は保存済み結果を返します。募集create/cancelはactor・operationIdの記録を新規日時・status・version検証より先に確認し、同じpayloadは対象募集の現在の認可済みprojectionを返します。create再送で新たな招待は作らず、cancel再送で初回のexpectedVersionを変更しません。異なるpayloadのID再利用は409です。これは202609260001/202609260002の既存migrationを確認した契約であり、新しいAPIの追加ではありません。
