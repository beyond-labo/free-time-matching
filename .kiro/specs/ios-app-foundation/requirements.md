---
type: Requirements
title: "iOS アプリ基盤要件"
description: "登録前説明、認証境界、プロフィール、3タブと設定シート、共通状態の要件"
status: stable
sources:
  - id: user-ios-first-release
    resource: conversation://2026-09-20/ios-first-release
    title: iOS 初版の必要要件・画面仕様案
  - id: apple-authentication-services
    resource: https://developer.apple.com/documentation/authenticationservices/signinwithapplebutton
    title: SignInWithAppleButton
  - id: user-icon-feedback
    resource: conversation://2026-12-31/profile-icon
    title: アイコンに画像と色を選べるようにする依頼
kiro:
  depends_on:
    - .kiro/specs/ios-first-match-flow/requirements.md
    - .kiro/specs/invitation-hints/requirements.md
    - .kiro/specs/ios-app-foundation/brief.md
    - docs/architecture/ios-architecture.md
---

## 第一段階での適用（2026-12-06 改訂）

登録前の説明は、暇が重なる時間として友達に伝わること、お誘い・返事・参加OKが別の意思表示であることを区別する。認証と3タブは既存実装を再利用する。

第一段階の方針は [ロードマップ](../../steering/roadmap.md) の「誘いの後押し」とし、自動提案（automatic-friend-scheduling）は置換済みである。新しい受け入れ条件は [お誘いのヒント](../invitation-hints/requirements.md)、[通知](../notification/requirements.md)、[Backend ブロック・通報](../backend-safety/requirements.md) を正本とする。既存タスクのチェックは記載された既存契約の証拠であり、ヒント・通知・安全の新しい達成を示さない。


# Requirements Document

## Introduction

iOS 初版の入口として、暇時間が友達にどう伝わるかを登録前に説明し、Sign in with Apple のクライアント認証境界、初期プロフィール、ホーム・予定・友達の3タブと設定シート、共通の異常状態を実装する。

## Boundary Context

- **In scope**: 初回説明、native Apple認証、Supabaseセッション、プロフィールAPI、3タブと設定シートの入口、共通画面状態、DEBUGプロトタイプ利用導線。
- **Out of scope**: 利用者向けのメール・パスワード認証（DEBUG ビルドの STG テストユーザーは [ios-staging-test-accounts](../ios-staging-test-accounts/requirements.md) が受け持つ）、Push 許可、各タブの業務機能、Android。
- **Adjacent expectations**: BackendはSupabase JWTを検証し、本人プロフィールと削除APIを提供する。後続仕様は基盤のNavigationとCompositionを利用する。

## Requirements

### Requirement 1: 登録前説明と認証

**Objective:** As a 初回利用者, I want 保存・共有の前提を理解してから Apple で認証したい, so that 暇時間がどこまで伝わるかを理解して判断できる

#### Acceptance Criteria

1. When アプリを未登録状態で起動した, the iOS app shall 暇は友達の暇と重なる時間だけが友達のホームに「空いていそう」として伝わり、暇の一覧とカテゴリは伝わらないこと、暇の登録はお誘いへの参加OKではないことを、要点を短い文で示し、詳しい説明を i ボタンから開ける形で説明する（[invitation-hints](../invitation-hints/requirements.md) Requirement 6.1・6.4）
2. The iOS app shall 登録前画面から利用規約、プライバシーポリシー、問い合わせ先へ到達できるようにする
3. When 利用者が Apple 認証を開始した, the iOS app shall Apple 標準UIへSHA-256 nonceを設定し、identity tokenとraw nonceをSupabase Authへ渡す
4. If サーバー認証が利用できない, the iOS app shall 認証済みと扱わず再試行可能なエラーを表示する
5. Where DEBUG プロトタイプ導線が含まれる, the iOS app shall 実 Apple 認証と区別できる表示でデモ利用を開始できるようにし、Release構成へPrototype認証を含めない

### Requirement 2: 初期プロフィール

**Objective:** As a 登録利用者, I want 本名を必須にせず表示名とアイコンを設定したい, so that 必要最小限のプロフィールで利用できる

#### Acceptance Criteria

1. The iOS app shall 生成された仮名を表示名の初期値として提示する
2. When 1〜20文字の有効なニックネームとアイコンを保存した, the iOS app shall 本人のプロフィールAPIが成功した後に初期設定を完了する
3. If 表示名が空、20文字超過、またはサーバー拒否である, the iOS app shall 項目の近くに理由を表示して入力を保持し、表示名を書き換えた時点で理由を消す
4. The iOS app shall 本人識別に内部 ID を用い、表示名の一致を本人確認として扱わない
5. The iOS app shall アイコンとして、4種類のテンプレートと8色の組合せ、または利用者が選んだ1枚の写真を選べるようにし、選んだ結果を保存前に大きく表示する
6. When 写真を選んだ, the iOS app shall 写真ライブラリの権限を求めずに選んだ1枚だけを受け取り、中央を正方形に切り抜いて縮小し、撮影場所などの付加情報を除いてから送る
7. When 設定で自分のプロフィールを選んだ, the iOS app shall 登録後も表示名とアイコンを変更できる画面を開き、保存に失敗したときは入力と選んだ写真を残して理由を表示する
8. The iOS app shall 友達・申請・お誘い・ヒント・ブロック一覧・自分のアイコンを同じ見た目で表示し、画像を取得できない間や未知のアイコンは人の形で表示する

### Requirement 3: 3タブと役割別遷移

**Objective:** As a 利用者, I want ホーム・予定・友達のタブと設定から主要操作へ移動したい, so that 主催者と参加者で別アプリを使わずに済む

#### Acceptance Criteria

1. When 初期プロフィールが完了した, the iOS app shall ホーム、予定、友達の3タブを表示し、設定をホーム上部の自分のアイコンから開くシートで表示する（[ios-first-match-flow](../ios-first-match-flow/requirements.md) Requirement 13.1）
2. The iOS app shall 各機能の詳細を共通 Navigation 境界から表示し、業務データをアプリ全体状態へ重複保持しない
3. When ログアウトした, the iOS app shall Supabaseセッションと認証済み画面状態を破棄して登録前画面へ戻す

### Requirement 5: セッション復元と失効

**Objective:** As a 登録利用者, I want 起動時に安全にセッションを復元したい, so that 毎回認証せず利用でき、失効時は保護画面へ残らない

#### Acceptance Criteria

1. While 起動時のセッション確認中である, the iOS app shall 登録前・プロフィール・メインのいずれも確定表示せず読み込み状態を示す
2. When 有効なセッションを復元した, the iOS app shall 本人プロフィールを取得し、未設定ならプロフィール、設定済みならメインへ遷移する
3. When セッションが更新された, the iOS app shall 更新後のaccess tokenを後続APIへ使用する
4. If セッションが存在しない、期限切れ、失効、または削除済みである, the iOS app shall 認証済み状態と機密な画面状態を破棄する
5. If SupabaseまたはBackend構成値が欠落している, the iOS app shall デモ認証を成功扱いせず設定エラーを表示する

### Requirement 4: 共通の画面状態とアクセシビリティ

**Objective:** As a 利用者, I want 異常状態でも次の操作を判断したい, so that 空データや権限喪失と誤認しない

#### Acceptance Criteria

1. While 読み込み中である, the iOS app shall 操作対象が確定する前に空状態を表示しない
2. If 通信が失敗した, the iOS app shall 入力を必要に応じて保持し再試行を提供する
3. If 閲覧権限を失った, the iOS app shall 詳細を残さず安全な親画面へ戻す
4. While アカウントが利用停止中である, the iOS app shall 問い合わせ、ログアウト、アカウント削除への到達を維持する
5. The iOS app shall Dynamic Type、VoiceOver、色以外の状態表現、原則44×44pt以上のタップ領域を提供する
