#!/usr/bin/env python3
"""MoonShell native 基准：简单命令、循环与输出吞吐，全部来自真实子进程。"""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import statistics
import subprocess
import sys
import tempfile
import time


def run_once(binary: str, script: str, timeout: float) -> tuple[float, int, int]:
    started = time.perf_counter()
    with tempfile.TemporaryDirectory(prefix="moonshell-bench-") as directory:
        script_path = Path(directory) / "bench.sh"
        script_path.write_text(script, encoding="utf-8")
        completed = subprocess.run(
            [binary, "--no-external", "--max-commands", "200000", "--max-output-bytes", "1048576", str(script_path)],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=timeout,
            check=False,
        )
    elapsed = time.perf_counter() - started
    if completed.returncode != 0:
        raise RuntimeError(f"benchmark script failed ({completed.returncode}): {completed.stderr.decode('utf-8', errors='replace')}")
    return elapsed, len(completed.stdout), completed.returncode


def benchmark(binary: str, name: str, script: str, commands: int, repeats: int, timeout: float) -> dict:
    samples = []
    output_bytes = 0
    for _ in range(repeats):
        elapsed, output_bytes, _ = run_once(binary, script, timeout)
        samples.append(elapsed)
    median = statistics.median(samples)
    return {
        "name": name,
        "commands": commands,
        "repeats": repeats,
        "samples_seconds": samples,
        "median_seconds": median,
        "commands_per_second": commands / median if median > 0 else 0,
        "output_bytes": output_bytes,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="MoonShell native 基准")
    parser.add_argument("--binary", required=True)
    parser.add_argument("--repeats", type=int, default=3)
    parser.add_argument("--timeout", type=float, default=120.0)
    parser.add_argument("--out", required=True)
    args = parser.parse_args()
    binary = str(Path(args.binary).resolve())
    results = []
    for count in (1000, 5000, 20000):
        simple = ";".join([":"] * count)
        results.append(benchmark(binary, f"simple-{count}", simple, count, args.repeats, args.timeout))
        loop = f"i=0; while test $i -lt {count}; do i=$((i+1)); done"
        results.append(benchmark(binary, f"loop-{count}", loop, count * 3, args.repeats, args.timeout))
    output_script = "for x in " + " ".join(["x"] * 20000) + "; do echo $x; done"
    results.append(benchmark(binary, "output-20000", output_script, 20000, args.repeats, args.timeout))
    report = {"tool": "moonshell-bench", "binary": binary, "results": results}
    Path(args.out).write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    for row in results:
        print(f"{row['name']}: median={row['median_seconds']:.6f}s commands/s={row['commands_per_second']:.1f} bytes={row['output_bytes']}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
