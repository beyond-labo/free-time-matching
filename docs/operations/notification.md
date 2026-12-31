# 通知の運用

製品契約は [通知の要件](../../.kiro/specs/notification/requirements.md)、テーブル・RPC・移行は [設計](../../.kiro/specs/notification/design.md) を参照します。

## 仕組み

- 各機能は自分のトランザクションの中で `private.notification_request` を呼び、通知を依頼します。いまの種類はお誘いの受信（`hosting_invitation`）だけです。
- 配送は Worker の cron が毎分（`* * * * *`）取り出し、APNs へ送ります。自動提案の tick と `*/15 * * * *` の cron は自動提案の削除で外し、定期処理は配送だけです。
- お誘いの通知には、主催者の表示名と遊ぶ内容を出します。日時・会い方・場所は含みません。内容は送る直前に DB から読み、通知の行とログには残しません。取り消し・終了・退会・ブロックで見せられないときは、名前のない固定の文を送ります。ペイロードの独自キー `kind`・`recipientId` は表示されず、アプリが開封時の本人照合に使います。
- 端末は `PUT /v1/notifications/device` で本人が登録・停止します。サービス用の取り出し・結果の記録 RPC をクライアントから呼ばないでください。

## APNs の設定

Backend の環境に次の4つをまとめて設定します。ローカルは無視対象の `.dev.vars`、配備時は GitHub Environment の Secrets と Variables から Worker へ渡します。

| 値 | 保存先 | 用途 |
| --- | --- | --- |
| APNS_TEAM_ID | Secret | APNs 署名の issuer |
| APNS_KEY_ID | Secret | APNs 署名キー ID |
| APNS_PRIVATE_KEY | Secret | ES256 の p8 鍵。ログへ出さない |
| APNS_TOPIC | Variable | `com.beyond-labo.aimano` |

4つとも未設定なら配送を保留し、行は `pending` のまま残ります。一部だけ設定すると構成エラーです。設定がない状態を配信成功とは扱いません。iOS の APNs capability、署名 profile、Bundle ID、環境（Debug は sandbox、配布は production）を揃えます。

## 配備の順番とロールバック

migration `202612070001_notification.sql` を先に、Worker を後に配備します。

1. migration を適用する。旧自動提案の通知基盤から端末と招待の通知・未配信の配送を id・状態・lease を保って移し、お誘いの通知トリガーを `notification_request` へ置き換えます。自動提案の通知はこの後は配送しません。
2. Worker を配備する。新しい Worker は `notification_delivery_claim` から取り出します。migration から配備までに作られたお誘いの通知は新しい表で待ち、配備後に届きます。移行の直前に旧 Worker が lease を取った行は同じ id で残り、再送しても同じ collapse id なので重複表示になりません。

ロールバックは Worker を先に戻し、migration は戻しません。新しい表が残っていれば、旧 Worker が動いていてもお誘いの通知は失われず、新しい Worker を戻した後に遅れて届きます。新しい Worker を動かしたまま migration だけを戻すことはしません。

migration `202612310004_notification_content.sql` は取り出しの結果に `content` を加えるだけです。前の Worker はこのキーを使わずに固定文を送り、新しい Worker は `content` がなければ固定文を送るので、どの順で配備しても配送は止まりません。

## 検証

```sh
pnpm --dir apps/backend run typecheck
pnpm --dir apps/backend run test
pnpm --dir apps/backend run build
```

DB は専用のローカル DB に全 migration を順に当て、`supabase/tests/` を実行します。iOS は Simulator で build/test を流します。

STG では、配備の許可を得てから別々の2アカウントで次を確かめます。未実施の項目を成功と記録しません。

1. お誘いを送ると、受信者の実機に、主催者の名前と遊ぶ内容が入った通知が1件届く。
2. 通知を開くとお知らせが開き、最新のお誘いが表示される。
3. 同じ端末で別のアカウントへ切り替えた後、前のアカウント宛ての通知を開いても画面を開かない。
4. 通知をオフにする・サインアウトする・退会を受け付けると、その後のお誘いで通知が届かない。
