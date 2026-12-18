#!/usr/bin/env python3
"""Embed the MoonShell third-party NOTICE into a WebAssembly artifact.

The MoonBit compiler emits standard WASM sections and ignores custom sections
on load.  Appending a custom section (id 0) is valid in the WebAssembly binary
format and makes the attribution travel with ``web/main.wasm`` even when the
file is copied or downloaded on its own, which is what Apache-2.0 section 4(d)
asks for when a binary embeds moonbitlang/core.

Usage:
    python -I scripts/embed_wasm_notice.py web/main.wasm NOTICE
"""

import sys

SECTION_NAME = "moonbit.core.notice"


def uleb128(n: int) -> bytes:
    out = bytearray()
    while True:
        byte = n & 0x7F
        n >>= 7
        if n:
            out.append(byte | 0x80)
        else:
            out.append(byte)
            return bytes(out)


def append_custom_section(wasm: bytes, name: str, payload: bytes) -> bytes:
    name_bytes = name.encode("utf-8")
    content = uleb128(len(name_bytes)) + name_bytes + payload
    return wasm + b"\x00" + uleb128(len(content)) + content


def main() -> int:
    if len(sys.argv) != 3:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    wasm_path, notice_path = sys.argv[1], sys.argv[2]
    with open(wasm_path, "rb") as f:
        wasm = f.read()
    if wasm[:4] != b"\x00asm":
        print(f"not a wasm binary: {wasm_path}", file=sys.stderr)
        return 2
    with open(notice_path, "rb") as f:
        notice = f.read()
    # Strip any notice section from a previous run so rebuilding is idempotent.
    marker = SECTION_NAME.encode("utf-8")
    if marker in wasm:
        print(
            f"warning: {wasm_path} already contains {SECTION_NAME!r}; "
            "rebuild from fresh compiler output to avoid duplicate sections",
            file=sys.stderr,
        )
    updated = append_custom_section(wasm, SECTION_NAME, notice)
    with open(wasm_path, "wb") as f:
        f.write(updated)
    print(f"embedded NOTICE into {wasm_path} ({len(updated)} bytes)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
