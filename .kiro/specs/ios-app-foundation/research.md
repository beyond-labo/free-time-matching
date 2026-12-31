---
type: Research
title: "iOS アプリ基盤調査"
description: "現行 iOS 構造、TCA 互換性、Apple 認証境界の調査"
status: stable
sources:
  - id: tca-1-26-1-package
    resource: https://raw.githubusercontent.com/pointfreeco/swift-composable-architecture/1.26.1/Package.swift
    title: TCA 1.26.1 Package.swift
  - id: tca-1-26-2-package
    resource: https://raw.githubusercontent.com/pointfreeco/swift-composable-architecture/1.26.2/Package.swift
    title: TCA 1.26.2 Package.swift
  - id: apple-sign-in-button
    resource: https://developer.apple.com/documentation/authenticationservices/signinwithapplebutton
    title: SignInWithAppleButton
  - id: supabase-apple-native
    resource: https://supabase.com/docs/reference/swift/auth-signinwithidtoken
    title: Supabase Swift signInWithIdToken
kiro:
  depends_on:
    - apps/ios/Himatch.xcodeproj/project.pbxproj
    - docs/architecture/ios-architecture.md
    - docs/architecture/technology.md
---

# 調査と設計判断

## Summary

- **Feature**: `ios-app-foundation`
- **Discovery Scope**: Complex Integration
- **Key Findings**:
  - 現行 project は Swift ファイルを手動列挙し、TCA と entitlements は未導入。
  - Xcode 26.6 は Swift 6.3.3。TCA 1.26.2 は Swift tools 6.4 を要求する。
  - Apple identity tokenとraw nonceをsupabase-swiftへ渡し、Supabase sessionを発行・保存する。

## Research Log

### TCA の互換バージョン

- **Sources Consulted**: TCA 1.26.1 / 1.26.2 の公式 tag `Package.swift`。
- **Findings**: 1.26.1 は tools 6.1、1.26.2 は tools 6.4。現行 Swift 6.3 では 1.26.2 を解決できない。
- **Implications**: 1.26.1 を正確に固定し、Xcode 更新時に再評価する。

### Xcode project

- **Findings**: `PBXGroup` と Sources phase が個別ファイルを列挙し、大量追加に membership 漏れのリスクがある。
- **Implications**: Xcode 26 の filesystem-synchronized group へ移行し、build/test で構造移行を検証する。

### Package macro trust

- **Findings**: TCA と推移依存が提供する Swift macro は、対話操作のない `xcodebuild` では承認待ちになり得る。
- **Implications**: `Package.resolved` の固定版だけを使う `-onlyUsePackageVersionsFromResolvedFile` と、確認済み依存へ限定した `-skipMacroValidation` を CI・archive 経路で併用する。依存更新時は差分確認と再ビルドを必要とする。

### Sign in with Apple

- **Findings**: SwiftUI 標準 `SignInWithAppleButton` は request と completion を提供するが、credential のサービス認証は別責務。
- **Implications**: Presentation で Apple 型を終端し、Application Port へ最小入力を渡す。

### Supabase native Apple認証とsession

- **Sources Consulted**: SupabaseのApple provider guide、Swift `signInWithIdToken`、auth state change資料。
- **Findings**: native認証はApple requestへnonce hashを設定し、Supabaseへidentity tokenとraw nonceを渡す。SDKはsessionを永続化し、起動時復元とtoken refresh eventを提供する。
- **Implications**: 旧authorization code中心の認証契約をidentity token＋nonceへ置換し、authorization codeは削除時のBackend Apple revokeにだけ使う。

## Design Decisions

### Decision: TCA 1.26.1 を固定する

- **Alternatives Considered**: 1.26.2、TCA 非導入、Xcode 更新。
- **Selected Approach**: 1.26.1 を exact pin する。
- **Rationale**: 既存 Xcode 26.6 と CI/CD を維持しながら最新の互換リリースを使える。
- **Trade-offs**: 最新 patch の修正は取り込めず、Swift 6.4 移行時に再評価が必要。

### Decision: Prototype Adapter を本番認証から区別する

- **Selected Approach**: DEBUG に明示したデモ導線を設け、Apple 認証の失敗を成功へフォールバックしない。
- **Rationale**: Backend 不在でも UI を検証しつつ、認証完了を偽らない。

## Risks & Mitigations

- filesystem group 移行で target membership が変わる — clean build/test と archive 設定検査を行う。
- Sign in with Apple capability と profile の不一致 — entitlement 追加後の外部設定を runbook へ記録する。
- TCA 初回解決で CI 時間が増える — Package.resolved を追跡し、CI timeout を実測で確認する。

## Change Log

- 2026-12-25: 要件 2.1 と実装の不一致（表示名の初期値が固定の「ひまり」。[UX監査](../../../docs/testing/qa-ux-audit-2026-12-13.md) の O2）を実装側で直した。プロフィール未登録と確認できたときだけ、表示名が空なら「ことば＋動物＋2桁の数字」の仮名を端末で生成して入れる。入力中に再読込しても置き換えず、アカウントの切替で消す。読込に失敗したときは登録済みの表示名を上書きしないよう空のままにする。仮名は区別の助けであり、重複しないことは保証しない（本人識別は要件 2.4 の内部 ID）。要件の意味は変わらないため承認は変えていない。検証は `NewAccountNicknameTests` が持つ。
- 2026-12-06: 設計とタスクの自動提案の記述を、[invitation-hints](../invitation-hints/design.md)・[notification](../notification/design.md)・[backend-safety](../backend-safety/design.md) の設計へ同期した。冒頭の第一段階での適用を改め、本文の自動提案の前提を外した。ユーザーの指示（UI が文字だらけにならないよう i ボタンを使う）で、要件 1.1 の説明の置き方を短い文と i ボタンへ改めた。何を説明するかは変えていないため、要件の承認は維持した。
- 2026-12-06: ユーザーの決定（自動提案をお誘いのヒントに置き換え、通知とブロック・通報を独立させる。[roadmap](../../steering/roadmap.md)）に合わせて要件を同期した。根拠と新しい正本は [invitation-hints](../invitation-hints/requirements.md)、[notification](../notification/requirements.md)、[backend-safety](../backend-safety/requirements.md)。ユーザーが同期の内容を承認した。設計とタスクの自動提案の記述は未同期で、次の設計工程で扱う。

### 2026-12-05

ユーザーが旧ベースのホームの見直しを採用した決定（[ios-first-match-flow](../ios-first-match-flow/requirements.md) Requirement 2.9・13・14）に合わせ、同仕様タスク 11.1 として Requirement 3.1 を、ホーム・予定・友達の3タブと、ホーム上部の自分のアイコンから開く設定シートとした（変更前の承認済み本文はホーム・友達・設定の3タブ）。同日先に行った、ホームの見直しを自動提案が主軸の構成へ統合する案での同期は、この決定で置き換わった。3.1 の本文はその案と同じだが、設計の参照先の節名を同仕様の現行設計（「タブと設定（AppFeature・MainTabView）」）へ直し、設定シートの自動提案の区分を後続仕様の所有と明記した。受け入れ条件の意味が承認済みの本文から変わったため、要件・設計・タスクの承認は外したままとする。タスク4は未完のままで、実装は ios-first-match-flow タスク 11.5 が行う。再承認はユーザーの判断を待つ。

### 2026-09-21

ユーザーのiOS戦略決定を受け、テスト記述をSwift Testingへ統一した。TCAのmacroを非対話CIで使うため、固定済み`Package.resolved`とmacro validation省略をセットにし、依存更新時の再レビューを必須とした。

最新mainのPrototype実装を確認し、Supabase native Apple認証、session復元、Production Compositionを現行設計へ変更した。旧Backend未実装判断は失効した。

独立レビューで401/403時にsessionを保持する問題とSDKエラー露出を確認し、認証拒否時はsession・画面snapshotを破棄する状態遷移、利用者向けエラー正規化、ReleaseのHTTPS限定へ修正した。

- 2026-09-20: ユーザーの初版依頼、現行コード、TCA 公式 tag、Apple 公式 API を根拠に新規作成。

## 2026-10-30 第一段階への同期

ユーザーの自動提案・双方OKによる確定への変更に基づき、登録前説明は非公開暇・自動提案初期オフ・友達別相互許可・個別回答を区別する。認証と3タブは既存実装を再利用する。
新機能と関連受け入れ条件は [自動予定成立仕様](../automatic-friend-scheduling/requirements.md) を参照する。既存完了を新機能の証拠に流用せず、実装・検証証拠は同仕様のresearchへまとめる。

## 再承認（2026-12-05）

ユーザーの指示（2026-12-05「未解決事項も解消してください」）を受け、同日のホームの見直しへの同期内容を要件・設計・タスクの本文、main（8894069）の実装、検証結果と照合した。古い置き場所（ホームの提案行、設定タブ、友達ごとのスイッチ）の記述が残っていないことを確認し、要件・設計・タスクを承認した。未完了のタスクは未完了のまま残し、承認は実装完了や実機・STG での確認を示さない。
- 2026-12-30: 実機確認で、サーバーに拒否された表示名を書き換えても、保存するまで理由が残った。直した名前も使えないように見えるため、書き換えた時点で消すと要件 2.3 に加え、`profileNameChanged` で消すようにした。
- 2026-12-31: テスターの意見とユーザーの依頼により、アイコンに色と写真を加え、登録後も設定から表示名とアイコンを変えられるようにした（要件 2.5〜2.8）。登録済みの人が新しいアイコンを使うには編集画面が必要なため、同じ作業に含めた。テンプレートは薄い背景に色の記号から、色の円に白い記号へ変え、友達どうしを見分けやすくした。要件・設計・タスクの承認はまだない。
