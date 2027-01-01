# TestFlight で知り合いに配る

外部テストの審査に出す内容、公開リンクの発行、テスターへの案内と質問をまとめます。
ビルドの配布は [iOS CI/CD と TestFlight](ios-ci-cd.md)、通報への対応は [通報の確認と利用停止](safety-reports.md) を参照します。

## 順番

1. 配りたい修正を `main` に入れ、`iOS TestFlight` を実行して内部テストで通し確認する（[#39](https://github.com/beyond-labo/free-time-matching/issues/39)）。
2. 下の「テスト情報」を入れ、外部テスト用のグループにビルドを追加して審査に出す（[#40](https://github.com/beyond-labo/free-time-matching/issues/40)）。
3. 承認後に公開リンクを作り、招待ページに入れる（[#41](https://github.com/beyond-labo/free-time-matching/issues/41)）。
4. テスターに案内を送る（[#42](https://github.com/beyond-labo/free-time-matching/issues/42)）。

## 審査に要るもの

| 区分 | もの |
| --- | --- |
| 必須 | アプリの説明、審査の連絡先、ログインの情報と審査メモ、`What to Test`、外部テスト用のグループとビルド |
| あるとよい | 操作の動画、相手役の招待リンク、FB のメールアドレス、プライバシーポリシーの URL |
| 今回は不要 | スクリーンショット、サムネイル、App プレビュー動画、年齢区分などの App Store の掲載情報（App Store で公開するときに用意する） |

ログインの情報は [Apple が求めるテスト情報](https://developer.apple.com/help/glossary/testflight-test-information/)の1つですが、共有できるアカウントがないため、審査メモで試し方を説明します。
招待リンクと動画は Apple の必須項目ではありません。ないと主な機能を試せず、差し戻されるおそれがあるため用意します。

## テスト情報

[App Store Connect](https://appstoreconnect.apple.com/) の対象アプリで `TestFlight` を開き、`Test Information` に入れます。

| 項目 | 入れる内容 |
| --- | --- |
| Beta App Description | 下の「アプリの説明」 |
| Feedback Email | 運営専用のメールアドレス（テスターに見える） |
| Privacy Policy URL | `https://aimano.beyond-labo.com/privacy/` |
| Contact Information | 審査の連絡を受ける人の名前、電話番号、メールアドレス（Apple だけが見る） |
| Sign-in required | チェックを外す（入れられるユーザー名とパスワードがない。試し方は審査メモに書く） |
| Review Notes | 下の「審査メモ」 |

### アプリの説明

```text
アイマノは、友達と予定を合わせるアプリです。空いている時間を登録すると、友達とお互いの空き時間を見られます。重なる時間は「合いそう」としてホームに出て、そのまま誘えます。

これはテスト版です。使っていて止まったところ、分かりにくかったところを教えてください。
```

### 審査担当者に見せる方法

サインインは Apple だけで、共有できるアカウントはありません。審査担当者は自分の Apple Account で新規登録します。
主な機能は友達がいないと試せないため、相手役のアカウントを用意し、申請を承認します。

1. 相手役のアカウント（内部テスターの実機）で、これから2週間の昼と夜に暇を多めに登録する。
2. 提出の直前に、相手役の招待リンクを発行する。期限は7日なので、審査が長引いたら発行し直してメモを更新する。
3. 招待リンクから、申請、承認、暇の登録、「合いそう」からのお誘い、参加OK、通報、ブロック、アカウント削除の確認画面までを、配るビルドと同じソースの Simulator とテストユーザーで録画し、限定公開の URL をメモに入れる。
4. 審査中は、相手役の端末で友達申請を1日に1回以上確かめて承認する。自動では承認されない。

### 審査メモ

`<...>` を置き換えます。このリポジトリは公開なので、招待リンクと動画の URL は書き込まず、App Store Connect にだけ入れます。

```text
Aimano helps friends find time to meet. When two approved friends have overlapping free time, the app suggests inviting each other. The app is in Japanese only.

SIGN IN
Sign in with Apple is the only method, so we cannot provide a shared demo account. Please create an account with your own Apple Account. No email or name is requested.

HOW TO TEST WITH A FRIEND
1. Install the app, sign in, and choose a display name.
2. Open this invite link on the device: <INVITE_LINK>
   (or enter this code in the Friends tab: <INVITE_CODE>)
3. Send the friend request. Our team approves requests manually, so it may take up to a day.
4. Register your free time. When it overlaps with our account, a suggestion appears on Home. Tap it to send an invitation.

Because approval is manual, this video shows the main flow, including report and block: <VIDEO_URL>
It was recorded in the iOS Simulator with two test accounts, using the same source code as this build. It starts after sign-in and stops at the final confirmation of account deletion.

SAFETY
- Only approved friends can interact. There is no public search or chat. The only photo is an optional profile icon, seen by friends and people in a friend request. We can remove an icon after a report.
- Report and block: at the bottom of a friend's profile, below the free time list, or on a received invitation.
- Account deletion: Settings.
- Terms, privacy policy, community rules and contact form: sign-in screen and Settings.
- Display names and invitation text are checked against a list of prohibited words when saved.
- Reports go to our team. We review them and, when needed, correct the display name, remove the icon, or suspend the account.
- By signing in, users agree to the Terms, which prohibit harassment, threats, discrimination and impersonation.
```

## 審査に出す

[Apple の手順](https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers/)に沿います。Account Holder、Admin、App Manager のいずれかの権限が必要で、先に内部テストのグループを作っておきます。

1. `TestFlight` の `External Testing` の横の `+` から、グループ（例: `知り合い`）を作る。
2. グループの `Add Builds` でビルドを選ぶ。
3. `What to Test` に下の文を入れ、`Submit Review` を選ぶ。

```text
友達と2人以上で使ってください。
1. 友達を招待して、承認する
2. 空いている時間を登録する
3. ホームの「合いそう」から誘う、または誘われたら返事をする
4. 通知をオンにして、お誘いの通知が届くか見る
```

## 公開リンクを作る

1. 承認後、グループのテスターのタブで `Create Public Link` を選ぶ。
2. `Open to Anyone` を選び、`Set Limit` で人数の上限（最初は20人が目安）を入れる。
3. リンクを `apps/backend/host/invite.ts` の `iosInstallURLs` に入れる。TestFlight 版は staging につながるため、キーは `invite-staging.beyond-labo.com` です。

```ts
"invite-staging.beyond-labo.com": "https://testflight.apple.com/join/<code>",
```

`main` へのマージで staging に配備され、iPhone で招待リンクを開いた人に入手方法が出ます。
App Store で公開したら、`invite.beyond-labo.com` をキーにして App Store の URL を入れます。

## テスターへの案内

1人では試せないため、友達同士の2〜3組に声をかけます。`<...>` を置き換えて送ります。

```text
友達と予定を合わせるアプリ「アイマノ」を作っています。友達と2人以上で、2週間ほど試してもらえませんか。

1. iPhone でこのリンクを開いて入れる（先に Apple の「TestFlight」が入ります）
<公開リンク>
2. 一緒に試す友達にも同じリンクを送り、アプリの招待リンクで友達になる
3. 2人とも空いている時間を登録する。重なるとホームに「合いそう」と出るので、そこから誘ってみる

登録した時間は、承認した友達に見えます（これから14日分）。見せたくないときは、設定の「友達に暇を見せる」をオフにできます。
不具合を見つけたら、スクリーンショットを撮って TestFlight から送れます。
2週間後に5問のアンケートをお願いします。
<アンケートのリンク>

18歳以上の方が対象です。テスト版なので、データが消えることがあります。
```

## アンケート

知りたいのは、「合いそう」が誘うきっかけになるかと、暇の日時が友達に見えることをどう感じるかです。[聞くことの詳細](invitation-hints.md)から5問に絞りました。

1. 「合いそう」を見て友達を誘いましたか。（誘った / 見たが誘わなかった / 出なかった・気づかなかった）
2. 誘わなかった、または誘いにくかった理由があれば教えてください。（自由記述）
3. 自分の空いている時間が、友達に見えることをどう感じましたか。（安心 / 気にならない / 少し抵抗がある / 抵抗がある）
4. 使っていて止まったところ、分からなかったところはどこですか。（自由記述）
5. これからも友達と使いたいですか。（使いたい / どちらともいえない / 使わない。理由も）

フォームは、問い合わせフォームと同じ運営専用の Google アカウントで作ります。[Apps Script](https://script.google.com/create) に [feedback-form.gs](../../scripts/site/feedback-form.gs) の中身を貼り付け、`createFeedbackForm` を実行すると、回答用 URL がログに出ます。
名前と連絡先は聞きません。

誘いの件数と参加OK率は、[お誘いのヒントの評価](invitation-hints.md)の SQL で見ます。
届いた FB は個人が分からない形で issue にし、公開前に直すものを [#43](https://github.com/beyond-labo/free-time-matching/issues/43) で決めます。

変更記録: 2026-12-29、新設。2027-01-01、審査に要るものを整理し、審査メモから対応の期限を外した。
