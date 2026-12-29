# iOS の設計

## 採用方針

SwiftUI と TCA を Presentation に使用し、業務の処理と外部接続を Clean Architecture の依存方向で分離します。
これはこのプロジェクトの組み合わせ方であり、TCA 公式が要求するディレクトリ構成ではありません。
TCA 1.26.1による初版UIが存在し、認証・プロフィール・友達関係・削除をsupabase-swiftとBackend APIへ接続します。本人の暇時間と友達への招待・受信・回答も実Backend APIへ接続します。最初の内部TestFlightはstagingを使用し、予定の最終確定は後続工程です。

起動時は削除受付状態・セッション・プロフィールの順に遷移先を確定する。メイン画面へ進んだ後、友達情報と本人の暇時間は並行取得し、それぞれの画面内に読み込み状態と再試行を表示する。読み取り中に共通の全面オーバーレイは出さない。

ホームは状態を持たない投影 `HomeDashboard` が区分（やること、誘うカードまたは友達をつなげる案内、お誘い中）と順序、お知らせ件数を決める。件数は友達申請・未回答のお誘い・未読の参加OKだけで、お誘いのヒントは数えない。通知を勧めるカードは区分に含めず、`AppFeature.State.notificationPrompt` が条件を決めて区分の上に置く（[通知](../../.kiro/specs/notification/design.md)）。ヒントは誘うカードの「合いそう」にだけ置く。予定タブは同じく `PlansDashboard` が区分（お誘い中、返事したお誘い、あなたの暇）を決める。誘うカードの選択は保存しない値型 `HomeInviteSelection` として `AppFeature` に置き、友達の解除や時刻の経過による候補の消滅に合わせて整える。タブはホーム・予定・友達で、設定、作成、返事、暇の登録、お知らせ、送信結果は `MainTabView` のシートとして、どのタブからもタブを変えずに開く。お誘いの作成と返事は子 Reducer（`InvitationComposerFeature`、`InvitationReplyFeature`）に入力と検証を分け、API 呼び出し、operationID、競合時の再取得は Root の `AppFeature` が担う。お誘いのヒントは `InvitationHintFeature`、端末の通知の設定は設定シートの `NotificationSettingsSection`（notification）、通報とブロックは `SafetyFeature`（友達プロフィール・届いたお誘い・設定の「ブロックした人」）が担う。参加OKの新着は既存の募集取得結果と端末内の既読キーを比べて検出する。招待コードの共有済み、会い方の前回値、既読キーはアカウント別に UserDefaults へ保存する（`FirstMatchLocalStore`。表示名や時刻は保存しない）。アカウントが切り替わると `resetAccountScopedState` で画面・操作中・端末内の投影状態を破棄し、お誘いの書き込み結果 Action は開始時の `owner` と現在の owner が一致する場合だけ反映する。引き下げ更新 `homeRefreshed` は友達・暇・お誘い・ヒントをまとめて再取得し、ホーム・予定・友達タブとお誘いの詳細で使う。友達関係は前面復帰・ホーム表示・友達タブへの切替でも自動で再取得し（`autoReloadFriendships`）、失敗してもアラートを出さず、送信中は行わない。DEBUG デモは `DemoScenarioClient` と各機能の Effects の `routingDemo`（ヒント・Safety）を使い、所有者 `"demo"` だけを Prototype へ経路選択する。シナリオとデモ client は `#if DEBUG` で Release から除外する。詳細は [はじめての予定動線の設計](../../.kiro/specs/ios-first-match-flow/design.md)。

TCA は State、Action、Reducer、Effect、Store によって状態変化と副作用を扱います。
Store は状態と Action の処理を駆動し、Reducer が遷移と実行する Effect を定義します。
[公式 README](https://github.com/pointfreeco/swift-composable-architecture)

## MVVM との関係

MVVM の「描画と表示ロジックを分離する」という考え方を維持します。
独立した ObservableObject の ViewModel を TCA の上に重ねることはしません。

| MVVM で意識する責務 | 採用する実装 |
| --- | --- |
| View | SwiftUI View |
| 表示状態 | Reducer に属する State |
| ユーザー操作 | Action |
| 表示状態の更新と操作の調整 | Reducer |
| 状態の保持と実行 | Store |
| Model | Domain のモデルと Application の結果 |

Reducer は ViewModel と同一の型ではありません。
この表は責務の対応であり、MVVM のクラス構造を再現するものではありません。
画面を持つ機能では State と Action を Reducer と同じファイルにまとめ、分割の必要が出てから別ファイルにします。

## 実行時の流れと静的依存

```text
実行:
View が Action を送信
  → Store が Reducer を実行
  → Effect 内で UseCase を呼ぶ
  → UseCase が Port を通して API Adapter を呼ぶ
  → 内部モデルの結果を Action として返す
  → Reducer が State を更新
  → View が再描画

静的な依存:
Presentation → Application → Domain
Infrastructure → Application / Domain
Composition → Presentation / Application / Infrastructure
```

ローディング表示、画面遷移、選択状態、Effect のキャンセルは Presentation が所有します。
業務上の検証や複数操作の調整は UseCase、業務上の不変条件は Domain が所有します。
API SDK や生成 DTO を Reducer の State や Action に含めません。
親 Reducer は子機能の状態と Action を合成し、必要な結果を delegate Action 等の明示的な契約で受け取ります。
単一のアプリ全体 State に全機能の業務データを重複して持たせません。

## DTO 変換の所有者

DTO 変換のために独立した横断層は作成しません。
外部契約を知る各機能の Infrastructure が変換を所有します。

```text
API Response DTO
  → <Feature>APIMapper
  → Domain のモデルまたは Application の結果
  → UseCase
  → Reducer の State
```

たとえば `HostingAPIMapper` を `Himatch/Hosting/Infrastructure/Mapper/` に置きます。
同じ機能の `HostingAPIAdapter` が、通信と変換を組み合わせて Application の Port を実装します。
DB 変換なら `HostingRecordMapper`、表示向けの変換なら Presentation の `HostingViewDataMapper` のように境界を名前で表します。
`DTOMapper` のように対象が曖昧な共通型は作りません。

小さな変換が一か所だけで使われる場合は Adapter 内の private 関数で十分です。
変換の複雑化や独立した検証の必要が生じたら Mapper ファイルへ分離します。
Domain の型に生成 DTO を引数とする initializer を追加すると依存が逆転するため、変換関数は Infrastructure 側に置きます。
未知の enum、不正な日時、欠落した必須情報は、API Adapter の境界で扱いを決めます。
無条件に既定値へ置き換えず、Application が定義する失敗型などへ変換します。

共有の生成クライアントが必要なら `Himatch/Platform/Networking/Generated/` に配置します。
Platform は SwiftUI、TCA、各機能のモデルに依存しません。
生成型にアクセスできるのは通信基盤と各機能の API Adapter / Mapper だけです。
`Core/API` に機能固有の Mapper を集める構成は採用しません。

Domain モデルを State 内に保持することは許容します。
表示専用 DTO を毎回作ることは必須にしません。
整形済み文字列など UI 固有の形が必要になったときだけ、Presentation で変換します。

## TCA と依存注入の境界

Application の UseCase と Port は通常の Swift 型、async 関数、protocol またはクロージャの値型で表現します。
Application と Domain は `ComposableArchitecture` や `Dependencies` を import しません。
クロージャを選ぶ場合も、UseCase への明示的な初期化引数として渡します。

Presentation の `Dependency/` に UseCase を呼ぶための薄い依存値と `DependencyValues` への登録を置きます。
Reducer は `@Dependency` でこの依存を受け取り、Effect 内で呼び出します。
その公開シグネチャには Application の入出力型だけを使います。
ネットワーク用 Client と、UseCase 呼び出し用の依存値を同じ名前や責務にしません。

App の Composition が生成クライアント、Adapter、UseCase を組み立て、Store の生成時に依存値を注入します。
Presentation 側の `liveValue` で Infrastructure を直接構築しません。
初期値を必要とする場合は未注入の検出に使い、本番接続を自動生成する抜け道にしません。
実装は選定した TCA と swift-dependencies の版で検証します。
[依存差し替えの公式資料](https://github.com/pointfreeco/swift-dependencies)

通常のDebug/Release CompositionはAuthentication、Profile、Friendship、Availability、Hosting、AccountDeletion、InvitationHints、Notification、Safetyへ実Adapterを注入し、構成値不足を認証成功へフォールバックしません。接続環境はbuild-time configurationで選び、最初の内部TestFlightはstagingを使用します。Prototype認証と友達fixtureはDEBUGの明示的なデモ導線だけで利用します。

InvitationHints・Notification・Safetyはモデル・Port・実HTTP Adapter・owner付きのEffects・TCA Reducer/Viewをfeature内へ置き、Home/友達/設定から委譲します。本人の暇と友達関係の正本は既存機能を使います。所有者の照合で古い応答を破棄し、結果不明の操作は同じIDと内容で再送します。
APNsのOS許可・token取得はplatform Adapter、本人へのtoken登録はCompositionとUseCaseで扱い、業務ReducerへUIApplicationや認証SDKを持ち込みません。通知登録の書込を直列化し、ログアウト時は通知停止の通信結果にかかわらずローカルセッションを終了します。
Apple認証requestにはランダムなraw nonceのSHA-256を設定し、Apple identity tokenとraw nonceをSupabase Authへ渡します。authorization codeはアカウント削除時のfresh再認証でBackendへ送り、生credentialを永続化しません。

Cancellation は Effect と下位の非同期処理へ伝播させ、キャンセルを通信失敗の画面表示へ機械的に変換しません。
Swift の並行処理チェックに合わせ、境界の値とクロージャの Sendable 要件を確認します。
具体的な API や actor 構成はバージョンと実装に応じて決めます。

## 過剰な層分けを防ぐ

ViewModel、汎用 BaseReducer、全モデル用の変換プロトコルは作成しません。
UseCase は業務操作の単位で設け、各 HTTP エンドポイントと一対一に対応させません。
単なる処理の中継のために同じ protocol とラッパーを各層へ重ねません。
ディレクトリ分離だけでは import 制約は強制されないため、実装開始時には lint 等で依存方向を検証します。
Swift package への分割は、実際にビルド境界を強制する必要が出てから判断します。

## 検証方針

iOS のビルド・テスト・Simulator 操作は XcodeBuildMCP を優先します（2026-10-04 のユーザー指定）。利用できない機能だけ CLI で補い、検証証拠は同じ対象状態に対応させます。

iOS の単体・Reducer・統合テストは Swift Testing で記述します。`xcodebuild test` と `HimatchTests` target は実行境界として維持しますが、テストコードでは XCTest を import せず、`XCTestCase` を継承しません。

- Domain：業務上の不変条件。
- Application：差し替えた Port に対する処理と失敗の扱い。
- Infrastructure：DTO の変換、不正値、未知値、通信エラーの翻訳。
- Presentation：TestStore による Action、State、Effect の結果、キャンセル。
- Composition：本番依存を注入した Simulator 上の起動と主要操作。

TestStore は TCA の状態遷移と Effect の結果を検証するために使います。
[公式のテスト例](https://github.com/pointfreeco/swift-composable-architecture#testing)

## Siri とショートカット

AppRuntime が実Adapterと本人束縛の SystemActionService を構築し、AppCompositionRoot と App Intents が共有します。
4操作（暇の登録・区間削除、友達への募集、本人募集の取消）をAppShortcutsProviderで公開します。
業務検証・属性統合・操作IDと再送はApplication、Appleの対話とEntity QueryはInfrastructure/AppIntentsに置きます。
本人限定の候補Queryと送信時のセッション照合、端末ロック・退会停止の検査を行います。
引継ぎ記録の本人識別はセッション復元で行い、通信を伴うプロフィール検証の失敗によって本人束縛を失わせません。
新規時間へ既存の共有設定を自動継承せず、属性が異なる場合は明示選択を求めます。
送信前にファイル保護付きJournalへ保存し、結果不明は同一payload・操作IDで再送します。
Siri専用Clientは書込後の再取得を行わず、通常画面は従来どおり再取得します。
画面へ戻ったときは暇・募集を再取得し、認証後に保持した入力を専用Sheetへ引き継ぎます。
募集カテゴリと本人の暇の明示未選択カテゴリを別契約として扱います。
実機のSiri成立はSimulatorビルドや単体テストとは別に確認します。
詳細は[仕様](../../.kiro/specs/ios-siri-actions/design.md)と[検証記録](../testing/ios-siri-actions.md)を参照してください。

変更記録: 2026-10-04、予定の設定・調整の負荷を最小化する共通方針とSiri公開に対応し、共通実runtimeと入力引継ぎを追加しました。

変更記録: 2026-12-05、ホームを旧ベース（やること・誘うカード・お誘い中）と予定タブの3区分に戻しました。

変更記録: 2026-12-06、自動提案を削除し、お誘いのヒント・通知・Safety の各 feature に置き換えました（[invitation-hints](../../.kiro/specs/invitation-hints/design.md)）。
