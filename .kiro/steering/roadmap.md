---
type: Roadmap
title: "お誘いの後押しへの移行ロードマップ"
description: "自動提案をお誘いのヒントに置き換え、通知と安全機能を独立させる"
status: draft
sources:
  - id: user-invite-hints
    resource: conversation://2026-12-06/invite-hints
    title: 自動提案を手動のお誘いの入口へ置き換える決定
  - id: prototype-invite-hints
    resource: ../../docs/prototypes/invite-suggestions.html
    title: お誘いのヒントのプロトタイプ
  - id: user-stage-one
    resource: conversation://2026-10-29/automatic-friend-scheduling
    title: ホストなしの自動提案と双方OKでの予定確定（置換済みの旧方針）
kiro:
  depends_on:
    - docs/product/overview.md
    - .kiro/steering/product.md
    - .kiro/specs/notification/brief.md
    - .kiro/specs/backend-safety/brief.md
    - .kiro/specs/invitation-hints/brief.md
---

# お誘いの後押しロードマップ

## Overview

第一段階の検証仮説を「誰も動かずに予定が成立する」から「誘いの後押し」へ変える。[^user-invite-hints]
システムが予定を作るのではなく、ホストの暇と友達の暇が重なる時間を、ホームの誘うカードに「合いそう」として示し、いつものお誘いで誘ってもらう。[^prototype-invite-hints]
お誘い・返事・参加OKの流れは手動のお誘い（Hosting）の1本だけにし、ホストなしの提案、双方OKでの自動確定、提案してよい友達の設定はなくす。
自動提案が持っていた通知とブロック・通報は、どの機能からも使える独立した仕様へ切り出す。

## Approach Decision

- **お誘いのヒント**：承認済みの友達全員を対象とし、友達ごとの同意画面は置かない。ヒントが返すのは、本人の暇と重なる時間だけとする。ヒントはホームの誘うカードにだけ出し（例外は、最初の友達とつながった直後の1度だけのシート）、お知らせやプッシュでは届けない。
- **暇の意味づけ**：暇は「予定を入れたい時間」であり、「友達に日時を見せてもよい時間」とする（2026-12-31 改訂。以前は重なる時間だけ）。これまでの「暇は非公開」の契約を置き換える。
- **友達の暇**（2026-12-31 追加）：承認済みの友達に、暇の日時を最初から見せる。本人は設定でオフにできる。カテゴリは見せない。受け入れ条件は [invitation-hints](../specs/invitation-hints/requirements.md) Requirement 10 が持つ。
- **通知**：通知の記録、端末登録、配送を `notification` に切り出し、自動提案や手動のお誘いから独立させる。各機能は通知を作る側として通知を使い、通知は各機能に依存しない。
- **安全**：ブロックと通報を `backend-safety` に切り出し、友達・お誘い・ヒントに共通の規則とする。
- **自動提案の削除**：提案・回答・確定・許可・頻度のテーブル、API、定期実行、iOS の画面をテーブルごと削除する。通知とブロック・通報のデータは切り出し先へ移してから削除する。

旧方針（2026-10-29、ホストなしの自動提案と双方OKでの自動確定）は、この決定で置き換わった。[^user-stage-one]

## Scope

- In: ヒントの計算と表示、暇の意味づけの変更、通知の汎用化、ブロック・通報の独立、自動提案の削除、手動のお誘いを第一段階の主導線へ戻すこと。
- Out: ヒントのプッシュ・お知らせでの配信、友達ごとのヒントの同意、3人以上を対象にしたヒントの組合せ、予定の最終確定（後続の plan-confirmation）、Android への配信。

## Constraints

- 暇登録、お誘い、参加OK、予定確定は別の意思表示として扱う。ヒントを参加OKや予定の確定に読み替えない。
- ヒントは本人の暇と重なる時間だけを返す。友達の暇の一覧は別の取得で返し、どちらもカテゴリは返さない。
- ブロック関係にある2人、退会手続き中の人にはヒントを出さない。
- 通知は業務の成否から独立させ、通知の失敗で業務の状態を変えない。お誘いの通知には相手の名前と遊ぶ内容だけを出し、時間と場所を含めない（2026-12-31 のユーザーの決定）。
- iOS17以降、SwiftUI/TCA、Swift Testing、既存の Clean Architecture の依存方向を維持する。

## Boundary Strategy

- `notification`: 通知の記録、端末登録、APNs への配送、再送、無効な端末の停止、iOS の通知許可・端末登録・通知を開いたときの処理。通知を作る規則は各機能が持つ。
- `backend-safety`: ブロックの作成・解除・一覧、通報の受付、ブロックが友達関係・申請・お誘い・ヒントへ与える影響。iOS の入口は `ios-safety-settings`。
- `invitation-hints`: ヒントの計算と投影、誘うカードへの表示、ヒントからのお誘い作成、自動提案の削除と移行。
- `backend-hosting` / `ios-hosting`: お誘いの作成・返事・取消の正本。第一段階の主導線に戻す。
- `backend-availability` / `ios-availability`: 本人の暇の正本。ヒントの照合はこれを読み取りだけで参照する。
- `backend-friendship` / `ios-friendship`: 承認済み関係。ヒントの対象は承認済み友達全員。
- `ios-first-match-flow`: ホームの構成と誘うカード。ヒントの置き場所を受け持つ。

## Specs (dependency order)

- [ ] notification -- 通知の記録・端末登録・配送を自動提案から独立させ、汎用にする。手動のお誘いの受信通知を通知を使う側として載せ替える。Dependencies: backend-user-account-management
- [ ] backend-safety -- ブロックと通報を自動提案から独立させ、友達・申請・お誘い・ヒントに共通の規則にする。Dependencies: backend-user-account-management, backend-friendship, backend-hosting
- [ ] invitation-hints -- 承認済み友達との重なる時間を誘うカードに示し、普通のお誘いとして送る。自動提案をテーブルごと削除する。Dependencies: notification, backend-safety, backend-availability, backend-friendship, backend-hosting, ios-first-match-flow

このチェックは仕様生成の完了を示し、実装完了を意味しない。工程承認と実装準備状態の正本は各 `spec.json`。

## Existing Spec Updates

| 仕様 | 更新対象と再検証 |
| --- | --- |
| automatic-friend-scheduling | 全体を置換済みとして deprecated にし、置換先（invitation-hints、notification、backend-safety）を示す。削除は invitation-hints の移行で行う |
| backend-hosting | Requirement 7（招待の受信通知）を notification の通知を使う側として書き直し、自動提案の通知基盤への依存を外す。ブロックの判定を backend-safety へ移す |
| ios-hosting | お誘いを第一段階の主導線に戻し、自動提案の代わりに使わないという位置づけを外す |
| backend-availability | 暇の意味づけを「重なる時間として友達に伝わってもよい時間」へ変え、ヒントの照合用の読み取り境界を invitation-hints へ委ねる。`visibility` の扱いを再検討する |
| ios-availability | 「あなたの暇（非公開）」「参加OKするまで非公開」の表示と説明を新しい意味づけへ変える。カレンダー画面の提案・確定予定の投影を外す |
| ios-app-foundation | 登録前の説明「暇は友達に公開されない」を新しい意味づけへ変える |
| ios-first-match-flow | Requirement 1.2、2.6、2.8、2.9、3.4、10.5、10.6、12.1、14 を、ヒントの表示と自動提案の削除に合わせて改める |
| ios-friendship / backend-friendship | 友達プロフィールの「提案してよい友達」の表示と入口を外す |
| ios-safety-settings | 通報・ブロックの接続先を backend-safety へ、通知許可を notification へ変え、提案・自動確定の影響の表示を外す |
| ios-app-integration | 自動提案の Composition とお知らせへの投影を外し、通知とヒントを接続する |
| ios-siri-actions | 暇を参加OKにしない既存の規則を維持し、自動提案の記述を外す |

認証・CI/CD・手動のお誘いの既存の完了を一律に未完了へ戻さない。変更した受け入れ条件を証明しない完了項目だけを再評価する。

## Direct Implementation Candidates

なし。3仕様の要件・設計・タスクの承認後に、notification → backend-safety → invitation-hints の順に実装する。デプロイ・外部配布は含めない。

## 成功の確認

ヒントからお誘いが送られた割合、ヒントからのお誘いと通常のお誘いの参加OK率、実際に遊べたかを分けて確認する。暇が重なる時間として友達に伝わることへの受け止めも確認する。

## 変更履歴

- 2026-12-31: ユーザーの依頼により、友達の暇の日時を見せる範囲を対象に加えた。
- 2026-12-06: ユーザーの決定により、第一段階の仮説を「誘いの後押し」へ変え、自動提案をお誘いのヒントに置き換えた。通知とブロック・通報を独立した仕様に切り出し、自動提案はテーブルごと削除する。旧ロードマップ（自動提案・予定成立の第一段階）はこれで置き換わった。旧版の本文は git の履歴に残る。
- 2026-12-05: ユーザーが `ios-first-match-flow` で旧ベースのホームを採用した決定に合わせ、6仕様を同期し再承認した。
- 2026-11-08: `ios-first-match-flow` を自動提案主軸の初回体験として追加した。
- 2026-10-29: ユーザーの第一段階方針に従い、ホストが手動募集し最終確定とPushを後続に送る旧ロードマップを置換した。

[^user-invite-hints]: 2026-12-06 の決定。自動提案は独自の機能に見えて UX を複雑にしているため、手動のお誘いの前の入口として位置づけ直す。ヒントはホームだけに出し、承認済み友達全員を対象に重なる時間だけを伝え、自動提案はテーブルごと削除する。通知は自動提案から切り離して汎用にする。
[^prototype-invite-hints]: 2台の端末で、ヒントの表示からお誘いの送信、返事までを操作できる HTML プロトタイプ。友達ごとの同意画面は決定前の案で、決定により置かない。
[^user-stage-one]: 2026-10-29 の旧方針。
