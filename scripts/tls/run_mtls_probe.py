#!/usr/bin/env python3
"""双向 TLS 验收 harness：自签 CA 起要求客户端证书的 broker，跑 MoonBit 侧探针。

    python scripts/tls/run_mtls_probe.py

做完四步：
1. 缺证书就先生成（scripts/tls/make_certs.py，纯本地，不下载任何东西）；
2. 在 18901 起一个 TLS broker，`--client-ca ca.pem` 要求客户端证书；
3. 跑 `moon run examples/mtls-probe --target native`，要求退出码 0 且
   5/5 场景通过；
4. 从 broker 日志核对**对端**看到的证据：唯一一次成功握手里带的是哪张
   客户端证书，以及缺证书、不受信证书各自被 OpenSSL 以什么原因拒绝。

第 4 步是关键：客户端自报「被拒绝」也可能只是连不上，只有 broker 侧真的
记录了一次拒绝，才算这条失败路径被验证过。

不访问任何公共 broker，也不依赖本机已有的证书文件——整条链路由
make_certs.py 现场生成，clone 下来就能跑。
"""

from __future__ import annotations

import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
CERT_DIR = os.path.join(HERE, "generated")
LOG_PATH = os.path.join(CERT_DIR, "mtls-broker.log")
PORT = 18901
EXPECTED_SCENARIOS = 5

# Windows 的默认控制台编码是 cp1252，而探针输出里带中文与箭头符号；不改成 UTF-8
# 会在 print(out) 处抛 UnicodeEncodeError，看起来像是「探针没有任何输出」。
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8", errors="replace")
    except (AttributeError, OSError):
        pass

# broker 侧拒绝原因的可接受写法。OpenSSL 在 TLS 1.2 用
# PEER_DID_NOT_RETURN_A_CERTIFICATE，TLS 1.3 走 certificate required 告警，
# 两边都算「缺客户端证书被拒」。
MISSING_CERT_MARKERS = (
    "PEER_DID_NOT_RETURN_A_CERTIFICATE",
    "certificate required",
    "CERTIFICATE_REQUIRED",
    "certificate_required",
    "peer did not return a certificate",
)
UNTRUSTED_CERT_MARKERS = (
    "UNKNOWN_CA",
    "unknown ca",
    "CERTIFICATE_VERIFY_FAILED",
    "certificate verify failed",
    "TLSV1_ALERT_UNKNOWN_CA",
)


def ensure_certs() -> None:
    needed = ("ca.pem", "good.pem", "client.pem", "rogue-client.pem")
    if all(os.path.exists(os.path.join(CERT_DIR, name)) for name in needed):
        return
    print("[harness] generating test certificates", flush=True)
    subprocess.run([sys.executable, os.path.join(HERE, "make_certs.py")], check=True)


def start_broker() -> subprocess.Popen:
    log = open(LOG_PATH, "w", encoding="utf-8")
    proc = subprocess.Popen(
        [
            sys.executable,
            os.path.join(HERE, "tls_broker.py"),
            "--cert", "good",
            "--port", str(PORT),
            "--client-ca", os.path.join(CERT_DIR, "ca.pem"),
        ],
        cwd=ROOT,
        stdout=log,
        stderr=subprocess.STDOUT,
    )
    log.close()
    deadline = time.time() + 20
    while time.time() < deadline:
        try:
            with open(LOG_PATH, encoding="utf-8", errors="replace") as fh:
                if "tls broker ready" in fh.read():
                    print("[harness] mTLS broker ready on 127.0.0.1:%d" % PORT, flush=True)
                    return proc
        except OSError:
            pass
        if proc.poll() is not None:
            raise RuntimeError("mTLS broker exited before becoming ready")
        time.sleep(0.3)
    raise RuntimeError("mTLS broker did not become ready in 20s")


def read_log() -> str:
    try:
        with open(LOG_PATH, encoding="utf-8", errors="replace") as fh:
            return fh.read()
    except OSError:
        return ""


def read_probe_log(path: str) -> str:
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            return fh.read()
    except OSError:
        return ""


def main() -> int:
    ensure_certs()
    proc = start_broker()
    failures: list[str] = []
    out = ""
    try:
        print("[harness] moon run examples/mtls-probe --target native", flush=True)
        probe_log = os.path.join(CERT_DIR, "mtls-probe.out")
        # 不靠管道读子进程输出：Windows 上曾出现 rc=0 但 stdout/stderr 全空，
        # 改成写文件再读，输出无论如何都留在盘上。
        with open(probe_log, "w", encoding="utf-8", errors="replace") as fh:
            run = subprocess.run(
                ["moon", "run", "examples/mtls-probe", "--target", "native"],
                cwd=ROOT,
                stdout=fh,
                stderr=subprocess.STDOUT,
                text=True,
                shell=(os.name == "nt"),
            )
        out = read_probe_log(probe_log)
        print(out, flush=True)
        print(
            "[harness] probe rc=%d %d chars" % (run.returncode, len(out)),
            flush=True,
        )
        if run.returncode != 0:
            failures.append("probe exit code %d" % run.returncode)
        if "%d/%d scenarios passed" % (EXPECTED_SCENARIOS, EXPECTED_SCENARIOS) not in out:
            failures.append("probe did not report all scenarios passed")
        # 三条失败路径都必须在客户端侧留下 REJECT 行，缺哪条都说明对应
        # 场景没真的跑起来（例如被环境问题挡在前面）。
        for name in ("missing-client-cert", "untrusted-client-cert", "mismatched-key"):
            if ("REJECT " + name) not in out:
                failures.append("probe did not reject %s as expected" % name)

        log = read_log()
        ok_lines = [ln for ln in log.splitlines() if "handshake ok" in ln]
        reject_lines = [
            ln for ln in log.splitlines()
            if "handshake rejected" in ln or "session ended" in ln
        ]
        print("[harness] broker: %d completed handshake(s), %d rejection line(s)"
              % (len(ok_lines), len(reject_lines)), flush=True)
        for line in ok_lines + reject_lines:
            print("[harness]   " + line, flush=True)

        if len(ok_lines) != 1:
            failures.append(
                "broker must complete exactly one handshake (the trusted client), saw %d"
                % len(ok_lines)
            )
        else:
            if "moon-mqtt-client" not in ok_lines[0]:
                failures.append(
                    "the completed handshake did not carry the expected client certificate"
                )
            if "TLSv1.3" not in ok_lines[0]:
                failures.append("broker did not negotiate TLSv1.3 for the trusted client")
        joined = "\n".join(reject_lines)
        if not any(m in joined for m in MISSING_CERT_MARKERS):
            failures.append("broker logged no 'missing client certificate' rejection")
        if not any(m in joined for m in UNTRUSTED_CERT_MARKERS):
            failures.append("broker logged no 'untrusted client certificate' rejection")
        if "CONNACK rc=0" not in log or "SUBACK" not in log:
            failures.append("broker log missing the MQTT round trip")
    finally:
        if proc.poll() is None:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()

    if failures:
        print("[harness] FAILED:", flush=True)
        print(
            "::error::probe rc=%d %d chars" % (run.returncode, len(out)),
            flush=True,
        )
        for line in [ln for ln in out.splitlines() if ln.strip()][-5:]:
            print("::error::probe: " + line[:200], flush=True)
        for f in failures[:3]:
            print("  - " + f, flush=True)
            # GitHub Actions 把 ``::error::`` 行收集成 check-run annotation，
            # 而作业日志本身需要认证才能下载；本地跑时这几行只是普通输出。
            print("::error::" + f.replace("\n", " ")[:300], flush=True)
        return 1
    print(
        "MTLS_PROBE executed=%d passed=%d" % (EXPECTED_SCENARIOS, EXPECTED_SCENARIOS),
        flush=True,
    )
    print("[harness] mTLS acceptance passed", flush=True)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception:  # noqa: BLE001 - 把 traceback 变成可读的 annotation
        import traceback

        for line in traceback.format_exc().splitlines():
            print("::error::" + line, flush=True)
        sys.exit(1)
