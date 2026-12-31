---
type: Research
title: "Backend ユーザーアカウント管理調査"
description: "Supabase Auth、RLS、Apple native認証と削除の調査"
status: stable
sources:
  - id: supabase-apple
    resource: https://supabase.com/docs/guides/auth/social-login/auth-apple
    title: Supabase Sign in with Apple
  - id: supabase-jwt
    resource: https://supabase.com/docs/guides/auth/jwts
    title: Supabase JWTs
  - id: supabase-user-data
    resource: https://supabase.com/docs/guides/auth/managing-user-data
    title: Supabase User Management
  - id: apple-account-deletion
    resource: https://developer.apple.com/documentation/technotes/tn3194-handling-account-deletions-and-revoking-tokens-for-sign-in-with-apple
    title: Apple account deletion and token revocation
  - id: supabase-managing-environments
    resource: https://supabase.com/docs/guides/deployment/managing-environments
    title: Supabase Managing Environments
  - id: supabase-database-migrations
    resource: https://supabase.com/docs/guides/deployment/database-migrations
    title: Supabase Database Migrations
  - id: supabase-database-testing
    resource: https://supabase.com/docs/guides/database/testing
    title: Supabase Database Testing
  - id: supabase-api-keys
    resource: https://supabase.com/docs/guides/getting-started/api-keys
    title: Supabase API Keys
  - id: supabase-platform-access-control
    resource: https://supabase.com/docs/guides/platform/access-control
    title: Supabase Access Control
  - id: supabase-personal-access-tokens
    resource: https://supabase.com/docs/guides/platform/personal-access-tokens
    title: Supabase Personal Access Tokens
  - id: supabase-project-transfers
    resource: https://supabase.com/docs/guides/platform/project-transfer
    title: Supabase Project Transfers
  - id: supabase-pricing
    resource: https://supabase.com/pricing
    title: Supabase Pricing
  - id: supabase-billing
    resource: https://supabase.com/docs/guides/platform/billing-on-supabase
    title: Supabase Billing
  - id: supabase-billing-faq
    resource: https://supabase.com/docs/guides/platform/billing-faq
    title: Supabase Billing FAQ
  - id: supabase-backups
    resource: https://supabase.com/docs/guides/platform/backups
    title: Supabase Database Backups
  - id: supabase-cost-control
    resource: https://supabase.com/docs/guides/platform/cost-control
    title: Supabase Cost Control
  - id: supabase-signing-keys
    resource: https://supabase.com/docs/guides/auth/signing-keys
    title: Supabase JWT Signing Keys
  - id: supabase-sessions
    resource: https://supabase.com/docs/guides/auth/sessions
    title: Supabase User Sessions
  - id: apple-app-id
    resource: https://developer.apple.com/help/account/identifiers/register-an-app-id
    title: Apple Register an App ID
  - id: apple-sign-in-key
    resource: https://developer.apple.com/help/account/capabilities/create-a-sign-in-with-apple-private-key
    title: Apple Create a Sign in with Apple private key
  - id: github-environments
    resource: https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments
    title: GitHub Managing environments for deployment
kiro:
  depends_on:
    - apps/backend/src/router.rs
    - apps/ios/Himatch/App/Presentation/AppView.swift
---

# 調査と設計判断

## Summary

- **Feature**: `backend-user-account-management`
- **Discovery Scope**: Complex Integration
- **Key Findings**:
  - native Apple認証はidentity tokenとraw nonceをSupabase `signInWithIdToken`へ渡す。
  - Worker のホストが Supabase JWKS で署名と JWT claims を検証する。Rust が認証済みの主体を使ってプロフィールと削除を処理する。STG のテストアカウントに対する検証の省略はない。
  - Auth userのhard deleteはrefresh tokenを無効化するが、既発行access tokenは期限まで残るため追加のactive gateが必要である。
  - Apple token失効にはfresh authorization codeを交換して得たtokenと、server-side signing materialが必要である。
  - Supabaseの課金PlanはOrganization単位で、Proは停止回避、7日間の日次backup／log保持、Email supportを提供するが、Project-scoped roleはTeam以上である。
  - 現行DashboardではOrganization作成時に`Name`、`Type`、`Plan`を選び、Team招待ではOrganization-levelのDeveloperを選ぶ。classic token作成dialogは`Name`と`Expires in`だけを表示する。

## Design Decisions

### Decision: iOSは認証、WorkerはResource Server

- **Selected Approach**: iOSがnative Apple UIとSupabase sessionを所有し、WorkerはBearer JWTを検証する。
- **Rationale**: Apple UIとsession refreshを公式SDKへ委ね、Backendがrefresh tokenを重複保管しない。

### Decision: 通常経路に特権secretを使わない

- **Selected Approach**: プロフィールは publishable key・利用者 JWT・RLS で扱う。アカウントの特権操作は退会受付記録と本人の Auth 削除だけに限定する。
- **Rationale**: 誤実装時の権限範囲を限定し、RLSを実行時認可として維持する。

### Decision: 初版削除は同期処理

- **Alternatives Considered**: Cloudflare Queueによる非同期再試行。
- **Selected Approach**: 受付記録を先に確定し、Apple revokeとAuth hard deleteを同じ要求で実行する。失敗はactionRequiredで保持する。
- **Rationale**: 未採用のQueue resourceを増やさず、初版の削除義務と再試行可能な状態を満たす。
- **Trade-offs**: 一時障害の自動再試行は後続仕様で追加する。

### Decision: migrationをBackend releaseより先に適用する

- **Selected Approach**: Pull Requestで空DBへの初期適用とpgTAPを実行し、staging／production CDでは同じrelease内で`db push`をWorker deployより先に実行する。
- **Rationale**: schemaとWorkerの配布順を一つの直列化されたreleaseにし、別workflow間の競合を避ける。
- **Trade-offs**: Worker rollbackはDBを戻さないため、migrationはforward-onlyかつ旧Workerと互換なexpand / contractに制限する。

### Decision: 実行時設定をprotected Environmentから配布する

- **Selected Approach**: 公開値はWrangler `--var`、secretは一時JSONと`--secrets-file`、iOS公開値はXcode build settingとして注入する。
- **Rationale**: repositoryに環境値を固定せず、secretをlogやartifactへ残さず、Worker codeと設定を同じversionにまとめる。

### Decision: productionだけを別OrganizationのProにする

- **Alternatives Considered**: 2 Projectを同じPro Organizationへ置く、両OrganizationをFreeまたはProにする、Team PlanでProject-scoped roleを使う。
- **Selected Approach**: 初期構築では`beyond-labo-staging`の`himatch-staging`と`beyond-labo-production`の`himatch-production`をどちらもFreeとする。環境別CI accountを各OrganizationだけへDeveloperとして所属させ、各accountのclassic tokenを対応するGitHub Environmentだけへ登録する。実ユーザーを受け入れるApp Store公開前にproductionだけをProへ変更する。
- **Rationale**: productionに停止回避、backup、log保持、SupabaseへのEmail supportを与えながら、classic tokenの到達範囲をOrganization membershipで分離できる。Team PlanのProject-scoped roleは初版の規模と費用に見合わない。
- **Trade-offs**: Freeのstagingは非アクティブ時にpauseされ、backupとlog保持がproductionより弱い。stagingの安定性や同等性が必要になった時点で別途Proへ変更する。

## Risks & Mitigations

- Auth削除後もaccess JWTが残る — RLSのactive gateと短いJWT期限を運用設定にする。
- Apple credentialの取り違え — Apple ID tokenを検証しSupabase user identityと照合する。
- status token漏えい — 生tokenを保存・ログ出力せずhash照合する。
- legacy共有JWT secretではJWKS検証できない — Supabase Auth Signing Keysを非対称鍵にし、ES256 / RS256とローテーション中のJWKSをstagingで確認する。

## Change Log

- 2026-12-30: [App Review Guidelines 1.2](https://developer.apple.com/app-store/review/guidelines/) と [issue #46](https://github.com/beyond-labo/free-time-matching/issues/46) を受け、要件2.6（不適切な語と運営を装う nickname の拒否）を追加した。外部の判定サービスは使わず小さな一覧とし、誤って普通の名前を拒否しないことを優先して、漏れは通報の運用で補う。DB の trigger には一覧を重複させない。
- 2026-12-13: 退会処理の事前検査と JWKS 障害時の応答を [Workers テスト](../../../apps/backend/test/runtime.worker.test.ts) で区別した。認証切れによる再入力を避けるため、鍵取得障害は 503 とする。
- 2026-12-13: Rust 置換依頼を受け、[退会の実装](../../../apps/backend/src/deletion.rs) と [ホストの権限制御](../../../apps/backend/host/io.ts) を照合。要件3.1の本人確認を Supabase ID と Apple subject の二段に具体化した。自動提案を削除した [migration](../../../supabase/migrations/202612070005_remove_automatic_scheduling.sql) に合わせ、要件3.7の特権 RPC を通知配送に限定した。STG の DEBUG サインインは既存の JWT 検証を通す。

- 2026-09-21: 最新mainのiOSプロトタイプを基準に、本番Supabase境界と同期削除を初版設計へ追加。
- 2026-09-22: Supabase採用決定を受け、secretless DB CI、環境承認付きmigration、Worker／TestFlight設定注入と運用手順を追加。
- 2026-09-22: 独立レビューを受け、Terraform失敗前のDB変更を避ける配備順、`db push --yes`、linked履歴確認、破壊的migration guard、部分release復旧表示、iOS release ref検証を追加。ローカルPostgresでDB lintとpgTAP 23件の成功を確認。
- 2026-09-22: 再レビューを受け、staging／productionのSupabase CI identityとaccess tokenを分離し、migration途中失敗時にもlinked履歴を復旧Summaryへ記録する境界を追加。
- 2026-09-22: remote環境名を`himatch-staging`／`himatch-production`へ固定し、東京region、Data API ON、自動table公開OFF、自動RLS ONを採用。初版は別Projectによる環境分離を維持し、Supabase Branchingは将来のPR preview候補へ限定。
- 2026-09-22: 現行のSupabase Dashboard、Apple Developer、GitHub EnvironmentのUI導線に合わせて初期構築手順を具体化。native-only Apple認証ではSupabaseのOAuth secretを使わず、Apple `.p8`はBackendのtoken失効だけへ渡す境界を明記。classic PATだけのFree PlanではProject単位のCI分離ができないため、別organization／別CI identityを使う実行手順を追加。
- 2026-09-22: ProでもProject-scoped roleは提供されないことを確認し、stagingとproductionを常に別Organization／別CI identityへ分離する方針へ更新。productionだけをApp Store公開前にPro、stagingをFreeとし、Proを可用性・backup・log・Email supportのために採用する手順を追加。
- 2026-09-22: Dashboardを再確認し、両OrganizationがFreeで各1 Project、TeamはOwnerだけ、owner accountのtokenは未発行、GitHub `staging` EnvironmentにSupabase tokenは未登録であることを確認。現在地からCI account招待を開始し、未分離時のOrganization作成とProject transfer、classic token発行、GitHub Environment登録、公開前のproduction Pro変更を別工程として実行するrunbookへ改訂。
- 2026-09-22: 運用手順を一時的なDashboard状態から独立させ、完成形とcheckpointを基準に未完了工程から再開できる構成へ改訂。Project transferは既存構成を補正する場合だけの経路とし、productionのPro変更は初期セットアップからApp Store公開前の工程へ分離。

## 2026-11-03 自動予定成立の統合確認（旧版。現行は [通知](../notification/design.md)）

アカウント削除の既存契約を保ち、新業務テーブルの停止/未来予定取消/token停止を追加migrationのhookで接続した。通常プロフィールへ特権を渡さず、照合/通知は独立したサーバー専用RPCへ限定。既存auth/削除pgTAPと全Worker試験、退会後quotaと過去予定の新試験が成功。
詳細な証拠と限界は [自動予定成立の検証記録](../automatic-friend-scheduling/research.md) を参照する。

## aimano識別子移行（2026-11-07）

ユーザーが別アプリ化、端末内情報の自動移行なし、既存サーバーデータ保持、旧アプリの並行サポート終了を承認し、iOSとAndroidのID変更・文書更新・既存PR反映を依頼した。既存のSupabase user IDとDBを維持して、Apple native audienceを`com.beyond-labo.aimano`へ切り替える。Backendは単一`APPLE_CLIENT_ID`で再認証・失効を行い、通知は単一`APNS_TOPIC`を使う。新Keyの関連付け・Apple Client IDs・GitHub Environment・profileを準備し、新アプリの同一user ID復帰を検証した後に旧利用を終了する。認証とAPNsの値を揃えてBackendを配布し、専用アカウントの削除と実通知を確認する。サーバーデータの一括削除やアカウントの再作成は行わず、旧端末tokenはAPNs拒否時の既存無効化処理へ委ねる。

コード・runbookへの反映と外部設定・実配布の実施を分ける。外部切替と実機検証は本作業では未実施。検証結果は追記する。

### 検証と承認の反映

APNs通知の既存テスト5件が新topicのfixtureで成功（導入済みローカル依存を再利用）。新Client IDは既存の環境変数注入境界を使う。DB・Auth userを変更する処理は追加していない。 独立レビューで認証・APNs設定後のBackend再配布順と事前の開発署名インストールを明確化し、再レビューでブロッカーなし。ユーザーの明示承認は要件・設計・タスク・コード・文書の識別子移行を対象とするため、生成済み工程の承認を再反映する。実環境設定、実機ログイン・削除・通知、ストア配布は未実施。

## アイコンの色と画像（2026-12-31）

テスターの意見「既存のアイコンがわかりづらい」を受け、ユーザーが、画像の添付と、テンプレートの色の変更を次の TestFlight 版の前に入れるよう依頼した。「自由画像を登録しない」という以前の前提はこの依頼で置き換わった。

- 保存先は Supabase Storage や R2 と比べ、Postgres の小さな表にした。1枚は 320px 四方で数十 KB、上限 64 KiB。新しい資格情報や環境の設定が要らず、名前と同時に保存でき、退会の cascade で消える。利用者が増えて DB の容量が問題になったら移す。
- 色と画像は既存の `preset_icon_key` の値を増やして表した。友達・お誘い・ヒント・ブロック一覧の関数を変えずに済む。色や画像を知らない以前のアプリでは、そのアイコンだけが空白になる。未リリースのため互換の処理は置かない。
- 要件・設計・タスクの文面は、この依頼をもとに Claude が書いた。ユーザーの承認はまだない。
