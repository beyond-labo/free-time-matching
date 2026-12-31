---
type: Design
title: "Backend ユーザーアカウント管理設計"
description: "Cloudflare Worker、Supabase Auth/Postgres、Apple token失効の境界設計"
status: stable
sources:
  - id: backend-user-account-research
    resource: ./research.md
    title: Backendユーザーアカウント管理調査
  - id: user-icon-feedback
    resource: conversation://2026-12-31/profile-icon
    title: アイコンに画像と色を選べるようにする依頼
kiro:
  depends_on:
    - apps/backend/host/auth.ts
    - apps/backend/host/apple.ts
    - apps/backend/src/router.rs
    - apps/backend/host/io.ts
    - apps/backend/src/profile.rs
    - apps/backend/src/nickname.rs
    - apps/backend/src/deletion.rs
    - .kiro/specs/backend-user-account-management/requirements.md
    - docs/architecture/technology.md
    - docs/architecture/api-contracts.md
---

# Design Document

## Overview

Cloudflare WorkerをSupabase AuthのResource Serverとして拡張する。
通常のプロフィール操作はpublishable keyと利用者JWTをPostgRESTへ渡し、RLSを二重の認可境界とする。
Apple token失効とSupabase Auth user削除だけを特権Adapterへ隔離する。

### Goals

- 一般利用者のサインインは Apple に限定する。Worker は JWT の署名、issuer、audience、期限、role、UUID subject を検証し、ログイン手段で通常 API の認可を分けない。STGのDEBUGテストユーザー（[ios-staging-test-accounts](../ios-staging-test-accounts/requirements.md)）のセッションも同じく受け付ける。
- アプリ内削除をApple失効とSupabase hard deleteまで完了させる。
- secretを通常処理へ漏らさず、外部I/Oを差し替えて検証できるようにする。

### Non-Goals

- メール・パスワード認証、Android、友達・暇・募集データの永続化。
- Queueを使う長時間ジョブ。初版の外部処理は要求内で同期実行する。

## Boundary Commitments

### This Spec Owns

- Supabase JWT検証、`/v1/me`、`/v1/account-deletion-requests`、プロフィールと削除受付のDB schema。
- Apple code交換・token失効、Supabase Auth admin deleteのAdapter境界。
- migrationのsecretless検証、環境別適用順序、WorkerとiOSへの設定注入境界。

### Out of Boundary

- iOSのnative Apple UI、Supabase session保存、他の業務APIと業務データ消去。

### Allowed Dependencies

- Rust / WebAssembly、Cloudflare Workers、`jose`、Supabase Auth/PostgREST、Apple OAuth endpoint。

### Revalidation Triggers

- Supabase JWT key方式・issuer、Apple token/revoke契約、プロフィール項目、削除対象データの追加。

## Architecture

`apps/backend/host/index.ts` は HTTP 要求を Wasm に渡し、`src/router.rs` が認証とルートを選ぶ。Rust 側は `src/lib.rs` の `Io` を通して Worker の署名検証・外部通信を利用する。秘密情報を Wasm の業務入力に含めない。

| 実装 | 責務 |
|---|---|
| `host/auth.ts` | `jose` による Supabase JWKS 検証。ES256 / RS256 と有効期限を要求。不正な JWT は 401、鍵の取得障害は 503 |
| `src/profile.rs` | 本人の有効状態の確認、書記素数・アイコンのキー・画像（JPEG の容量と縦横）の検証、本人 ID のみを使った保存と投影、画像の取得 |
| `src/nickname.rs` | 表記ゆれをそろえた nickname と小さな禁止語の一覧の照合。普通の名前を巻き込みやすい短い語は、名前全体または英単語が一致したときだけ拒否する |
| `src/deletion.rs` | 受付・冪等性、本人照合、失効と削除の順序、状況の投影 |
| `host/apple.ts` | Apple OAuth、ID token の検証、状況トークンの HMAC |
| `host/io.ts`、`host/supabase.ts` | 要求ごとの資格情報選択、接続先と特権操作の制限、外部通信 |

DB の定義・RLS は `supabase/migrations/` で管理し、`.github/workflows/ci-supabase.yml` で検証する。

## Deployment Flow

- Pull RequestはSupabase CLI 2.117.0を固定し、Docker上の空DBへmigrationを適用してlintとpgTAPを実行する。
- stagingはmain pushから、productionはrelease preflightとEnvironment承認後に、Terraform apply、`db push --dry-run`、`db push --yes`、linked migration履歴確認、Worker deployの順で進める。
- migrationはforward-onlyとし、旧Workerと新Workerの両方で動くexpand / contractを採用する。
- Repository CIはDROP、TRUNCATE、DELETE、rename、SET NOT NULLを破壊的変更候補として停止し、承認済みcontract migrationだけ明示的なreview markerで許可する。
- GitHub `production-plan`はSupabase変更資格情報を持たず、production EnvironmentだけがDB passwordとruntime secretへ到達する。
- stagingとproductionは別Organization、別Project、別Supabase CI identity／access tokenとし、各identityのmembershipを対応Organizationだけへ制限する。runbookは初期構築の完成形とcheckpointを先に示し、既存状態にかかわらず未完了工程から再開できる構成にする。既存Organizationの改名とProject transferは、2 Projectが同じOrganizationにある場合だけ使う補正経路とする。
- 各Organizationへ対応するCI accountだけをDeveloperとして招待し、そのaccountから発行したclassic personal access tokenをGitHubの`staging`または`production` Environmentだけへ登録する。scoped tokenを利用できる場合もOrganization分離を主境界として維持する。
- remote環境は東京regionの`himatch-staging`／`himatch-production`という別Projectにし、Data API ON、自動table公開OFF、自動RLS ONとする。初版ではSupabase Branchingを環境分離に使わない。
- staging用OrganizationはFreeを維持し、production用Organizationは実ユーザーを受け入れるApp Store公開前にProへ変更する。Proは停止回避、日次backup、7日間のlog保持、Email supportに使い、Project-scoped accessの根拠にはしない。
- Workerの公開値はWrangler `--var`、secretはephemeral runnerの`--secrets-file`で同じversionへ渡す。
- DB migration開始後の失敗はlinked履歴を再取得してjob summaryへ部分releaseとして表示し、corrective migrationまたは同一commit再実行へ誘導する。
- TestFlightはrelease refが厳密なannotated tagか現在のmainであることを検証し、archiveへはSupabase URL、publishable key、Backend API URLだけを渡す。

## System Flows

1. JWT を検証し、本人 ID と冪等キーを組にして受付を照会する。既存受付なら同じ状況トークンを再生成し、外部の削除を繰り返さない。
2. 新規受付では、利用者 JWT での `GET /auth/v1/user` と Apple の認可コード交換を並行して行う。Supabase の利用者 ID が JWT の subject と一致し、Apple identity の subject が検証済み Apple ID token の subject と一致することを確認する。不一致なら受付・失効・削除を行わない。
3. 新しい受付を保存する。同時実行で別要求が先に受け付けられた場合はその記録から応答する。新規受付に成功した要求だけが processing に更新し、Apple token の失効、Supabase Auth の本人削除、completed への更新を順に実行する。
4. 受付後の処理に失敗した場合は actionRequired を記録する。記録自体ができなければ依存先の障害として扱う。状況照会は専用トークンを RPC の本文にだけ渡す。

## Contracts

- `GET /v1/me` → `200 { userId, profile: null | { nickname, presetIconKey } }`。
- `PUT /v1/me` ← `{ nickname, presetIconKey }` または `{ nickname, iconImage }` → 同じprofile。`nickname`はtrim後1〜20 grapheme。`presetIconKey`は4種類のテンプレート、`<テンプレート>#<色>`（blue、teal、green、orange、red、pink、brown。色なしは既定のあい色）、または本人が使用中の`image:<uuid>`。`iconImage`は新しい画像のJPEGをbase64にした文字列で、64 KiB以下・縦横1024px以下とし、理由は`fields.iconImage`に返す。禁止した nickname は `400 invalid_profile` とし、`fields.nickname` に理由を返す。
- `GET /v1/profile-images/{id}` → `200 { image }`（JPEGのbase64）。知らない識別子、差し替え済みの画像、退会手続き中の人の画像は404。
- `POST /v1/account-deletion-requests` ← `Idempotency-Key`、`{ appleAuthorizationCode }` → `{ reference, status, statusToken }`。同時競合で既存受付を返す場合は`accepted`または`processing`を保持する。
- `GET /v1/account-deletion-requests/{reference}` ← `Authorization: Deletion <statusToken>` → `{ reference, status, message? }`。statusは`accepted | processing | completed | actionRequired`。

JWTはissuer=`<SUPABASE_URL>/auth/v1`、audience=`authenticated`、role=`authenticated`、UUID subjectを必須にする。
削除要求はApple交換後のID tokenをApple JWKSで検証し、Supabase userのApple identity subjectと一致させる。

## Data Models

- `user_profiles`: `user_id` PK/FK、`nickname`、`preset_icon_key`、timestamps。`auth.users`削除でcascade。
- `private.profile_images`: `id`（乱数の UUID）、`user_id`、`jpeg`（64 KiB以下）。クライアントは直接読み書きできず、`save_profile_image` と `profile_image` だけを使う。`user_profiles` のトリガーが、本人の画像でない `image:<uuid>` を拒否し、使われなくなった画像を消す。`auth.users`削除でcascade。
- 画像も色も `preset_icon_key` の1つの値で表すため、この値をそのまま返す友達・お誘い・ヒント・ブロック一覧の関数は変えない。外部のオブジェクトストレージは使わない。1枚が小さく、本人の削除と同じトランザクションで消せることを優先した。
- `account_deletion_requests`: auth user削除後も状況を残すためFKを持たず、`(user_id, idempotency_key)` unique、`reference`、`status`、状況tokenのhash、message、timestampsを保持する。
- RLSは本人のSELECT/INSERT/UPDATEだけを許可し、削除受付済みなら拒否する。

## Requirements Traceability

| Requirement | Components | Validation |
|---|---|---|
| 1.1-1.4 | host/auth.ts, router.rs | JWT unit / route tests |
| 2.1-2.6 | profile.rs, nickname.rs, Io, RLS | validation / repository tests |
| 2.7-2.11 | profile.rs, private.profile_images | Rust / Worker tests, `supabase/tests/profile_icon.test.sql` |
| 3.1-3.7 | deletion.rs, host/apple.ts, host/io.ts | identity / idempotency / failure tests |
| 4.1-4.4 | migrations, Io | unit / typecheck / build |
| 4.5-4.13 | Supabase CI, environment-gated CD, iOS release settings, Organization／Plan runbook | fresh DB / pgTAP / workflow contract / runbook review |

## Security Considerations

- 特権キーは退会時の受付記録・認証済み本人の Auth 削除と、独立した Cron の通知配送 RPC にだけ使う。ログ・応答・本人プロフィール操作へ渡さない。Apple 署名鍵の利用は退会処理に限定する。
- 不適切な表示名の検査は Worker だけで行う。利用者 JWT で PostgREST を直接呼ぶと RLS と文字数の DB 制約だけになるため、すり抜けた名前は[通報の運用](../../../docs/operations/safety-reports.md)で直す。
- 画像の識別子を知っていることを閲覧の許可とする。識別子は画像ごとに変わり、アイコンを見てよい相手への応答にだけ含める。友達を解除した相手やブロックした相手も、すでに受け取った識別子の画像は、本人がアイコンを変えるまで取得できる。
- 縦横の大きさは Worker で検査する。PostgREST を直接呼ぶと容量と形式の DB 制約だけになるため、iOS も展開する前に大きさを確かめる。不適切な画像は[通報の運用](../../../docs/operations/safety-reports.md)でテンプレートに戻す。
- JWTのsubjectをrequest入力で上書きしない。
- 状況tokenは高エントロピーsecretを鍵にしたreferenceの決定的HMACとし、冪等再送でも同じtokenを再構成する。DBにはSHA-256 hashだけを保存し、生tokenは保存・ログ出力しない。
- Auth user削除後も既発行JWTは期限まで暗号学的に有効なため、RLSで削除受付済みを拒否する。
- Pull Request CIは外部Project、GitHub Environment、実資格情報へ接続しない。
- DB変更資格情報とserver secretはprotected Environmentに置き、production承認前のjobへ渡さない。
- Supabaseの環境境界はOrganizationとProjectで分離し、各Projectのroot branchに表示される`PRODUCTION`ラベルをアプリ環境名として扱わない。
- Pro Planは運用可用性の境界であり、classic personal access tokenの権限境界ではない。CIは専用accountのOrganization membershipで分離する。

## Testing Strategy

- JWT claim・署名・role・subjectの失敗。
- profileの未設定、保存、grapheme、icon、禁止した名前、iOS の仮名と普通の名前の受理、他人アクセス拒否。
- 削除の本人照合、冪等再送、Apple revoke / admin delete失敗、状況token。
- `src/profile.rs` と `src/deletion.rs` の Rust 単体テスト、`test/auth.worker.test.ts` と `test/runtime.worker.test.ts` の Worker テスト、型検査、dry-run build を分ける。
- 空DBへのmigration初期適用、DB lint、pgTAP、workflow構造検査。

## aimano識別子への移行

既存のSupabase user IDとDBを維持して、Apple native audienceを`com.beyond-labo.aimano`へ切り替える。Backendは単一`APPLE_CLIENT_ID`で再認証・失効を行い、通知は単一`APNS_TOPIC`を使う。新Keyの関連付け・Apple Client IDs・GitHub Environment・profileを準備し、新アプリの同一user ID復帰を検証した後に旧利用を終了する。認証とAPNsの値を揃えてBackendを配布し、専用アカウントの削除と実通知を確認する。サーバーデータの一括削除やアカウントの再作成は行わず、旧端末tokenはAPNs拒否時の既存無効化処理へ委ねる。 要件4.14に対応する。
