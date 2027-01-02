# Muse 接続確認用の MCP サーバー(#98 段階0)

日本の Muse のアカウントから、カスタムコネクタとして OAuth のサインインと読み取りの呼び出しまで通るかを見るための、使い捨てのサーバーです。**アイマノの DB や API にはつながらず、返すのは作り物の予定だけです。** 確認が済んだら Worker ごと消します。

- Worker 名: `aimano-muse-probe`(workers.dev)。STG と本番の Worker、Supabase は使わない
- 試験: `node --test scripts/muse-probe/worker.test.mjs`
- 配備: `SECRET` を Worker の secret に入れてから `wrangler deploy`
- 片付け: `wrangler delete --name aimano-muse-probe`

記録するのは、要求の種類、登録の方式、コールバックの URL、User-Agent、結果だけです。認可コード、トークン、Authorization ヘッダーは記録しません。
