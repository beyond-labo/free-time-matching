# 公開ページと問い合わせ

利用規約、プライバシーポリシー、コミュニティルール、問い合わせのページは `apps/site/` にあり、Cloudflare の `aimano-site` Worker が `aimano.beyond-labo.com` で配信します。
Worker は静的ファイルの配信だけを行い、バックエンドの公開を待たずに更新できます。
アプリはサインイン画面と設定から、`PublicPage.swift` の URL を開きます。

| ページ | URL |
| --- | --- |
| 利用規約 | `https://aimano.beyond-labo.com/terms/` |
| プライバシーポリシー | `https://aimano.beyond-labo.com/privacy/` |
| コミュニティルール | `https://aimano.beyond-labo.com/rules/` |
| 問い合わせ | `https://aimano.beyond-labo.com/support/` |

App Store Connect のプライバシーポリシー URL とサポート URL にも、この URL を使います。
招待ページの `invite.beyond-labo.com` は `/i/` だけを配信する決まりなので、同じホストには置きません。

## 最初の公開

1. 下の「問い合わせフォーム」に沿ってフォームを作り、回答用の URL を `apps/site/public/support/index.html` に入れます。
2. `beyond-labo.com` の DNS に `aimano` のレコードがないことを確かめます。既存の CNAME があると Custom Domain を作れません。
3. サインイン済みの `cf` で、リポジトリのルートから次を実行します。Worker、Custom Domain、DNS、証明書が作られます。

```sh
pnpm install --frozen-lockfile --filter @himatch/site
node scripts/verify-site.mjs
cd apps/site
pnpm exec cf deploy public --dry-run
pnpm exec cf deploy public
```

4. 4ページを開き、問い合わせのボタンからフォームが開くことを確かめます。

## 2回目以降

`apps/site/` の変更を `main` へマージすると、`Site CD` が `production` Environment の承認後に配布し、各ページが開けることを確かめます。
token は [Backend CI/CD](backend-ci-cd.md) の `himatch-production-deploy-write`（`CLOUDFLARE_API_TOKEN_WRITE`）を使います。別の token は要りません。

リポジトリは公開されているため、文面は push した時点で読めます。運営者の氏名、住所、メールアドレスを書かないでください。
アプリが集める情報、外部サービス、退会で消える情報を変えたときは、プライバシーポリシーも同じ PR で直します。

## 問い合わせフォーム

アイマノ運営専用の Google アカウントで作ります。返信はそのアカウントのアドレスから送られるため、個人のアカウントは使いません。

1. [Apps Script](https://script.google.com/create) を開き、[contact-form.gs](../../scripts/site/contact-form.gs) の中身を貼り付けて `createContactForm` を実行します。
2. 実行ログの「回答用 URL」を `apps/site/public/support/index.html` のボタンに入れます。
3. 「編集用 URL」を開き、「回答」のメニューで新しい回答のメール通知をオンにします。
4. ログインしていないブラウザで回答用 URL を開き、送信できることと通知が届くことを確かめます。

## 運用

- 1週間以内を目安に返信します。
- 対応が終わってから1年たった回答は、手作業で削除します。
- 運営者の氏名と住所を求められたら、遅滞なく返信で伝えます。
