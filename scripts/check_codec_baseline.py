#!/usr/bin/env python3
"""Run a stable codec throughput smoke baseline and reject large regressions."""

from __future__ import annotations

import pathlib
import subprocess
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parents[1]


def main() -> int:
    # Build first so elapsed time measures the executable rather than compilation.
    subprocess.run(["moon", "build", "examples/codec_bench", "--target", "native"], cwd=ROOT, check=True)
    start = time.perf_counter()
    run = subprocess.run(["moon", "run", "examples/codec_bench", "--target", "native"],
                         cwd=ROOT, check=True, capture_output=True, text=True, encoding="utf-8")
    elapsed = time.perf_counter() - start
    expected = "roundtrips=20000 payload_bytes=1024 checksum=20480000"
    if expected not in run.stdout:
        print(run.stdout, file=sys.stderr)
        return 1
    rate = 20000.0 / elapsed
    # This is intentionally a broad CI regression guard, not a hardware claim.
    # It catches accidental quadratic behaviour while tolerating shared runners.
    if elapsed > 8.0:
        print(f"codec baseline too slow: {elapsed:.3f}s", file=sys.stderr)
        return 1
    print(f"codec baseline: PASS (20000 x 1KiB round trips, {elapsed:.3f}s, {rate:.0f} roundtrips/s)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
