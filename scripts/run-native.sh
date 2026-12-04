#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"
if [ -f ../scripts/build-lock.sh ]; then
  bash ../scripts/build-lock.sh moon build --target native cmd/main >/dev/null
else
  moon build --target native cmd/main >/dev/null
fi
binary="$root/_build/native/debug/build/cmd/main/main.exe"
exec "$binary" "$@"
