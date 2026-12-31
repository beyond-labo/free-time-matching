# STG のテストユーザー

DEBUG ビルドのサインイン画面から STG のテストユーザーにサインインし、2台の Simulator で利用者間の流れを確かめる手順です。
製品契約は [テストユーザーの要件](../../.kiro/specs/ios-staging-test-accounts/requirements.md)、構成は [設計](../../.kiro/specs/ios-staging-test-accounts/design.md) を参照します。

テストユーザーは STG だけに置きます。production にはメール・パスワード認証もテストユーザーも置きません。
Apple 認証そのものと Push 通知は、実機と TestFlight で確かめます。

## STG の設定を確かめる

テストユーザーは Supabase のメール・パスワード認証を使います。新規登録の許可は Apple の新規登録と共通の設定なので、STG でも有効のままにします。
メールで新規登録されても、確認メールを確かめるまでサインインできない状態で止めます。

1. STG の Project を開き、`Authentication`、`CONFIGURATION`、`Sign In / Providers` を開きます。
2. `User Signups` の `Allow new users to sign up` が ON であることを確かめます（Apple の新規登録に要る）。
3. `Auth Providers` の `Email` を開き、`Enable email provider` が ON、`Confirm email` が ON であることを確かめます。
4. `Apple` が有効のままであることを確かめます。

ターミナルからは、設定値を読み取りだけで確かめられます。`apps/ios/Config/Local.xcconfig` の STG の値を使います。

```sh
curl -s "https://<staging-project-ref>.supabase.co/auth/v1/settings" -H "apikey: <publishable key>"
```

`external.email` と `external.apple` が `true`、`disable_signup` が `false`、`mailer_autoconfirm` が `false` なら想定どおりです。
`mailer_autoconfirm` が `true` だと、誰でもメールで登録してすぐサインインできるため、`Confirm email` を ON に戻します。

## テストユーザーを作る

1. STG の Project で `Authentication`、`Users` を開きます。
2. `Add user`、`Create new user` を選びます。
3. メールアドレスとパスワードを入力し、`Auto Confirm User` を ON にして作成します。
4. 2人目以降も同じパスワードで作ります。アプリは全員に共通のパスワードを1つだけ受け取ります。

- メールアドレスは受信できなくてよいので、`qa-a@example.test` のように実在の人に届かないものを使います。
- パスワードは production や他のサービスで使わないものにします。xcconfig が特別に扱う `//` と `$` は含めません。
- `Auto Confirm User` を OFF で作ると確認待ちになり、アプリからサインインできません。

## 資格情報を置く

`apps/ios/Config/Local.xcconfig`（Git 管理外）に次を足します。値のない例は `Local.xcconfig.example` にあります。

```text
HIMATCH_TEST_ACCOUNT_EMAILS = qa-a@example.test qa-b@example.test
HIMATCH_TEST_ACCOUNT_PASSWORD = <テストユーザーのパスワード>
```

メールアドレスは空白で区切ります。並び順に「テストユーザー A」「テストユーザー B」…の入口が出ます。
どちらかが空なら入口は出ません。Release ビルドは `Local.xcconfig` を読まず、入口と処理もコンパイルされません。
資格情報は Debug ビルドの中に入るので、そのビルドを他人に渡しません。
xcodebuild は環境変数もビルド設定として読むため、`HIMATCH_TEST_ACCOUNT_*` をシェルで export しません。Release でも Info.plist に値が入るおそれがあります（入口と処理は Release に含まれません）。

## 2台で確かめる

1. `Himatch` scheme を Debug でビルドし、2台の Simulator にインストールします。
2. 1台目で「テストユーザー A」、2台目で「テストユーザー B」を選び、それぞれ初回のプロフィールを登録します。表示名は区別できるものにします。
3. 次の順に確かめます。

| 順 | 操作 | 確かめること |
| --- | --- | --- |
| 1 | A が招待コードを共有し、B が友達申請、A が承認 | 双方の友達一覧に相手が出る |
| 2 | A と B が重なる時間に暇を登録 | 何も選ばなくても、友達タブと友達のプロフィールに相手の暇の日時が出る。A が設定の「友達に暇を見せる」をオフにすると、B から A の暇とヒントが消え、A からは B の暇が見えたままになる。オンに戻すと再び出る |
| 3 | ホームを開く | 誘うカードに相手が「合いそう」として出る |
| 4 | A がヒントからお誘いを作って B を招待 | B のお知らせにお誘いが届く |
| 5 | B が参加OK | A のお誘いに B の参加OKが出る |
| 6 | B が A のプロフィールから通報 | 受付が完了する |
| 7 | B が A をブロック | 双方の友達・暇・ヒント・お誘いから相手が外れる |
| 8 | B がログアウトして別のテストユーザーを選ぶ | サインイン画面へ戻り、別のアカウントで入れる |

相手の操作（申請、承認、参加OK、ブロック）は、アプリに戻ったときとホームを開いたときに反映されます。友達関係は友達タブを開いたときにも反映されます。アプリを開いたままの画面には自動では出ないため、ホーム・予定・友達タブかお誘いの詳細を引き下げて更新します。Simulator にはプッシュが届きません。
通報の入口は友達のプロフィールと届いたお誘いにあり、ブロックすると友達でなくなって入口が消えるため、通報を先に確かめます。
ブロックは解除するまで残ります。繰り返し確かめるときは、設定の「ブロックした人」から解除するか、別のテストユーザーを使います。
結果は対象の仕様の research.md に記録し、確かめていない項目を成功と書きません。

## 制約

- テストユーザーはアプリ内でアカウント削除できません。削除は Apple の再認証が要るためです。消すときは STG の `Authentication`、`Users` から削除します。
- Push 通知は Simulator に届きません。通知はお知らせの一覧で確かめ、配信は実機で確かめます。
- Apple 認証の流れ（nonce、identity token、初回登録）は実機で確かめます。

## 資格情報が漏れた疑いがあるとき

1. STG の `Authentication`、`Users` で該当するテストユーザーを開き、パスワードを変えるか、ユーザーを削除します。
2. 新しいパスワードを各開発者の `Local.xcconfig` に入れ直し、Debug ビルドを作り直します。
3. 古いパスワードで作った Debug ビルドを、Simulator と手元から削除します。

## 確認されないままのユーザーを消す

メール・パスワード認証が有効なので、外部の人がメールで新規登録を試すと、確認されないままのユーザーが残ることがあります。サインインはできませんが、月に一度などの頻度で消します。

1. STG の `SQL Editor` で次を実行し、確認されていないメールのユーザーを一覧します。

```sql
select id, email, created_at
from auth.users
where email is not null
  and email_confirmed_at is null
order by created_at;
```

2. テストユーザーでないことを確かめてから、`Authentication`、`Users` で該当ユーザーを削除します。`auth.users` を SQL で直接削除しません。

## production

production では `Enable email provider` を OFF にします（[Supabase Auth・Database CI/CD](supabase-auth.md) の 3.4）。
production の現状は、この手順を書いた時点（2026-12-12）では確かめていません。production の Project で `Sign In / Providers` の `Email` を開き、OFF であることを確かめてください。

変更記録: 2026-12-12、新設。
