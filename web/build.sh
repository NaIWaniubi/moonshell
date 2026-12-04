#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [ -f ../scripts/build-lock.sh ]; then
  bash ../scripts/build-lock.sh moon build --target wasm --release src/web
else
  moon build --target wasm --release src/web
fi
cp _build/wasm/release/build/src/web/web.wasm web/main.wasm
printf '已生成 web/main.wasm（%s 字节）\n' "$(wc -c < web/main.wasm)"
