#!/bin/bash
# iOS CI で macOS の build/test が必要かを判定し、`run=true` か `run=false` を出力する。
# 判定できないときは必ず `run=true` にする。HEAD とその親が取得済み（fetch-depth: 2）であること。
#
# 環境変数: EVENT_NAME、push では REPOSITORY と GH_TOKEN（checks: read）も使う。
set -uo pipefail

readonly CHECK_NAME="iOS build and test"
readonly IOS_PATHS='^(apps/ios/|scripts/ios/|\.github/workflows/ci-ios\.yml$)'

decide() {
  echo "$2" >&2
  echo "run=$1"
  exit 0
}

case "${EVENT_NAME:-}" in
  pull_request | push) ;;
  *) decide true "手動実行のため実行します。" ;;
esac

# pull request の merge ref も main の merge commit も、第1親が変更前の main になる。
head_tree="$(git rev-parse --verify --quiet 'HEAD^{tree}')" || decide true "HEAD を読めないため実行します。"
merged_tree="$(git rev-parse --verify --quiet 'HEAD^2^{tree}')" || decide true "merge commit ではないため実行します。"
changed="$(git -c core.quotePath=false diff --name-only --no-renames 'HEAD^1' HEAD)" || decide true "差分を読めないため実行します。"
[[ -n "$changed" ]] || decide true "差分が空のため実行します。"

if ! grep -Eq "$IOS_PATHS" <<<"$changed"; then
  decide false "iOS に関係する変更がないため省きます。"
fi

if [[ "$EVENT_NAME" == "push" && "$head_tree" == "$merged_tree" ]]; then
  # 最新の main を取り込んだ pull request は、マージ後の中身が検証済みの head と同じになる。
  merged_sha="$(git rev-parse --verify --quiet 'HEAD^2^{commit}')"
  conclusion="$(gh api --method GET "repos/${REPOSITORY:-}/commits/${merged_sha}/check-runs" \
    -f check_name="$CHECK_NAME" -f app_id=15368 --jq '.check_runs[0].conclusion // empty' 2>/dev/null)" || conclusion=""
  if [[ "$conclusion" == "success" ]]; then
    decide false "同じ中身を pull request で検証済みのため省きます: ${merged_sha}"
  fi
fi

decide true "iOS の変更を検証します。"
