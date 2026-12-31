#!/usr/bin/env python3
"""MQTT 5.0 Request Problem Information（CONNECT 0x17，M5.3 第十段）真实 Mosquitto 验收。

    python scripts/check_mqtt5_request_problem_information.py

流程：
1. 起真实 Mosquitto（`MOON_MQTT_MOSQUITTO` > PATH > 常见安装路径），随机回环端口，
   只监听 127.0.0.1 / allow_anonymous / persistence false；**不使用 stub broker**；
2. 跑 `moon run examples/live_mqtt5_request_problem_information --target native -- 127.0.0.1 <port>`：
   - 订阅方以 5.0 CONNECT 携带 Request Problem Information=0（0x17）；
   - 发布方以 5.0 CONNECT 携带 Request Problem Information=1（0x17）；
   - 双方 CONNACK 接受并协商 level 5，订阅/发布一次 QoS1 往返（PUBLISH/PUBACK）；
3. 同时核对客户端输出与真实 broker 日志；打印
   `MQTT5_REQUEST_PROBLEM_INFO executed=... passed=... failed=...`；任一失败退出码 1。

边界：本 harness 只验证 Mosquitto 2.1.4 接受 0x17=0 与 0x17=1 的 CONNECT 并完成
QoS1 往返；0 值对 Reason String / User Property 的抑制语义在本地链路不可观测，
不把白盒覆盖或 CONNECT 被接受写成已观测到 broker 抑制行为。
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
        f"MQTT5_REQUEST_PROBLEM_INFO executed={checker.executed} "
        f"passed={checker.passed} failed={checker.failed}",
        flush=True,
    )
    if checker.failed > 0 and checker.first_failure:
        annotate("MQTT5_REQUEST_PROBLEM_INFO failed: " + checker.first_failure)
    return 0 if checker.failed == 0 else 1


def main() -> int:
    checker = Checker()
    mosquitto = find_mosquitto()
    if not mosquitto:
        print(
            "FAIL mosquitto-not-found :: set MOON_MQTT_MOSQUITTO or install mosquitto 2.x",
            flush=True,
        )
        print("MQTT5_REQUEST_PROBLEM_INFO executed=1 passed=0 failed=1", flush=True)
        return 1
    print(f"broker: {mosquitto}", flush=True)
    print(sandbox_summary(mosquitto), flush=True)

    tmp = tempfile.mkdtemp(prefix="moon-mqtt5-rpi-")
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
        f"moon-mqtt5-rpi-{os.getpid()}.conf",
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
                "examples/live_mqtt5_request_problem_information",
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
        sub_match = re.search(r"CONNECT role=subscriber client_id=(\S+)", out)
        pub_match = re.search(r"CONNECT role=publisher client_id=(\S+)", out)
        cid_sub = sub_match.group(1) if sub_match else ""
        cid_pub = pub_match.group(1) if pub_match else ""
        checker.check(
            "subscriber-connect-0x17-0",
            bool(re.search(
                r"CONNECT role=subscriber client_id=\S+ host=\S+ level=5 "
                r"request_problem_information=0",
                out,
            )),
        )
        checker.check(
            "publisher-connect-0x17-1",
            bool(re.search(
                r"CONNECT role=publisher client_id=\S+ host=\S+ level=5 "
                r"request_problem_information=1",
                out,
            )),
        )
        checker.check(
            "subscriber-connack-accepted",
            bool(re.search(
                r"CONNACK role=subscriber accepted=true props_bytes=\d+ props_hex=",
                out,
            )),
        )
        checker.check(
            "publisher-connack-accepted",
            bool(re.search(
                r"CONNACK role=publisher accepted=true props_bytes=\d+ props_hex=",
                out,
            )),
        )
        checker.check(
            "subscriber-suback",
            "SUBSCRIBE filter=moon/mqtt5/rpi/# packet_id=1 accepted=true" in out,
        )
        checker.check(
            "publish-qos1-sent",
            "PUBLISH_SENT topic=moon/mqtt5/rpi/data payload=rpi-qos1 qos=1 packet_id=1"
            in out,
        )
        checker.check(
            "recv-forwarded-qos1",
            bool(re.search(
                r"RECV topic=moon/mqtt5/rpi/data payload=rpi-qos1 qos=1 props_bytes=\d+",
                out,
            )),
        )
        checker.check(
            "subscriber-puback-sent",
            bool(re.search(r"PUBACK_SENT role=subscriber packet_id=\d+", out)),
        )
        checker.check(
            "publisher-puback-received",
            bool(re.search(
                r"PUBACK_RECEIVED role=publisher packet_id=1 reason=0x00 props_bytes=\d+",
                out,
            )),
        )
        checker.check("disconnect-line", "DISCONNECT level=5 reason=0x00" in out)
        checker.check(
            "boundary-not-observable-declared",
            "BOUNDARY broker_problem_info_suppression=not-observable" in out,
        )
        checker.check("done-line", "DONE request_problem_information" in out)

        time.sleep(0.2)
        broker_text = open(log_path, encoding="utf-8", errors="replace").read()
        print("---- broker log (last 25 lines) ----", flush=True)
        for line in broker_text.splitlines()[-25:]:
            print("broker:", line, flush=True)
        checker.check(
            "broker-saw-subscriber-p5",
            bool(cid_sub) and f"as {cid_sub} (p5," in broker_text,
            cid_sub,
        )
        checker.check(
            "broker-saw-publisher-p5",
            bool(cid_pub) and f"as {cid_pub} (p5," in broker_text,
            cid_pub,
        )
        checker.check(
            "broker-saw-topic",
            "moon/mqtt5/rpi/data" in broker_text,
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
