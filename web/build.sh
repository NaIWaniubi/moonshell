#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [ -f ../scripts/build-lock.sh ]; then
  bash ../scripts/build-lock.sh moon build --target wasm --release src/web
else
  moon build --target wasm --release src/web
fi
cp _build/wasm/release/build/src/web/web.wasm web/main.wasm
# Apache-2.0 S4(a)/S4(d): the distributed wasm embeds moonbitlang/core runtime
# code, so the attribution must travel with the artifact. Ship LICENSE / NOTICE
# next to it, embed the NOTICE text in a wasm custom section, and verify.
cp LICENSE NOTICE THIRD_PARTY_NOTICES.md web/
python -I scripts/embed_wasm_notice.py web/main.wasm NOTICE
python -I scripts/check_notice.py
printf '已生成 web/main.wasm（%s 字节，已内嵌 moonbitlang/core NOTICE）\n' "$(wc -c < web/main.wasm)"
