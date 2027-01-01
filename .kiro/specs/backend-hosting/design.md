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
    - apps/backend/src/router.rs
    - apps/backend/host/io.ts
    - apps/backend/src/hosting.rs
    - .kiro/specs/backend-hosting/requirements.md
    - .kiro/specs/backend-availability/design.md
    - .kiro/specs/backend-friendship/design.md
    - .kiro/specs/invitation-hints/design.md
    - .kiro/specs/notification/design.md
    - .kiro/specs/backend-safety/design.md
---

> 適用範囲（2026-12-06 改訂）: お誘いは第一段階の主導線である。招待の受信通知は [notification](../notification/design.md) の `private.notification_request` を使い、ブロックの拒否は [backend-safety](../backend-safety/design.md) のガードに従う。ヒントから作られたお誘いは `origin` で記録する（Requirement 8、[invitation-hints](../invitation-hints/design.md)）。既存タスクのチェックは記載された既存契約の証拠であり、通知・安全・ヒントの新しい達成を示さない。


# Design Document

## Overview

Hosting は募集と受信者別の回答を所有する。Worker は JWT を検証し、利用者 JWT で Supabase RPC を呼ぶ。DB 関数が本人暇のOR統合、友達関係、招待保存を一つのトランザクションにまとめる。

## Boundary Commitments

- **Owns**: 募集、招待先、回答、取消、役割別投影、再送とversion競合、ヒント由来の記録（Requirement 8）、招待を受けたことの通知の依頼（Requirement 7）。
- **Out**: 予定確定、招待の受信以外のプッシュ、アイコンのバッジ、Android への配信、グループの定義、友達の暇の公開。通知の保存・端末登録・APNs 送信・再送・無効な端末の停止は [notification](../notification/design.md)、ブロックの保存と判定は [backend-safety](../backend-safety/design.md)、ヒントの計算は [invitation-hints](../invitation-hints/design.md) が所有する。
- **Dependencies**: Availability の本人区間操作、Friendship の承認済み関係、Auth のJWT本人境界、notification の `private.notification_request`・`notification_withdraw`、backend-safety の招待のガード。
- **Revalidation**: Availability RPC、Friendship の成立条件、iOS受信箱の契約、通知の依頼の契約、ブロックのガードのエラー、ヒントの origin の値が変わった場合。

## API and Data Flow

`apps/backend/src/router.rs` が JWT 検証とステータス選択を担当する。`src/hosting.rs` は候補時間・招待先・操作ID・回答を検証し、`Io` を介して本人 JWT 付きで `hosting_create`、`hosting_snapshot`、`hosting_get`、`hosting_respond`、`hosting_cancel` を呼ぶ。公開項目だけを組み直し、受信者の `myInvitation` がある場合は他の参加者を応答へ含めない。入力制約違反は400、権限のない対象は404、更新競合は409とする。

- `POST /v1/hostings` は `{ start, end, mode, area?, category?, activity?, targets: [{type:"friend",id}], availabilityMetadata: {category,visibility}, origin?: "hint", operationId }` を受ける。`origin` がなければ通常のお誘い（`manual`）とし、`hint` 以外の値は入力エラーにする（Requirement 8.1、8.3）。返却は `{ hosting }` で、募集ID、状態、候補区間、versionを含む。回答期限は候補開始時刻 `start` から導く。本人暇の更新結果は別レスポンスへ含めず、iOS が作成成功後に暇一覧を再取得する。
- `GET /v1/hostings` と `GET /v1/hostings/{id}` は本人の役割に応じた投影を返す。ホスト向けは参加OK回答だけ、受信者向けは本人の回答だけを含む。
- `PUT /v1/hostings/{id}/response` は `{status, intervals, operationId, expectedVersion}`、`POST /v1/hostings/{id}/cancel` は `{operationId, expectedVersion}` を受ける。状態変更は DB が判定する。
- `targets` の variant は現時点で friend のみ。将来 group を追加するときはサーバーが認可して個人へ展開し、一意な招待先へ正規化する。

## Persistence and Privacy

- `hostings` はホスト、候補半開区間、開催条件、状態、versionを保持し、`hosting_invitations` は受信者、本人回答、versionを保持する。操作IDは actor と処理内容に結び、同じIDの再送を一回の効果にする。
- 作成RPCは本人行を直列化し、Availability の `availability_union_interval` を同一トランザクションで呼ぶ。友達関係の全件検証後に募集と招待を保存し、失敗時は全体をロールバックする。
- RLSとRPCの本人判定を重ねる。ホスト投影は参加OK以外の受信者行を返さず、未回答・辞退・友達の暇を推測できる件数も返さない。
- 募集の有効期限は候補終了とし、開始後も終了までは回答・取消を受け付ける。すでに終わった区間の参加OKは拒否する。読取時にも期限切れとして扱う。募集中の候補に触れる Availability 減算はDBで拒否する。

## 自由に書いた内容

- `public.hostings.activity`（text、null 可）に保存する。制約で `category` と同時に入らないようにする。DB の上限400は保存量の歯止めで、利用者への40文字の上限は `src/hosting.rs` の `activity` が書記素で数える（Requirement 9.1、9.2）。
- `hosting_create` の末尾の任意の引数 `p_activity` で受け、指定があるときだけ再送の payload に加える（9.4）。`private.hosting_projection` がホストと招待された人の両方へ `activity` を返す（9.1）。
- 不適切な語は `src/nickname.rs` の `is_offensive` で調べる。表示名の `is_rejected` は、これに運営を装う語の検査を加えたものである（9.3）。

## ヒント由来の記録

- `public.hostings` に `origin text not null default 'manual' check (origin in ('manual','hint'))` を加える。`hosting_create` に引数 `p_origin` を加え、操作IDの再送で比べる payload に含める（Requirement 8.1）。
- `origin` は役割別の投影（`hosting_get`・`hosting_snapshot`）のどれにも含めない。主催者の画面でも使わないため、評価の集計（invitation-hints の `private.invitation_hint_metrics`）だけが読む（Requirement 8.2）。

## 招待の受信通知

- `public.hosting_invitations` の AFTER INSERT トリガー `hosting_invitation_notify` が、`status = 'pending'` で招待先が主催者でないとき、`private.notification_request(invitee_user_id, 'hosting_invitation', 'hosting', hosting_id)` を呼ぶ（Requirement 7.1）。受信者の有効性、重複の防止、端末ごとの配送の予約は通知が行う。
- 招待の挿入と同じトランザクションなので、作成の失敗で通知も残らず、同じ operationID の再送は招待を挿入しないため通知も重複しない。
- `public.hostings` の AFTER DELETE トリガーが `private.notification_withdraw('hosting', old.id)` を呼び、未配信の通知を止める。
- ブロック関係の宛先は backend-safety の招待のガードで招待自体が拒否される（Requirement 7.2）。通知の文に差し込む内容は、配送の取り出しのときに `private.hosting_notification_content(hosting_id, recipient)` が返す `{hostName, activity, category}` だけとし、配送の行には保存しない（Requirement 7.5）。
- 旧トリガー `scheduling_notify_hosting_invitation` と旧通知テーブルの列（`hosting_id`、種類 `invitation`）は、notification の移行 migration で置き換わる。

## Testing

- Rust 単体（`src/hosting.rs`）と Worker 結合（`test/runtime.worker.test.ts`）で JSON/時刻/target検証、role別投影、認証失敗、競合と依存障害。
- DB: 原子的作成、別actor拒否、友達全員への保存、辞退秘匿、部分回答、操作ID再送、version競合、取消と削除guard。招待ごとに `notification_request` が呼ばれ通知が1件できること、ホストへの通知なし、再送で重複しないこと、お誘いの削除で未配信が止まること。`origin` の保存と再送の比較、役割別の投影に `origin` が出ないこと。
- Worker: `origin` の入力検証（省略・`hint`・不正な値）。
- Staging: 配備後に独立した2アカウントで送信・受信・回答を確認し、未実施なら成功と記録しない。
