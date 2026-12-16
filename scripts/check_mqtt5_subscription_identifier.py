#!/usr/bin/env python3
"""MQTT 5.0 Subscription Identifier（0x0B，M5.3 第三段）真链路验收：桩侧回传与分组。

    python scripts/check_mqtt5_subscription_identifier.py

流程：
1. 用 python 起 scripts/stub_broker_311.py --v5-subscription-identifier（测试桩，见其文件头）；
2. 跑 `moon run examples/live_mqtt5_subscription_identifier --target native -- 127.0.0.1 <port>`：
   单订阅带 id=7、多订阅不同 id（11/12）、多订阅同 id（21，重叠过滤器合并投递）、
   不带 id 的订阅（回送 PUBLISH 无 0x0B）、DISCONNECT 用 reason code 白名单命中 0x00；
   客户端退出码 0；
3. 同时核对客户端输出与桩日志：桩必须收到各 SUBSCRIBE 的 0x0B、按 id 分组投递、
   同 id 合并为一份 PUBLISH、无 id 时不带该属性；
4. 打印 `MQTT5_SUBSCRIPTION_IDENTIFIER executed=... passed=... failed=...`；任一失败退出码 1。

注意：桩是测试夹具，**不是可互操作对端**；真实 broker 往返由
scripts/check_mqtt5_interop.py 与单独的 Mosquitto 记录覆盖，不拿本桩顶替互操作。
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
        f"moon-mqtt5-subid-stub-{port}.log",
    )
    stub_log = open(stub_log_path, "w", encoding="utf-8")
    stub = subprocess.Popen(
        [
            sys.executable,
            os.path.join(ROOT, "scripts", "stub_broker_311.py"),
            "--port",
            str(port),
            "--v5-subscription-identifier",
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
            "stub-mode-v5-subscription-identifier",
            "mode=v5-subscription-identifier" in ready_text,
            ready_text.splitlines()[0] if ready_text else "",
        )

        run = subprocess.run(
            [
                "moon",
                "run",
                "examples/live_mqtt5_subscription_identifier",
                "--target",
                "native",
                "--",
                "127.0.0.1",
                str(port),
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
            "connect-level5",
            has_line(out, "CONNECT host=", "level=5")
            and "CONNACK level=5 accepted=true" in out,
        )
        checker.check(
            "subscribe-single-id",
            "SUBSCRIBE packet_id=1 topics=1 id=7" in out
            and "SUBACK packet_id=1 accepted=true" in out,
        )
        checker.check(
            "message-single",
            "MESSAGE topic=moon/mqtt5/subid/single ids=7 payload=single-ok" in out,
        )
        checker.check("single-line", "SINGLE id=7" in out)
        checker.check(
            "subscribe-different-ids",
            "SUBSCRIBE packet_id=2 topics=1 id=11" in out
            and "SUBSCRIBE packet_id=3 topics=1 id=12" in out,
        )
        checker.check(
            "message-multi-a",
            "MESSAGE topic=moon/mqtt5/subid/multi/a ids=11 payload=multi-a-ok"
            in out,
        )
        checker.check(
            "message-multi-b",
            "MESSAGE topic=moon/mqtt5/subid/multi/b ids=12 payload=multi-b-ok"
            in out,
        )
        checker.check("multi-different-line", "MULTI_DIFFERENT ids=11,12" in out)
        checker.check(
            "subscribe-same-id",
            "SUBSCRIBE packet_id=4 topics=2 id=21" in out
            and "SUBACK packet_id=4 accepted=true" in out,
        )
        checker.check(
            "message-grouped",
            "MESSAGE topic=moon/mqtt5/subid/same ids=21 payload=same-ok" in out,
        )
        checker.check("grouped-line", "GROUPED count=1 ids=21" in out)
        checker.check(
            "subscribe-no-id",
            "SUBSCRIBE packet_id=5 topics=1 id=absent" in out,
        )
        checker.check(
            "message-no-id",
            "MESSAGE topic=moon/mqtt5/subid/none ids=none payload=none-ok" in out,
        )
        checker.check("no-id-line", "NO_ID_PROPERTY ids=0" in out)
        checker.check(
            "disconnect-reason-0x00",
            "DISCONNECT level=5 reason=0x00 name=Normal disconnection" in out,
        )
        checker.check("done", "DONE subscription_identifier" in out)

        time.sleep(0.3)
        stub_text = open(stub_log_path, encoding="utf-8", errors="replace").read()
        print("---- stub log ----", flush=True)
        print(stub_text, flush=True)
        checker.check(
            "stub-saw-id-7",
            has_line(
                stub_text,
                "subscribe filter=moon/mqtt5/subid/single",
                "subscription_identifier=7",
            ),
        )
        checker.check(
            "stub-saw-id-11-12",
            has_line(
                stub_text,
                "subscribe filter=moon/mqtt5/subid/multi/a",
                "subscription_identifier=11",
            )
            and has_line(
                stub_text,
                "subscribe filter=moon/mqtt5/subid/multi/b",
                "subscription_identifier=12",
            ),
        )
        checker.check(
            "stub-saw-id-21-both",
            has_line(
                stub_text,
                "subscribe filter=moon/mqtt5/subid/same/#",
                "subscription_identifier=21",
            )
            and has_line(
                stub_text,
                "subscribe filter=moon/mqtt5/subid/same ",
                "subscription_identifier=21",
            ),
        )
        checker.check(
            "stub-saw-id-absent",
            has_line(
                stub_text,
                "subscribe filter=moon/mqtt5/subid/none",
                "subscription_identifier=absent",
            ),
        )
        checker.check(
            "stub-group-single",
            has_line(
                stub_text,
                "group subscription_identifier=7",
                "matched=1",
            ),
        )
        checker.check(
            "stub-group-21-merged",
            has_line(
                stub_text,
                "group subscription_identifier=21",
                "matched=2",
            ),
        )
        checker.check(
            "stub-group-absent",
            has_line(
                stub_text,
                "group subscription_identifier=absent",
                "matched=1",
            ),
        )
        checker.check(
            "stub-forward-with-id-7",
            has_line(
                stub_text,
                "forward PUBLISH topic=moon/mqtt5/subid/single",
                "subscription_identifier=7",
            ),
        )
        checker.check(
            "stub-forward-without-id",
            has_line(
                stub_text,
                "forward PUBLISH topic=moon/mqtt5/subid/none",
                "subscription_identifier=absent",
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
        f"MQTT5_SUBSCRIPTION_IDENTIFIER executed={checker.executed} "
        f"passed={checker.passed} failed={checker.failed}",
        flush=True,
    )
    if checker.failed > 0 and checker.first_failure:
        annotate("MQTT5_SUBSCRIPTION_IDENTIFIER failed: " + checker.first_failure)
    return 0 if checker.failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
