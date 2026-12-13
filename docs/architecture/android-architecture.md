# Androidの設計

## 現在の境界

`apps/android`はCI/CD経路を実行可能にする最小Jetpack Composeアプリです。
`MainActivity`、最小Composable、JVM単体テストと、招待リンクの受け口だけを持ち、Backend client、認証、DI frameworkはまだ実装しません。

招待リンクは`friendship/domain`の`InviteLink`と`InviteCodePolicy`（iOSと同じ正規化規則）で読み、`MainActivity`（`singleTop`）が`aimano://invite?code=<code>`の`ACTION_VIEW`を受けてコードを表示し、コピーできるようにします。Backend clientと認証がないため、友達申請はまだできません。https の招待リンクをアプリで直接開く App Links は、Play App Signing の証明書フィンガープリントを使う`assetlinks.json`の配信後に`autoVerify`付きのintent filterを足します。

## 採用方針

- UIはJetpack Composeを使う。
- 機能実装は`Domain / Application / Presentation / Infrastructure`に分け、内側の層からAndroid、Compose、通信SDKを参照しない。
- PresentationはComposableと状態管理を所有する。具体的な状態管理libraryは最初の製品機能の仕様で選定する。
- Backendの公開OpenAPIから生成するclientは共通の通信基盤に置き、機能固有DTOからDomainへの変換は各機能に閉じ込める。
- App起動部が依存を組み立てる。利用責務がない空packageは作らない。

## 実装時の配置例

```text
app/src/main/java/com/beyondlabo/aimano/hosting/
├── domain/
├── application/
├── presentation/
└── infrastructure/
```

Java/Kotlin packageは通常のAndroid規約に従ってlowercaseにし、型名はPascalCaseにします。
namespaceとKotlin package、既定のapplicationIdは `com.beyondlabo.aimano` とします。配布時もEnvironment variable `ANDROID_PACKAGE_NAME` に同じ値を指定します。

## テスト

- Domain/Applicationの判断はJVM単体テストで確認する。
- Compose UI testと端末testは、検証する製品UIが生じた時点で追加する。
- pull requestではlint、JVM単体テスト、debug buildを秘密なしで実行する。
