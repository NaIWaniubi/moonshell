#!/usr/bin/env bash
set -euo pipefail
if [[ $# -lt 1 ]]; then
  printf 'usage: %s MOONSHELL_BIN\n' "$0" >&2
  exit 64
fi
bin="$1"
out="$(mktemp)"
err="$(mktemp)"
trap 'rm -f "$out" "$err"' EXIT
set +e
"$bin" --max-output-bytes 1024 -c 'yes' >"$out" 2>"$err"
status=$?
set -e
if [[ $status -eq 0 ]]; then
  printf 'FAIL: infinite external output was not stopped\n' >&2
  exit 1
fi
size=$(wc -c <"$out")
if [[ $size -gt 1024 ]]; then
  printf 'FAIL: external output budget exceeded: %s bytes\n' "$size" >&2
  exit 1
fi
if ! grep -q 'budget' "$err"; then
  printf 'FAIL: missing budget diagnostic\n' >&2
  exit 1
fi
printf 'external budget smoke: status=%s stdout=%s bytes\n' "$status" "$size"
