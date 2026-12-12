# iOS

SwiftUI/TCA アプリ、Swift Testing、shared scheme を Xcode 26.6 で管理します。iOS テストでは XCTest を使用しません。
最低 iOS は 17.0、scheme と target は `Himatch`、テスト target は `HimatchTests` です。
Bundle ID は `com.beyond-labo.aimano` で、TestFlight archive では GitHub Environment の `IOS_BUNDLE_ID` に同じ値を指定します。

```sh
bash scripts/ios/test.sh
```

スクリプトは利用可能な iPhone Simulator を自動選択します。
特定の destination を使う場合は `IOS_SIMULATOR_DESTINATION='platform=iOS Simulator,name=iPhone 17 Pro,OS=latest'` を指定します。

TCAを用い、認証・プロフィール・友達関係・暇時間・招待と回答・削除をBackend APIへ接続します。ホームの誘うカードには、暇が重なる友達を「合いそう」としてお誘いのヒントで出します（自動提案は 2026-12-06 に削除）。最初の実環境検証先はstagingです。

お誘いの通知は notification、通報とブロックは backend-safety の API へ接続し、Push拒否でもお知らせから操作できます。APNsはDebugのsandboxとReleaseのproductionをビルド設定で区別し、配布時はPush capability付きの署名profileが必要です。[お誘いのヒントの仕様](../../.kiro/specs/invitation-hints/requirements.md) と [通知の運用](../../docs/operations/notification.md) を参照してください。実機・実配信・TestFlightの証拠はローカル試験と分けて扱います。
DEBUGビルドでは、`Local.xcconfig`に設定したSTGのテストユーザーでもサインインでき、2台のSimulatorで友達・お誘い・ブロックを確かめられます。手順は[STGのテストユーザー](../../docs/operations/staging-test-accounts.md)を参照してください。
署名、TestFlight、Apple/GitHubの初回設定は[iOS CI/CD運用手順](../../docs/operations/ios-ci-cd.md)を参照してください。
