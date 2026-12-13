---
type: Brief
title: "Backend 暇時間 API"
description: "Supabase 認証下で本人の暇時間を安全に管理する実 API"
status: draft
sources:
  - id: current-availability-implementation
    resource: ../../../apps/backend/src/availability.rs
    title: 現行 Availability HTTP 実装
  - id: ios-availability-requirements
    resource: ../ios-availability/requirements.md
    title: iOS 暇時間要件
kiro:
  depends_on:
    - .kiro/specs/invitation-hints/requirements.md
    - apps/backend/src/availability.rs
    - supabase/migrations/202609250001_availability.sql
    - supabase/tests/availability.test.sql
    - docs/architecture/api-contracts.md
---

## 第一段階での適用

本人限定 API と RLS、`shareOnHosting` の入力互換性を維持する。友達と重なる時間の算出・公開条件は [お誘いのヒント](../invitation-hints/requirements.md) が所有する。暇の登録だけで招待や参加OKは作成しない。

# Backend 暇時間 API Brief

## 背景

現行 Worker には `/v1/availability` の認証済み Rust ルート、Supabase REST / RPC への接続、`availability_slots` migration が存在する。これは DEBUG 用のプロトタイプではなく、Supabase JWT と Postgres RLS を通る本人限定 API として iOS Availability が利用する境界である。

## 目的

本人の予定希望である暇時間をOR登録、一覧、区間削除できる実 API を安定した契約として定義する。招待・回答・予定確定は別機能の責務とし、Availability API は本人の登録データと公開ポリシー値だけを保持する。

## 範囲

- Supabase access token の検証と本人 ID の確定。
- 15 分単位、現在から 14 日以内の暇のOR統合・再送・一覧・区間減算。保存行は非重複へ正規化する。
- `privateUntilAccepted` を初期値とする公開ポリシーとカテゴリの検証。
- RLS、アカウント削除受付後の読み書き停止、migration、API/pgTAP/Worker テスト、観測可能なエラー境界。

## 対象外

募集時の候補探索、友達への暇時間公開、参加回答、予定確定、Push、非同期削除 Queue、管理者向け検索、OpenAPI 生成そのものは別仕様で扱う。

## 現状と未完了

Rust 版と既存 migration の検証を分ける。ただし OpenAPI の生成契約、同時作成時の再送・競合の永続的保証、Worker の構造化観測、staging/production での実 DB 接続証拠は未確定であり、本仕様のタスクで検証・補強する。
