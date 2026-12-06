---
type: Requirements
title: "友達との自動提案・予定成立要件"
description: "非公開の暇から2人の合意による予定成立まで"
status: deprecated
sources:
  - id: user-stage-one
    resource: conversation://2026-10-29/automatic-friend-scheduling
    title: ホストなしの自動提案と双方OKでの予定確定
kiro:
  depends_on:
    - .kiro/specs/ios-first-match-flow/requirements.md
    - .kiro/specs/automatic-friend-scheduling/brief.md
    - .kiro/steering/product.md
---

# Requirements Document

> この仕様は 2026-12-06 のユーザーの決定で置き換えられた（deprecated）。お誘いのヒントは [invitation-hints](../invitation-hints/requirements.md)、通知は [notification](../notification/requirements.md)、ブロック・通報は [backend-safety](../backend-safety/requirements.md) を現行の正本とする。自動提案のデータと実装は invitation-hints の移行で削除する。以下は置換前の記録として残す。

## Introduction

ホストが誘い始めなくても、非公開の暇を登録した利用者同士にシステムが遊びを提案する。暇登録は誘いを受け取ってよい意思であり、参加の承諾ではない。各人の参加回答1回、日時の往復調整0回を設計目標とする。[^user-stage-one]

## Boundary Context

- In scope: 自動提案の許可、2人の共通時間検出、提案、回答、自動確定、取消、通知、安全、評価。
- Out of scope: 3人以上、自由文交渉、活動の個別最適化、暇推定、カレンダー、再調整、店舗、チャット、未知の人。
- Adjacent expectations: 認証・本人暇・友達承認の既存正本を再利用する。既存手動Hostingは第一段階の中心から外し、既存API互換性として残す。

## Requirements

### Requirement 1: 明示的な許可

**Objective:** 利用者が自動提案の対象を自分で制御できる。

1. The system shall 新規・既存利用者の自動提案設定と友達ごとの許可を初期オフにする。
2. The system shall 承認済み友達関係、双方の全体設定オン、双方の友達別許可、双方の有効なアカウント、安全制約をすべて満たす2人だけを対象にする。
3. The system shall 友達承認・暇登録・自動提案許可・個別参加OKを別の意思表示として保存し説明する。
4. When 片方が許可をオフにした, the system shall 新しい提案を停止し、未確定提案を取り下げる。既に確定した予定は別の取消操作で扱う。
5. When 友達解除・ブロック・退会が成立した, the system shall 許可を失効し、未確定提案を無効化する。再追加・ブロック解除で許可と提案を復活させない。
6. When ブロック・退会が成立した, the system shall 関連する今後の確定予定を取り消す。友達解除のみでは確定予定を自動取消せず、別の取消操作を案内する。

### Requirement 2: 暇登録と共通時間検出

**Objective:** 暇登録以外の誘い操作なしで遊ぶきっかけが生まれる。

1. The system shall 15分単位・未来14日以内の正確な手動暇登録とOR統合・区間削除を使い、友達へ生の暇一覧を返さない。
2. When 許可または暇が変わった、あるいは自動処理が実行された, the system shall 対象2人の共通時間から、他の確定予定と重ならない最早の連続区間を選び、最短15分・最大24時間の一つの日時を提案する。
3. The system shall 第一段階では場所調整の要らないオンラインの通話やゲームを提案し、活動選択を必須入力にしない。
4. The system shall 相手や日時をホストに選ばせず、候補の往復調整やホストの確定操作を要求しない。
5. The system shall アプリを開いていない間も検出できる自動実行経路を持つ。

### Requirement 3: 提案とプライバシー

**Objective:** 利用者が相手の暇を先に知らず、参加するか判断できる。

1. The system shall 提案日時、オンラインで遊ぶ旨、回答期限、本人の回答状態と「参加OK」「今回は見送る」を提示する。
2. The system shall API・画面・通知に相手の暇一覧、元の登録区間、登録有無を示す属性、他の候補、既読、辞退理由を含めない。相手の識別情報は、相手が参加OKを明示的に共有した場合または双方OKで確定した場合だけ表示する。
3. The system shall 提案日時自体が共通時間の存在を示し、許可した友達が一人の場合などは相手を推測できることを許可時に説明する。匿名表示だけで推測も防げるとは説明しない。
4. When 利用者が参加OKを送る, the system shall 名前と参加OKを相手へ伝えてよいかを選択可能にする。共有は初期オフで、選択しなくても回答できる。
5. The system shall 相手が参加OKを共有した場合以外は双方OKまで相手名と回答を伏せ、見送り・無回答について相手を責める通知や理由を送らない。

### Requirement 4: 回答と自動確定

**Objective:** 提案後、各自1回の回答だけで予定が成立する。

1. When 利用者が参加OKを選んだ, the system shall 提案された一つの日時全体への回答として保存し、時間の再選択を要求しない。
2. When 双方が参加OKを保存した, the system shall 許可・友達・安全・暇・期限・他予定との競合を再検証し、同じ予定を一度だけ自動確定する。
3. While 片方だけが参加OKである, the system shall 確定済みと表示しない。
4. When 見送りまたは提案開始時刻に達して回答期限切れになった, the system shall 提案を終了し、予定を確定せず、自動で別日時を交渉しない。
5. The system shall 再送・同時回答・取消競合で二重予定や重複通知を作らず、結果不明時は入力と操作IDを保った再試行を提供する。
6. If 許可オフ・暇変更・期限切れなどで表示中の提案の条件が失われた, the system shall 回答・確定を成功と表示せず、最新の終了状態へ更新する。

### Requirement 5: 取消と安全

**Objective:** 状況が変わった利用者が安心して止められる。

1. The system shall 未確定提案の見送りと、双方いずれからでも行える確定予定の取消を提供する。
2. When 確定予定が取り消された, the system shall 双方の予定と受信箱を更新し、取消を通知する。暇の登録・削除を参加回答や予定取消に読み替えない。
3. When 未確定提案の時間を暇から除いた, the system shall 確定時に無効な暇を使わないよう提案を無効化する。暇の編集だけで確定済み予定を消さない。
4. The system shall 通報とブロックを独立して受け付け、ブロック後の申請・手動招待・自動提案をサーバーで拒否する。
5. The system shall 他者への通報者・ブロック者の開示を避け、第三者へ提案や予定の存在を返さない。
6. The system shall 退会後のアクセス停止・関連提案の終了・予定取消を実Backendで処理する。

### Requirement 6: 通知とiOS統合

**Objective:** 必要な変化に気づき、Pushを許可しなくても利用できる。

1. The system shall 提案、確定、取消をアプリ内で永続化し、許可された端末にPush配信する。配信失敗・拒否でも業務状態と受信箱を維持し、確定時には両者の通知を保存する。
2. The iOS app shall Push拒否でも受信箱から回答・予定確認・取消を完了できるようにする。
3. The system shall ロック画面の通知本文に相手名・暇時間を含めず、通知を開くと認証と最新状態を確認する。
4. The iOS app shall 自分が未回答の提案、回答済みの提案、実Backendの確定予定をお知らせ（受信箱）に既存の提案カードで本人暇と区別して表示し、ホームと予定タブには提案と確定予定の行を表示しない。ホームはお知らせの件数に自分が未回答の提案を数える。全体の許可はホーム上部から開く設定シートの自動提案の区分から、友達別の許可は設定シートと友達プロフィールから開く「提案してよい友達」の選択画面で友達を選んでまとめて保存して管理できるようにし、友達ごとの許可のスイッチを置かない。友達プロフィールにはその友達が提案してよい友達に入っているかを表示する（[ios-first-match-flow](../ios-first-match-flow/requirements.md) Requirement 2.6、2.9、14）。
5. The iOS app shall 音声や画面の暇登録だけで参加OKを生成せず、既存手動募集の入口を第一段階の必須操作として要求しない。

### Requirement 7: 頻度制限

**Objective:** 小規模検証で提案が煩わしくならない。

1. The system shall 一人あたり直近7日間に作成された提案1件までを上限とし、再送・並行処理・端末変更で超過させない。
2. The system shall 同じ2人の次の提案まで前回作成から14日間あけ、見送りや無回答でも直ちに再提案しない。
3. The system shall 見送り、取消、許可変更で配信済み件数をリセットしない。

### Requirement 8: 検証と評価

**Objective:** 確定件数ではなく実際の遊びにつながったかを確認できる。

1. The validation shall 既知の友達5〜20人を対象とし、自動提案を本人が明示的に有効化した場合だけ行う。
2. The system shall 終了後に実際に遊べたかを任意で確認できるようにし、未回答を成立と数えない。
3. The evaluation shall 提案から実際の遊びが成立した割合、確定率、提案後の操作数、日時調整回数を区別し、母数と未回答を明示する。
4. The evaluation shall 煩わしかった割合、意図せず暇を知られたと感じた事例を確認し、1回答・調整0回を実績と混同しない。
5. The validation shall 別利用者の参照、初期オフ、片側許可、片側OK、同時OK、期限、見送り、頻度制限、取消、ブロック、退会、通信再送を実DBと実APIで検証する。
6. The project shall Prototype、単体テスト、ローカルDB、STG実機、TestFlightの証拠を区別し、個人の暇・token・回答本文を通常ログに記録しない。

## 確定した初期条件

ユーザー回答に従い、参加OK共有の選択、15分〜24時間、直近7日間1件、同一ペア14日間隔、開始時刻の期限、見送り・期限後の自動再調整なしを採用した。相手の参加OK共有は日時や対象を再選択する手順にせず、任意スイッチとする。

[^user-stage-one]: 2026-10-29 の第一段階方針と実装まで含める追加指示。外部調査は今回の受け入れ条件の根拠として再検証していない。
