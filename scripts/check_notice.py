#!/usr/bin/env python3
"""Check MoonShell's Apache-2.0 / third-party NOTICE compliance.

Verifies that every distributed artifact carries the attribution required by
Apache-2.0 section 4(d) for the embedded moonbitlang/core code:

1. root NOTICE and THIRD_PARTY_NOTICES.md exist and contain the applicable
   International Digital Economy Academy attribution;
2. LICENSE is the full Apache-2.0 text;
3. web/NOTICE, web/LICENSE and web/THIRD_PARTY_NOTICES.md are present next to
   web/main.wasm;
4. web/main.wasm itself contains the attribution bytes (embedded custom section
   "moonbit.core.notice");
5. web/index.html displays the attribution and links to ./NOTICE and ./LICENSE.

Usage: python -I scripts/check_notice.py
"""

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REQUIRED_ATTRIBUTION = "International Digital Economy Academy"
REQUIRED_CORE = "moonbitlang/core"


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


def main() -> int:
    errors: list[str] = []

    def check(condition: bool, message: str) -> None:
        if not condition:
            errors.append(message)

    notice = ROOT / "NOTICE"
    third = ROOT / "THIRD_PARTY_NOTICES.md"
    lic = ROOT / "LICENSE"
    web = ROOT / "web"

    check(notice.is_file(), "missing root NOTICE")
    check(third.is_file(), "missing root THIRD_PARTY_NOTICES.md")
    check(lic.is_file(), "missing root LICENSE")
    if notice.is_file():
        text = read(notice)
        check(REQUIRED_ATTRIBUTION in text, "NOTICE lacks IDEA attribution")
        check(REQUIRED_CORE in text, "NOTICE lacks moonbitlang/core reference")
        check("Apache License, Version 2.0" in text, "NOTICE lacks Apache-2.0 statement")
    if third.is_file():
        text = read(third)
        check(REQUIRED_ATTRIBUTION in text, "THIRD_PARTY_NOTICES.md lacks IDEA attribution")
        check(REQUIRED_CORE in text, "THIRD_PARTY_NOTICES.md lacks moonbitlang/core reference")
        check("fdlibm" in text, "THIRD_PARTY_NOTICES.md does not carry the verbatim upstream NOTICE")
    if lic.is_file():
        text = read(lic)
        check("Apache License" in text and "Version 2.0" in text, "LICENSE is not Apache-2.0")
        check(len(text) > 10000, "LICENSE looks truncated (expected full Apache-2.0 text)")

    for name in ("NOTICE", "LICENSE", "THIRD_PARTY_NOTICES.md"):
        target = web / name
        check(target.is_file(), f"missing web/{name} next to web/main.wasm")
        if target.is_file() and (ROOT / name).is_file():
            check(
                target.read_bytes() == (ROOT / name).read_bytes(),
                f"web/{name} differs from root {name} (run bash web/build.sh)",
            )

    wasm = web / "main.wasm"
    check(wasm.is_file(), "missing web/main.wasm")
    if wasm.is_file():
        data = wasm.read_bytes()
        check(data[:4] == b"\x00asm", "web/main.wasm is not a wasm binary")
        check(
            REQUIRED_ATTRIBUTION.encode("utf-8") in data,
            "web/main.wasm does not contain the IDEA attribution",
        )
        check(
            REQUIRED_CORE.encode("utf-8") in data,
            "web/main.wasm does not contain the moonbitlang/core notice text",
        )
        check(
            b"moonbit.core.notice" in data,
            "web/main.wasm lacks the moonbit.core.notice custom section",
        )

    index = web / "index.html"
    check(index.is_file(), "missing web/index.html")
    if index.is_file():
        html = read(index)
        check(REQUIRED_ATTRIBUTION in html, "web/index.html lacks the IDEA attribution")
        check(REQUIRED_CORE in html, "web/index.html lacks the moonbitlang/core reference")
        check('href="./NOTICE"' in html, "web/index.html does not link ./NOTICE")
        check('href="./LICENSE"' in html, "web/index.html does not link ./LICENSE")

    if errors:
        for e in errors:
            print(f"notice check FAILED: {e}", file=sys.stderr)
        return 1
    print(
        "notice check ok: NOTICE, THIRD_PARTY_NOTICES.md, LICENSE, web/ copies, "
        "index.html attribution and embedded wasm notice are present"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
