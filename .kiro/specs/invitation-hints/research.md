---
type: Research
title: "お誘いのヒントの調査"
description: "自動提案から誘いの後押しへの方針変更の経緯、仮の値、未決事項"
status: draft
sources:
  - id: user-invite-hints
    resource: conversation://2026-12-06/invite-hints
    title: 自動提案を手動のお誘いの入口へ置き換える決定
  - id: prototype-invite-hints
    resource: ../../../docs/prototypes/invite-suggestions.html
    title: お誘いのヒントのプロトタイプ
kiro:
  depends_on:
    - .kiro/specs/invitation-hints/requirements.md
---

# お誘いのヒントの調査

## 現行の実装（2026-12-13）

手動のお誘いをホームの「合いそう」から始められる。Rust の `hints::handle` が本人 JWT でヒントを取得し、友達の最小情報と重なる区間だけを返す。旧自動提案 API は未定義で、定期実行は通知の配送だけ。 公開 API と DB 契約は維持する。以下の旧実装の検証結果は Rust 版の配備や実機確認を示さない。

## 経緯

2026-12-06、ユーザーは自動提案が独自の機能に見えて UX を複雑にしていると指摘し、手動のお誘いの前の入口としてホストへ提案する方式を検討した。比較した案は次の3つ。[^user-invite-hints]

| 案 | 使うデータ | 結論 |
|---|---|---|
| 自分のデータだけで提案 | 本人の暇・最近誘っていない友達 | 効果が弱い。ヒントのない友達の時間候補として既存の形で残す |
| 重なる時間で提案 | 友達の暇 | 採用 |
| 今の自動提案を維持 | 双方の暇 | UX が複雑なため置き換える |

ユーザーの決定:

- 第一段階の検証仮説を「誘いの後押し」に変える。
- 友達に暇（重なる時間）を見られることを MVP では許容し、暇を「友達に見られてもよい時間」という括りに整理する。
- 対象は承認済み友達全員、見せるのは重なる時間だけ（同意画面は置かない）。プロトタイプの同意画面は決定前の案。
- ヒントはホームだけに出す。お知らせ・プッシュでは届けない。
- ヒントのない友達には今の時間候補を残す。
- 自動提案はテーブルごと削除する。
- 通知は自動提案から切り離して汎用化する（notification）。

## 仮の値（要件レビューで確認する）

- 区間の最短1時間、最大24時間、友達1人につき直近1件、ホームの表示は最大3件、「いつ？」への追加は最大2件。
- 移行前に「非公開」の約束で登録された暇の扱い: 本人が新しい意味づけを確認するまでヒントに使わない（Requirement 6.3〜6.5）。ユーザーの決定（友達に見られてもよい括りへ整理）を、既存の暇へさかのぼって適用しないための安全側の初期値。

## 既知の限界

- ホストが自分の暇を出し入れすると、相手の暇を探れる。MVP では許容する（ユーザーの決定）。説明で隠さない。
- 友達ごとの同意やオフの手段はない。暇を登録しないこと以外に、ヒントから外れる方法はない。

## 設計判断（2026-12-06）

- 照合は `security definer` の `public.invitation_hints()` だけで行い、友達の暇をクライアントの権限では読ませない。計算は自動提案の `scheduling_generate` と同じく `range_agg` と multirange の積で行う。友達5〜20人・14日なら1回の関数呼び出しで足りる。索引は実装時に `explain` で確かめる。
- 意味づけの確認は `user_profiles.availability_meaning_acknowledged_at` に持つ。列を既定値なしで加えて既存の行を null にし、その後に既定値を `now()` にする。新規の人はプロフィール作成時に確認済みになり、プロフィール作成の API を変えずに済む。
- 自動提案の削除では、8つのラッパーを消して `<name>_before_scheduling` を元の名前へ戻し、権限を元の migration と同じにする。`hosting_respond` の現行の処理は改名後の名前の上にあるため、改名で戻せば失われない。削除の migration は、notification と backend-safety の移行の痕跡を確かめてから進む。
- 旧クライアントへの応答は、旧経路を消して未定義の経路と同じ 404 にする。API は未公開で、後方互換の専用応答はノイズになる（2026-12-06 のユーザーの指示[^user-no-backcompat]）。旧 iOS の Adapter は 404 を「利用できません」として扱う。
- ヒント由来の記録は `hostings.origin`（manual・hint）。作成要求の任意の `origin` で受け取る（backend-hosting Requirement 8）。
- 評価は、利用者を持たない日ごとの集計表と、お誘いの origin による集計のビューにする。表示の回数は「ヒントを1件以上返した取得の回数」で近似する。
- 画面の説明は、短い一文と汎用の `InfoButton` のシートにする（2026-12-06 のユーザーの指示、product.md「画面の簡潔さ」）。要件 4.6 と 6.1 もこの形に改めた。

## 実装の記録（2026-12-06、タスク1・2）

- migration `202612070004_invitation_hints.sql` を追加した（番号は、backend-hosting タスク5の `202612070003_hosting_origin.sql` を先に置いたため1つずれた）。
- 索引: `explain` で、本人と友達の暇は既存の `availability_slots_owner_start`・`availability_slots_no_overlap`（どちらも所有者が先頭）で引けることを確かめた。友達の一覧は `friendships` の主キーが小さい側しか引けないため、`user_high_id` 側の部分索引 `friendships_high_active` を加え、友達の取り出しを両側の索引で引く `union all` にした。
- 評価のビュー `private.invitation_hint_metrics` は、所有者の権限で読む通常のビューにし、`service_role` に SELECT だけを許した。`service_role` には `private` スキーマの USAGE がなく、スキーマを開かないため、運用では SQL エディタ（所有者）で読む。読み方の文書はタスク5で書く。日の区切りは Asia/Tokyo。
- 集計表は日ごとに1行を加算するため、取得が同時に多いと行の lock を待つ。小規模検証の規模では問題にならない。
- 検証（ローカル DB）:
  - `invitation_hints.test.sql` 30件と、既存の全 pgTAP（認証23、自動提案75、暇29、友達38、お誘い46、お誘いの通知13、お誘いの origin 13、通知39、ブロック・通報65）が通った。
  - 既存の行が未確認のまま残り、移行後のプロフィールが確認済みになることを、スキーマを複製した一時の DB に移行前のプロフィールを置いてから migration を当てて確かめた。
  - Worker の typecheck とテスト（73件、うちヒント3件）が通った。
- 未実施: STG への適用。

## 実装の記録（2026-12-06、タスク3.2）

- `InvitationHints/Presentation/View/AvailabilityMeaning.swift` に、一文・5行の説明（`AvailabilityMeaning`）と、それを開く `AvailabilityMeaningInfoButton`、一文と i ボタンの `AvailabilityMeaningLine` を置いた。説明の描画は `InfoButton` のポップオーバー（`InfoPopover`）を使い、専用の View は作らなかった（同じ見た目の重複を避けるため）。
- 置き場所: 登録前画面、暇の登録画面（「暇時間は非公開」と参加OKでない旨の2行を置き換え）、予定タブの「あなたの暇」の見出し（i ボタンだけ）、時間軸の暇の詳細（公開設定の行の代わり）。
- 「非公開」と公開設定の表示を外した: `AvailabilityVisibility.title`・`explanation`・`systemImage`、時間軸の鍵のアイコンと読み上げ、編集画面の未使用の公開設定の区分、`非公開で登録` の操作名（「暇を登録」）、Siri の確認画面の公開設定の選択、お誘い作成画面の競合時の公開設定の選択。保存値の `visibility` は送り続ける。作成画面の競合では、つながる既存の暇の値を送り、カテゴリを選ばない人のために「なし」の選択を加えた。
- 登録画面の統合確認の文を「重なる暇と設定が異なります」に改めた。保存値の違いだけでも確認は出るが、選べるのはカテゴリだけになる。判定は変えていない。
- 検証: Swift Testing 296件が通った（アプリの Swift の文字列に「非公開」が残らない検査を含む）。i ボタンは既存の `InfoButton`（44pt の枠、読み上げ名「暇の伝わり方の説明」）。Simulator（iPhone Air、デモ）で登録前画面・シート・予定タブ・登録画面・作成画面の送信前の説明を確かめた。
- 未実施: 作成画面の競合の区分（「なし」の選択）の Simulator での表示、VoiceOver の実読み上げ。

## 実装の記録（2026-12-06、タスク3.3・3.4）

- ヒントの状態は、設計の `invitationHints: HintSnapshot?` を、持ち主と世代を持つ子の Reducer `InvitationHintFeature`（`AppFeature.State.invitationHints`）にした。自動提案と同じく、サインイン・フォアグラウンド・デモ開始で持ち主を有効にし、有効な間だけ取り直す。古い世代と別の持ち主の結果は捨て、取得中の要求は新しい要求で取り消す。失敗では `snapshot` を nil にし、区分を出さない。
- 取り直す契機: ホームの表示、引き下げ、フォアグラウンド、暇の登録・削除、お誘いの作成・返事・取消、友達の変更（自動提案の再取得と同じ箇所 `refreshMatching`）。
- ホームの投影は `HomeDashboard.Section.invite(matchHints:candidates:)`。「いつ？」の候補は `HomeDashboard.inviteCandidates` で、選んだ友達のヒントを先頭に置く。選択の照合（`reconcile`）と作成画面の候補も同じ関数で作り、ヒントの時間が照合で外れないようにした。
- ヒントを押すと、その友達1人とヒントの時間を選ぶ（`HomeInviteSelection.selectHint`）。ヒントの候補は開始を次の15分へ切り上げた区間で、作成画面は同じ候補を選んだ状態で開く。
- `HostingDraft.origin`（`.manual`・`.hint`）は、作成画面の時間がヒントの候補のまま（id と区間が一致）送られたときだけ `.hint` にし、`BackendHostingAdapter` は `.hint` のときだけ `origin: "hint"` を送る。
- 検証: Swift Testing 305件が通った。投影（件数に数えない、候補の先頭）、状態（失敗、古い結果、別の持ち主）、選択と変更、ヒントの消失で時間を外す、再取得の契機、アカウント境界での破棄、作成画面の初期選択、origin の有無。
- 未実施: Simulator での「合いそう」の区分・i ボタン・読み上げの確認（デモのヒントを作るタスク3.6の後に行う）。
- 3.5: `AvailabilityMeaningPrompt` は `InvitationHintFeature` の状態（`promptPresented` ほか）で出す。`acknowledged == false` を受け取ったとき、その持ち主で1度だけ出し、「わかった」で確認の API を呼ぶ。成功まで閉じず（下へ引いても閉じない）、失敗は文と同じボタンで再試行する。成功後にヒントを取り直す。Reducer テストが通った（全306件）。

## 実装の記録（2026-12-06、タスク3.6）

- デモの友達の暇: りく（明日の開始から2時間。りくから届いたお誘いと重なるためヒントにならない）、さくら（開始の1時間前から4時間）、ゆい（開始の1時間後から3時間）。開始は「次の15分 + 24時間」。ヒントの応答は `HimatchPrototypeScenario.hintSnapshot()` が DB の関数と同じ規則（15分への切り上げ、1時間以上、24時間で切る、募集中のお誘いと重なる候補を飛ばす、友達ごとに最も早い1件）で作る。
- シナリオの時計を注入できるようにし、`reset` も同じ時計を使う（テストの時計と実時間がずれてヒントが空になった不具合を直した）。
- デモでは `InvitationHintEffects.routingDemo` でシナリオの応答へ切り替える。ホームのデモの提案の操作を外した。シナリオ内の自動提案の処理は、iOS から自動提案を消すタスク4.3で消す（ios-safety-settings 7 に依存するため）。
- 検証: Swift Testing 308件が通った（ヒントの一覧、ヒント → お誘い → デモの友達の参加OK、送信後にさくらのヒントが消えること）。Release ビルドのバイナリにデモの型が含まれないことを `nm`・`strings` で確かめた（Debug では検出されることも確かめた）。
- Simulator（iPhone Air、Debug）: デモで「合いそう」にさくら・ゆいが出ること、i ボタンのシートの2行、さくらを押すと友達1人と「さくらさんも空いていそう」が先頭で選ばれることを確かめた。VoiceOver の読み上げは未実施（タスク5）。
- 気づいた点: 「いつ？」で、ヒントの候補と同じ区間の「あなたの暇」の候補が並ぶ。誤りではないが重複に見える。整理するかはタスク5の確認で判断する。（タスク5で、同じ区間のあなたの暇を出さないことにした。下記）

## 実装の記録（2026-12-06、タスク4.1）

- `202612070005_remove_automatic_scheduling.sql`: 前提（通知とブロックの表があり、旧ガードと旧通知トリガーがない）を確かめ、満たさなければ例外で止める。共通のロックを取り、8つのラッパーを消して `<name>_before_scheduling` を元の名前へ戻す。権限は、消す前のラッパーの `anon`・`authenticated`・`service_role` の実行権限をそのまま移す（`authenticated` だけが実行でき、`hosting_create` は service role も実行できない現状を保つ）。トリガー12個、`public.automatic_scheduling_*` と `private.scheduling_*` の関数、`private.scheduling_*` の表を消す。表は cascade を使わず1文で消し、想定外の依存があれば止まるようにした。
- 旧経路を確かめていた pgTAP を改めた: `automatic_scheduling.test.sql` を削除し、`hosting_invitation_notification.test.sql`（旧端末登録・旧スナップショット・旧通知表の3件）と `safety.test.sql`（旧ガードの不在・旧判定・旧 RPC の委譲の7件）から、消えた対象を参照する検査を外した。旧経路の扱い（notification 要件8.5、backend-safety 要件8.4）は「削除まで」の約束で、この削除で役目を終える。
- 検証: ローカル DB に未適用の migration（202612060001〜202612070005）を順に当て、全 pgTAP が通った（認証23、暇29、友達38、お誘い46、お誘いの通知10、お誘いの origin 13、ヒント30、通知39、削除30、ブロック・通報58）。前提の検査は、通知の表がない状態と旧通知トリガーが残る状態で止まることを一時の検査で確かめた（移行前の状態は CI の pgTAP では作れないため、リポジトリに置かない）。
- STG への適用は未実施（配備の許可を得てから行う）。

## 実装の記録（2026-12-06、タスク4.2）

- Worker の `AutomaticScheduling` モジュール、tick、`*/15` の cron（`wrangler.jsonc` の staging・production と `scripts/verify.mjs` の期待値）を消した。定期処理は通知の配送（毎分）だけで、ほかの cron は「Unknown scheduled task.」で失敗させる。
- 旧経路 `/v1/automatic-scheduling` とその配下は消し、未定義の経路として 404 になる（当初置いた 410 の終了応答は、後の決定で削除した。下記4.3）。
- `apps/backend/README.md`、`docs/operations/notification.md` の cron の記述、`docs/operations/automatic-scheduling.md`（履歴の注記）、`docs/README.md` の一覧を改めた。`docs/architecture/api-contracts.md` ほかの文書の全体の同期はタスク5で行う。
- 検証: `tsc --noEmit`、Worker のテスト 61件、health smoke 3件、`node scripts/verify.mjs` が通った。STG への配備は未実施（削除の migration の後に配備する）。

## 実装の記録（2026-12-06、タスク4.3）

- iOS の `AutomaticScheduling` モジュールとテスト、設定シートの自動提案の区分、提案してよい友達の画面（`ProposalPermissionPicker*`、`ProposalSettingsSection`）、お知らせの「自動提案と予定」「終了した提案」、友達プロフィールの許可の行と予定、ホーム・カレンダー・予定タブの自動提案の予定、DEBUG デモ、端末に残る旧通知設定キーの移行処理を削除した。友達の解除と退会の文言から自動提案を外した。
- ユーザーの指示[^user-no-backcompat]で、Backend の 410 終了応答（`AutomaticSchedulingEndedRoutes.ts`）も削除し、要件7.5を「未定義の経路と同じ 404、5xx にしない」へ改めた。旧クライアントが異常終了しない点は変わらないため、要件の承認は維持した。
- i ボタンの説明は、ユーザーの指示[^user-info-popover]で下からのシートをやめ、ボタンの近くの小さなポップオーバー（`presentationCompactAdaptation(.popover)`、幅300pt、内容の高さ）にした。説明の内容は変えていない。`AvailabilityMeaningSheet.swift` を `AvailabilityMeaning.swift` に改名した。
- 検証（XcodeBuildMCP が使えないため xcodebuild CLI と iOS Simulator ツール、iPhone Air）: ビルドと iOS テスト 289件が通った。検索で自動提案の型・画面・文字列が残らないことを確かめた（「自動提案」が出ないことの検査だけが残る）。Simulator で、登録前の説明と「合いそう」の i ボタンがポップオーバーで全行見えること、友達プロフィールに提案の行がないこと、設定がアカウント・安全・サポート・アプリ情報だけになることを確かめた。Worker のテスト 61件、`tsc --noEmit` が通った。

## 実装の記録（2026-12-06、タスク5）

- 通しの確認（XcodeBuildMCP が使えないため xcodebuild CLI と iOS Simulator ツール）:
  - ローカル DB に未適用の migration（202612060001〜202612070005）を順に当て、全 pgTAP 316件が通った（認証23、暇29、友達38、お誘い46、お誘いの通知10、お誘いの origin 13、ヒント30、通知39、自動提案の削除30、ブロック・通報58）。
  - Worker: `tsc --noEmit`、テスト61件、`node scripts/verify.mjs` が通った。
  - iOS: テスト290件が通った。
  - Simulator（iPhone Air、iPhone 17）のデモ: 友達あり開始 →「合いそう」のさくらさんを選ぶ →「いつ？」の先頭に「さくらさんも空いていそう」→ 作成画面が友達と時間を選んだ状態で開く → 送信 →「お誘い中」に返事待ち → デモの参加OKで「さくらさんが参加OK」と参加OK 1人。送ったお誘いと重なるさくらさんのヒントは「合いそう」から消えた。
- 判断: 「いつ？」でヒントと同じ区間の「あなたの暇」が並ぶ重複は、同じ選択肢が2つに見えるため、ヒントを残してあなたの暇を出さないことにした（`TimeCandidatePolicy`、テスト1件）。区間の違う暇と固定の候補は残る。画面の簡潔さの方針に沿い、要件4.3に但し書きを加えた。選べる時間は減らないため、要件の承認は維持した。
- 文書: 評価のビューの読み方と小規模検証の質問を [お誘いのヒントの評価と検証](../../../docs/operations/invitation-hints.md) に、API 契約を `docs/architecture/api-contracts.md` に、iOS の構成を `docs/architecture/ios-architecture.md` と `apps/ios/README.md` に反映した。
- 未実施: VoiceOver の読み上げの確認（このセッションの Simulator ツールでは VoiceOver を操作できない。行は `accessibilityElement(children: .ignore)` と `MatchHintSection.spokenLabel`（名前・日時・「空いていそう」の1文）で1要素にしており、文の組み立てはテストで確かめたが、実際の読み上げは聞いていない）。STG への適用・配備と実機の確認は許可を得てから行う。小規模検証は未実施で、質問だけを用意した。

## STG への配備の記録（2026-12-06）

- PR #25 の merge（`2b4875f`）で Backend CD（staging、run 47643558713）が成功した。staging の DB に `202612070001`〜`202612070005` が順に当たり、リモートの migration 履歴がローカルと一致した。Worker の cron は `* * * * *`（通知の配送）だけになった。`/healthz` の smoke が通った。
- 外からの認証なしの確認: `/healthz` は 200。`/v1/invitation-hints`、`/v1/invitation-hints/acknowledgement`、`/v1/safety/blocks`、`/v1/safety/reports`、`/v1/notifications/device` は 401 で `private, no-store`。旧 `/v1/automatic-scheduling/*` は未定義の経路と同じ 404。
- 未実施: サインインした2アカウントでのヒント・お誘い・参加OK、通知、ブロック・通報の確認（実機と Apple のサインインが要る）。production への適用は STG の確認の後に別途判断する。

## STG のサインインした2アカウントでの確認（2026-12-13）

- 環境: main `ebddb09` の Debug ビルド、iPhone 17 Simulator 2台、STG。サインインは [ios-staging-test-accounts](../ios-staging-test-accounts/research.md) の DEBUG 限定のテストユーザーで行った。
- 成功: 友達の A・B が同じ区間（今日 1:15〜3:15）に暇を登録すると、A のホームの「合いそう」に「QAB 今日 1:15〜3:15 空いていそう」が出た。押すと友達1人と「QABさんも空いていそう」が先頭で選ばれ、作成画面がその友達と時間で開いた。送信後、重なるヒントは「合いそう」から消えた。
- 成功: B の「やること」とお知らせのバッジにお誘いが届いた。B の参加OKは、A の引き下げによる更新の後に「QABさんが参加OK」と「参加OK 1人」として出た。
- 成功: B が A のプロフィールから通報すると受付番号が出た。ブロックすると、双方の友達一覧から相手が消え、A のお誘いから B の参加OKが消えた（backend-safety 要件2.3・3.3）。設定「ブロックした人」から解除できた。
- 未確認: ブロック後にヒントの対象から外れること（送ったお誘いと重なるため、ブロック前にヒントが消えていた）。プッシュ通知の配信（実機が要る）。VoiceOver の読み上げ。

## Rust 版の STG 確認（2026-12-13）

[Simulator 2台](../ios-staging-test-accounts/research.md) で 14:00〜16:00 の重なりから A が B を誘い、B が後半のみ参加すると、A に 15:00〜16:00 と表示された。ブロックと通報の変更は旧版だけで確認している。

## 変更記録

- 2026-12-29: ユーザーが要件 4.4 の変更を承認した。
- 2026-12-25: ヒントがないときに区分の代わりに出す暇の登録の案内（ios-first-match-flow 4.10・4.11）への参照を要件 4.4 と設計に加えた。要件の承認を外した。ヒントの対象・計算・取得は変えていない。
- 2026-12-13: 未リリース中に Backend を Rust へ置き換える依頼に合わせ、[実装](../../../apps/backend/src/hints.rs) と [ルーター](../../../apps/backend/src/router.rs) に設計と作業項目を同期した。日次集計があるため取得ごとの RPC を1回に保つ。公開項目、UTC への変換、未確認時の空の一覧を検査する。切替前と Rust 版の STG 検証を分けて記録した。

- 2026-12-13: STG のサインインした2アカウントで、ヒント・お誘い・参加OK・通報・ブロックを確かめた。
- 2026-12-06: STG へ配備し、CD と認証なしの経路を確かめた。サインインした確認は未実施。
- 2026-12-06: タスク5のローカルの確認と文書を行った。ヒントと同じ区間のあなたの暇を出さないことにし、要件4.3・設計を同期した。VoiceOver・STG・実機・小規模検証は未実施。
- 2026-12-06: タスク4.3を実装した。Backend の旧経路の 410 を削除し、要件7.5・設計・タスク4.2を同期した。i ボタンをポップオーバーにした。

- 2026-12-06: タスク4.2を実装した。
- 2026-12-06: タスク4.1を実装し、ローカルの pgTAP で確かめた。旧経路を確かめていた pgTAP を改めた。
- 2026-12-06: タスク3.6を実装し、タスク3.3の Simulator の確認を行った。VoiceOver の読み上げの確認をタスク5へ移した。

- 2026-12-06: タスク3.3（Simulator の確認を除く）、3.4、3.5を実装した。

- 2026-12-06: タスク3.2を実装し、ios-first-match-flow タスク12.4を同じ変更で満たした。ios-availability の brief・設計・タスク4の公開設定の記述を同期した。

- 2026-12-06: タスク1・2を実装し、ローカルで確かめた。友達の取り出しに索引を加えた。
- 2026-12-06: 設計を生成した。上記の設計判断を記録し、未決事項を解消した。ユーザーの指示（UI が文字だらけにならないよう i ボタンを使う）で、要件 4.6・6.1 を短い一文と i ボタンの形へ改めた。意味の範囲（何を説明するか）は変えず、置き方だけを変えたため、要件の承認は維持した。
- 2026-12-06: 新設。automatic-friend-scheduling を置き換える。

[^user-invite-hints]: 2026-12-06 の会話での検討と決定。
[^user-no-backcompat]: 2026-12-06 の指示。API は未公開のため後方互換性は不要で、古い処理はノイズになるので削除してよい。
[^user-info-popover]: 2026-12-06 の指示。i ボタンは下から出さず、デッドスペースの少ないウィンドウで出す。

## 友達の暇を見せる変更（2026-12-31）

- 根拠: ユーザーの依頼「暇は友達であれば分かるように修正してほしい」。登録した暇の日時を、承認済みの友達全員に見せると解釈した。
- 確認を別の列にした理由: 登録済みの暇は「重なる時間だけが伝わる」という説明のもとで登録された。以前の確認を流用すると、説明より広く見せることになる。
- 双方の確認を条件にした理由: 規則が1つで済み、「自分は見せずに相手の暇だけ見る」状態を作らない。
- お誘いを送ると候補時間が本人の暇に入る既存の仕様により、お誘いの時間もほかの友達に見える。相手や内容は見えない。説明に明記した。
- 参加OKした時間は暇から引かれないため、ほかの友達には空いているように見える。予定の確定（plan-confirmation）と合わせて見直す。
