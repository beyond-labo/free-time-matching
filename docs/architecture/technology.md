# 技術方針

## アプリケーション境界

iOS、Android、Backendは独立してビルド、リリース、更新します。
同じ PR で変更できても同時リリースを必須にしません。
Backend の内部型を共有せず、Backend 所有の OpenAPI を公開契約として利用します。
ドメインモデルは各アプリケーションが所有します。

## 採用方針と現在の状態

| 項目 | 方針 | 現在の状態 |
| --- | --- | --- |
| Backend | Rust/Wasm、Cloudflare Workers | TypeScript は Workers の接続・通信・暗号処理を担当。旧版の STG 検証と新しい版の配備を区別する |
| iOS | Swift 6、SwiftUI、最低 iOS 17。TCA＋Clean Architecture。テストは Swift Testing | TCA 1.26.1、supabase-swift固定版、Appleのみの認証・プロフィール・削除境界を導入 |
| Android | AGP 9.4.0、AGP内蔵Kotlin 2.2.10、Jetpack Compose、最低API 26。Clean Architecture | CI/CD用の最小アプリとJVM単体テストを導入。製品機能は未導入 |
| パッケージ管理 | Backend はpnpm、iOSはSwift Package Manager、AndroidはGradle Wrapper | AndroidはGradle 9.6.0とCompose BOM 2026.08.00を固定 |
| API | Backend の HTTP スキーマから OpenAPI を生成 | 未実装 |
| 利用側 | 固定した契約からクライアントを生成 | 生成ツールは未選定 |
| DB / Auth | Supabase Postgres / Auth | 本人 JWT、RLS、業務 RPC を使用 |
| 非同期処理 | Worker Cron と APNs | 毎分の配送と DB のリースを使用 |
| IaC | Terraform、Cloudflare と Supabase provider、R2 remote state | 環境別 root を用意。管理対象の resource 宣言は0件 |
| CI/CD | GitHub Actions | iOS/AndroidのCI/CDに加え、Backend secretless CI、staging自動配布、production承認配布workflowを導入 |

Backend の Rust 依存は Cargo.lock、Workers アダプターの jose、Vitest、cf と Vite は pnpm-lock.yaml に固定します。
Supabase access JWTはWorkerがJWKSで検証し、通常のプロフィール操作はpublishable keyと利用者JWTをPostgRESTへ渡してRLSを適用します。ユーザー向けアカウント処理の特権secretとApple署名鍵は削除Adapterへ隔離します。通知配送は独立したサーバー処理でサービス専用RPCを呼び、通常の本人Repositoryへsecretを渡しません。`sb_secret_*`はJWTではないため`apikey`だけへ送り、利用者JWTのBearerとは区別します。
HTTP スキーマライブラリ、生成ツール、OpenAPI 公開は後続仕様で決めます。
Workerのscript/version/deployment/bindingとCustom Domainはcf（`apps/backend/cloudflare.config.ts`）、将来の長寿命resourceとaccount/zone policyはTerraformを唯一の所有者とし、同じresourceを二重管理しません。
`api-staging.beyond-labo.com`と`api.beyond-labo.com`に対応するDNS、Workers Route、Custom Domain、TLS証明書はTerraformへ重複定義しません。
初期Terraform scaffoldはstateと所有境界だけを確定し、D1/KV/R2/Queue/DNS/WAFを推測して作成しません。
TCA の採用方針と具体的なリリースバージョンの選定を分けます。
最低 iOS 17、Xcode 26.6、Swift 6 を現在の build 境界とし、TCA 1.26.1 を Swift Package Manager で固定します。
提示されたエントリーポイント名だけで Lambda や API Gateway の採用を確定しません。

## 層名と役割名

層名は iOS では `Domain / Application / Presentation / Infrastructure` とします。
依存の組み立ては `Composition` またはアプリ起動部分が所有します。

| 名前 | 意味 | 使用方針 |
| --- | --- | --- |
| Presentation | 外部入力と出力をアプリケーションへ接続する層 | Backend の受信 HTTP と iOS の UI |
| Application | ユースケースと必要な外部操作の契約 | UI、HTTP、具体的 SDK に依存しない |
| Domain | 業務モデルと不変条件 | 外部の通信や UI を知らない |
| Infrastructure | 外部接続の実装 | API、DB、ストレージの Adapter |
| Port | 内側の呼び出し側が定義する操作の契約 | 通常は Application の役割 |
| Gateway | 外部サービスとの接続を表す役割 | 必要なら具体的な接続コンポーネント名に使う |
| HTTP | 通信方式 | 層名として使わない |

`Gateway` は層名にすると受信 API と外部 API 呼び出しが混在しやすく、`Port` は契約と実装の区別を失います。
このプロジェクトでは層名を上表に統一し、クラスや役割名に `Handler`、`Repository`、`Adapter`、`Mapper` を使います。
`Presentation/HTTP/` も「層／通信方式」としては成立しますが、HTTP しか扱わない初期段階では不要です。

## Backend の配置と依存

2026-12-13 の置換で [Rust Worker](../../apps/backend/README.md) を採用しました。機能ごとの処理は単一の Rust モジュールにまとめ、処理の規模に合わせて入力の検査、業務判断、DB に渡す値と公開する値の変換を関数や型で分けます。層ごとに1個の型だけを置くディレクトリは作りません。

`host/index.ts` → `src/wasm.rs` → `src/router.rs` → 各機能の順に呼び出し、外部操作は Rust の `Io` を介して `host/io.ts` に渡します。Workers の型や秘密値を業務処理に渡しません。機能は HTTP に返す項目を選び、DB の行全体をそのまま返しません。Supabase の RLS と RPC による本人確認・競合処理を維持します。

## iOS

[iOS の設計](ios-architecture.md)に、TCA と MVVM の対応、DTO 変換、依存注入、テスト方針を定めます。
TCA の State と Reducer は Presentation に置き、Domain と Application から TCA を参照しません。
native Sign in with AppleはSHA-256 nonceを使ってSupabase Authへidentity tokenを交換し、利用者向けのメール・パスワード認証は初版に導入しません。DEBUGビルドだけ、STGのテストユーザーにメール・パスワードでサインインできます（[STGのテストユーザー](../operations/staging-test-accounts.md)）。

## Android

[Androidの設計](android-architecture.md)に、Composeと機能配置、依存方向、テスト境界を定めます。
Gradle/CIはLTSのJDK 21で実行し、Android向けJava/Kotlin bytecodeは17に固定します。compileSdk 37とtargetSdk 36を分離し、ライブラリのcompile要件とGoogle Playのruntime behavior opt-inを混同しません。

## 過剰な共通化を避ける

`packages/contracts`、共有ドメイン型、共有 DB 型は作成しません。
層ごとに同じ形の DTO を機械的に複製せず、外部契約や UI 都合が境界を越える場合に変換します。
機能も層も、実装する責務が生じてから作ります。
