---
type: Research
title: "iOS 安全機能・設定調査"
description: "Apple審査、削除、Push、Privacy Label とクライアント境界の調査"
status: stable
sources:
  - id: apple-review-guidelines
    resource: https://developer.apple.com/app-store/review/guidelines/
    title: App Review Guidelines
  - id: apple-account-deletion
    resource: https://developer.apple.com/support/offering-account-deletion-in-your-app
    title: Offering account deletion in your app
  - id: apple-token-revoke
    resource: https://developer.apple.com/documentation/technotes/tn3194-handling-account-deletions-and-revoking-tokens-for-sign-in-with-apple
    title: Handling account deletions and revoking tokens
  - id: apple-app-privacy
    resource: https://developer.apple.com/app-store/app-privacy-details/
    title: App privacy details
kiro:
  depends_on:
    - docs/product/overview.md
    - docs/operations/ci-cd.md
---

# 調査と設計判断

## Summary

- UGC / social services はフィルタ、通報と適時対応、悪質ユーザーのブロック、公開連絡先が必要。
- アカウント作成を提供する場合、アプリ内削除開始が必要。受付と完了を分けられる。
- Push をアプリ利用の必須条件にできず、機密情報を通知へ含めない。
- social graph は端末 Contacts 権限を使わなくても Privacy Label の Contacts に含まれる。

## Design Decisions

### Decision: 通報とブロックを別コマンドにする

- **Rationale**: Apple 要件と利用者の即時安全を独立して満たし、一方を他方の必須条件にしない。

### Decision: 削除を長期状態として扱う

- **Selected Approach**: accepted 後にアクセス停止し、外部 token revoke と削除ジョブは再試行可能な status とする。
- **Rationale**: Apple 失効が一時失敗しても削除要求を履行し、受付と完了を誤認させない。

### Decision: Push は opaque hint に限定する

- **Rationale**: 受信箱を正本にし、通知拒否とロック画面露出を安全に扱う。

## Risks & Mitigations

- UIだけの block で安全を誤認 — block preview / confirm の Backend 契約を明記する。
- 仮の問い合わせ URL が審査へ出る — release 前に構成値を検証し、未設定を合格させない。
- 削除受付後の復帰 — client session を即時無効化し、status 参照だけを別契約にする。

## References

- [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)
- [Account deletion](https://developer.apple.com/support/offering-account-deletion-in-your-app)
- [Sign in with Apple token revoke](https://developer.apple.com/documentation/technotes/tn3194-handling-account-deletions-and-revoking-tokens-for-sign-in-with-apple)
- [App privacy details](https://developer.apple.com/app-store/app-privacy-details/)

## 実装の記録（2026-12-06、タスク7）

- `SafetyRepository`（port）、`BackendSafetyAdapter`、owner 付きの `SafetyEffects`、`SafetyFeature`、表示の `SafetyPresentation` を作った。旧 Prototype の通報（任意補足つきのシート）とブロック確認、`ReportReason`・`ReportReceipt` は削除した（API 未公開のため互換は持たない）。
- 通報の理由は backend-safety の `spam`・`harassment`・`other` の3つで、確認ダイアログから選ぶ。受付番号は operationID（UUID）の先頭8桁を大文字で表示する。operationID の全体はサーバーの行に一意に保存され、運営の照会は前方一致で引ける（表示を短くするための省略で、別の番号は作らない）。
- 通報とブロックは友達プロフィールと届いたお誘い（返事の画面の「…」から）でできる。お誘いからの通報は `hostingId` を付け、返事の画面を閉じてから結果を出す。通報の完了から続けてブロックできる。
- 結果の表示は面ごと（`.main` はルート、`.settings` は設定シート）に分け、シートと警告の重なりを避けた。通信の結果が分からないときは同じ operationID を保持して「もう一度」で再送する。ブロック・解除の完了後に友達・お誘い・ヒントを取り直す。401 はサインインし直しへ送る。
- ブロックした人の一覧と解除は設定の「安全」から開く。解除しても友達関係と以前のお誘いは戻らないことを確認で示す。
- 検証（XcodeBuildMCP が使えないため xcodebuild CLI と iOS Simulator ツール）: Adapter の URLProtocol テスト、Reducer のテスト5件、App の結合テスト3件を含む iOS テストが通った。Simulator のデモで、通報 → 受付番号 → ブロック → 友達から外れること、ブロックした人の一覧から解除して「解除しました」が出ることを確かめた。実 Backend・STG での確認は未実施。

## Change Log

- 2026-12-28: ユーザーの決定で、公開ページの置き場所を GitHub Pages から beyond-labo.com（Cloudflare）へ変えた。ホストは `aimano.beyond-labo.com` とし、招待ページ専用の `invite.beyond-labo.com` と、バックエンドの公開時期から切り離した。プライバシーポリシーの委託先から GitHub を外し、公開ページの配信を Cloudflare に加えた。
- 2026-12-31: お誘いの内容を自由に書けるようにする依頼に合わせ、6.1 の自由入力に加えた。招待された人はお誘いから主催者を通報でき、運営は通報の一覧で内容を確認できる。
- 2026-12-25: 問い合わせ先をフォームとし、規約・プライバシーポリシー・コミュニティルールの文面と公開（運営者の表示は beyond-labo、置き場所は GitHub Pages（2026-12-28 に変更）、返信は1週間以内が目安、問い合わせの保存は対応後1年）をユーザーが承認した。設定とサインイン画面の押せない項目をリンクにし、開発者向けの注記を消した（[#33](https://github.com/beyond-labo/free-time-matching/issues/33)）。要件 4.1・4.3 と ios-app-foundation の登録前の到達は変えていない。設計は URL の置き場所と検査を具体化しただけで、契約は変えていないため承認を維持した。文面が前提とする運用のうち、通報に気づく仕組み（#38）、利用停止の機能、受付記録と通報の自動削除は未実装。
- 2026-12-06: タスク7を実装した。
- 2026-12-06: 設計とタスクの自動提案の記述を、[invitation-hints](../invitation-hints/design.md)・[notification](../notification/design.md)・[backend-safety](../backend-safety/design.md) の設計へ同期した。冒頭の第一段階での適用を改め、本文の自動提案の前提を外した。通報・ブロックの接続先を backend-safety の `/v1/safety` とし、`BackendSafetyAdapter` とタスク7を加えた。端末の通知のオン・オフ・許可・登録は notification へ移し、この仕様の通知設定はリマインダーだけにした。
- 2026-12-06: ユーザーの決定（自動提案をお誘いのヒントに置き換え、通知とブロック・通報を独立させる。[roadmap](../../steering/roadmap.md)）に合わせて要件を同期した。根拠と新しい正本は [invitation-hints](../invitation-hints/requirements.md)、[notification](../notification/requirements.md)、[backend-safety](../backend-safety/requirements.md)。ユーザーが同期の内容を承認した。設計とタスクの自動提案の記述は未同期で、次の設計工程で扱う。

- 2026-09-21: アカウント削除をPrototype受付から、fresh Apple再認証、Backend token revoke、Supabase Auth hard deleteへ接続する方針へ更新。初版は同期処理とし、失敗はactionRequiredでアクセス停止を維持する。独立レビュー後、送信前operation IDのKeychain保存、曖昧結果の同一ID再送、accepted / processing表示、Keychain・sign-out失敗時の安全側遷移を追加した。
- 2026-09-20: ユーザー提示内容を Apple 公式資料と照合し、新規仕様へ反映。

## 2026-10-30 第一段階への同期

ユーザーの自動提案・双方OKによる確定への変更に基づき、自動提案・予定と友達プロフィールの定型通報/ブロックを実Backendへ接続する。匿名相手は提案IDから解決する。既存Prototypeの任意補足やblock一覧を実保存・実提供されたと表示しない。ブロック/退会でpendingと未来予定を停止する。通知許可・device登録とAPNs配送はAutomaticScheduling/Notificationへ委譲する。
新機能と関連受け入れ条件は [自動予定成立仕様](../automatic-friend-scheduling/requirements.md) を参照する。既存完了を新機能の証拠に流用せず、実装・検証証拠は同仕様のresearchへまとめる。

## 匿名2人契約の安全操作への移行（2026-11-03）

新しい第一段階は匿名の2人提案を含み、相手や影響予定IDを先に開示する旧Prototypeの件数/version previewを実APIへ移さない。固定の効果（関係解除・新規停止・pendingと未来予定取消）を確認し、その同じ効果をサーバーの最新状態へ原子的に適用する契約へ置換した。通報・ブロックは別操作とし、運営向け通報受付は成功したoperationIDをDB行へ一意保存して受付番号とする。これは新しい製品境界のプライバシー設計であり、旧Prototypeの状態を実Backendの証拠に使わない。
