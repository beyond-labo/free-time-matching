# 通報の確認と利用停止

アプリからの通報は `private.safety_reports` に保存されます。管理画面と自動通知はなく、Supabase の画面で確認して対応します。
通報の契約は [backend-safety の要件](../../.kiro/specs/backend-safety/requirements.md)、利用者への約束は [公開ページ](public-pages.md)のコミュニティルールを参照します。

外部テスターへ配っている間は、**2〜3日に1回**を目安に確認し、対応が要る通報には気づいた時点で早めに対応します。身の危険や犯罪のおそれがあるものは最優先で扱います。
問い合わせフォームに届いた「迷惑行為や安全のこと」も同じように扱います。
この目安は運営の内部のもので、審査メモ、規約、アプリでは期限を約束しません。

Apple の [App Review Guidelines 1.2](https://developer.apple.com/app-store/review/guidelines/#user-generated-content) が求めるのは通報への「timely responses」で、時間の指定はありません。
ただし、不採用の通知では、24時間以内に内容を消し、投稿した人を退会させるよう求められた例があります（[例1](https://developer.apple.com/forums/thread/807358)、[例2](https://developer.apple.com/forums/thread/688227)）。同じ指摘を受けたら、確認の頻度を上げられるかを決めてから答えます。

## 1. 通報を確認する

対象環境の Supabase Project で `SQL Editor` を開いて実行します。直近7日の通報が新しい順に出ます。

```sql
select r.id as report_id,
       r.created_at at time zone 'Asia/Tokyo' as reported_at,
       r.reason,
       r.target_user_id,
       target.nickname as target_nickname,
       (select count(*) from private.safety_reports o where o.target_user_id = r.target_user_id) as target_total_reports,
       (select count(distinct o.reporter_id) from private.safety_reports o where o.target_user_id = r.target_user_id) as target_reporters,
       r.reporter_id,
       h.start_at at time zone 'Asia/Tokyo' as hosting_start,
       h.mode as hosting_mode,
       h.category as hosting_category,
       h.activity as hosting_activity
from private.safety_reports r
left join public.user_profiles target on target.user_id = r.target_user_id
left join public.hostings h on h.id = r.hosting_id
where r.created_at >= now() - interval '7 days'
order by r.created_at desc;
```

`reason` は `spam`（迷惑行為）、`harassment`（嫌がらせ）、`other`（その他）です。
`hosting_activity` は主催者が自由に書いた内容です。表示名と同じく、明らかに不適切な語だけを保存時に拒否します。
`target_user_id` が空の通報は、相手がすでに退会しています。
対応の状態は DB に残らないため、`report_id`、判断、日付を運営だけが読めるメモに残します。表示名や通報者を issue やチャットに書きません。

## 2. 対応を決める

| 状況 | 対応 |
| --- | --- |
| 表示名だけが不適切で、ほかの迷惑行為がない | 表示名を直す（手順3） |
| アイコンの画像だけが不適切で、ほかの迷惑行為がない | 画像を外す（手順3の後半） |
| 嫌がらせが明らか、複数の人から通報がある、表示名を直した後も繰り返す | 利用を止める（手順4） |
| 1人からの通報だけで、内容が分からない | 記録して様子を見る。同じ相手への次の通報で見直す |
| 身の危険や犯罪のおそれがある | 利用を止め、記録を消さずに残す |

通報した人には、アプリから結果を知らせません。通報した人は自分でその相手をブロックできます。

## 3. 表示名を直す

保存時の検査は、明らかに不適切な語と運営を装う名前だけを[小さな一覧](../../apps/backend/src/nickname.rs)で拒否します。一覧にない名前と、検査を入れる前に登録された名前は、この手順で直します。
本人は設定からいつでも表示名を変えられるため、直した後に同じ名前へ戻されることがあります。

「のんびりカワウソ42」のような、アプリが最初に入れる仮名と同じ形の名前に置き換えます。`<target_user_id>` と `<今の表示名>`、`<新しい表示名>` を置き換えて `SQL Editor` で実行します。

```sql
update public.user_profiles
set nickname = '<新しい表示名>'
where user_id = '<target_user_id>' and nickname = '<今の表示名>'
returning user_id, nickname;
```

1行返れば完了です。0行なら、ID か今の表示名が違います。
友達の画面には、次に読み込んだときから新しい名前が出ます。本人には通知されません。
同じ語がまた使われそうなら、`apps/backend/src/nickname.rs` の一覧とテストに加えます。

### アイコンの画像を確かめて外す

画像の内容は自動では検査していません。通報された人が画像を使っているかを確かめます。

```sql
select p.user_id, p.nickname, i.created_at at time zone 'Asia/Tokyo' as uploaded_at,
       'data:image/jpeg;base64,' || translate(encode(i.jpeg, 'base64'), E'\n', '') as image
from public.user_profiles p
join private.profile_images i on i.user_id = p.user_id
where p.user_id = '<target_user_id>';
```

0行なら、画像は使っていません。`image` の値を自分のブラウザーのアドレス欄に貼ると画像が見えます。値を外部のサイトやチャットに貼らないでください。

不適切なら、テンプレートのアイコンに戻します。画像は同時に消え、元に戻せません。

```sql
update public.user_profiles
set preset_icon_key = 'sun.max.fill'
where user_id = '<target_user_id>' and preset_icon_key like 'image:%'
returning user_id, preset_icon_key;
```

友達の画面からは、次に読み込んだときに消えます。繰り返す場合は手順4で利用を止めます。

## 4. 利用を止める

表示名と `target_user_id` が通報と一致することを確かめてから、`SQL Editor` で実行します。`<target_user_id>` を置き換えます。

```sql
begin;
update auth.users set banned_until = now() + interval '100 years' where id = '<target_user_id>';
delete from auth.sessions where user_id = '<target_user_id>';
commit;
```

- `banned_until` は新しいサインインを止めます。すでにあるセッションは[それだけでは取り消されない](https://supabase.com/docs/guides/auth/managing-user-data)ため、セッションも消します。
- 発行済みのアクセストークンは期限まで有効です。最長でおよそ1時間（Project の JWT expiry）は操作が続くことがあります。
- 止めても、友達関係と過去のお誘いは残ります。`auth.users` の行は消しません。

止まったことを確かめます。`banned_until` が先の日付で、`sessions` が 0 なら完了です。

```sql
select u.id, u.banned_until, (select count(*) from auth.sessions s where s.user_id = u.id) as sessions
from auth.users u
where u.id = '<target_user_id>';
```

## 5. 利用停止を解除する

```sql
update auth.users set banned_until = null where id = '<target_user_id>';
```

本人は、もう一度サインインすると使えます。

## staging で確かめる

外部テスターへ配る前に一度通します。Supabase の本物の Auth での動きはまだ確かめていません。

1. 2台の Simulator で[テストユーザー](staging-test-accounts.md) A と B を友達にし、B から A を通報する。
2. 手順1で通報が出ることを確かめる。
3. 手順3で A の表示名を直し、B の画面に新しい名前が出ることを確かめる。
4. 手順4で A を止める。A がサインアウトした後にサインインできないこと、サインアウトしなくても1時間ほどで使えなくなることを確かめる。
5. 手順5で A を戻し、サインインできることを確かめる。

変更記録: 2026-12-29、新設（[#38](https://github.com/beyond-labo/free-time-matching/issues/38)）。2026-12-30、表示名を直す手順を追加（[#46](https://github.com/beyond-labo/free-time-matching/issues/46)）。2026-12-31、アイコンの画像を外す手順を追加。2027-01-01、確認の目安をゆるめ、外へは期限を約束しないことにした。
