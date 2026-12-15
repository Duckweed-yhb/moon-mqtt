#!/usr/bin/env python3
"""MQTT 5.0 → 3.1.1 降级真链路验收：自己起只认级别 4 的桩 broker。

    python scripts/check_mqtt5_fallback.py

流程：
1. 用 python 起 scripts/stub_broker_311.py（只认协议级别 4 的测试桩，见其文件头）；
2. 跑 `moon run examples/live_mqtt5_fallback --target native -- 127.0.0.1 <port>`：
   先以级别 5 发 CONNECT 拿 5.0 布局的 CONNACK 0x84，`negotiate_protocol_level` 判定
   退回 4，再以级别 4 重连走完 CONNECT→CONNACK→SUBSCRIBE/SUBACK→PUBLISH(QoS1)/PUBACK
   →收回声→回 PUBACK→DISCONNECT，进程退出码 0；
3. 同时核对客户端输出与桩日志：桩必须**真的看到**一次 protocol_level=5 的 CONNECT
   并回了 0x84，随后看到一次 protocol_level=4 的 CONNECT 与 SUBSCRIBE/PUBLISH/DISCONNECT；
4. 打印 `MQTT5_FALLBACK executed=... passed=... failed=...`；任一失败退出码 1。

注意：这里的桩是测试夹具，**不是可互操作对端**。真实 broker 上的 3.1.1/5.0 往返由
scripts/check_mqtt5_interop.py 对 Mosquitto 跑，不拿本桩顶替那一步。
"""

from __future__ import annotations

import os
import socket
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8", errors="replace")
    except (AttributeError, OSError):
        pass


def free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class Checker:
    def __init__(self) -> None:
        self.executed = 0
        self.passed = 0
        self.failed = 0

    def check(self, name: str, condition: bool, detail: str = "") -> bool:
        self.executed += 1
        if condition:
            self.passed += 1
            print(f"PASS {name}" + (f" :: {detail}" if detail else ""), flush=True)
        else:
            self.failed += 1
            print(f"FAIL {name}" + (f" :: {detail}" if detail else ""), flush=True)
        return condition


def main() -> int:
    checker = Checker()
    port = free_port()
    stub_log_path = os.path.join(
        os.environ.get("TEMP", os.environ.get("TMPDIR", "/tmp")),
        f"moon-mqtt5-stub-{port}.log",
    )
    stub_log = open(stub_log_path, "w", encoding="utf-8")
    stub = subprocess.Popen(
        [sys.executable, os.path.join(ROOT, "scripts", "stub_broker_311.py"),
         "--port", str(port)],
        cwd=ROOT, stdout=stub_log, stderr=subprocess.STDOUT,
    )
    try:
        deadline = time.time() + 15
        ready = False
        while time.time() < deadline:
            if stub.poll() is not None:
                break
            text = open(stub_log_path, encoding="utf-8", errors="replace").read()
            if "stub broker ready" in text:
                ready = True
                break
            time.sleep(0.1)
        if not checker.check("stub-started", ready, f"port={port}"):
            return finish(checker)

        run = subprocess.run(
            [
                "moon", "run", "examples/live_mqtt5_fallback", "--target", "native",
                "--", "127.0.0.1", str(port),
            ],
            cwd=ROOT,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=180,
        )
        out = run.stdout
        print("---- client stdout ----", flush=True)
        print(out, flush=True)
        if run.stderr.strip():
            print("---- client stderr ----", flush=True)
            print(run.stderr[:2000], flush=True)

        checker.check("client-exit-0", run.returncode == 0, f"exit={run.returncode}")
        checker.check("probe-sent-level-5", "PROBE connect level=5" in out)
        checker.check(
            "probe-connack-0x84",
            "PROBE connack reason=132" in out and "properties_bytes=0" in out,
        )
        checker.check("negotiated-fallback-4", "NEGOTIATED level=4 (fallback from 5)" in out)
        checker.check("reconnect-level-4", "RECONNECT level=4" in out)
        checker.check("connack-level-4", "CONNACK level=4 accepted=true" in out)
        checker.check("suback", "SUBACK packet_id=1 accepted=true" in out)
        checker.check("puback", "PUBACK packet_id=2" in out)
        checker.check(
            "echo",
            "ECHO topic=moon/mqtt5/echo payload=fallback-ok" in out,
        )
        checker.check("disconnect", "DISCONNECT level=4" in out)
        checker.check("done", "DONE fallback=4" in out)

        # 稍微等一下，让桩把最后一帧的日志刷完
        time.sleep(0.3)
        stub_text = open(stub_log_path, encoding="utf-8", errors="replace").read()
        print("---- stub log ----", flush=True)
        print(stub_text, flush=True)
        checker.check(
            "stub-saw-level-5-connect",
            "recv CONNECT protocol_level=5" in stub_text,
        )
        checker.check(
            "stub-sent-0x84",
            "CONNACK 0x84 Unsupported Protocol Version" in stub_text,
        )
        checker.check(
            "stub-saw-level-4-connect",
            "recv CONNECT protocol_level=4" in stub_text,
        )
        checker.check(
            "stub-saw-level-4-subscribe",
            "recv frame type=8 level=4" in stub_text,
        )
        checker.check(
            "stub-saw-level-4-publish",
            "recv frame type=3 level=4" in stub_text,
        )
        checker.check("stub-echoed-publish", "echo PUBLISH topic=moon/mqtt5/echo" in stub_text)
        checker.check(
            "stub-saw-disconnect",
            "recv DISCONNECT level=4" in stub_text,
        )
    finally:
        stub.terminate()
        try:
            stub.wait(timeout=10)
        except subprocess.TimeoutExpired:
            stub.kill()
        stub_log.close()
        try:
            os.remove(stub_log_path)
        except OSError:
            pass

    return finish(checker)


def finish(checker: Checker) -> int:
    print(
        f"MQTT5_FALLBACK executed={checker.executed} passed={checker.passed} failed={checker.failed}",
        flush=True,
    )
    return 0 if checker.failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
