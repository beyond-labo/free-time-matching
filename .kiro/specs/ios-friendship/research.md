---
type: Research
title: "iOS 友達関係調査"
description: "友達状態、コード秘匿、隣接機能境界の設計判断"
status: stable
sources:
  - id: apple-app-privacy
    resource: https://developer.apple.com/app-store/app-privacy-details/
    title: App privacy details
kiro:
  depends_on:
    - docs/product/overview.md
    - docs/architecture/api-contracts.md
    - .kiro/specs/backend-hosting/requirements.md
---

# 調査と設計判断

## Summary

- 友達グラフをサーバー保存する場合、Privacy Nutrition Label の Contacts に含まれ得る。
- コードエラーはクライアントでも分類を潰し、存在探索の手掛かりを表示しない。
- Safety と Hosting は delegate で接続し、Friendship が横断挙動を所有しない。

## Design Decisions

### Decision: 単一の関係状態を投影する

- **Selected Approach**: pendingIncoming / pendingOutgoing / friends を同じ ID と version を持つ状態から表示する。
- **Rationale**: 競合時に複数リスト間の二重所属を防ぐ。
- **現在の形（2026-12-24）**: 状態遷移は Backend が持ち、iOS は応答の `FriendshipSnapshot` で全体を置き換える。二重所属は Backend の制約で防ぐ。

### Decision: コード失敗を共通表示にする

- **Rationale**: 無効、期限、存在、ブロックの差を利用者探索へ使わせない。

### Decision: 解除の案内は、端末に見えるお誘いだけで決める（2026-12-24）

- **Context**: Requirement 3.4 は「その友達との募集中のお誘いがある」ときの説明を求めるが、ホスト向けの投影は参加OKした人だけを返し、未回答者と辞退者を返さない（backend-hosting 3.3、`BackendHostingAdapter` も `friends` を空にする）。
- **Selected Approach**: 参加OKと受け取ったお誘いは個別に案内し、それ以外の自分の募集は、招待済みと断定しない一般の説明と予定タブへの案内にする。
- **Alternatives**: 招待先をホストへ返す API の追加は、未回答・辞退を推測させない既存の公開範囲を変えるため採らない。送信時の招待先を端末に保存する案は、別の端末や再インストールで欠けるため採らない。

### Decision: 友達の Reducer を分けない（2026-12-24）

- **Rationale**: 旧設計の `FriendsListFeature` / `AddFriendFeature` / `FriendProfileFeature` は作られておらず、実装は `AppFeature` と `AppView.swift` にある。分割は要件を満たすのに要らないため、設計を実装に合わせた。

## Risks & Mitigations

- Prototype がコードの安全性を証明してしまう — UI 契約のみと文書化し、Backend 要件を別途必要とする。
- Release の旧 `Production Placeholder` へ戻る — 既存の実 Backend Adapter 注入を維持し、最初は STG、DEBUG デモだけ Prototype を使う。
- 解除で予定が消えると誤認する — DEBUG Prototype では別操作のデモを維持し、Release では確定予定が未接続のため表示しない。

## Change Log

- 2026-12-28: タスク 3.4 を実装した。照会の結果に照会したコードを付け、届いた時点の入力と違う場合とシートが閉じている場合は候補にしない。設計から「未実装」と修正前の説明を外した。要件・契約・設計の意味は変えていないため、承認は維持する。Reducer test は `ConfirmedFriendRequestTests`。
- 2026-12-24: 承認済みの要件と main（145946d）の実装を照合し、設計とタスクを直した。要件の意味は変えていない。コードの照合だけで、ビルド・Simulator・STG での確認はしていない。
  - 設計にあって実装にない名前（3つの Feature、`FriendshipUseCase`、`FriendshipPolicy`、`FriendPlanProjection`、`openPlan`）を外し、実際の配置に合わせた。対応表に抜けていた 3.6 を加えた。
  - 要件を満たしていない実装を3件見つけ、未完了タスクにした。読込の失敗時にも空の文言が出る（1.3、タスク 3.3）。照会中に入力を変えると確認した相手と別の相手へ申請し得る（2.2、タスク 3.4）。解除の確認に、ヒントでの共有の停止と募集中のお誘いの扱いがない（3.3・3.4、タスク 4.1）。
  - タスク3は 1.3 と 2.2 の一部を証明しないため未完了に戻し、完了分を 3.2 に分けた。4 と 5 も、残りの作業が分かる単位に分けた。友達グラフの申告（4.3）は、引き継ぎ先の文書に記載がないことを確認した。
  - 招待コードの「無効化」（2.1）は、再発行で以前のコードを失効させることで満たすと解釈した。
  - 範囲外の気づき：友達の読込に失敗したとき、ホームは友達が0人のときと同じ案内を出す（`HomeDashboard`、ios-first-match-flow の所有）。
- 2026-12-13: 同じ確認の F2（共有した招待にアプリを開く経路がない）を受け、Requirement 2.5（招待リンクからコード入力済みで確認へ進む）を加えた。根拠は [使用感と価値までの導線の課題](../../../docs/testing/qa-ux-audit-2026-12-13.md) と、ユーザーの指示（2026-12-13「F2 を修正して」）。要件の意味が変わったため要件の承認を外し、再承認を待つ。設計に `InviteLink` を加え、タスク 3.1 として実装した。共有文はホーム・友達タブ・シートで同じにした（友達タブはコードだけだった）。ユニバーサルリンクは Apple Developer 側の Associated Domains の有効化が要るため未対応とし、URL スキームと Worker の招待ページで開く。
- 2026-12-13: STG の2アカウントでの確認（[使用感と価値までの導線の課題](../../../docs/testing/qa-ux-audit-2026-12-13.md) の F1）で、日本語キーボードの入力や共有文の貼り付けでコードが必ず失敗することが分かった。入力欄に英数字キーボードの指定がなく、送信前の正規化もなく、Backend は書式を厳密に照合していた。設計の `InviteCodePolicy` に正規化と入力欄・失敗時の扱いを加えて実装した。要件 2.2・2.3 の意味は変えていないため、要件の承認は維持する。
- 2026-12-06: 設計とタスクの自動提案の記述を、[invitation-hints](../invitation-hints/design.md)・[notification](../notification/design.md)・[backend-safety](../backend-safety/design.md) の設計へ同期した。冒頭の第一段階での適用を改め、本文の自動提案の前提を外した。友達プロフィールの「提案してよい友達」の表示と入口を外した。
- 2026-12-06: ユーザーの決定（自動提案をお誘いのヒントに置き換え、通知とブロック・通報を独立させる。[roadmap](../../steering/roadmap.md)）に合わせて要件を同期した。根拠と新しい正本は [invitation-hints](../invitation-hints/requirements.md)、[notification](../notification/requirements.md)、[backend-safety](../backend-safety/requirements.md)。ユーザーが同期の内容を承認した。設計とタスクの自動提案の記述は未同期で、次の設計工程で扱う。

- 2026-09-27: Brief の旧「Release は空の Placeholder」という着手前説明を、既存の Backend Friendship Adapter 接続と今回のプロフィール招待導線に合わせて更新した。
- 2026-09-27: 予定の最終確定が今回対象外で実 Backend にないため、友達プロフィールの確定予定投影・離脱導線を DEBUG Prototype fixture に限定した。根拠は承認済み計画と ios-app-integration の現行契約。
- 2026-09-26: 友達プロフィールからの「誘う」は、友達IDを渡すだけでなく、Hosting の共通時間軸でその友達を選択済みにする契約へ更新した。根拠はユーザーが承認した招待UI計画。

- 2026-09-20: ユーザーの友達追加・管理・公開制約を新規仕様へ反映。
- 2026-09-23: `BackendFriendshipAdapter`、友達状態の Reducer/UI、旧 session 応答の破棄、手動再読込、権限喪失時の詳細画面 dismiss を実装。署名検査 13 件と Swift Testing 33 件を iPhone 17 Pro Max Simulator で確認。STG 実アカウント smoke は未実施。
- 2026-09-23: 実装依頼と `Production Placeholder` の調査に基づき、`backend-friendship` を上流に追加し、最初の内部 TestFlight は STG の実 Backend へ接続する方針に更新。

## 2026-10-30 第一段階への同期

ユーザーの自動提案・双方OKによる確定への変更に基づき、友達別の自動提案許可はAutomaticSchedulingの設定を表示・更新する。友達承認を許可に読み替えない。関係解除で許可とpendingを失効させ、確定予定は暗黙に消さない。通報・ブロックは実APIへ委譲する。
新機能と関連受け入れ条件は [自動予定成立仕様](../automatic-friend-scheduling/requirements.md) を参照する。既存完了を新機能の証拠に流用せず、実装・検証証拠は同仕様のresearchへまとめる。

## はじめての予定動線への同期（2026-11-08）
- 2026-11-08: [ios-first-match-flow](../ios-first-match-flow/requirements.md) の要件改訂（自動提案を主軸、手動のお誘いを副経路）に伴い、友達一覧・プロフィールからの誘い先を時間軸からお誘い作成画面へ変えた（Requirement 3.6）。自動提案の友達別許可は変えていない。要件の意味が変わったため要件以降の承認を外し、再承認を待つ。
- 2026-12-05: [ios-first-match-flow](../ios-first-match-flow/requirements.md) Requirement 14.7・14.8 の承認と実装に合わせ、Requirement 3.1 と概要の友達別許可を、友達プロフィールのスイッチから「提案してよい友達に入っているか」の表示と選択画面への入口に改めた。許可の正本と失効規則は変えていない。根拠は同仕様の要件と `FriendDetailView` の実装。設計・タスクの承認は引き続き未承認で、再承認はユーザーの判断を待つ。

## 再承認（2026-12-05）

ユーザーの指示（2026-12-05「未解決事項も解消してください」）を受け、同日のホームの見直しへの同期内容を要件・設計・タスクの本文、main（8894069）の実装、検証結果と照合した。古い置き場所（ホームの提案行、設定タブ、友達ごとのスイッチ）の記述が残っていないことを確認し、要件・設計・タスクを承認した。未完了のタスクは未完了のまま残し、承認は実装完了や実機・STG での確認を示さない。同じ照合で、設計の「はじめての予定動線による変更」に友達プロフィールの許可トグルとホームの許可案内が残っていたため、選択画面への入口とホームに案内を置かない記述へ直した。
- 2026-12-13: 共有リンクのホストを API から招待ページ専用ホストへ分けた（`INVITE_BASE_URL`、STG は `https://invite-staging.beyond-labo.com`）。TestFlight の release では必須設定にした。要件 2.5 の意味は変わらない。
- 2026-12-13: Apple Developer で App ID の Associated Domains を有効にし、配布用 profile を再生成した（利用者が実施）。アプリに `applinks:` の entitlements を加え、ユニバーサルリンクで招待リンクから直接開けるようにした。要件 2.5 の意味は変わらない。
- 2026-12-30: 実機（iPhone 14、iOS 27.2.1、TestFlight 0.1.12）で、ブロックが完了した後も相手のプロフィールと操作が残った（要件 3.5 に反する）。画面側の `onChange` と `dismiss` に頼っていたため、開いているプロフィールを Reducer の `friendsPath` で持ち、友達から外れた時点で取り除くようにした。Simulator（iOS 27.2）では、直す前のコードでも、友達の取り直しの遅れを0〜600ミリ秒で変えた8回と STG の1回のいずれも再現せず、原因は確定していない。実機での再確認は次の TestFlight で行う。

- 2026-12-31: ユーザーの依頼「暇は友達であれば分かるように」に合わせ、友達の行と友達プロフィールに暇を出す（要件 1.2、3.1、3.2）。正本は [invitation-hints](../invitation-hints/requirements.md) Requirement 10。
