# ドキュメント

2026-09-05 に提供された構成案を、このリポジトリの方針として整理しました。
2026-09-21 時点では、非公開を基本とするiOS初版、AppleのみのSupabase認証・プロフィール・削除境界、Swift Testing専用方針まで反映しています。
製品名は「アイマノ」、コード上の名称は `himatch` とします。
既存のリポジトリ名 `free-time-matching` は変更しません。

| 文書 | 内容 |
| --- | --- |
| [製品の範囲](product/overview.md) | iOS初版の製品契約、対象外、外部準備事項 |
| [技術方針](architecture/technology.md) | 採用方針、依存方向、未決事項 |
| [iOS の設計](architecture/ios-architecture.md) | TCA、MVVM との関係、DTO 変換、依存注入 |
| [Android の設計](architecture/android-architecture.md) | Compose、機能配置、依存方向、テスト境界 |
| [パッケージ構成](architecture/package-structure.md) | 配置と所有責任、実装の状態 |
| [API 契約](architecture/api-contracts.md) | OpenAPI の生成、配布、互換性 |
| [構成の見直し結果](architecture/review-notes.md) | 層名、DTO 変換、予約ファイル削除の決定 |
| [開発手順](operations/development.md) | ローカルでの構成確認と実装開始手順 |
| [Supabase Auth・Database CI/CD](operations/supabase-auth.md) | Project作成、Apple認証、migration、GitHub設定、staging／production運用 |
| [STG のテストユーザー](operations/staging-test-accounts.md) | DEBUG ビルドのテストユーザーの用意、2台の Simulator での確認、管理 |
| [使用感と価値までの導線の課題（2026-12-13）](testing/qa-ux-audit-2026-12-13.md) | STG の2アカウントで洗い出した、起動から参加OKまでの課題と優先度 |
| [CI/CD](operations/ci-cd.md) | ワークフロー一覧と共通の保護方針 |
| [平日夜間の無人実行](operations/nightly-automation.md) | レビュー対応・依存関係の更新・QA の定期実行の定義と守る範囲 |
| [Backend CI/CD](operations/backend-ci-cd.md) | Cloudflare、Terraform、staging、productionの運用手順 |
| [iOS CI/CD](operations/ios-ci-cd.md) | 署名とTestFlight配布の運用手順 |
| [TestFlight で知り合いに配る](operations/testflight-external.md) | 外部テストの審査に出す内容、公開リンク、テスターへの案内とアンケート |
| [通報の確認と利用停止](operations/safety-reports.md) | 通報の確認、対応の目安、利用停止と解除の手順 |
| [Android CI/CD](operations/android-ci-cd.md) | 署名とGoogle Play internal track配布の運用手順 |
| [公開ページと問い合わせ](operations/public-pages.md) | 規約・プライバシーポリシー・問い合わせの公開、フォームの作成と運用 |
| [iOS初版の実装・リリース判定](operations/ios-first-release-readiness.md) | プロトタイプで検証済みの範囲とリリース前の残件 |
| [自動提案・予定成立の運用（履歴）](operations/automatic-scheduling.md) | 削除済みの自動提案の記録。現行はお誘いのヒント |
| [お誘いのヒントの評価と検証](operations/invitation-hints.md) | 評価のビューの読み方、小規模検証で聞くこと |
| [通知の運用](operations/notification.md) | APNs の設定、配送、配備の順番とロールバック、STG の確認 |

## 文書の扱い

添付を出発点とし、追加指示による最新の決定を各文書へ反映します。
例示されたデータ構造や API パスは、業務仕様として確定したものとは扱いません。
添付にないフレームワーク、クラウド設定、バージョン、料金、機能要件は補完して確定しません。

機能実装へ進む際は、AGENTS.md に従って要件、設計、タスクを作成し、各段階をレビューします。
Backend CI/CDの仕様は`.kiro/specs/backend-ci-cd/`、iOS CI/CDの仕様は`.kiro/specs/ios-ci-cd/`、Android CI/CDの仕様は`.kiro/specs/android-ci-cd/`にあります。
iOS初版の依存順は`.kiro/steering/roadmap.md`、各機能仕様は`.kiro/specs/ios-*`、Backendの基盤仕様は`.kiro/specs/backend-*`にあります。第一段階は、お誘いと、それを後押しする [お誘いのヒント](../.kiro/specs/invitation-hints/requirements.md) です（自動提案は 2026-12-06 に削除）。最初の実環境検証先はstagingです。AndroidはCI/CD用の最小アプリです。
