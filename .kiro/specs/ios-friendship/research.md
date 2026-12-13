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

### Decision: コード失敗を共通表示にする

- **Rationale**: 無効、期限、存在、ブロックの差を利用者探索へ使わせない。

## Risks & Mitigations

- Prototype がコードの安全性を証明してしまう — UI 契約のみと文書化し、Backend 要件を別途必要とする。
- Release の旧 `Production Placeholder` へ戻る — 既存の実 Backend Adapter 注入を維持し、最初は STG、DEBUG デモだけ Prototype を使う。
- 解除で予定が消えると誤認する — DEBUG Prototype では別操作のデモを維持し、Release では確定予定が未接続のため表示しない。

## Change Log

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
