#!/usr/bin/env python3
"""MQTT 5.0 Session Expiry Interval（M5.3 第一段）真链路验收：桩侧回显 0x11。

    python scripts/check_mqtt5_session_expiry.py

流程：
1. 用 python 起 scripts/stub_broker_311.py --v5-session-expiry（只解释 0x11 的
   测试桩，见其文件头）；
2. 跑 `moon run examples/live_mqtt5_session_expiry --target native -- 127.0.0.1 <port> 60`：
   5.0 CONNECT 可变头带 Session Expiry Interval=60，要求 5.0 CONNACK 属性段回显
   同一个 60，再以 5.0 走完 SUBSCRIBE/SUBACK、PUBLISH(QoS1)/PUBACK、收回声并回
   PUBACK，最后发带 0x11 的 5.0 DISCONNECT；进程退出码 0；
3. 同时核对客户端输出与桩日志：桩必须真的看到 CONNECT 里的 0x11=60、回出
   `20 08 00 00 05 11 00 00 00 3c`、看到 5.0 SUBSCRIBE/PUBLISH、回声 5.0 PUBLISH、
   并看到 DISCONNECT 里的 0x11=60；
4. 打印 `MQTT5_SESSION_EXPIRY executed=... passed=... failed=...`；任一失败退出码 1。

注意：桩是测试夹具，**不是可互操作对端**；真实 broker 的 3.1.1/5.0 往返由
scripts/check_mqtt5_interop.py 对 Mosquitto 跑，不拿本桩顶替那一步。
"""

from __future__ import annotations

import os
import socket
import subprocess
import sys
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SESSION_EXPIRY = 60

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8", errors="replace")
    except (AttributeError, OSError):
        pass


def free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def annotate(message: str) -> None:
    if os.environ.get("GITHUB_ACTIONS") != "true":
        return
    head = " ".join(message.strip().splitlines()[:1]) or message.strip()
    print(f"::error::{head[:900]}", flush=True)


class Checker:
    def __init__(self) -> None:
        self.executed = 0
        self.passed = 0
        self.failed = 0
        self.first_failure = ""

    def check(self, name: str, condition: bool, detail: str = "") -> bool:
        self.executed += 1
        if condition:
            self.passed += 1
            print(f"PASS {name}" + (f" :: {detail}" if detail else ""), flush=True)
        else:
            self.failed += 1
            if not self.first_failure:
                self.first_failure = f"{name} :: {detail}" if detail else name
            print(f"FAIL {name}" + (f" :: {detail}" if detail else ""), flush=True)
        return condition


def has_line(text: str, *needles: str) -> bool:
    return any(all(n in line for n in needles) for line in text.splitlines())


def main() -> int:
    checker = Checker()
    port = free_port()
    stub_log_path = os.path.join(
        os.environ.get("TEMP", os.environ.get("TMPDIR", "/tmp")),
        f"moon-mqtt5-se-stub-{port}.log",
    )
    stub_log = open(stub_log_path, "w", encoding="utf-8")
    stub = subprocess.Popen(
        [
            sys.executable,
            os.path.join(ROOT, "scripts", "stub_broker_311.py"),
            "--port",
            str(port),
            "--v5-session-expiry",
        ],
        cwd=ROOT,
        stdout=stub_log,
        stderr=subprocess.STDOUT,
    )
    try:
        deadline = time.time() + 15
        ready = False
        ready_text = ""
        while time.time() < deadline:
            if stub.poll() is not None:
                break
            ready_text = open(
                stub_log_path, encoding="utf-8", errors="replace"
            ).read()
            if "stub broker ready" in ready_text:
                ready = True
                break
            time.sleep(0.1)
        if not checker.check("stub-started", ready, f"port={port}"):
            print("---- stub log ----", flush=True)
            print(ready_text, flush=True)
            return finish(checker)
        checker.check(
            "stub-mode-v5-session-expiry",
            "mode=v5-session-expiry" in ready_text,
            ready_text.splitlines()[0] if ready_text else "",
        )

        run = subprocess.run(
            [
                "moon",
                "run",
                "examples/live_mqtt5_session_expiry",
                "--target",
                "native",
                "--",
                "127.0.0.1",
                str(port),
                str(SESSION_EXPIRY),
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
        checker.check(
            "connect-session-expiry",
            has_line(out, "CONNECT host=", "level=5", f"session_expiry={SESSION_EXPIRY}"),
        )
        checker.check(
            "connack-echo-session-expiry",
            f"CONNACK level=5 accepted=true session_expiry={SESSION_EXPIRY} "
            "properties_bytes=5" in out,
        )
        checker.check("suback", "SUBACK packet_id=1 accepted=true" in out)
        checker.check("publish", "PUBLISH packet_id=2 qos=1 payload_bytes=9" in out)
        checker.check("puback", "PUBACK packet_id=2 reason=0" in out)
        checker.check(
            "echo",
            "ECHO topic=moon/mqtt5/session payload=expiry-ok payload_bytes=9" in out,
        )
        checker.check(
            "disconnect-session-expiry",
            f"DISCONNECT level=5 session_expiry={SESSION_EXPIRY}" in out,
        )
        checker.check("done", f"DONE session_expiry={SESSION_EXPIRY}" in out)

        time.sleep(0.3)
        stub_text = open(stub_log_path, encoding="utf-8", errors="replace").read()
        print("---- stub log ----", flush=True)
        print(stub_text, flush=True)
        checker.check(
            "stub-saw-connect-expiry",
            has_line(
                stub_text,
                "recv CONNECT protocol_level=5",
                f"session_expiry_interval={SESSION_EXPIRY}",
            ),
        )
        checker.check(
            "stub-sent-connack-expiry",
            has_line(
                stub_text,
                "sent CONNACK 0x00 Success",
                f"session_expiry_interval={SESSION_EXPIRY}",
                "hex=2008000005110000003c",
            ),
        )
        checker.check(
            "stub-saw-subscribe-level5",
            "recv frame type=8 level=5" in stub_text
            and "SUBACK packet_id=1 qos=1 (5.0 layout)" in stub_text,
        )
        checker.check(
            "stub-saw-publish-level5",
            "recv frame type=3 level=5" in stub_text
            and "properties_bytes=0" in stub_text,
        )
        checker.check(
            "stub-echoed-publish-level5",
            "echo PUBLISH topic=moon/mqtt5/session" in stub_text
            and "(5.0 layout)" in stub_text,
        )
        checker.check(
            "stub-saw-disconnect-expiry",
            has_line(
                stub_text,
                "recv DISCONNECT level=5",
                f"session_expiry_interval={SESSION_EXPIRY}",
            ),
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
        f"MQTT5_SESSION_EXPIRY executed={checker.executed} "
        f"passed={checker.passed} failed={checker.failed}",
        flush=True,
    )
    if checker.failed > 0 and checker.first_failure:
        annotate("MQTT5_SESSION_EXPIRY failed: " + checker.first_failure)
    return 0 if checker.failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
