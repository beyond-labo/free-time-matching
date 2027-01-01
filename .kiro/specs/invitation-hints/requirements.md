---
type: Requirements
title: "お誘いのヒントの要件"
description: "重なる時間の計算と表示、友達の暇の表示、ヒントからのお誘い、暇の意味づけの変更、自動提案の削除"
status: draft
sources:
  - id: user-invite-hints
    resource: conversation://2026-12-06/invite-hints
    title: 自動提案を手動のお誘いの入口へ置き換える決定
  - id: prototype-invite-hints
    resource: ../../../docs/prototypes/invite-suggestions.html
    title: お誘いのヒントのプロトタイプ
  - id: brief
    resource: ./brief.md
    title: お誘いのヒント Brief
  - id: user-friend-free-time
    resource: conversation://2026-12-31/friend-free-time
    title: 友達であれば暇が分かるようにする依頼
  - id: user-promised-time
    resource: conversation://2027-01-01/promised-time
    title: 参加OKした時間を暇から外す承認
kiro:
  depends_on:
    - .kiro/specs/invitation-hints/brief.md
    - .kiro/steering/product.md
    - .kiro/specs/notification/requirements.md
    - .kiro/specs/backend-safety/requirements.md
    - .kiro/specs/backend-availability/requirements.md
    - .kiro/specs/backend-hosting/requirements.md
    - .kiro/specs/ios-first-match-flow/requirements.md
---

# Requirements Document

## Introduction

ホストの暇と友達の暇が重なる時間を、ホームの誘うカードに「合いそう」として示し、手動のお誘いを後押しする。ヒントから送ったものは普通のお誘いであり、受け取る側には区別がない。[^user-invite-hints]
これに合わせて、暇を「予定を入れたい時間であり、友達に日時を見せる時間」と意味づけ直し（2026-12-31 改訂、Requirement 10）、ホストなしの自動提案はテーブルごと削除する。[^prototype-invite-hints]

## Boundary Context

- **In scope**: ヒントの対象と計算、ヒントの取得、誘うカードでの表示と選択、ヒントからのお誘い作成、友達の暇の取得と表示、暇の意味づけの説明と移行時点の暇の扱い、評価用の記録、自動提案の削除と旧クライアントへの応答、DEBUG デモ。
- **Out of scope**: ヒントのお知らせ・プッシュでの配信、友達ごとの同意と友達ごとの表示の切り替え、3人以上の重なり、活動の推薦、予定の最終確定、通知とブロック・通報の仕組み。
- **Adjacent expectations**: お誘いの作成・返事・取消は backend-hosting と ios-first-match-flow の既存の操作を使う。暇の正本は backend-availability、承認済みの関係は backend-friendship、ブロックの判定は backend-safety、通知は notification を使う。自動提案の削除は notification と backend-safety の移行を終えてから行う。

## Requirements

### Requirement 1: ヒントの対象

**Objective:** As a ホスト, I want 誘えそうな友達だけをヒントで見たい, so that 断られにくい相手と時間から誘い始められる

#### Acceptance Criteria

1. The Backend shall 本人と承認済みの友達関係にある友達だけをヒントの対象にし、友達ごとの同意を求めない
2. If 本人と友達のどちらかが退会手続き中である、または2人の間にブロックがある, the Backend shall その友達をヒントの対象にしない
3. While 友達が Requirement 10.4 の設定をオフにしている, the Backend shall その友達のヒントを返さない。説明やお知らせを読んだかどうかは条件にしない
4. The Backend shall 友達関係が解除されたとき、次の取得からその友達のヒントを返さない

### Requirement 2: ヒントの計算

**Objective:** As a ホスト, I want 自分も相手も空いている時間を1つ示してほしい, so that 日時を考えずに誘える

#### Acceptance Criteria

1. The Backend shall 現在から14日以内で、本人の暇と友達の暇が重なる連続した区間を求める
2. If 区間の開始が現在より前である, the Backend shall 開始を現在の次の15分境界へ繰り下げる
3. The Backend shall 長さが1時間以上の区間だけを候補にし、24時間を超える区間は開始から24時間で切る
4. The Backend shall 友達1人につき、開始が最も早い候補を1件だけヒントにする
5. If 2人の間に、候補と重なる募集中のお誘い（どちらが主催でも）がある, the Backend shall その候補を除き、次に早い候補を使う
6. The Backend shall ヒントの計算で本人と友達の暇、お誘い、友達関係を変更しない

### Requirement 3: ヒントの取得とプライバシー

**Objective:** As a 利用者, I want 自分の暇が必要以上に伝わらないでほしい, so that 安心して暇を登録できる

#### Acceptance Criteria

1. When 認証済みの利用者がヒントを要求した, the Backend shall 本人宛てのヒントとして、友達の識別子・表示名・アイコンと、区間の開始・終了だけを返す
2. The Backend shall ヒントの応答に、友達の暇の一覧、重ならない区間、暇のカテゴリと公開設定、友達がほかの人と重なる時間を含めない。友達の暇の一覧は Requirement 10 の取得だけが返す
3. While 友達が Requirement 10.4 の設定をオフにしている, the Backend shall ヒントと友達の暇の取得のどちらでも、その友達の時間を返さない
4. The Backend shall ヒントの応答を `Cache-Control: private, no-store` で返し、通常ログに暇の区間と友達の識別子を記録しない
5. The Backend shall ヒントを友達へ通知せず、ヒントが表示されたことを友達へ返さない

### Requirement 4: 誘うカードでの表示

**Objective:** As a ホスト, I want ホームを開いたら合いそうな友達と時間がすぐ分かる, so that 1回の操作で誘い始められる

#### Acceptance Criteria

1. While ヒントが1件以上ある, the iOS app shall 誘うカードの「だれと遊ぶ？」の上に「合いそう」の区分を置き、ヒントを開始の早い順に最大3件、友達のアイコンと表示名、日時、「空いていそう」の文字とともに表示する
2. When 利用者がヒントを押した, the iOS app shall その友達だけを選択し、そのヒントの時間を「いつ？」の選択済みにする。友達の選択と時間はその場で変更できる
3. While 選んだ友達にヒントがある, the iOS app shall 「いつ？」の時間候補の先頭に、その友達のヒントの時間を「○○さんも空いていそう」の文字とともに最大2件表示し、既存の時間候補を残す。ただし、ヒントと同じ区間の「あなたの暇」の候補は重ねて表示しない
4. While ヒントがない, the iOS app shall 「合いそう」の区分を表示せず、誘うカードと時間候補を従来どおり表示する。区分の代わりに出す暇の登録の案内は [ios-first-match-flow](../ios-first-match-flow/requirements.md) Requirement 4.10・4.11 に従う
5. The iOS app shall ヒントをお知らせとプッシュ通知に出さず、お知らせの件数に数えない。誘うカードの外では、最初の友達とつながった直後に1度だけ出すシート（[ios-first-match-flow](../ios-first-match-flow/requirements.md) Requirement 16）にだけ出す
6. The iOS app shall 「合いそう」の区分に i ボタンを置き、「空いていそう」が暇の重なりから出したヒントであり相手の参加OKではないことを、i ボタンから開く説明で示す。区分と作成画面に説明文を常時表示しない
7. The iOS app shall ヒントの行に44×44pt以上のタップ領域を提供し、VoiceOver で友達の名前、日時、「空いていそう」を1つの文として読み上げる
8. When ホームを表示した、引き下げ更新をした、フォアグラウンドに戻った、暇・お誘い・友達を変更した, the iOS app shall ヒントを取り直す
9. If ヒントの取得に失敗した, the iOS app shall 「合いそう」の区分を表示せず、誘うカードの他の操作を妨げない

### Requirement 5: ヒントからのお誘い

**Objective:** As a ホスト, I want ヒントからいつものお誘いを送りたい, so that 新しい操作を覚えずに済む

#### Acceptance Criteria

1. When ヒントから選んだ友達と時間で誘う操作をした, the iOS app shall 既存のお誘い作成画面を、友達と時間を選択済みにして開き、再入力させない
2. When ヒントから作ったお誘いを送った, the Backend shall 既存のお誘いの作成と同じ規則で作成し、招待された友達には手動のお誘いと同じ内容と通知だけを返す
3. The Backend shall お誘いがヒントから作られたかを主催者のお誘いに記録し、招待された人と第三者へ返さない
4. When お誘いを送った, the iOS app shall そのお誘いと重なるヒントを次の取得で表示しない

### Requirement 6: 暇の意味づけと移行

**Objective:** As a 利用者, I want 暇がどう伝わるかを理解してから登録したい, so that 意図せず予定を知られたと感じない

#### Acceptance Criteria

1. The iOS app shall 登録前の説明、暇の登録画面、予定タブのあなたの暇の区分に、登録した暇の日時が友達に見えることを示す短い一文と i ボタンを置き、i ボタンから Requirement 10.2 の内容を説明する
2. The iOS app shall 「あなたの暇（非公開）」「参加OKするまで非公開」など、暇が友達に一切伝わらないと読める表示を使わない
3. The iOS app shall 意味づけの変更を、Requirement 10.3 のお知らせで伝える
4. The Backend shall 以前の意味づけの確認の記録と API を、旧版のアプリのために残し、暇を見せる条件に使わない
5. The Backend shall ヒントの応答の `acknowledged` を常に true で返し、旧版のアプリに以前の確認を出させない
6. The Backend shall 暇の `visibility` の保存値に関係なく、Requirement 10.4 の設定がオンの利用者の暇をヒントに使う

### Requirement 7: 自動提案の削除

**Objective:** As a 利用者, I want お誘いの流れが1つだけであってほしい, so that 似た機能の違いに迷わない

#### Acceptance Criteria

1. The iOS app shall 自動提案の画面と状態（お知らせの提案カード、設定シートの自動提案の区分、提案してよい友達の選択画面、友達プロフィールの提案の表示、自動提案で決まった予定、DEBUG デモの自動提案）を削除する
2. When 移行を適用した, the Backend shall 自動提案の提案・回答・確定・許可・頻度・操作記録・評価のデータとテーブル、関数、定期実行、API を削除する
3. The Backend shall 自動提案の削除の前に、通知（notification Requirement 8）とブロック・通報（backend-safety Requirement 8）の移行が適用済みであることを前提とし、未適用なら削除を適用しない
4. When 自動提案が友達・暇・お誘いの操作に加えていた直列化と検査を外した, the Backend shall 友達関係・暇・お誘いの既存の操作の振る舞い、冪等性、ブロックの拒否を維持する
5. If 移行前の iOS アプリが自動提案の API を呼んだ, the Backend shall 未定義の経路と同じ 404 を返し、5xx にしない（専用の終了応答は置かない）
6. The Backend shall 削除した自動提案のデータを、バックアップの保持期間を除き復元できる形で残さない

### Requirement 8: 評価

**Objective:** As a 開発者, I want ヒントが誘いにつながったかを確かめたい, so that 後押しの仮説を検証できる

#### Acceptance Criteria

1. The project shall ヒントが表示された回数、ヒントから作られたお誘いの数、通常のお誘いの数、それぞれの参加OKの数を、母数を明示して区別して集計できるようにする
2. The project shall 集計に暇の区間、相手の名前、お誘いの内容を含めず、通常ログに個人の暇を記録しない
3. The project shall 暇の日時が友達に見えることへの受け止めを、小規模検証で確認する

### Requirement 9: DEBUG デモ

**Objective:** As a 開発者・評価者, I want 実際の友達がいなくてもヒントを体験したい, so that 動線を端末上で確認できる

#### Acceptance Criteria

1. Where DEBUG デモで承認済みの友達がいる状態から始めた, the iOS app shall デモの友達と暇が重なるヒントを表示し、ヒントからお誘いを送り、デモの友達が参加OKを返すまでを Prototype シナリオで完了できるようにする
2. The iOS app shall Release 構成にデモのヒントを含めない

### Requirement 10: 友達の暇の表示

**Objective:** As a 利用者, I want 友達の暇を見たい, so that 自分の暇を登録していない時間でも、相手が空いている時に誘える[^user-friend-free-time]

#### Acceptance Criteria

1. When 認証済みの利用者が友達の暇を要求した, the Backend shall 承認済みの友達ごとに、友達の識別子と、現在から14日以内の暇の開始・終了だけを開始の早い順に返す。接する・重なる暇は1つの区間にまとめ、カテゴリ、公開設定、暇の識別子を返さない
2. The iOS app shall i ボタンの説明で、登録した暇の日時が友達全員に見えること、お誘いを送った時間も暇に加わって見えること、友達でない人とブロックした相手には見えないこと、設定でオフにできること、種類は見えないこと、暇の登録が参加OKではないことを示す
3. While 利用者がお知らせを閉じた記録がない, the iOS app shall 起動ごとに1度、登録済みの暇も含めて日時が友達全員に見えることと、設定でオフにできることを知らせる。同意は求めず、閉じたことを Backend へ記録する。記録できなければ次の起動でもう一度知らせる
4. The Backend shall 登録済みの暇、既存の利用者と友達も含めて、最初から暇を友達に見せる。The iOS app shall 設定に「友達に暇を見せる」のスイッチを置き、オフにした人の暇を Backend が次の取得から友達へ返さないようにする。オフの間も本人は友達の暇を見られる。保存の失敗は知らせ、元の値に戻す
5. If 友達が設定をオフにしている、暇なし、退会手続き中、またはブロック関係にある, the Backend shall 理由を区別せず、その友達を応答に含めない
6. While 友達に今後の暇がある, the iOS app shall 友達タブのその友達の行に、最も早い暇の日時を表示する
7. The iOS app shall 友達のプロフィールに、その友達の終わっていない暇を早い順に表示し、ない場合は見える暇がないことだけを示す
8. When 友達のプロフィールで残り1時間以上の暇を押した, the iOS app shall その友達と時間（最大24時間）を選択済みにしてお誘い作成画面を開き、手動のお誘いとして送る
9. While 選んだ友達にヒントがなく暇がある, the iOS app shall 「いつ？」の候補に、その友達の最も早い暇を「○○さんの暇」としてヒントの後に置く。ヒントと合わせて最大2件とし、既存の候補を残す
10. When 友達関係が解除された、またはどちらかがブロックした, the Backend shall 次の取得からその友達の暇を返さない

### Requirement 11: 参加OKした時間

**Objective:** As a 利用者, I want 約束した時間を暇から外したい, so that 約束がある時間に空いていると思われない[^user-promised-time]

#### Acceptance Criteria

1. While 募集中のお誘いに参加OKがある, the Backend shall 参加OKした人の暇からはその人が選んだ時間を、主催者の暇からは参加OKしたすべての人の時間を除いて、友達の暇とヒントを返す。お誘いの候補時間のうち、だれも参加OKしていない部分は除かない
2. When 参加OKが取り消された、時間が変わった、お誘いが取り消された、または相手が退会手続きに入った, the Backend shall 次の取得から、約束でなくなった時間を暇に戻す
3. The iOS app shall 予定タブのあなたの暇、カレンダー画面の暇、「いつ？」のあなたの暇の候補から、本人の参加OKした時間と、本人のお誘いに友達が参加OKした時間を除く。カレンダー画面には、本人が参加OKした時間を暇と区別して表示する
4. The Backend shall 登録済みの暇の行を参加OKで変更しない。約束の時間に重ねて登録された暇も保存し、約束の間は 11.1 に従って除く
5. The Backend shall 暇が約束で除かれたことと、その相手・内容を友達へ返さない

[^user-promised-time]: 2027-01-01 の承認。「参加OKした時間を暇から外してよいですか」への回答「はい、その方針で承認します。」。主催者と参加OKした人の両方を対象とし、取消で元に戻すことは実装側の解釈。
[^user-friend-free-time]: 2026-12-31 の依頼「暇は友達であれば分かるように修正してほしい」。同日の決定「友達ならデフォルトで見せるようにしてほしいです。初回は全て見せるで良いです。」により、確認を待たずに見せる。設定でオフにできることは実装側の判断。重なる時間だけを伝える 2026-12-06 の決定のうち、暇の一覧を見せない部分を置き換える。
[^user-invite-hints]: 2026-12-06 の決定。ヒントはホームだけに出し、承認済み友達全員を対象に重なる時間だけを伝える。ヒントのない友達には今の時間候補を残す。自動提案はテーブルごと削除する。
[^prototype-invite-hints]: 2台の端末でヒントからお誘い・返事までを操作できる HTML プロトタイプ。友達ごとの同意画面は決定前の案で、この要件では置かない。
