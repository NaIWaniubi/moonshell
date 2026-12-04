#!/usr/bin/env bash
set -euo pipefail
case "$(uname -s)" in
  Linux|Darwin) ;;
  *) printf 'process-group regression requires a POSIX host\n' >&2; exit 2 ;;
esac
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cc="${CC:-cc}"
include="${MOONBIT_INCLUDE:-$HOME/.moon/include}"
binary="$(mktemp)"
trap 'rm -f "$binary"' EXIT
"$cc" -std=c11 -D_POSIX_C_SOURCE=200809L -D_DEFAULT_SOURCE \
  -I"$include" \
  "$root/src/native/native_stub.c" \
  "$root/test/native_stub_process_group.c" \
  -o "$binary"
"$binary"
