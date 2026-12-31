---
type: Implementation Plan
title: "Backend ユーザーアカウント管理実装計画"
description: "JWT、プロフィール、アカウント削除、DB保護の実装計画"
status: stable
sources:
  - id: backend-user-account-design
    resource: ./design.md
    title: Backendユーザーアカウント管理設計
kiro:
  depends_on:
    - .kiro/specs/backend-user-account-management/requirements.md
    - .kiro/specs/backend-user-account-management/design.md
    - apps/backend/test/runtime.worker.test.ts
---

# Implementation Plan

- [x] 1. Supabase JWT検証境界を実装する
  - JWKS署名、issuer、audience、期限、role、UUID subjectを検証し、失敗時に業務処理を呼ばないことを自動テストする。
  - _Requirements: 1.1, 1.2, 1.3, 1.4, 4.1, 4.3_
  - _Boundary: Auth_

- [x] 2. プロフィールAPIとRLSを実装する
  - GET/PUT `/v1/me`、1〜20 grapheme、固定アイコン、本人だけの保存、未設定応答を検証できる。
  - _Requirements: 2.1, 2.2, 2.3, 2.4, 2.5, 4.1, 4.2, 4.3_
  - _Boundary: UserProfile_
  - _Depends: 1_

- [x] 3. Apple再認証とアカウント削除を実装する
  - `src/deletion.rs` で Supabase 利用者 ID と JWT subject の一致、fresh code 交換後の Apple subject の照合、Apple revoke、Supabase hard delete、逐次・同時競合の冪等受付、accepted/processing/completed/actionRequired、状況tokenを検証できる。
  - _Requirements: 3.1, 3.2, 3.3, 3.4, 3.5, 3.6, 3.7, 4.1, 4.3, 4.4_
  - _Boundary: AccountDeletion_
  - _Depends: 1, 2_

- [x] 4. Backend統合検証と運用設定例を完了する
  - Rust 単体テスト、typecheck、`test/runtime.worker.test.ts` を含む Workers test、dry-run build が成功し、必要な通常変数とsecretが値なしで文書化される。
  - _Requirements: 1.4, 4.1, 4.2, 4.3, 4.4_
  - _Boundary: Composition, Operations_
  - _Depends: 1, 2, 3_

- [x] 5. Supabase CI/CDとリリース設定を実装する
  - 空DBへのmigration初期適用、DB lint、pgTAPをsecretless CIで実行する。
  - staging／productionでDB migrationをWorkerより先に適用し、protected Environmentからruntime設定を注入する。
  - TestFlight archiveへ公開Supabase／API設定だけを渡し、初回構築・通常変更・復旧・実機E2Eの手順を文書化する。
  - 初期構築の完成形とcheckpointを先に示し、既存状態にかかわらず未完了工程から再開できる手順として、staging／productionの別Free Organizationへの配置、必要な場合だけ行う既存Projectのtransfer、環境別Developer CI accountの招待、classic token発行、対応するGitHub Environmentへの登録を画面名と確認結果付きで文書化する。
  - 実ユーザー公開前にproductionだけをProへ変更し、PlanとCI権限境界を混同しない手順を文書化する。
  - 非対話migration、破壊的変更候補の機械検査、release ref由来検証、部分releaseの復旧案内を検証する。
  - _Requirements: 4.4, 4.5, 4.6, 4.7, 4.8, 4.9, 4.10, 4.11, 4.12, 4.13_
  - _Boundary: Database, Operations, Release_
  - _Depends: 1, 2, 3, 4_

- [x] 6. aimano識別子と移行手順を同期して検証する
  - 新識別子の設定・参照先と運用手順を更新し、ローカル／CIの検証と外部切替の残件を記録する。既存サーバーデータを保持する。
  - _Requirements: 4.14_
  - _Boundary: Release, Operations_

- [x] 7. 不適切な表示名を拒否する
  - `src/nickname.rs` で不適切な語と運営を装う名前を拒否し、普通の名前と iOS の仮名を受理することを Rust 単体テストで検証する。運営が既存の名前を直す手順を通報の運用に加える。
  - _Requirements: 2.3, 2.6_
  - _Boundary: UserProfile, Operations_
  - _Depends: 2_

- [x] 8. アイコンの色と画像を保存する
  - 色付きのキー、画像の検証・保存・取得・差し替え時と退会時の消去、他人の画像の拒否を、Rust 単体テスト、Worker テスト、pgTAP で検証する。通報の運用に画像の確認と差し戻しを加える。
  - _Requirements: 2.1, 2.7, 2.8, 2.9, 2.10, 2.11, 4.2_
  - _Boundary: UserProfile, Database, Operations_
  - _Depends: 2_
