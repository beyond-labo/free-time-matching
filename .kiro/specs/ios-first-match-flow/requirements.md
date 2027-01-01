---
type: Requirements
title: "iOS はじめてのお誘い動線要件"
description: "起動から友達の参加OKを受け取るまでの案内、ホームの誘うカード、予定タブ、誘う入力、返事、結果表示、お誘いのヒントと通知の置き場所"
status: draft
sources:
  - id: user-first-match
    resource: conversation://2026-11-08/first-match-flow
    title: 起動しただけでは分かりにくい初回マッチング体験の改善依頼と方針決定
  - id: prototype-first-match
    resource: ../../../docs/prototypes/first-match-flow.html
    title: はじめてのお誘い動線プロトタイプ
  - id: current-app-review
    resource: ./research.md
    title: 現行アプリの動線調査
  - id: user-home-redesign
    resource: conversation://2026-11-23/home-redesign
    title: ホームの情報量と誘う動線の見直しの依頼と方針決定
  - id: prototype-home-redesign
    resource: ../../../docs/prototypes/home-redesign.html
    title: ホームの見直し案プロトタイプ
  - id: user-invite-hints
    resource: conversation://2026-12-06/invite-hints
    title: 自動提案をお誘いのヒントに置き換え、ヒントをホームの誘うカードだけに出す決定
  - id: issue-35
    resource: https://github.com/beyond-labo/free-time-matching/issues/35
    title: お誘いの通知をオンにするきっかけの issue
  - id: user-home-old-base
    resource: conversation://2026-12-05/home-old-base
    title: 旧ベースのホームの見直しを採用し、自動提案をホームの外に置き、友達別の許可を選択画面にする決定
  - id: user-free-activity
    resource: conversation://2026-12-31/invite-activity-text
    title: 遊ぶ内容を自由に決めたいというフィードバックへの対応の依頼
  - id: user-first-value
    resource: conversation://2027-01-01/first-experience-value
    title: 初回の体験が成立するまでにアプリの良さを実感させる依頼（issue 90〜93）
  - id: user-external-tools
    resource: https://github.com/beyond-labo/free-time-matching/issues/94
    title: 決まった予定をカレンダーと LINE などへ持ち出せるようにする issue（2027-01-01 のフィードバック）
kiro:
  depends_on:
    - .kiro/steering/product.md
    - .kiro/specs/ios-app-foundation/requirements.md
    - .kiro/specs/ios-availability/requirements.md
    - .kiro/specs/ios-friendship/requirements.md
    - .kiro/specs/ios-hosting/requirements.md
    - .kiro/specs/ios-app-integration/requirements.md
    - .kiro/specs/invitation-hints/requirements.md
    - .kiro/specs/notification/requirements.md
---

# Requirements Document

## Introduction
初めて起動した利用者が、何をすれば友達と遊ぶ予定に近づくかを画面から読み取り、友達とつながる、時間を選んで誘う、参加OKを受け取る、までを迷わず進められるようにする。[^user-first-match]
選んだ友達全員へお誘いを送り、相手が参加できる時間を返す、という製品契約は変えない。変えるのは画面の構成、入力の量、表示の言葉、到達経路である。[^prototype-first-match]
ホームは、自分の操作が必要なものと「だれと・いつ遊ぶか」を選ぶ誘うカードだけに絞る。暇の一覧と時間軸は予定タブへ移し、誘う入口をホームの1か所にまとめる。[^user-home-redesign]
ホストの暇と友達の暇が重なる時間は、誘うカードに「合いそう」として示し、そこから普通のお誘いを始められるようにする。ホストなしの自動提案と、その設定・提案してよい友達の選択画面はなくした。[^user-invite-hints]

## Boundary Context
- **In scope**: 登録前の説明、ホームの構成と案内、タブの構成と予定タブ、時間候補からの開始、お誘い作成画面の入力構成、送信結果、届いたお誘いと返事の画面、参加OKの受け取り表示、画面上の用語、アカウント境界での画面状態、DEBUG デモでの体験経路、お誘いのヒントと設定シートの通知の区分の置き場所。
- **Out of scope**: 友達の暇の取得・表示の条件と照合（invitation-hints が所有）、予定の最終確定、Push 配信、Backend API と保存形式の変更、Siri・ショートカットの語句、Android、カレンダー時間軸そのものの操作仕様、お誘いのヒントの対象判定と計算、通知の許可と通知を開いたときの処理。
- **Adjacent expectations**: お誘いのヒントの対象・計算・取得・表示の条件は Invitation Hints、通知の許可・端末登録・通知を開いたときの処理は Notification、暇の検証・OR統合・区間削除と時間軸の操作は Availability、招待コードと申請は Friendship、募集の作成・回答・取消・競合・非公開表示の契約は Hosting、セッションと Composition と Prototype シナリオは App Foundation と App Integration の既存契約を使う。決まった予定の表示内容と「予定を決める」操作は plan-confirmation が所有し、この仕様はホームと予定タブでの置き場所だけを定める。plan-confirmation の実装前は決まった予定の区分を表示しない。この仕様と矛盾する既存の受け入れ条件は、要件承認後に所有仕様へ反映する（[調査記録](research.md#既存仕様への反映対象)）。

## Requirements

### Requirement 1: 登録前の説明
**Objective:** As a 初回利用者, I want アプリで何ができるかを先に知りたい, so that 登録する理由と最初にやることが分かる
#### Acceptance Criteria
1. When 未登録状態でアプリを起動した, the iOS app shall 「暇を登録」「時間が合う友達を誘う」「参加OKで集まる」の3段階を、LINE などのやり取りとの違い（聞かなくても友達の空きが分かる、2人の暇が重なる時間が出る、見送っても相手に通知されない）が分かる短い説明とともに認証ボタンより前に表示する[^user-first-value]
2. The iOS app shall 登録前画面に、登録した暇の日時が友達に見えることを示す短い一文と i ボタンを置き、i ボタンから、見える範囲と、お誘いでは内容と参加OKした時間が伝わることを説明する（[invitation-hints](../invitation-hints/requirements.md) Requirement 6.1、10.2）
3. The iOS app shall 登録前画面の既存の認証、規約・プライバシー・問い合わせへの到達、DEBUG デモ開始の導線を維持する

### Requirement 2: ホームの構成と次の行動
**Objective:** As a 利用者, I want ホームを開いたら今やるべきことと誘う操作だけが目に入る, so that 情報を読み解かずに次の操作へ進める
#### Acceptance Criteria
1. The iOS app shall ホームを上から「やること」、決まった予定、誘うカード、お誘い中の順に構成し、該当がない区分は表示しない
2. The iOS app shall 「やること」に、対応が必要な友達申請、返事が必要な届いたお誘い、予定を決められる自分のお誘いだけを1件1行で、相手、日時、操作名とともに表示し、行を押すとその操作の画面を開く
3. The iOS app shall 14日分の時間軸と自分の暇の一覧をホームに置かず、予定タブから1回の操作で開けるようにし、時間軸での暇の登録・区間削除・範囲選択からの誘いを従来どおり利用できるようにする
4. The iOS app shall ホームで友達を誘う入口を誘うカードの1か所にし、画面下部に固定した主操作、時間候補だけの区分、暇ごとの「この時間で誘う」をホームに置かない
5. The iOS app shall お誘い中の区分に、自分の募集中のお誘いを1件1行で、日時、内容、返事待ちまたは参加OKの人数とともに表示し、行を押すとお誘いの詳細を開く
6. The iOS app shall お知らせの入口に、未対応の友達申請、未回答のお誘い、未読の参加OKの合計件数を表示する
7. The iOS app shall 「やること」とお誘い中の行に、説明文を常時表示せず、説明は行から開いた画面に置く
8. When ホームで引き下げ更新をした, the iOS app shall 友達、自分の暇、お誘い、お誘いのヒントをまとめて再取得する
9. The iOS app shall お誘いのヒントを、最初の友達とつながった直後のシート（Requirement 16）を除いて誘うカードの中にだけ表示し、ホームのほかの区分と予定タブに表示しない（Requirement 15）。予定タブから開くカレンダー画面の時間軸の表示項目は [ios-availability](../ios-availability/requirements.md) Requirement 1.2 に従う

### Requirement 3: 友達がいないときの案内
**Objective:** As a 初回利用者, I want 最初に何をすればよいかを1つだけ示してほしい, so that 段階の説明を読まずに友達とつながれる
#### Acceptance Criteria
1. While 承認済み友達がいない, the iOS app shall 誘うカードの代わりに、遊ぶ友達を1人つなげる案内と、自分の招待コードの表示・共有、相手のコード入力への操作を表示する
2. When 招待コードを共有した後で承認済み友達がまだいない, the iOS app shall 相手からの申請を待っていることを表示する
3. When 承認済み友達が1人以上になった, the iOS app shall 友達をつなげる案内を誘うカードに置き換える
4. The iOS app shall 段階数と完了数で進み具合を示す案内をホームに表示しない
5. The iOS app shall 案内と誘うカードに、招待の配信人数、未回答者を表示しない。友達の暇は、選んだ友達の時間候補としてだけ示し（[invitation-hints](../invitation-hints/requirements.md) Requirement 10.9）、暇を登録していないことは示さない
6. While 承認済み友達がおらず、自分が送った申請の承認を待っている, the iOS app shall つなげる案内の見出しの代わりに、だれの承認を待っているかを表示する[^user-first-value]
7. While 承認済み友達がおらず、招待コードを共有した後の申請か、自分が送った申請の承認を待っている, the iOS app shall 同じカードに、自分の今後の暇がなければ、つながってすぐ2人の暇が重なる時間が分かることを示す短い一文と登録の操作を、あれば登録済みであることの一文を表示する。自分の暇をまだ読み込めていない間は表示しない
8. The iOS app shall 共有する招待の文に、聞かなくてもお互いの空いている日時が分かるアプリであることを1行で含める

### Requirement 4: 誘うカードからお誘いを始める
**Objective:** As a ホスト, I want ホームで誰といつ遊ぶかを選び始めたい, so that 時間軸で範囲を作らずに誘える
#### Acceptance Criteria
1. While 承認済み友達がいる, the iOS app shall 誘うカードに「だれと遊ぶ？」として承認済み友達をアイコンと表示名で並べ、個別の選択と解除、友達の追加への入口を提供する
2. When 友達を1人以上選んだ, the iOS app shall 「いつ？」として時間候補を表示する。時間候補は、今夜（19:00〜22:00）、明日の夜（19:00〜22:00）、当日を含む直近の土曜日の午後（13:00〜17:00）、自分の今後の暇のうち募集中と重ならない最大2件、ほかの日時、とする
3. If 候補の開始時刻が現在より前である, the iOS app shall 開始を現在の次の15分境界へ繰り下げ、残りが1時間未満の候補は表示しない
4. The iOS app shall 時間候補を端末の現在のタイムゾーンで表示し、今後14日の範囲外の候補を表示しない
5. When 友達と時間を選んで誘う操作をした, the iOS app shall 選んだ友達と時間を選択済みにしてお誘い作成画面を開き、再入力させない。ほかの日時を選んだ場合は、日時の選択欄を開いた状態で始める
6. While 友達または時間が未選択である, the iOS app shall 誘う操作を無効にし、不足している項目を文で表示する
7. The iOS app shall 自分の暇から作った時間候補を、暇であることを色だけでなく文字で区別して表示する
8. When 友達一覧または友達プロフィールから誘う操作を選んだ, the iOS app shall その友達を選択済みにしてお誘い作成画面を開く
9. When 時間軸の範囲選択または暇の詳細から誘う操作を選んだ, the iOS app shall 選択した範囲を引き継いでお誘い作成画面を開く
10. While 承認済み友達がいて自分の今後の暇が1件もなく、表示するお誘いのヒントがない, the iOS app shall 誘うカードの「だれと遊ぶ？」の上に、暇を登録すると時間が合いそうな友達を探せることを示す短い一文と登録の操作を置き、1回の操作で、タブを変えずに暇の登録画面を開く。自分の暇をまだ読み込めていない間は表示しない
11. While 自分の今後の暇が登録済みで、お誘いのヒントが0件と確認できた, the iOS app shall 同じ場所に、時間が合いそうな友達が見つかるとそこに出ることだけを短い一文で示す。友達が暇を登録しているかどうかを示す文や、推測させる文を出さない（3.5）
12. When 時間候補またはお誘いのヒントを選んだ, the iOS app shall 誘う操作がタブバーに隠れていれば、見える位置まで画面を動かす

### Requirement 5: お誘いの作成入力
**Objective:** As a ホスト, I want 必要なことだけ決めて送りたい, so that 内部の設定項目に迷わずお誘いを送れる
#### Acceptance Criteria
1. The iOS app shall お誘い作成画面を「だれと」「いつ」「なにする（任意）」「会い方」の順に1画面で構成し、誘うカードから開いた場合は選んだ友達と時間を要約して表示し、その場で変更できるようにする
2. The iOS app shall 「いつ」で時間候補と、今後14日の日付・15分単位の開始と終了の選択を提供し、選んだ日時を文で表示する
3. The iOS app shall 「だれと」で承認済み友達を個別に選択・解除でき、全員の選択と解除を1回の操作で行えるようにする
4. The iOS app shall 「会い方」でオンラインと会うを選ばせ、会うを選んだときだけ定義済みエリアまたは「あとで相談」を選べるようにする。エリアの初期値は「あとで相談」とし、選び直さなくても送れるようにする
5. The iOS app shall 初回の会い方を未選択にし、2回目以降は本人が前回送ったお誘いの会い方とエリアを初期値にする
6. The iOS app shall 「なにする」に遊ぶ内容を自由に書ける1行の入力欄を置き、定型カテゴリは押すと入力欄に入る選択肢として添える。内容は任意とし、空のまま送れるようにする。40文字を超える間は送信を無効にして理由を表示する。キーボードを出したときは、定型カテゴリの選択肢も見える位置まで画面を動かす[^user-free-activity]
7. The iOS app shall 本人の暇へ追加される範囲のカテゴリと公開設定の入力を常時表示せず、新しく追加される範囲を未選択カテゴリとする
8. If 候補範囲がカテゴリの異なる既存の暇と重なるまたは接する, the iOS app shall 統合後の暇のカテゴリを送信前に選ばせ、選ぶまで送信を無効にする。公開設定は選ばせない（[ios-availability](../ios-availability/requirements.md) Requirement 3.2）
9. While 必須項目が不足している, the iOS app shall 送信ボタンを無効にし、不足している項目を文で表示する
10. The iOS app shall 送信ボタンを画面下部に固定し、送信先の友達の名前を送信前に表示する
11. The iOS app shall 送信前に、選んだ友達全員へ相手の暇登録の有無に関係なく届くことと、候補時間が本人の暇にも入り、ほかの友達にも見えることを表示する。「なにする」の入力中は、選択肢を隠さないようにこの説明を省いてよい
12. While お誘いを送信中である, the iOS app shall お誘い作成画面を閉じる操作を受け付けず、失敗後の再送では同じ操作IDを使う

### Requirement 6: 送信結果と返事待ち
**Objective:** As a ホスト, I want 送った内容とこの後に起きることを知りたい, so that 返事を待つ間に不安にならない
#### Acceptance Criteria
1. When お誘いの作成が成功した, the iOS app shall 「お誘いを送りました」と、参加OKの返事が届くとホームのお誘い中に表示され、詳細で名前と時間を確認できることを、送った日時と内容とともに表示する
2. The iOS app shall 送信結果と返事待ちの表示に、配信人数、届かなかった相手、友達の暇登録状況、未回答者、見送った人を表示しない
3. While お誘いが募集中で参加OKがない, the iOS app shall ホームのお誘い中の行に日時、内容、返事待ちの状態を表示し、お誘いの詳細に候補時間の帯を表示する
4. The iOS app shall お誘いの詳細から取消へ進めるようにし、取消前に友達の返事が無効になり本人の暇は残ることを表示して確認させる
5. If お誘いの作成に失敗した, the iOS app shall 成功表示へ進まず、入力を保持して再試行できるようにする

### Requirement 7: 届いたお誘いと返事
**Objective:** As a 招待された人, I want 届いたお誘いにすぐ気づき、来られる時間を簡単に返したい, so that 細かい操作なしで参加OKできる
#### Acceptance Criteria
1. When 未回答のお誘いがある, the iOS app shall ホームの「やること」に主催者、内容、候補日時、具体的な回答期限を1行で表示し、行から開く返事画面に会い方を含む全項目を表示する
2. The iOS app shall 返事画面で参加できる時間の選択肢として、候補全体と、候補が2時間以上の場合の前半・後半（15分境界で2分割）、時間を指定、を表示し、どれも初期選択しない
3. When 時間を指定を選んだ, the iOS app shall 候補範囲内の15分単位の開始と終了を選ばせる
4. The iOS app shall 選んだ時間を候補時間の帯の上に表示し、参加OKの送信ボタンに選んだ時刻を表示する
5. The iOS app shall 参加OKの送信前に、選んだ時間と表示名が主催者に伝わり、期限まで変更・取り消しできることを表示する
6. When 参加OKを選んだ, the iOS app shall 1回の送信操作で参加OKを送り、別の確認段階を求めない
7. The iOS app shall 見送る操作を参加OKより目立たない形で提供し、見送っても主催者に通知されないことを表示する
8. While 募集中で期限前である, the iOS app shall 送った返事の時間の変更と参加OKの取消を、予定タブの返事したお誘いから行えるようにする
9. If 期限切れまたは取消済みである, the iOS app shall 返事の操作を表示せず、その状態を表示する
10. If 返事の送信に失敗した, the iOS app shall 選んだ時間を保持して再試行できるようにする
11. While 候補が始まっていて終了前である, the iOS app shall 今を含む15分から終了までを返事の候補全体として扱い、終わった時間を選択肢に出さない
12. When 参加OKの送信が成功した, the iOS app shall 主催者、選んだ日時、会い方、遊ぶ内容と、その時間が暇から外れること、変更と取り消しができる場所を、返事の画面を閉じた後に表示する。見送りと参加OKの取り消しでは表示しない[^user-first-value]

### Requirement 8: 参加OKの受け取り
**Objective:** As a ホスト, I want 参加OKが届いたことと誰がいつ来られるかをすぐ知りたい, so that 次の連絡に進める
#### Acceptance Criteria
1. When 最新状態の取得で前回の表示以降の参加OKを検出した, the iOS app shall アプリ内で参加した友達の名前と時間を一時的に表示し、お知らせの件数に加える
2. The iOS app shall ホームのお誘い中の行に参加OKの人数を表示し、お誘いの詳細に各参加者の名前と参加できる時間、候補時間の帯に重ねた参加時間を表示する
3. When 参加OKが2人以上ある, the iOS app shall 全員の参加時間と候補が重なる時間を「全員そろう時間」として表示し、重ならない場合は表示しない
4. The iOS app shall 参加OKがある自分のお誘いの詳細に、予定をカレンダーと連絡手段へ持ち出す操作（Requirement 17）を表示し、予定の確定操作を表示しない
5. The iOS app shall 参加者が時間を変更または参加OKを取り消したとき、次の最新状態の取得で表示を更新する

### Requirement 9: 画面上の用語
**Objective:** As a 利用者, I want 画面の言葉が一貫していてほしい, so that 同じものを別のものと誤解しない
#### Acceptance Criteria
1. The iOS app shall 利用者に見えるアプリ内の文言で、ホストが友達を誘う行為と送られたものを「お誘い」、招待された側の回答を「返事」、開催形態を「会い方」と表記し、お誘いに関する表示で「募集」「招待」「回答」「開催形態」を使わない。友達追加の「招待コード」「友達を招待する」はこの対象に含めない
2. The iOS app shall 暇を「あなたの暇」として表示し、参加OKや予定確定と区別する。暇が一切伝わらないと読める「非公開」の表記を使わない（invitation-hints Requirement 6.2）
3. The iOS app shall 時刻を端末のタイムゾーンで表示し、時間軸画面では現在のタイムゾーンを表示する

### Requirement 10: DEBUG デモでの体験
**Objective:** As a 開発者・評価者, I want 実際の友達がいなくても最初の参加OKまでを体験したい, so that 動線を端末上で確認できる
#### Acceptance Criteria
1. Where DEBUG デモで開始した, the iOS app shall プロフィール保存からホーム、お誘いの作成、届いたお誘いへの返事、参加OKの受け取りまでを Prototype シナリオで完了できるようにする
2. Where DEBUG デモで開始した, the iOS app shall 友達0人の状態と承認済み友達がいる状態を選んで始められるようにする
3. Where DEBUG デモでお誘いを送った, the iOS app shall デモ用の友達が参加OKを返す操作を提供し、その結果を Requirement 8 と同じ表示で確認できるようにする
4. The iOS app shall Release 構成にデモの開始導線と Prototype シナリオを含めない
5. （削除: 2026-12-06）自動提案のデモは自動提案の削除とともになくなった。ヒントのデモは 10.7
6. （削除: 2026-12-06）10.5 と同じ理由による
7. Where DEBUG デモで承認済みの友達がいる状態から始めた, the iOS app shall デモの友達と暇が重なるお誘いのヒントを誘うカードに表示し、ヒントからお誘いを送り、デモの友達の参加OKを受け取るまでを Prototype シナリオで完了できるようにする（invitation-hints Requirement 9）

### Requirement 11: アクセシビリティと状態表示
**Objective:** As a 利用者, I want 文字サイズや読み上げを使っても同じ操作ができる, so that 誰でも最初の参加OKまで進める
#### Acceptance Criteria
1. The iOS app shall 時間候補、友達の選択、「やること」とお誘い中の行、返事の選択肢、送信ボタンに44×44pt以上のタップ領域を提供する
2. The iOS app shall 候補時間の帯と参加時間を VoiceOver で開始・終了時刻の文として読み上げられるようにする
3. The iOS app shall 返事待ち、参加OK、見送り、取消済み、期限切れを色だけでなく文字で区別する
4. While ホームの各区分を読み込み中である, the iOS app shall 空状態を表示せず、失敗時は区分ごとに再試行を提供する
5. The iOS app shall 最大の文字サイズでも、会い方の選択肢の文字を省略せずに表示する

### Requirement 12: アカウント境界での画面状態
**Objective:** As a 端末を共有する利用者, I want 前のアカウントの作成途中のお誘いや通知が残らないでほしい, so that 別の人の情報や操作を誤って扱わない
#### Acceptance Criteria
1. When サインアウト、セッション失効、別アカウントへの切替、アカウント削除の受付、DEBUG デモの開始が起きた, the iOS app shall お誘いの作成途中の入力、誘うカードの選択、返事画面、送信結果、参加OKの送信結果、最初の友達のシート、お誘いの詳細、設定シート、お誘いのヒントとヒントから選んだ状態、参加OKのバナー、表示済みの参加OK、招待コードの共有の記録、カレンダー画面、操作IDの対応表を破棄する
2. If アカウントの境界より前に開始したお誘いの作成・返事・取消の結果が後から届いた, the iOS app shall 開始時と現在のアカウントが一致する場合だけ結果を反映する
3. The iOS app shall 招待コードの共有と前回の会い方の記録をアカウントごとに分け、別アカウントの記録を表示に使わない

### Requirement 13: タブの構成と予定タブ
**Objective:** As a 利用者, I want 予定と暇をホームとは別の場所でまとめて確認したい, so that ホームが誘うことと今やることに集中できる
#### Acceptance Criteria
1. The iOS app shall ホーム、予定、友達の3タブを表示し、設定をホーム上部の自分のアイコンから開くシートで表示する
2. The iOS app shall 予定タブに、決まった予定、お誘い中の自分のお誘い、返事したお誘い、あなたの暇の順に区分を表示し、該当がない区分は空であることを文で表示する
3. The iOS app shall 予定タブのあなたの暇に今後の暇を、参加OKした時間を除いて（invitation-hints Requirement 11.3）日時順に表示し、各暇から「この時間で誘う」と暇の追加へ、区分の見出しから時間軸画面へ進めるようにする
4. The iOS app shall 予定タブのお誘いの行から、ホームと同じお誘いの詳細と返事の画面を開く

### Requirement 14: （削除: 2026-12-06）自動提案の置き場所と提案してよい友達の選び方
自動提案（automatic-friend-scheduling）を置き換えたため削除した。旧 14.1〜14.9 の受け入れ条件は無効とし、ID を別の意味で使わない。お誘いのヒントと通知の置き場所は Requirement 15 で定める。[^user-invite-hints]

### Requirement 15: お誘いのヒントと通知の置き場所
**Objective:** As a ホスト, I want 誘える友達と時間を誘うカードの中で見たい, so that 別の機能を探さずに誘い始められる[^user-invite-hints]
#### Acceptance Criteria
1. The iOS app shall お誘いのヒントを、誘うカードの「合いそう」の区分と「いつ？」の時間候補に、[invitation-hints](../invitation-hints/requirements.md) Requirement 4 の条件で表示する
2. The iOS app shall お誘いのヒントを、お知らせ、予定タブ、設定シート、友達プロフィールに表示しない
3. The iOS app shall 設定シートに通知の区分を置き、自動提案の区分と提案してよい友達の選択画面を置かない（[notification](../notification/requirements.md) Requirement 6.1）
4. The iOS app shall 友達プロフィールに、ヒントや自動提案の許可の表示と操作を置かない
5. When ヒントから誘う操作をした, the iOS app shall Requirement 4.5 と同じく、選んだ友達と時間を選択済みにしてお誘い作成画面を開く
6. While 通知を勧める条件を満たしている, the iOS app shall ホームの区分の上に、通知を勧めるカードを表示する（[notification](../notification/requirements.md) Requirement 6.8、6.9）[^issue-35]
7. When 新規登録またはログインの直後にメイン画面を表示した, the iOS app shall [notification](../notification/requirements.md) Requirement 6.11 の条件で、通知を勧めるモーダルをどのタブの上にも表示できるようにする

### Requirement 16: 最初の友達とつながった瞬間
**Objective:** As a 初回利用者, I want 最初の友達とつながったらすぐ2人とも空いている時間を見たい, so that 聞かなくても誘えるという良さを最初に実感できる[^user-first-value]
#### Acceptance Criteria
1. When 承認済み友達が0人だったアカウントに友達ができたことを最新状態の取得で確認した, the iOS app shall 申請を承認した側にも、申請した側にも、友達になったことを知らせるシートを1度だけ表示する。申請した側がアプリを閉じている間に承認された場合は、次に開いたときに表示する
2. When その友達とのお誘いのヒントがある, the iOS app shall シートに2人の暇が重なる時間と「この時間に誘う」を表示し、押すとその友達と時間を選択済みにしてお誘い作成画面を開く
3. If 重なる時間がない, the iOS app shall 次の順で当てはまる1つだけを表示する。友達の暇（最大3件。押すとその時間で誘える）、自分の今後の暇がなければ暇の登録、時間を選んで誘う操作。友達が暇を登録しているかどうかを示す文を出さない（3.5）
4. The iOS app shall シートを「あとで」とスワイプで閉じられるようにし、閉じた後に再び表示しない
5. While ほかのシートや通知を勧めるモーダルを表示している, the iOS app shall このシートを重ねず、閉じた後に表示する
6. The iOS app shall 以前から友達がいるアカウント、2人目以降の友達では、このシートを表示しない。友達が0人に戻った後の次の友達では再び表示する

[^user-first-value]: 2027-01-01 の依頼。「『暇の共有』しかできず、LINE や外部ツールで十分。メリットを初回の体験成立から実感させないとダメ」というフィードバックへの対応。[issue #90](https://github.com/beyond-labo/free-time-matching/issues/90)、[#91](https://github.com/beyond-labo/free-time-matching/issues/91)、[#92](https://github.com/beyond-labo/free-time-matching/issues/92)、[#93](https://github.com/beyond-labo/free-time-matching/issues/93)。

### Requirement 17: 決まった予定をほかのアプリへ持ち出す
**Objective:** As a 参加OKを受け取った、または返した利用者, I want 予定をふだん使うカレンダーと連絡手段へそのまま移したい, so that 日時を打ち直さず、約束を忘れない[^user-external-tools]
#### Acceptance Criteria
1. While 募集中で終了前のお誘いに参加OKがある, the iOS app shall 自分のお誘いの詳細に、カレンダーへの追加と、ほかのアプリへの共有の操作を表示する
2. While 届いたお誘いに自分が参加OKしていて、その時間が終了前である, the iOS app shall 返事画面と、参加OKの送信が成功した画面（7.12）に同じ操作を表示し、自分が参加OKした時間を渡す
3. The iOS app shall 主催者が渡す時間を、参加OKが1人ならその人の時間、2人以上なら全員そろう時間とする
4. If 参加OKが2人以上で全員そろう時間がない, the iOS app shall カレンダーへの追加を表示せず、候補時間を「時間はこれから相談」と示した共有だけを提供する
5. When iPhone のカレンダーへの追加を選んだ, the iOS app shall 内容、日時、決まっているエリア、会い方を入力済みにした標準の追加画面を開き、カレンダーの許可を求めず、既存の予定を読み取らない
6. When Google カレンダーを選んだ, the iOS app shall 同じ内容を入力済みにした Google カレンダーの作成画面を開く
7. The iOS app shall カレンダーと共有の文に、友達の名前を自動で入れない。共有の文の日付は「今夜」などの相対表現を使わず月日で書く
8. The iOS app shall 追加した予定が、アイマノでの変更や取り消しでは変わらないことを操作の近くに示す
9. The iOS app shall カレンダーへの追加の入口を「カレンダーを開く」とし、iPhone のカレンダー、Google カレンダー、ほかのカレンダーアプリから選べるようにする。ほかのカレンダーアプリを選んだときは、同じ内容の予定ファイル（iCalendar 形式）を共有画面から渡す[^user-neutral-wording]
10. The iOS app shall 予定や招待を送る操作とその説明に、特定の連絡アプリの名称を出さない[^user-neutral-wording]

[^user-neutral-wording]: 2027-01-01 のユーザーの指示。「LINE など」という表現をやめ、予定は「送る」、カレンダーは「カレンダーを開く」として Google カレンダー以外も選べるようにする。
[^user-external-tools]: 2027-01-01 のフィードバック「外部ツールとの連携を入れたい。まずは、外部のツール（Google カレンダー・LINE カレンダーなど）の導入、共有など」への対応。LINE カレンダーは端末の標準カレンダーとの連携で表示される。
[^user-free-activity]: 2026-12-31 の依頼。TestFlight 版への「誘うまでの導線と成功率が悪そう。遊ぶ内容を自由に決めたい」というフィードバックへの対応。
[^issue-35]: 2026-12-25 にユーザーが着手を許可した issue #35。
[^user-first-match]: 2026-11-08 の依頼。体験の軸は現行仕様のまま画面と動線を洗練し、動線プロトタイプ → 仕様 → 実装の順で進め、壊れているデモは改善と一緒に直す、と決定した。
[^prototype-first-match]: 2台の端末で起動から参加OKまでを操作できる HTML プロトタイプ。要件の表示順と入力構成の元にした。
[^user-home-redesign]: 2026-11-23 の依頼。ホームの情報量が多く、友達を誘う動線を連想しにくいという指摘を受け、見直し案プロトタイプ（home-redesign.html）の方向で進めることを決定した。選ぶ順番を「だれと → いつ」にし、暇の一覧をホームから予定タブへ移し、タブをホーム・予定・友達の3つにして設定を自分のアイコンから開く。
[^user-invite-hints]: 2026-12-06 の決定。自動提案は独自の機能に見えて UX を複雑にしているため、手動のお誘いの前の入口（お誘いのヒント）に置き換え、テーブルごと削除する。ヒントはホームの誘うカードだけに出す。
[^user-home-old-base]: 2026-12-05 の決定（Requirement 14 は 2026-12-06 に削除）。自動提案を主軸にして main へ統合した案を Simulator で確認した後、ユーザーが旧ベースのホーム（やること＝申請と返事、誘うカード、お誘い中、予定タブ）を採用すると決定した。main の自動提案は機能として残し、ホームから外してお知らせ・設定シート・友達画面に置く。友達ごとのスイッチで許可する UI は使いにくいとの指摘を受け、選んでまとめて保存する画面に見直す。アカウント境界の状態破棄と送信中の再送の要件は、2026-11-08 の独立レビューの指摘として引き続き含める。
