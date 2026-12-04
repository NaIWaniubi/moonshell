#!/usr/bin/env python3
"""对 MoonShell 脚本输入做确定性随机变异，检测崩溃、超时与预算失效。"""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import random
import subprocess
import sys

SEEDS = [
    "X=hello; echo \"$X\"",
    "printf 'a\\nb\\n' | while read x; do echo \"[$x]\"; done",
    "i=0; while test $i -lt 3; do echo $i; i=$((i+1)); done",
    "case b in a) echo bad;; b) echo ok;; esac",
    "f() { echo before; return 2; }; f; echo $?",
    "cat <<EOF\nhello $X\nEOF\n",
    "echo one > /tmp/a; echo two >> /tmp/a; cat /tmp/a",
    "false || echo recovered; true && echo yes",
]
ALPHABET = "abcXYZ012 $(){}[]<>|&;'\"\\\n\t*?!#:-=+"


def mutate(rng: random.Random, text: str) -> str:
    chars = list(text)
    for _ in range(rng.randint(1, 8)):
        operation = rng.randrange(3)
        position = rng.randrange(len(chars) + 1)
        if operation == 0:
            chars.insert(position, rng.choice(ALPHABET))
        elif operation == 1 and chars:
            del chars[min(position, len(chars) - 1)]
        elif chars:
            chars[min(position, len(chars) - 1)] = rng.choice(ALPHABET)
    return "".join(chars)


def main() -> int:
    parser = argparse.ArgumentParser(description="MoonShell 随机脚本变异")
    parser.add_argument("--binary", required=True)
    parser.add_argument("--count", type=int, default=1000)
    parser.add_argument("--seed", type=int, default=20261129)
    parser.add_argument("--timeout", type=float, default=3.0)
    parser.add_argument("--out", required=True)
    args = parser.parse_args()
    binary = str(Path(args.binary).resolve())
    rng = random.Random(args.seed)
    failures = []
    timeouts = 0
    timeout_samples = []
    for index in range(args.count):
        script = mutate(rng, rng.choice(SEEDS))
        try:
            completed = subprocess.run(
                [binary, "--no-external", "-c", script],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                timeout=args.timeout,
                check=False,
            )
            if completed.returncode < 0:
                failures.append({"index": index, "script": script, "returncode": completed.returncode, "kind": "signal"})
        except subprocess.TimeoutExpired:
            timeouts += 1
            if len(timeout_samples) < 20:
                timeout_samples.append({"index": index, "script": script})
    report = {
        "tool": "moonshell-fuzz",
        "seed": args.seed,
        "total": args.count,
        "crashes": len(failures),
        "timeouts": timeouts,
        "timeout_samples": timeout_samples,
        "failures": failures,
    }
    Path(args.out).write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"total={args.count} crashes={len(failures)} timeouts={timeouts}", file=sys.stderr)
    return 1 if failures or timeouts else 0


if __name__ == "__main__":
    raise SystemExit(main())
