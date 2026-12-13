#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=1.100.1
rustup toolchain install "$version" --profile minimal --component rustfmt --target wasm32-unknown-unknown
rustup override set "$version"
if [[ "$(wasm-bindgen --version 2>/dev/null || true)" != "wasm-bindgen 0.2.105" ]]; then
  cargo install --locked wasm-bindgen-cli --version '=0.2.105'
fi
