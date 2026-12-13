#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PWD/target}"
cargo build --locked --target wasm32-unknown-unknown --release
wasm-bindgen --target web --out-dir generated --out-name backend \
  "$CARGO_TARGET_DIR/wasm32-unknown-unknown/release/himatch_backend.wasm"
