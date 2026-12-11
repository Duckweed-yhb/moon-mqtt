#!/usr/bin/env python3
"""TLS 验收 harness：拉起本地 TLS broker，跑 MoonBit 侧真实握手探针。

    python scripts/tls/run_tls_probe.py

做四件事：
1. 缺证书就先生成（scripts/tls/make_certs.py）；
2. 在 18883-18886 起四个 broker，分别用 good / self / mismatch / expired 证书；
3. 跑 `moon run examples/tls-probe --target native`，要求退出码 0 且 7/7 通过；
4. 从 broker 日志里核对真实协商出的 TLS 版本与密码套件，光看客户端
   自报 PASS 不够——服务端没握手记录就说明链路是假的。

无论成败都会关掉 broker。Windows 上客户端走 Schannel，Linux/macOS 走
OpenSSL，同一套断言在两个后端都跑。
"""

from __future__ import annotations

import os
import re
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
CERT_DIR = os.path.join(HERE, "generated")

BROKERS = [
    ("good", 18883),
    ("self", 18884),
    ("mismatch", 18885),
    ("expired", 18886),
]

EXPECTED_SCENARIOS = 7

# Windows 的默认控制台编码是 cp1252，而探针输出里带中文与箭头符号；不改成 UTF-8
# 会在 print(out) 处抛 UnicodeEncodeError，看起来像是「探针没有任何输出」。
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8", errors="replace")
    except (AttributeError, OSError):
        pass


def ensure_certs() -> None:
    # 2026-12 加了双向 TLS 的客户端凭据，光看 ca.pem 在旧目录上会漏生成。
    needed = ("ca.pem", "good.pem", "client.pem", "rogue-client.pem")
    if all(os.path.exists(os.path.join(CERT_DIR, name)) for name in needed):
        return
    print("[harness] generating test certificates", flush=True)
    subprocess.run([sys.executable, os.path.join(HERE, "make_certs.py")], check=True)


def start_brokers() -> list[tuple[str, subprocess.Popen, str]]:
    procs = []
    for name, port in BROKERS:
        log_path = os.path.join(CERT_DIR, f"broker-{name}.log")
        log = open(log_path, "w", encoding="utf-8")
        proc = subprocess.Popen(
            [sys.executable, os.path.join(HERE, "tls_broker.py"),
             "--cert", name, "--port", str(port)],
            cwd=ROOT, stdout=log, stderr=subprocess.STDOUT,
        )
        procs.append((name, proc, log_path))
        log.close()

    deadline = time.time() + 20
    while time.time() < deadline:
        ready = 0
        for name, _, log_path in procs:
            try:
                with open(log_path, encoding="utf-8") as fh:
                    if "tls broker ready" in fh.read():
                        ready += 1
            except OSError:
                pass
        if ready == len(procs):
            print(f"[harness] {ready} brokers ready", flush=True)
            return procs
        time.sleep(0.3)
    raise RuntimeError("brokers did not become ready in 20s")


def stop_brokers(procs) -> None:
    for _, proc, _ in procs:
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()


def read_log(path: str) -> str:
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            return fh.read()
    except OSError:
        return ""


def main() -> int:
    ensure_certs()
    procs = start_brokers()
    failures: list[str] = []
    out = ""
    try:
        print("[harness] moon run examples/tls-probe --target native", flush=True)
        run = subprocess.run(
            ["moon", "run", "examples/tls-probe", "--target", "native"],
            cwd=ROOT, capture_output=True, text=True, shell=(os.name == "nt"),
        )
        out = (run.stdout or "") + (run.stderr or "")
        print(out, flush=True)
        print(
            "[harness] probe rc=%d stdout=%d stderr=%d chars"
            % (run.returncode, len(run.stdout or ""), len(run.stderr or "")),
            flush=True,
        )
        if run.returncode != 0:
            failures.append(f"probe exit code {run.returncode}")
        if f"{EXPECTED_SCENARIOS}/{EXPECTED_SCENARIOS} scenarios passed" not in out:
            failures.append("probe did not report all scenarios passed")

        good_log = read_log(os.path.join(CERT_DIR, "broker-good.log"))
        versions = re.findall(r"handshake ok: version=(\S+) cipher=(\S+)", good_log)
        if not versions:
            failures.append("broker saw no completed TLS handshake")
        else:
            for ver, cipher in versions[:1]:
                print(f"[harness] negotiated {ver} / {cipher}", flush=True)
        for marker in ("CONNACK rc=0", "SUBACK", "PUBACK", "DISCONNECT"):
            if marker not in good_log:
                failures.append(f"broker log missing {marker}")

        # mismatch / expired 的服务端腿在 TLS 1.3 下会先完成，客户端随后
        # 校验失败并断开；这里只要求服务端确实看到了握手尝试。
        for name in ("mismatch", "expired"):
            log = read_log(os.path.join(CERT_DIR, f"broker-{name}.log"))
            if "handshake" not in log:
                failures.append(f"{name} broker saw no handshake attempt")
    finally:
        stop_brokers(procs)

    if failures:
        print("[harness] FAILED:", flush=True)
        print(
            "::error::probe rc=%d stdout=%d stderr=%d chars"
            % (run.returncode, len(run.stdout or ""), len(run.stderr or "")),
            flush=True,
        )
        for line in [ln for ln in out.splitlines() if ln.strip()][-5:]:
            print("::error::probe: " + line[:200], flush=True)
        for f in failures[:3]:
            print("  - " + f, flush=True)
            print("::error::" + f.replace("\n", " ")[:300], flush=True)
        return 1
    print("[harness] TLS acceptance passed", flush=True)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception:  # noqa: BLE001 - 把 traceback 变成可读的 annotation
        import traceback

        for line in traceback.format_exc().splitlines():
            print("::error::" + line, flush=True)
        sys.exit(1)