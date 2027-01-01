---
type: Requirements
title: "通知の要件"
description: "通知の依頼・端末登録・配送・iOS の許可と開封を、各機能から独立した仕組みとして定める"
status: draft
sources:
  - id: user-notification-split
    resource: conversation://2026-12-06/invite-hints
    title: 通知を自動提案から切り離して汎用化する指示
  - id: brief
    resource: ./brief.md
    title: 通知 Brief
  - id: issue-35
    resource: https://github.com/beyond-labo/free-time-matching/issues/35
    title: お誘いの通知をオンにするきっかけの issue
  - id: user-intro
    resource: conversation://2026-12-30/notification-intro
    title: 初回の登録・ログイン時に通知のモーダルを出す依頼
  - id: user-notification-content
    resource: conversation://2026-12-31/notification-content
    title: お誘いの通知に相手の名前と遊ぶ内容を出す決定
kiro:
  depends_on:
    - .kiro/specs/notification/brief.md
    - .kiro/steering/product.md
    - .kiro/specs/backend-user-account-management/requirements.md
    - .kiro/specs/backend-hosting/requirements.md
---

# Requirements Document

## Introduction

通知を、自動提案から独立した仕組みにする。各機能は通知を作る側として「誰に、どの種類の、どの対象について」を依頼するだけで、端末登録・配送・再送・無効な端末の停止・iOS の許可と開封は通知が受け持つ。[^user-notification-split]
今ある端末登録とお誘いの受信通知は引き継ぎ、利用者に再登録を求めない。

## Boundary Context

- **In scope**: 通知の依頼の契約、通知と配送の保存、端末の登録・停止・所有者の移転、APNs への配送と再送、本文の規則、iOS の通知許可・端末登録・ログアウト時の停止・通知を開いたときの処理、設定シートの通知の区分、既存データの移行。
- **Out of scope**: 通知を作る業務規則（backend-hosting などが所有）、お知らせ一覧の内容、種類ごとの購読設定、アイコンのバッジ、Android、メール。
- **Adjacent expectations**: backend-hosting はお誘いの作成と同じトランザクションで、受信者ごとの通知を依頼する。自動提案の通知の種類は移行せず、invitation-hints が自動提案と一緒に削除する。退会と有効性の判定は backend-user-account-management の正本を使う。

## Requirements

### Requirement 1: 通知の依頼

**Objective:** As a 通知を作る機能, I want 業務の処理の中で通知を依頼したい, so that 端末や配送を意識せずに利用者へ知らせられる

#### Acceptance Criteria

1. The Backend shall 通知の依頼を、受信者、種類、対象の種別と識別子だけで受け付け、依頼元の業務データの構造に依存しない
2. When 通知が依頼された, the Backend shall 依頼元と同じトランザクションで通知を1件保存し、受信者の有効な端末ごとに配送を予約する
3. If 同じ受信者・種類・対象の通知がすでにある, the Backend shall 通知と配送を重複して作らない
4. If 受信者が有効なアカウントでない, the Backend shall 通知を保存しない
5. The Backend shall 通知の種類を、依頼元の仕様が定めた既知の値に限り、未知の種類の依頼を拒否する
6. When 依頼元の対象が削除された, the Backend shall その対象についての未配信の通知を送らない
7. The Backend shall 依頼元以外の利用者や外部のクライアントから、通知の依頼を直接受け付けない

### Requirement 2: 業務からの独立

**Objective:** As a 利用者, I want 通知の不具合で操作が失敗しないでほしい, so that Push を許可していなくても同じように使える

#### Acceptance Criteria

1. The Backend shall 配送の失敗、無効な端末、端末の未登録を理由に、依頼元の業務トランザクションを失敗させない
2. The Backend shall 配送の成否を、依頼元の業務の状態や回答に反映しない
3. The Backend shall 通知の保存と配送の処理で、依頼元の業務データを変更しない

### Requirement 3: 端末の登録と停止

**Objective:** As a 利用者, I want 自分の端末にだけ通知を届けてほしい, so that 他人の通知を受け取ったり、自分の通知が他人に届いたりしない

#### Acceptance Criteria

1. When 認証済みの利用者が端末のトークンと環境（sandbox・production）を登録した, the Backend shall JWT の本人をその端末の所有者として保存し、以後の通知を配送の対象にする
2. When 別の利用者が同じトークンを登録した, the Backend shall 所有者を新しい利用者へ移し、前の所有者宛ての未配信の配送をその端末へ送らない
3. When 利用者が端末の通知を停止した, the Backend shall 本人が所有する場合だけ端末を停止し、その端末への未配信の配送を送らない
4. If 古いセッションから停止が遅れて届いた, the Backend shall 別の利用者へ移った端末を停止しない
5. The Backend shall 端末の登録より後に作られた通知だけをその端末へ配送する
6. If トークンまたは環境の形式が不正である, the Backend shall 保存せず入力エラーを返す
7. The Backend shall 端末登録の API を通知の経路（自動提案の経路ではない）に置き、応答に他の機能の状態を含めない

### Requirement 4: 配送

**Objective:** As a 利用者, I want 通知が確実に、一度だけ届いてほしい, so that 見落としや重複がない

#### Acceptance Criteria

1. The Backend shall 予約された配送を定期実行で取り出し、APNs へ送る。配送の取り出しは定期実行の権限だけに許す
2. The Backend shall 取り出した配送に一定時間の lease を付け、lease 中の配送を別の実行で重複して送らない
3. When APNs が一時的な失敗を返した, the Backend shall 配送を再送の対象に戻す
4. When APNs が無効なトークンを返した, the Backend shall 端末を停止し、その端末への未配信の配送を止める
5. If APNs の資格情報が設定されていない, the Backend shall 配送を成功として扱わず、未配信のまま保持する
6. While 受信者が退会手続き中である、または端末が停止・移転された, the Backend shall その配送を送らない
7. The Backend shall 通知と端末の組合せごとに配送を一意にし、APNs への同じ通知の重複表示を避ける

### Requirement 5: 本文とプライバシー

**Objective:** As a 利用者, I want だれから何に誘われたかを通知で知りたい, so that すぐに返事するかを決められる

#### Acceptance Criteria

1. The Backend shall 通知の文を種類ごとの決まった形にし、お誘いの受信では主催者の表示名と遊ぶ内容だけを差し込む。日時、会い方、場所を含めない[^user-notification-content]
2. The Backend shall 配送の行と通常ログに、本文の元になる業務の内容とトークンの全体を記録しない
3. The Backend shall お誘いの受信の題を「（表示名）さんからお誘い」とし、本文に遊ぶ内容（自由に書いた内容または定型カテゴリ。なければ省く）と、アプリで返事できることを示す
4. If 送る時点でお誘いが取り消された・終わった、または主催者が退会・ブロックの関係にある, the Backend shall 名前と内容を含めず「新しいお誘いが届きました。アプリで確認してください。」とだけ伝える
5. The iOS app shall 通知を勧める画面と設定の説明に、通知へ相手の名前と遊ぶ内容が出ることを示す

### Requirement 6: iOS の通知許可と端末登録

**Objective:** As a 利用者, I want 通知を使うかを自分で決めたい, so that 必要なときだけ通知を受け取れる

#### Acceptance Criteria

1. The iOS app shall 設定シートに通知の区分を置き、通知のオン・オフを、自動提案や特定の機能の区分から独立して表示する
2. When 利用者が通知をオンにした, the iOS app shall そのときだけ OS の通知許可を求め、許可されたら端末を本人として登録する
3. If OS の通知許可が拒否されている, the iOS app shall 繰り返し許可を求めず、OS の通知設定を開く操作を表示する
4. When サインアウト、セッション失効、別アカウントへの切替、アカウント削除の受付が起きた, the iOS app shall その時点の本人として端末の通知を停止し、端末に残る通知の設定を次のアカウントへ持ち越さない
5. When 通知がオンの状態で起動した、またはサインインした, the iOS app shall 端末を現在の本人として登録し直す
6. The iOS app shall Push の許可を、ログイン、お知らせ、お誘いの作成・返事の利用条件にしない
7. If 端末の登録または停止に失敗した, the iOS app shall OS の許可の状態とアプリの設定を混同せず、失敗を表示して再試行できるようにする
8. While 承認済みの友達が1人以上いて、通知がオフで、本人が通知を断っていない, the iOS app shall ホームに、通知でお誘いに気づけることと、通知をオンにする操作、断る操作を、ほかの操作を妨げない形で表示する[^issue-35]
9. When 本人が勧めを断った、OS の通知許可を拒否した、または設定で通知をオフにした, the iOS app shall その端末のそのアカウントには、以後ホームで通知を勧めない[^issue-35]
10. When 新規登録でプロフィールを保存した、またはアプリがフォアグラウンドに戻った, the iOS app shall 通知の状態を読み直し、再起動なしで設定の通知を操作できるようにする[^issue-35]
11. When その端末でそのアカウントが初めて、新規登録を終えた、またはログインした, the iOS app shall 通知がオフで本人が断っていなければ、通知を勧めるモーダルを一度だけ表示し、ほかのシートとホームの勧めに重ねない[^user-intro]

### Requirement 7: iOS で通知を開く

**Objective:** As a 利用者, I want 通知を開いたらすぐ内容を確認したい, so that 届いたお誘いに返事できる

#### Acceptance Criteria

1. When 利用者が通知を開いた, the iOS app shall 認証を確認し、最新の状態を取り直してから、通知の種類に対応する画面（お誘いの受信ではお知らせ）を開く
2. If 通知を開いたときにサインインしていない、または通知の受信者と現在の本人が異なる, the iOS app shall 通知の対象を表示せず、通常の起動の画面を表示する
3. The iOS app shall 通知を開く処理を、UIKit の完了処理をメインスレッドで呼ぶ形で行い、異常終了させない
4. The iOS app shall 通知を開いたときの処理を通知のモジュールに置き、種類ごとの画面の選択だけを各機能から受け取る

### Requirement 8: 既存データの移行

**Objective:** As a 既存の利用者, I want 仕組みの入れ替えに気づかずに通知を受け取り続けたい, so that 再設定の手間がない

#### Acceptance Criteria

1. When 移行を適用した, the Backend shall 既存の端末の登録（所有者、環境、有効・停止）を引き継ぎ、利用者に再登録を求めない
2. When 移行を適用した, the Backend shall 既存のお誘いの受信通知と未配信の配送を引き継ぎ、同じ通知を重複して送らない
3. The Backend shall 自動提案の通知（提案・確定・取消）を引き継がない。削除は invitation-hints の移行で行う
4. The Backend shall 移行の前後で、配送の取り出しを並行して行っても同じ配送を二重に送らないよう、配備の順序（Worker と migration）を定める
5. If 移行前の iOS アプリが旧端末登録の経路を呼んだ, the Backend shall invitation-hints の移行で自動提案の API を削除するまでの間、その登録を新しい端末登録として扱う

[^user-notification-split]: 2026-12-06 の指示。通知は「通知」として切り出して汎用化し、自動提案の機能と密結合しないようにする。
[^issue-35]: 2026-12-25 にユーザーが着手を許可した issue #35。友達ができるとお誘いが届くようになるため、その時点から勧める。
[^user-intro]: 2026-12-30 のユーザーの依頼「初回サインアップ・ログイン時に通知のモーダルを出して、通知を有効にする導線を足してください」。
[^user-notification-content]: 2026-12-31 のユーザーの決定「出して良いです」。ロック画面にも名前と内容が見えることがある、と伝えたうえでの回答。以前の、相手名と内容を出さない規則を置き換える。
