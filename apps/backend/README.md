# Backend

Cloudflare Workers で Rust を WebAssembly として実行します。HTTP の判定と業務処理は [ルーター](src/router.rs) と機能別の Rust モジュールが担当します。TypeScript は [Workers の入口](host/index.ts) と [外部 I/O](host/io.ts) を担当し、Web Crypto・jose・fetch に接続します。移行前のサーバーや試作用の分岐はありません。

| 機能 | 実装 |
| --- | --- |
| プロフィール・退会 | [profile.rs](src/profile.rs)・[deletion.rs](src/deletion.rs) |
| 友達・安全対策 | [friendship.rs](src/friendship.rs)・[safety.rs](src/safety.rs) |
| 暇・お誘い・ヒント | [availability.rs](src/availability.rs)・[hosting.rs](src/hosting.rs)・[hints.rs](src/hints.rs) |
| 通知端末・毎分の配送 | [notification.rs](src/notification.rs) |

## 認証とAPI

iOS は Sign in with Apple の identity token と nonce を Supabase Auth へ渡してセッションを取得します。
Backend は `Authorization: Bearer <Supabase access token>` を Supabase の JWKS で検証し、`iss`、`aud`、`role`、`sub` を確認します。
通常のDB操作では publishable key と利用者自身の access token だけを使い、Postgres RLSを迂回しません。

- `GET /v1/me`: `{ userId, profile: null | { nickname, presetIconKey } }`
- `PUT /v1/me`: `{ nickname, presetIconKey }` または `{ nickname, iconImage }` を保存する
- `GET /v1/profile-images/:id`: アイコンの画像を返す
- `POST /v1/account-deletion-requests`: `Idempotency-Key` と fresh Apple authorization code でApple認可失効とアカウント削除を同期実行する
- `GET /v1/account-deletion-requests/:reference`: `Authorization: Deletion <statusToken>` で削除結果を取得する

ニックネームはtrim後1〜20 grapheme、アイコンは `sun.max.fill`、`leaf.fill`、`gamecontroller.fill`、`figure.run` のいずれかで、`leaf.fill#green` のように色を付けられます。画像は小さな JPEG だけを受け付けます（[契約](../../docs/architecture/api-contracts.md)）。
削除受付後はプロフィールを含む通常アクセスをWorkerとRLSの両方で拒否します。

DB migrationとRLSはリポジトリルートの `supabase/migrations/`、pgTAP検査は `supabase/tests/` にあります。
Pull Requestでは一時Postgresへmigrationを初期適用し、staging／production CDではWorkerより先に未適用migrationを反映します。

## Worker bindings

環境ごとに次の値をCloudflareへ設定します。実値はリポジトリへ保存しません。

| 区分 | 名前 | 用途 |
| --- | --- | --- |
| Variable | `SUPABASE_URL` | Supabase project URL |
| Variable | `SUPABASE_PUBLISHABLE_KEY` | 通常のAuth/Data API呼出し |
| Variable | `APPLE_CLIENT_ID` | native App ID / token audience |
| Secret | `SUPABASE_SECRET_KEY` | 削除用 Auth Admin と通知配送のサービス専用 RPC |
| Secret | `APPLE_TEAM_ID` | Apple client secretのissuer |
| Secret | `APPLE_KEY_ID` | Apple client secretのkey id |
| Secret | `APPLE_PRIVATE_KEY` | Apple client secret署名鍵 |
| Secret | `ACCOUNT_DELETION_STATUS_SECRET` | status tokenの決定的HMAC（32文字以上） |

`SUPABASE_SECRET_KEY` は通常のプロフィールRepositoryやJWT検証へ注入しません。

お誘いのヒントは `/v1/invitation-hints`、ブロック・通報は `/v1/safety`、端末登録は `/v1/notifications/device` の本人JWT APIです。定期処理は通知の配送だけで、staging/production別の毎分Cronから呼びます。Pushを送る場合は `APNS_TEAM_ID`、`APNS_KEY_ID`、`APNS_PRIVATE_KEY`、`APNS_TOPIC` をまとめて設定します。詳細は [通知の運用](../../docs/operations/notification.md) を参照してください。外部資格情報の設定、STGへの配備、実APNs配信はローカルテストと区別します。
JWT issuerとJWKS URLは`SUPABASE_URL`の同一origin・固定pathから導出し、任意の鍵サーバーへ差し替えられないようにします。
Apple credentialとのsubject一致を確認した後だけ、削除adapterがApple tokenをrevokeし、Supabase Auth userをhard deleteします。
削除状態はAuth userへの外部キーを持たない最小tombstoneとして残り、公開status関数は生のstatus token hashを返しません。

## 開発コマンド

Node.js 24、pnpm 11.0.4 と rustup を用意します。初回はセットアップで Rust 1.100.1、wasm32-unknown-unknown と wasm-bindgen-cli 0.2.105 を用意します。

```sh
bash apps/backend/scripts/setup-rust.sh
pnpm install --frozen-lockfile
pnpm --dir apps/backend types
pnpm --dir apps/backend typecheck
pnpm --dir apps/backend test
pnpm --dir apps/backend build
```

`pnpm --dir apps/backend dev` は Wasm を生成してから `cf dev` でローカル開発サーバーを起動します（`.dev.vars` を読みます）。
`types` は `cf workers types` で `.cloudflare/types/index.d.ts`（Git 管理外）を生成します。
`build` は Wasm を生成し、`cf deploy --dry-run --mode staging` と `--mode prod` で検査します。Cloudflare へ deploy しません。
Cloudflare の設定の正本は `cloudflare.config.ts`、操作は `cf` です。Wrangler は使いません。

`cloudflare.config.ts` の `staging` と `prod` モードは別のWorker名を持ちます。production のモード名は Vite の既定モードと衝突しないよう `prod` にしています。
secretは設定ファイルへ書かず、GitHub Environmentで環境別に管理します。
CDは Wasm を生成してから、公開Variableを deploy step の環境変数として `cloudflare.config.ts` に読ませ、secretをephemeral runner上の`--secrets-file`として同じWorker versionへ渡します。
配布後のhealth確認は次のコマンドで実行できます。

```sh
BACKEND_HEALTH_URL=https://api-staging.beyond-labo.com node scripts/backend/smoke-health.mjs
```

stagingは`api-staging.beyond-labo.com`、productionは`api.beyond-labo.com`をCustom Domainとして使います。
招待ページ（[host/invite.ts](host/invite.ts)）は別ホスト（staging `invite-staging.beyond-labo.com`、production `invite.beyond-labo.com`）で配信し、API のホストでは返しません。招待ホストは iOS のユニバーサルリンク用の `apple-app-site-association` も返します。
`cloudflare.config.ts`がCustom Domainと`workersDev: false`を管理し、smokeは初回のDNS/TLS反映待ちを有限回再試行します。

Cloudflareへの配布経路、必要なvariables/secrets、rollbackは[Backend CI/CD運用手順](../../docs/operations/backend-ci-cd.md)、Supabase Projectとmigration運用は[Supabase Auth・Database CI/CD](../../docs/operations/supabase-auth.md)を参照してください。

## 現在の範囲

- 本人向け API は [ルーター](src/router.rs) が振り分けます。公開の招待ページとホストの振り分けは [Worker の入口](host/index.ts) が Wasm の手前で扱います。定期処理は通知配送だけです。
- staging の配備と認証なしの確認は[配備記録](../../.kiro/specs/invitation-hints/research.md)を参照してください。2アカウントの確認は置換前の版によるものです。Rust 版は別に検証します。
- Terraform の Cloudflare・Supabase 各環境には管理リソースの宣言がありません。所有範囲は[段階導入手順](../../docs/operations/terraform-adoption.md)を参照してください。
- OpenAPI の自動生成は未実装です。
- 開発サーバー、テスト、ビルド、CD の deploy は [同じスクリプト](scripts/build-wasm.sh) で Cargo.lock から Wasm と接続コードを生成します。生成先の `generated/` は Git 管理外です。
- Rust の単体テストと、署名付き JWT と模擬通信を使った [Workers 結合テスト](test/runtime.worker.test.ts) を実行します。実際の APNs・Apple・Supabase・STG の検証は別途行います。
- 公開前の変更として、本文を読む API は 128 KiB を超えると 413 を返し、JWT には期限を必須とします。退会時は Supabase の本人 ID と Apple の識別子をそれぞれ照合します。

変更履歴（2026-12-13） Cloudflare の操作を Wrangler から `cf` へ移し、招待ページを専用ホストで配信するようにしました。

変更履歴（2026-12-13） 未リリース中の置換依頼により Rust/Wasm に切り替え、旧 Hono 経路を廃止しました。

変更履歴（2026-12-12） [Worker の入口](host/index.ts) と実装済みのルート、STG 配備記録に合わせて対応範囲を更新しました。
