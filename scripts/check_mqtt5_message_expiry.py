#!/usr/bin/env python3
"""MQTT 5.0 Message Expiry Interval（0x02，PUBLISH 侧）真实 Mosquitto 验收。

    python scripts/check_mqtt5_message_expiry.py

流程：
1. 起真实 Mosquitto（`MOON_MQTT_MOSQUITTO` > PATH > 常见安装路径），随机回环端口，
   只监听 127.0.0.1 / allow_anonymous / persistence false；**不使用 stub broker**；
2. 跑 `moon run examples/live_mqtt5_message_expiry --target native -- 127.0.0.1 <port>`：
   - 5.0 PUBLISH 带 Message Expiry Interval（0x02）=120 与不带 0x02 的两条消息；
   - 订阅端解码并读回属性值（120 / 0），并演示本地投递判定：
     等待 0/119 秒投递、等待 120 秒丢弃并打印原因、缺失属性等待任意长仍投递；
3. 同时核对客户端输出与真实 broker 日志；打印
   `MQTT5_MESSAGE_EXPIRY executed=... passed=... failed=...`；任一失败退出码 1。

本 harness 只验证真实链路的属性写入与回读；broker 端过期丢弃未构造（例：持久会话离线
排队超过 Message Expiry），本地过期判定由客户端协议辅助与白盒覆盖，文档如实写明。
"""

from __future__ import annotations

import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from check_mqtt5_interop import (  # noqa: E402
    drop_config,
    find_mosquitto,
    free_port,
    place_config,
    sandbox_summary,
)

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8", errors="replace")
    except (AttributeError, OSError):
        pass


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


def finish(checker: Checker) -> int:
    print(
        f"MQTT5_MESSAGE_EXPIRY executed={checker.executed} "
        f"passed={checker.passed} failed={checker.failed}",
        flush=True,
    )
    if checker.failed > 0 and checker.first_failure:
        annotate("MQTT5_MESSAGE_EXPIRY failed: " + checker.first_failure)
    return 0 if checker.failed == 0 else 1


def main() -> int:
    checker = Checker()
    mosquitto = find_mosquitto()
    if not mosquitto:
        print(
            "FAIL mosquitto-not-found :: set MOON_MQTT_MOSQUITTO or install mosquitto 2.x",
            flush=True,
        )
        print("MQTT5_MESSAGE_EXPIRY executed=1 passed=0 failed=1", flush=True)
        return 1
    print(f"broker: {mosquitto}", flush=True)
    print(sandbox_summary(mosquitto), flush=True)

    tmp = tempfile.mkdtemp(prefix="moon-mqtt5-expiry-")
    os.chmod(tmp, 0o755)
    fixed_port = os.environ.get("MOON_MQTT5_PORT", "").strip()
    port = int(fixed_port) if fixed_port else free_port()
    conf_text = (
        f"listener {port} 127.0.0.1\n"
        "allow_anonymous true\n"
        "persistence false\n"
    )
    conf, conf_sudo = place_config(
        conf_text,
        f"moon-mqtt5-expiry-{os.getpid()}.conf",
        pathlib.Path(tmp),
        mosquitto,
    )
    print(f"broker config: {conf}", flush=True)
    log_path = os.path.join(tmp, "broker.log")
    log = open(log_path, "w", encoding="utf-8")
    broker = subprocess.Popen(
        [mosquitto, "-c", str(conf), "-v"],
        cwd=ROOT,
        stdout=log,
        stderr=subprocess.STDOUT,
    )
    try:
        deadline = time.time() + 15
        ready = False
        text = ""
        while time.time() < deadline:
            broker.poll()
            text = open(log_path, encoding="utf-8", errors="replace").read()
            if (
                f"Opening ipv4 listen socket on port {port}" in text
                or ("mosquitto version" in text and "running" in text)
            ):
                ready = True
                break
            if broker.returncode is not None:
                break
            time.sleep(0.1)
        if not checker.check(
            "broker-started",
            ready,
            f"port={port} exit={broker.returncode}",
        ):
            print("---- mosquitto output (last 10 lines) ----", flush=True)
            for line in text.splitlines()[-10:]:
                print("broker:", line, flush=True)
            return finish(checker)
        version_match = re.search(r"mosquitto version ([0-9][0-9A-Za-z.\-]*)", text)
        broker_version = version_match.group(1) if version_match else "unknown"
        print(f"broker version: {broker_version}", flush=True)
        checker.check(
            "broker-is-real-mosquitto",
            bool(version_match) and broker_version.startswith("2."),
            f"version={broker_version} (no stub broker is used)",
        )

        run = subprocess.run(
            [
                "moon",
                "run",
                "examples/live_mqtt5_message_expiry",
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
            "subscriber-suback",
            "SUBSCRIBE filter=moon/mqtt5/expiry/# packet_id=1 accepted=true" in out,
        )
        checker.check(
            "publish-with-expiry",
            "PUBLISH_SENT topic=moon/mqtt5/expiry/with payload=expiry-120 "
            "message_expiry_interval=120" in out,
        )
        checker.check(
            "publish-without-expiry",
            "PUBLISH_SENT topic=moon/mqtt5/expiry/none payload=expiry-absent "
            "message_expiry_interval=0" in out,
        )
        checker.check(
            "recv-with-expiry-120",
            "RECV topic=moon/mqtt5/expiry/with payload=expiry-120 "
            "message_expiry_interval=120 props_bytes=5" in out,
        )
        checker.check(
            "recv-absent-defaults-no-expiry",
            "RECV topic=moon/mqtt5/expiry/none payload=expiry-absent "
            "message_expiry_interval=0 props_bytes=0" in out,
        )
        checker.check(
            "deliver-fresh",
            "DELIVER topic=moon/mqtt5/expiry/with payload=expiry-120 "
            "elapsed_seconds=0 reason=not_expired" in out
            and "DELIVER topic=moon/mqtt5/expiry/none payload=expiry-absent "
            "elapsed_seconds=0 reason=not_expired" in out,
        )
        checker.check(
            "deliver-before-expiry",
            "DELIVER topic=moon/mqtt5/expiry/with payload=expiry-120 "
            "elapsed_seconds=119 reason=not_expired" in out,
        )
        checker.check(
            "drop-at-expiry-with-reason",
            "DROP topic=moon/mqtt5/expiry/with payload=expiry-120 "
            "elapsed_seconds=120 reason=message expiry interval elapsed" in out,
        )
        checker.check(
            "absent-never-expires",
            "DELIVER topic=moon/mqtt5/expiry/none payload=expiry-absent "
            "elapsed_seconds=4294967295 reason=no_expiry" in out,
        )
        checker.check("done-line", "DONE message_expiry" in out)

        time.sleep(0.2)
        broker_text = open(log_path, encoding="utf-8", errors="replace").read()
        print("---- broker log (last 25 lines) ----", flush=True)
        for line in broker_text.splitlines()[-25:]:
            print("broker:", line, flush=True)
        checker.check(
            "broker-saw-with-topic",
            "moon/mqtt5/expiry/with" in broker_text,
        )
        checker.check(
            "broker-saw-none-topic",
            "moon/mqtt5/expiry/none" in broker_text,
        )
    finally:
        broker.terminate()
        try:
            broker.wait(timeout=10)
        except subprocess.TimeoutExpired:
            broker.kill()
        log.close()
        drop_config(conf, conf_sudo)
        shutil.rmtree(tmp, ignore_errors=True)

    return finish(checker)


if __name__ == "__main__":
    sys.exit(main())
