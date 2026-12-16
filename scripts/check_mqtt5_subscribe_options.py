#!/usr/bin/env python3
"""MQTT 5.0 SUBSCRIBE 订阅选项（M5.3 第二段）真链路验收：桩侧 RH 0/1/2 与 RAP。

    python scripts/check_mqtt5_subscribe_options.py

流程：
1. 用 python 起 scripts/stub_broker_311.py --v5-subscribe-options（测试桩，见其文件头）；
2. 跑 `moon run examples/live_mqtt5_subscribe_options --target native -- 127.0.0.1 <port>`：
   5.0 CONNECT 后发布三条保留消息，一次 SUBSCRIBE 带 Retain Handling 0/1/2，
   再重订 RH0/RH1 验证「RH1 仅新订阅发送」，最后订阅 RAP=0/1 并发布 retain=1
   消息验证转发 RETAIN 标志；客户端退出码 0；
3. 同时核对客户端输出与桩日志：桩必须看到选项字节、按 RH 0/1/2 投递、
   对 RH2/RH1 重复订阅不发 retained、按 RAP 置转发 PUBLISH 的 RETAIN；
4. 打印 `MQTT5_SUBSCRIBE_OPTIONS executed=... passed=... failed=...`；任一失败退出码 1。

注意：桩是测试夹具，**不是可互操作对端**；真实 broker 往返由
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
        f"moon-mqtt5-subopt-stub-{port}.log",
    )
    stub_log = open(stub_log_path, "w", encoding="utf-8")
    stub = subprocess.Popen(
        [
            sys.executable,
            os.path.join(ROOT, "scripts", "stub_broker_311.py"),
            "--port",
            str(port),
            "--v5-subscribe-options",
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
            "stub-mode-v5-subscribe-options",
            "mode=v5-subscribe-options" in ready_text,
            ready_text.splitlines()[0] if ready_text else "",
        )

        run = subprocess.run(
            [
                "moon",
                "run",
                "examples/live_mqtt5_subscribe_options",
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
        for topic in ("rh0", "rh1", "rh2"):
            checker.check(
                f"seed-retained-{topic}",
                f"RETAINED_PUBLISH topic=moon/mqtt5/retained/{topic} retain=true"
                in out,
            )
        checker.check(
            "suback-1",
            "SUBACK packet_id=4 accepted=true topics=3" in out,
        )
        checker.check(
            "retained-rh0",
            "RETAINED topic=moon/mqtt5/retained/rh0 retain=true payload=retained-rh0 rh=0"
            in out,
        )
        checker.check(
            "retained-rh1",
            "RETAINED topic=moon/mqtt5/retained/rh1 retain=true payload=retained-rh1 rh=1"
            in out,
        )
        checker.check(
            "retained-rh2-absent",
            "RETAINED topic=moon/mqtt5/retained/rh2" not in out,
        )
        checker.check("retained-count-1", "RETAINED_COUNT rh0=1 rh1=1 rh2=0" in out)
        checker.check("suback-2", "SUBACK packet_id=5 accepted=true topics=2" in out)
        checker.check(
            "resubscribe-count",
            "RESUBSCRIBE_COUNT rh0=1 rh1=0" in out,
        )
        checker.check("suback-3", "SUBACK packet_id=6 accepted=true topics=2" in out)
        checker.check(
            "forward-rap0",
            "FORWARD topic=moon/mqtt5/options/rap0 retain=false payload=rap0-ok"
            in out,
        )
        checker.check(
            "forward-rap1",
            "FORWARD topic=moon/mqtt5/options/rap1 retain=true payload=rap1-ok"
            in out,
        )
        checker.check("disconnect", "DISCONNECT level=5" in out)
        checker.check("done", "DONE subscribe_options" in out)

        time.sleep(0.3)
        stub_text = open(stub_log_path, encoding="utf-8", errors="replace").read()
        print("---- stub log ----", flush=True)
        print(stub_text, flush=True)
        checker.check(
            "stub-saw-rh0",
            has_line(
                stub_text,
                "subscribe filter=moon/mqtt5/retained/rh0",
                "rh=0",
                "existed=0",
            ),
        )
        checker.check(
            "stub-saw-rh1",
            has_line(
                stub_text,
                "subscribe filter=moon/mqtt5/retained/rh1",
                "rh=1",
                "existed=0",
            ),
        )
        checker.check(
            "stub-saw-rh2",
            has_line(
                stub_text,
                "subscribe filter=moon/mqtt5/retained/rh2",
                "rh=2",
                "existed=0",
            ),
        )
        checker.check(
            "stub-sent-retained-rh0",
            has_line(
                stub_text,
                "sent retained PUBLISH topic=moon/mqtt5/retained/rh0",
                "retain=true",
                "rh=0",
            ),
        )
        checker.check(
            "stub-sent-retained-rh1",
            has_line(
                stub_text,
                "sent retained PUBLISH topic=moon/mqtt5/retained/rh1",
                "retain=true",
                "rh=1",
            ),
        )
        checker.check(
            "stub-no-retained-rh2",
            "retained PUBLISH topic=moon/mqtt5/retained/rh2" not in stub_text
            and has_line(
                stub_text,
                "no-retained filter=moon/mqtt5/retained/rh2",
                "rh=2",
            ),
        )
        checker.check(
            "stub-rh1-repeat-existed",
            has_line(
                stub_text,
                "subscribe filter=moon/mqtt5/retained/rh1",
                "rh=1",
                "existed=1",
            )
            and has_line(
                stub_text,
                "no-retained filter=moon/mqtt5/retained/rh1",
                "rh=1",
                "existed=1",
            ),
        )
        checker.check(
            "stub-saw-rap-options",
            has_line(
                stub_text,
                "subscribe filter=moon/mqtt5/options/rap0",
                "rap=0",
                "rh=2",
            )
            and has_line(
                stub_text,
                "subscribe filter=moon/mqtt5/options/rap1",
                "rap=1",
                "rh=2",
            ),
        )
        checker.check(
            "stub-stored-rap-retained",
            "stored retained topic=moon/mqtt5/options/rap0" in stub_text
            and "stored retained topic=moon/mqtt5/options/rap1" in stub_text,
        )
        checker.check(
            "stub-forwarded-rap0",
            has_line(
                stub_text,
                "forward PUBLISH topic=moon/mqtt5/options/rap0",
                "retain=false",
                "rap=0",
            ),
        )
        checker.check(
            "stub-forwarded-rap1",
            has_line(
                stub_text,
                "forward PUBLISH topic=moon/mqtt5/options/rap1",
                "retain=true",
                "rap=1",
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
        f"MQTT5_SUBSCRIBE_OPTIONS executed={checker.executed} "
        f"passed={checker.passed} failed={checker.failed}",
        flush=True,
    )
    if checker.failed > 0 and checker.first_failure:
        annotate("MQTT5_SUBSCRIBE_OPTIONS failed: " + checker.first_failure)
    return 0 if checker.failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
