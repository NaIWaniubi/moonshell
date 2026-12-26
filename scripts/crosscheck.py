#!/usr/bin/env python3
"""MoonShell 与 bash/dash 的真实脚本对拍。

默认运行 1000 个确定性脚本；--quick 只运行精选用例。所有结果均来自子进程
stdout/stderr/exit code，不做文本规范化或伪造通过。
"""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

WHITELIST = [
    {"feature": "$0", "reason": "解释器名称不同，未纳入对拍"},
    {"feature": "$$/$!", "reason": "进程标识不同，未纳入对拍"},
    {"feature": "$RANDOM", "reason": "随机数不可复现，未纳入对拍"},
    {"feature": "[[ ]] / 数组 / 进程替换", "reason": "bash 扩展，超出 POSIX 子集"},
    {"feature": "交互式终端作业控制 / 真实信号交付 / ulimit", "reason": "实现定义或平台边界；信号、trap 与异步作业由 engine 专项回归覆盖"},
]


def curated_cases() -> list[dict]:
    return [
        {"name": "quotes-and-escapes", "script": "printf '%s\\n' 'a b' \"c d\" e\\ f"},
        {"name": "parameter-default", "script": "unset X; echo \"${X:-fallback}\"; X=set; echo \"${X:+alternate}\""},
        {"name": "command-substitution", "script": "X=$(printf 'a\\nb\\n'); printf '<%s>\\n' \"$X\""},
        {"name": "arithmetic", "script": "i=2; echo $((i + 3 * 4)); echo $(((i + 1) * 2))"},
        {"name": "and-or", "script": "false || echo recovered; true && echo yes; false && echo wrong"},
        {"name": "if-branch", "script": "if false; then echo bad; elif true; then echo branch; else echo bad; fi"},
        {"name": "for-loop", "script": "for x in a b c; do echo \"[$x]\"; done"},
        {"name": "while-loop", "script": "i=0; while test $i -lt 4; do echo $i; i=$((i+1)); done"},
        {"name": "case-pattern", "script": "case b in a) echo bad;; b|c) echo matched;; *) echo default;; esac"},
        {"name": "function-return", "script": "f() { echo before; return 3; echo after; }; f; echo status=$?"},
        {"name": "pipeline-read", "script": "printf 'a\\nb\\n' | while read x; do echo \"[$x]\"; done"},
        {"name": "subshell-isolation", "script": "X=parent; (X=child; echo $X); echo $X"},
        {"name": "here-doc", "script": "X=world; cat <<EOF\nhello $X\nEOF\ncat <<-END\n\tindented\n\tEND"},
        {"name": "redirection-append", "script": "echo one > /tmp/msxc_redir; echo two >> /tmp/msxc_redir; cat < /tmp/msxc_redir; rm /tmp/msxc_redir"},
        {"name": "bracket-test", "script": "[ 1 = 1 ]; echo $?; [ 1 = 2 ]; echo $?"},
        {"name": "positional", "script": "set -- a b; echo $#:$1:$2; shift; echo $#:$1"},
        {"name": "external-tr", "script": "echo hello | tr a-z A-Z"},
        {"name": "readonly", "script": "readonly X=one; echo $X"},
    ]


def fixture_cases() -> list[dict]:
    directory = Path(__file__).resolve().parent.parent / "tests" / "fixtures" / "scripts"
    return [{"name": f"fixture-{path.stem}", "script": path.read_text(encoding="utf-8")} for path in sorted(directory.glob("*.sh"))]


def generated_cases(total: int, base: list[dict]) -> list[dict]:
    count = max(0, total - len(base))
    cases = []
    for i in range(count):
        n = i % 97
        text = f"v{n}"
        templates = [
            (f"generated-var-{i}", f"X={text}; printf '%s\\n' \"$X\""),
            (f"generated-arith-{i}", f"i={n}; echo $((i * 3 + 2))"),
            (f"generated-andor-{i}", f"true && echo {text}; false || echo {text}"),
            (f"generated-if-{i}", f"if test {n} -ge 0; then echo {text}; else echo bad; fi"),
            (f"generated-for-{i}", f"for x in {text} tail; do echo $x; done"),
            (f"generated-while-{i}", f"i=0; while test $i -lt {n % 4 + 1}; do echo {text}; i=$((i+1)); done"),
            (f"generated-case-{i}", f"case {text} in {text}) echo matched;; *) echo bad;; esac"),
            (f"generated-func-{i}", f"f() {{ echo {text}; return 0; }}; f; echo status=$?"),
            (f"generated-sub-{i}", f"X={text}; Y=$(printf '%s' \"$X\"); echo $Y"),
            (f"generated-quote-{i}", f"printf '%s\\n' '{text} value' \"{text} value\""),
        ]
        name, script = templates[i % len(templates)]
        cases.append({"name": name, "script": script})
    return base + cases


def run(command: list[str], script: str, cwd: str, timeout: float) -> dict:
    try:
        completed = subprocess.run(
            command + [script],
            cwd=cwd,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=timeout,
            check=False,
            env={**os.environ, "LC_ALL": "C"},
        )
        return {
            "status": completed.returncode,
            "stdout": completed.stdout.decode("utf-8", errors="replace"),
            "stderr": completed.stderr.decode("utf-8", errors="replace"),
        }
    except subprocess.TimeoutExpired as error:
        return {
            "status": 124,
            "stdout": (error.stdout or b"").decode("utf-8", errors="replace"),
            "stderr": (error.stderr or b"").decode("utf-8", errors="replace") + "\ntimeout",
        }


def same(left: dict, right: dict) -> bool:
    return left == right


def main() -> int:
    parser = argparse.ArgumentParser(description="MoonShell bash/dash 真实对拍")
    parser.add_argument("--binary", required=True, help="moonshell native 可执行文件")
    parser.add_argument("--count", type=int, default=1000, help="总用例数，默认 1000")
    parser.add_argument("--quick", action="store_true", help="只运行精选用例")
    parser.add_argument("--timeout", type=float, default=10.0, help="单个子进程超时秒数")
    parser.add_argument("--out", help="JSON 报告路径；省略时输出到 stdout")
    args = parser.parse_args()

    binary = str(Path(args.binary).resolve())
    if not Path(binary).is_file():
        print(f"binary not found: {binary}", file=sys.stderr)
        return 2
    shells = {"bash": shutil.which("bash"), "dash": shutil.which("dash")}
    base = curated_cases() + fixture_cases()
    cases = base if args.quick else generated_cases(args.count, base)
    results = []
    passed = 0
    failed = 0
    skipped = 0
    with tempfile.TemporaryDirectory(prefix="moonshell-crosscheck-") as cwd:
        for case in cases:
            actual = run([binary, "-c"], case["script"], cwd, args.timeout)
            references = {}
            case_ok = True
            for name, shell in shells.items():
                if shell is None:
                    references[name] = {"skipped": f"{name} not found"}
                    skipped += 1
                    case_ok = False
                    continue
                expected = run([shell, "-c"], case["script"], cwd, args.timeout)
                references[name] = expected
                if not same(actual, expected):
                    case_ok = False
            row = {"name": case["name"], "script": case["script"], "moonshell": actual, "references": references, "passed": case_ok}
            results.append(row)
            if case_ok:
                passed += 1
            else:
                failed += 1
    report = {
        "tool": "moonshell-crosscheck",
        "binary": binary,
        "total": len(cases),
        "passed": passed,
        "failed": failed,
        "skipped_references": skipped,
        "shells": shells,
        "whitelist": WHITELIST,
        "results": results,
    }
    rendered = json.dumps(report, ensure_ascii=False, indent=2)
    if args.out:
        Path(args.out).write_text(rendered + "\n", encoding="utf-8")
        print(f"total={len(cases)} passed={passed} failed={failed} skipped_references={skipped}", file=sys.stderr)
    else:
        print(rendered)
    return 1 if failed or skipped else 0


if __name__ == "__main__":
    raise SystemExit(main())
