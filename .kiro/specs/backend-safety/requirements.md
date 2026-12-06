---
type: Requirements
title: "Backend ブロック・通報の要件"
description: "ブロックの作成・解除・一覧と他機能への影響、通報の受付、既存データの移行"
status: draft
sources:
  - id: user-invite-hints
    resource: conversation://2026-12-06/invite-hints
    title: 自動提案をテーブルごと削除する決定
  - id: brief
    resource: ./brief.md
    title: Backend ブロック・通報 Brief
  - id: ios-safety
    resource: ../ios-safety-settings/requirements.md
    title: iOS 安全・設定要件
kiro:
  depends_on:
    - .kiro/specs/backend-safety/brief.md
    - .kiro/specs/ios-safety-settings/requirements.md
    - .kiro/specs/backend-friendship/requirements.md
    - .kiro/specs/backend-hosting/requirements.md
    - .kiro/specs/backend-user-account-management/requirements.md
---

# Requirements Document

## Introduction

ブロックと通報を、自動提案から独立した Backend の機能にする。友達関係、申請、招待コード、お誘い、お誘いのヒントは、この仕様のブロックの規則に従う。[^user-invite-hints]
既存のブロックと通報は引き継ぎ、自動提案を削除しても失われないようにする。

## Boundary Context

- **In scope**: ブロックの作成・解除・一覧、作成時の効果、ブロック中の拒否、秘匿、冪等性と競合、通報の受付、退会時の扱い、既存データの移行。
- **Out of scope**: 運営による通報の処理と是正、ブロック・通報の理由の自由入力、期限付きのブロック、iOS の画面（ios-safety-settings）、確定した予定への影響（plan-confirmation）。
- **Adjacent expectations**: 友達関係・申請・招待コードは backend-friendship、お誘いの招待と返事は backend-hosting、ヒントの対象は invitation-hints の既存の操作を使い、ブロックの判定をこの仕様から読み取る。アカウントの有効性は backend-user-account-management の正本を使う。

## Requirements

### Requirement 1: ブロックの作成

**Objective:** As a 利用者, I want 相手をブロックしたい, so that 以後その人との関係と誘いを止められる

#### Acceptance Criteria

1. When 認証済みの利用者が相手を指定してブロックを要求した, the Backend shall JWT の本人から相手へのブロックを保存する
2. The Backend shall 友達関係、友達申請、お誘い（主催または招待）のいずれかで接点のある相手だけをブロックできるようにし、友達関係が解除された後も、以前に接点のあった相手をブロックできるようにする
3. If 相手が自分自身、接点のない利用者、存在しない利用者である, the Backend shall ブロックを保存せず、理由を区別しない共通のエラーを返す
4. If 同じ相手をすでにブロックしている, the Backend shall 新たなブロックを作らず、成功として応答する
5. When ブロックを保存した, the Backend shall Requirement 2 の効果を同じトランザクションで適用する

### Requirement 2: ブロックの効果

**Objective:** As a ブロックした利用者, I want 相手との接点を止めたい, so that 相手から申請やお誘いが届かず、ヒントにも出ない

#### Acceptance Criteria

1. When ブロックを保存した, the Backend shall 2人の友達関係を解除する
2. When ブロックを保存した, the Backend shall 2人の間の未処理の友達申請を双方向とも取り消す
3. When ブロックを保存した, the Backend shall 募集中のお誘いで、一方が主催者で他方が招待先である招待を無効にし、招待先の参加OKを主催者の表示から取り除く
4. While ブロックが有効である, the Backend shall 2人の間の新しい友達申請、友達関係の成立、お誘いの招待を拒否し、相手の招待コードの解決を無効なコードと同じ共通のエラーにする
5. While ブロックが有効である, the Backend shall 2人を互いのお誘いのヒントの対象にしない
6. The Backend shall ブロックで本人と相手の暇を変更しない

### Requirement 3: 秘匿

**Objective:** As a 利用者, I want 誰が誰をブロックしたかを知られたくない, so that 安心してブロックできる

#### Acceptance Criteria

1. The Backend shall ブロックされた相手へ、ブロックされた事実、ブロックした人、日時を返さない
2. The Backend shall 第三者へ、ブロックの存在と、2人の関係が変わった理由を返さない
3. The Backend shall ブロックによる友達の解除、申請の取消、招待の無効化を、相手と第三者には通常の解除・取消・見送りと区別できない形で返す
4. The Backend shall ブロックと通報に関する全ての応答を `Cache-Control: private, no-store` で返す

### Requirement 4: 解除と一覧

**Objective:** As a 利用者, I want ブロックした相手を確認し解除したい, so that 誤ってブロックしても戻せる

#### Acceptance Criteria

1. When 利用者がブロック一覧を要求した, the Backend shall 本人がブロックした相手の表示名、アイコン、識別子だけを、新しい順に返す
2. When 利用者がブロックを解除した, the Backend shall そのブロックを削除し、友達関係、申請、招待を復元しない
3. While ブロックを解除した後である, the Backend shall 2人の間の新しい申請、招待コードの解決、お誘い、ヒントを通常どおり扱う
4. If 解除の対象のブロックがない、または本人のものではない, the Backend shall 理由を区別しない共通のエラーを返す
5. The Backend shall 相手が削除済みのブロックを一覧に返さない

### Requirement 5: 通報

**Objective:** As a 利用者, I want 迷惑な相手を運営に知らせたい, so that 是正を求められる

#### Acceptance Criteria

1. When 認証済みの利用者が相手と定型の理由（迷惑行為・嫌がらせ・その他）を指定して通報した, the Backend shall 通報者、相手、理由、日時を保存する
2. The Backend shall 友達関係、友達申請、お誘いのいずれかで接点のある相手を通報の対象にし、友達関係が解除された後も通報を受け付ける
3. Where 利用者がお誘いから主催者を通報した, the Backend shall そのお誘いの招待先である場合だけ受け付け、対象のお誘いを通報に記録する
4. The Backend shall 通報とブロックを独立に受け付け、通報だけで関係やお誘いを変更しない
5. The Backend shall 通報された相手と第三者へ、通報の事実と通報者を返さない
6. If 相手が接点のない利用者である、または理由が定型の値でない, the Backend shall 通報を保存せず、相手の有無を区別しない共通のエラーを返す

### Requirement 6: 冪等性と競合

**Objective:** As a 利用者, I want 連打や再送で状態が二重化しないでほしい, so that ブロックと通報を信頼できる

#### Acceptance Criteria

1. The Backend shall ブロックの作成・解除と通報に操作IDを要求し、同じ操作IDで同じ内容の再送には保存済みの結果を返す
2. If 同じ操作IDが異なる内容で再利用された, the Backend shall 競合として応答する
3. The Backend shall ブロックの作成と、友達関係・申請・お誘いの処理を同じ2人について直列化し、並行して実行しても関係や有効な招待が残らないようにする

### Requirement 7: 退会

**Objective:** As a 利用者, I want 退会したら関係データが残らないでほしい, so that 不要な情報が残らない

#### Acceptance Criteria

1. When ブロックした人またはされた人のアカウントが削除された, the Backend shall そのブロックを削除する
2. While アカウントの削除処理中である, the Backend shall その利用者からのブロックの作成・解除と通報を受け付けない
3. When 通報者または通報された人のアカウントが削除された, the Backend shall 運営の確認に必要な範囲を除き、その人を識別できる情報を通報から外す

### Requirement 8: 既存データの移行

**Objective:** As a 既存の利用者, I want 仕組みの入れ替えでブロックが外れないでほしい, so that 安全が保たれ続ける

#### Acceptance Criteria

1. When 移行を適用した, the Backend shall 既存のブロックを全て引き継ぎ、移行の途中でもブロックの拒否を途切れさせない
2. When 移行を適用した, the Backend shall 既存の通報を引き継ぐ。自動提案の提案を対象にした通報は、相手と理由と日時を残し、提案への参照を外す
3. The Backend shall 友達関係・申請・お誘いのブロックの判定を、自動提案の関数からこの仕様の判定へ切り替える
4. If 移行前の iOS アプリが旧ブロック・通報の経路を呼んだ, the Backend shall invitation-hints の移行で自動提案の API を削除するまでの間、この仕様のブロック・通報として扱う

[^user-invite-hints]: 2026-12-06 の決定。自動提案をテーブルごと削除する前に、ブロックと通報を独立させる。
