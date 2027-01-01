---
type: Brief
title: "お誘いのヒント"
description: "友達と暇が重なる時間を誘うカードに示して手動のお誘いを後押しし、自動提案を置き換える"
status: draft
sources:
  - id: user-invite-hints
    resource: conversation://2026-12-06/invite-hints
    title: 自動提案を手動のお誘いの入口へ置き換える決定
  - id: prototype-invite-hints
    resource: ../../../docs/prototypes/invite-suggestions.html
    title: お誘いのヒントのプロトタイプ
kiro:
  depends_on:
    - .kiro/steering/roadmap.md
    - .kiro/steering/product.md
    - .kiro/specs/notification/brief.md
    - .kiro/specs/backend-safety/brief.md
    - .kiro/specs/automatic-friend-scheduling/requirements.md
    - .kiro/specs/ios-first-match-flow/requirements.md
    - .kiro/specs/backend-hosting/requirements.md
    - .kiro/specs/backend-availability/requirements.md
---

# お誘いのヒント Brief

## Problem（切り出し前の課題）

自動提案（automatic-friend-scheduling）は、手動のお誘いとは別のライフサイクルを持つ独自の機能に見え、UX を複雑にしている。全体の設定、双方の許可、匿名の提案、参加OKの共有の選択、自動確定など、利用者が理解する概念が多い。置き場所もホームから外れてお知らせと設定シートに移り、主動線になじんでいない。[^user-invite-hints]
一方で、誘い始める負担（誰を、いつ誘うか）は手動のお誘いに残っている。

## Current State

手動のお誘いをホームの「合いそう」から始められる。Rust の `hints::handle` が本人 JWT でヒントを取得し、友達の最小情報と重なる区間だけを返す。旧自動提案 API は未定義で、定期実行は通知の配送だけ。

### 変更前の構成（履歴）

手動のお誘い（Hosting）は、誘うカードで「だれと → いつ」を選び、作成画面で会い方を決めて送る。時間候補は今夜、明日の夜、直近の土曜の午後、自分の暇（最大2件）、ほかの日時。
自動提案は Backend（`/v1/automatic-scheduling`、`private.scheduling_*`、15分ごとの tick）と iOS（`AutomaticScheduling` モジュール、お知らせの提案カード、設定シートの自動提案の区分、提案してよい友達の選択画面、友達プロフィールの表示、DEBUG デモ）にまたがる。通知とブロック・通報も自動提案の中にあり、notification と backend-safety へ切り出す。

## Desired Outcome

ホストの暇と友達の暇が重なる時間を、ホームの誘うカードに「合いそう」として示す。押すと友達と時間が選ばれた状態になり、いつもの作成画面から普通のお誘いとして送れる。受け取る側には手動のお誘いと区別がない。
お誘い・返事・参加OKの流れは Hosting の1本にし、自動提案はテーブルごと削除する。

## Approach

- 対象は承認済みの友達全員とし、友達ごとの同意画面は置かない。暇を「友達に日時を見せてもよい時間」と意味づけ直す（2026-12-31 改訂）。
- 返すのは、本人の暇と友達の暇が重なる時間だけ。友達1人につき直近の1件とする。ヒントには暇の一覧、重ならない区間、カテゴリを含めない。
- ヒントはホームの誘うカードにだけ出す（例外は、最初の友達とつながった直後の1度だけのシート）。お知らせ・プッシュでは届けない。
- 重なる時間の検出は、自動提案の照合の考え方（本人限定の暇を照合専用の境界で読む）を引き継ぎ、提案・回答・確定・頻度の仕組みは持たない。

## Scope

### In

- ヒントの対象判定と計算、ヒントの取得 API。
- 友達の暇の日時の取得と、友達タブ・プロフィール・時間候補での表示（2026-12-31 追加、要件 10）。
- 誘うカードの「合いそう」の表示と、「いつ？」の候補への追加、ヒントからのお誘い作成。
- 暇の意味づけの変更に伴う説明と、移行時点で登録済みの暇の扱い。
- ヒントからお誘いが送られた割合を測るための最小の記録。
- 自動提案の削除（Backend のテーブル・関数・API・定期実行、iOS の画面・状態・デモ）と、旧クライアントへの応答。
- DEBUG デモでのヒントの体験。

### Out

- ヒントのお知らせ・プッシュでの配信、友達ごとの同意と友達ごとの表示の切り替え。
- 3人以上の重なりの組合せ、活動の推薦。
- 予定の最終確定（後続の plan-confirmation）。
- 通知とブロック・通報の仕組み（notification、backend-safety が所有）。

## Boundary Candidates

- Invitation Hints（Backend）: 照合専用の読み取り境界、ヒントの投影、評価用の記録、自動提案の削除の migration。
- Invitation Hints（iOS）: ヒントの取得と状態、誘うカードへの投影、デモ、自動提案のモジュールと画面の削除。
- Hosting: お誘いの作成はそのまま使う。ヒント由来の記録だけを受け取る。

## Out of Boundary

お誘いの作成・返事・取消の規則を複製しない。暇を変更しない。友達関係とブロックの正本を複製しない。

## Upstream / Downstream

- Upstream: notification、backend-safety（削除の前に切り出しが必要）、backend-availability、backend-friendship、backend-hosting。
- Adjacent: ios-first-match-flow（ホームと誘うカード）、ios-availability（暇の説明）、ios-app-foundation（登録前の説明）。
- Downstream: ios-app-integration、評価。

## Existing Spec Touchpoints

- Replaces: automatic-friend-scheduling（全体）。
- Adjacent: roadmap の Existing Spec Updates を参照する。

## Constraints

- 暇の登録、お誘い、参加OK、予定確定を別の意思表示として扱い、ヒントを参加OKに読み替えない。
- ブロック関係、退会手続き中、承認済みでない相手をヒントの対象にしない。
- ヒント由来であることを招待された側に返さない。
- 移行前に「非公開」として登録された暇を、本人が新しい意味づけを確認する前にヒントに使わない。

[^user-invite-hints]: 2026-12-06 の決定。ヒントはホームだけに出し、承認済み友達全員を対象に重なる時間だけを伝え、ヒントのない友達には今の時間候補を残す。自動提案はテーブルごと削除する。
