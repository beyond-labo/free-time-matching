# 公開ページと問い合わせ

利用規約、プライバシーポリシー、コミュニティルール、問い合わせのページは `site/` にあり、GitHub Pages で公開します。
アプリはサインイン画面と設定から、`PublicPage.swift` の URL を開きます。

| ページ | URL |
| --- | --- |
| 利用規約 | `https://beyond-labo.github.io/free-time-matching/terms/` |
| プライバシーポリシー | `https://beyond-labo.github.io/free-time-matching/privacy/` |
| コミュニティルール | `https://beyond-labo.github.io/free-time-matching/rules/` |
| 問い合わせ | `https://beyond-labo.github.io/free-time-matching/support/` |

App Store Connect のプライバシーポリシー URL とサポート URL にも、この URL を使います。

## 最初の公開

1. 下の「問い合わせフォーム」に沿ってフォームを作り、回答用の URL を `site/support/index.html` に入れます。
2. リポジトリの `Settings` > `Pages` を開き、`Build and deployment` の `Source` を `GitHub Actions` にします。
3. `site/` の変更を `main` へマージします。`Site CD` が公開します。

リポジトリは公開されているため、`site/` の文面は push した時点で読めます。運営者の氏名、住所、メールアドレスを書かないでください。

## 文面を変えるとき

`site/` の HTML を直し、`node scripts/verify-site.mjs` を実行します。
アプリが集める情報、外部サービス、退会で消える情報を変えたときは、プライバシーポリシーも同じ PR で直します。

## 問い合わせフォーム

アイマノ運営専用の Google アカウントで作ります。返信はそのアカウントのアドレスから送られるため、個人のアカウントは使いません。

1. [Apps Script](https://script.google.com/create) を開き、[contact-form.gs](../../scripts/site/contact-form.gs) の中身を貼り付けて `createContactForm` を実行します。
2. 実行ログの「回答用 URL」を `site/support/index.html` のボタンに入れます。
3. 「編集用 URL」を開き、「回答」のメニューで新しい回答のメール通知をオンにします。
4. ログインしていないブラウザで回答用 URL を開き、送信できることと通知が届くことを確かめます。

## 運用

- 1週間以内を目安に返信します。
- 対応が終わってから1年たった回答は、手作業で削除します。
- 運営者の氏名と住所を求められたら、遅滞なく返信で伝えます。
