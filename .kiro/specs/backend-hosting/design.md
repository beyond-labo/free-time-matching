---
type: Design
title: "Backend 友達招待設計"
description: "Hosting のAPI、DBトランザクション、公開投影"
status: stable
sources:
  - id: backend-hosting-requirements
    resource: ./requirements.md
    title: Backend 友達招待要件
kiro:
  depends_on:
    - .kiro/specs/backend-hosting/requirements.md
    - .kiro/specs/backend-availability/design.md
    - .kiro/specs/backend-friendship/design.md
---

> 適用範囲（2026-10-29）: この文書は既存の手動募集・招待・部分回答の互換性契約を記録する。第一段階の中心は [自動提案・予定成立](../automatic-friend-scheduling/requirements.md) へ置換した。本文の「対象外」は手動Hosting境界の対象外を意味し、製品全体の自動確定・通知を後続へ送る判断には使わない。既存タスクの完了は自動提案の達成証拠ではない。


# Design Document

## Overview

Hosting は募集と受信者別の回答を所有する。Worker は JWT を検証し、利用者 JWT で Supabase RPC を呼ぶ。DB 関数が本人暇のOR統合、友達関係、招待保存を一つのトランザクションにまとめる。

## Boundary Commitments

- **Owns**: 募集、招待先、回答、取消、役割別投影、再送とversion競合、招待を受けたことの通知行と配信予約の作成（Requirement 7）。
- **Out**: 予定確定、招待の受信以外のプッシュ、アイコンのバッジ、Android への配信、グループの定義、友達の暇の公開。端末登録、APNs 送信、再送、無効な端末の停止は自動提案の通知基盤が所有する。
- **Dependencies**: Availability の本人区間操作、Friendship の承認済み関係、Auth のJWT本人境界、[自動提案の通知基盤](../automatic-friend-scheduling/design.md)（`private.scheduling_notifications`・`scheduling_devices`・`scheduling_deliveries` と配送 Worker）。
- **Revalidation**: Availability RPC、Friendship の成立条件、iOS受信箱の契約、通知基盤の通知・配送テーブルや配送 RPC が変わった場合。

## API and Data Flow

- `POST /v1/hostings` は `{ start, end, mode, area?, category?, targets: [{type:"friend",id}], availabilityMetadata: {category,visibility}, operationId }` を受ける。返却は `{ hosting }` で、募集ID、状態、候補区間、versionを含む。回答期限は候補開始時刻 `start` から導く。本人暇の更新結果は別レスポンスへ含めず、iOS が作成成功後に暇一覧を再取得する。
- `GET /v1/hostings` と `GET /v1/hostings/{id}` は本人の役割に応じた投影を返す。ホスト向けは参加OK回答だけ、受信者向けは本人の回答だけを含む。
- `PUT /v1/hostings/{id}/response` は `{status, intervals, operationId, expectedVersion}`、`POST /v1/hostings/{id}/cancel` は `{operationId, expectedVersion}` を受ける。状態変更は DB が判定する。
- `targets` の variant は現時点で friend のみ。将来 group を追加するときはサーバーが認可して個人へ展開し、一意な招待先へ正規化する。

## Persistence and Privacy

- `hostings` はホスト、候補半開区間、開催条件、状態、versionを保持し、`hosting_invitations` は受信者、本人回答、versionを保持する。操作IDは actor と処理内容に結び、同じIDの再送を一回の効果にする。
- 作成RPCは本人行を直列化し、Availability の `availability_union_interval` を同一トランザクションで呼ぶ。友達関係の全件検証後に募集と招待を保存し、失敗時は全体をロールバックする。
- RLSとRPCの本人判定を重ねる。ホスト投影は参加OK以外の受信者行を返さず、未回答・辞退・友達の暇を推測できる件数も返さない。
- 募集の有効期限は候補開始とし、読取時にも期限切れとして扱う。募集中の候補に触れる Availability 減算はDBで拒否する。

## 招待の受信通知

- 通知基盤の `private.scheduling_notifications` に `hosting_id`（`public.hostings` 参照、削除で連鎖削除）を追加し、`proposal_id` を任意にする。種類に `invitation` を加え、`invitation` は `hosting_id` だけ、他の種類は `proposal_id` だけを持つ制約と、`(user_id, hosting_id, kind)` の一意制約を置く。
- `public.hosting_invitations` の AFTER INSERT トリガーが、招待された人が有効なアカウントのとき通知行を1件作り、その人の有効な端末ごとに配信行を作る。招待の挿入と同じトランザクションなので、作成の失敗で通知も消え、同じ operationID の再送は招待を挿入しないため通知も重複しない。ブロック関係と退会済みの宛先は既存のガードで招待自体が拒否される（Requirement 7.2）。ホスト本人は招待先に入らない。
- 自動提案の snapshot の `notifications` は `proposal_id` がある行だけを返し、iOS の自動提案の契約を変えない。
- 配送 Worker は `automatic_scheduling_delivery_claim()` が返す `kind` に `invitation` を受け付け、本文は「新しいお誘いが届きました。アプリで確認してください。」の固定文だけにする。ホスト名、候補区間、開催形態、カテゴリ、エリアは配送行にも本文にも持たない。端末停止、退会、無効なトークンでの停止は通知基盤の既存処理に従う。
- 配備は Worker を先に、migration を後にする。古い Worker は未知の種類を拒否するため、逆順では配信が lease 切れの再試行を繰り返す。

## Testing

- Worker: JSON/時刻/target検証、role別投影、認証失敗、競合と依存障害。
- DB: 原子的作成、別actor拒否、友達全員への保存、辞退秘匿、部分回答、操作ID再送、version競合、取消と削除guard。招待ごとの通知行と有効な端末への配信行、ホストへの通知なし、再送で重複しないこと、自動提案の snapshot に招待の通知が混ざらないこと。
- Worker（通知）: `invitation` の配送を受け付け、本文に募集の内容を含めないこと。
- Staging: 配備後に独立した2アカウントで送信・受信・回答を確認し、未実施なら成功と記録しない。
