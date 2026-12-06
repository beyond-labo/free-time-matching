# お誘いのヒントの評価と検証

お誘いのヒント（[要件](../../.kiro/specs/invitation-hints/requirements.md)、[設計](../../.kiro/specs/invitation-hints/design.md)）が誘いにつながったかを確かめる手順。集計の読み方と、小規模検証で聞くことを置く。

## 評価のビュー

`private.invitation_hint_metrics` を service role で読む。日付は Asia/Tokyo の日ごとで、暇の区間、相手、お誘いの内容は含まない（要件 8.2）。

| 列 | 意味 | 母数 |
| --- | --- | --- |
| `responses_with_hints` | ヒントを1件以上返した取得の回数 | — |
| `hints_returned` | 返したヒントの件数の合計 | `responses_with_hints` |
| `hint_hostings` / `manual_hostings` | ヒントから作ったお誘い / 通常のお誘いの数 | — |
| `hint_invitations` / `manual_invitations` | それぞれの招待（招待先の人数） | — |
| `hint_invitations_accepted` / `manual_invitations_accepted` | それぞれの招待のうち参加OKの数 | 同じ行の招待数 |

読み方:

- ヒントからの誘いの多さは `hint_hostings / responses_with_hints` で見る。ホームを開くたびに取得するため、表示1回あたりではなく取得1回あたりの値になる。
- 参加OKの率は、ヒント由来と通常のそれぞれで `accepted / invitations` を比べる。母数が小さい日は週や期間で合計してから割る。
- お誘いの日付は作成日で数える。参加OKがあとから増えると、過去の日の値も変わる。
- `origin` はお誘いの作成時に決まる（[backend-hosting](../../.kiro/specs/backend-hosting/requirements.md) 要件8）。作成画面の時間がヒントの候補のまま送られたときだけヒント由来になり、時間を変えると通常のお誘いになる（友達を足しても変わらない）。

```sql
select sum(hint_hostings)::numeric / nullif(sum(responses_with_hints), 0) as hint_hostings_per_response,
       sum(hint_invitations_accepted)::numeric / nullif(sum(hint_invitations), 0) as hint_accept_rate,
       sum(manual_invitations_accepted)::numeric / nullif(sum(manual_invitations), 0) as manual_accept_rate
from private.invitation_hint_metrics
where day between date '2026-12-08' and date '2026-12-21';
```

## 小規模検証で聞くこと

暇が「重なる時間として友達に伝わる」ことへの受け止めを確かめる（要件 8.3）。数人の友達グループに2週間ほど使ってもらい、終わりに次を聞く。

1. 暇を登録するとき、友達に何が伝わると思っていましたか。（説明を読まずに答えてもらい、理解のずれを見る）
2. 自分の暇が友達のホームに「空いていそう」と出ることを、どう感じましたか。（安心・気にならない・抵抗がある）
3. 抵抗がある場合、暇の登録を減らしたり、時間を変えて登録したりしましたか。
4. 「合いそう」に出た友達を誘ったことはありますか。誘わなかったなら、その理由は何ですか。
5. 「空いていそう」を、相手の参加OKだと受け取ったことはありますか。
6. i ボタンの説明は見つけられましたか。読んで分かりましたか。

回答は個人が分からない形で記録し、暇の区間や友達の名前を書き残さない。2・3で抵抗が多い場合は、意味づけの見直しを要件の変更として扱う。

## 確認の状況

- ローカル: 全 migration を順に当てた pgTAP、Worker のテスト、iOS のテスト、Simulator のデモ（ヒント → 作成 → 参加OK）を行った。結果は [research](../../.kiro/specs/invitation-hints/research.md) に記録する。
- STG・実機: 配備の許可を得てから行う。未実施の間は成功として記録しない。

変更記録: 2026-12-06、新設。
