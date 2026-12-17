#!/usr/bin/env python3
"""MQTT 5.0 请求/响应属性（0x19/0x1A/0x08/0x09，M5.3 第六段）真实 Mosquitto 验收。

    python scripts/check_mqtt5_request_response.py

流程：
1. 起真实 Mosquitto（`MOON_MQTT_MOSQUITTO` > PATH > 常见安装路径），随机回环端口，
   只监听 127.0.0.1 / allow_anonymous / persistence false；**不使用 stub broker**；
2. 跑 `moon run examples/live_mqtt5_request_response --target native -- 127.0.0.1 <port>`：
   - 订阅方 5.0 CONNECT 携带 Request Response Information（0x19=1），解析 CONNACK
     属性段并如实报告 Response Information（0x1A）是 present/absent/unparsed；
   - 发布方发带 Response Topic（0x08）与 Correlation Data（0x09）的 PUBLISH，
     以及一条不带属性的 PUBLISH；
   - 订阅方校验经真实 broker 转发后 0x08/0x09 原样到达，无属性那条两项缺失；
3. 同时核对客户端输出与真实 broker 日志；打印
   `MQTT5_REQUEST_RESPONSE executed=... passed=... failed=...`；任一失败退出码 1。

broker 是否下发 Response Information（0x1A）由真实 Mosquitto 决定；本 harness 只
断言客户端如实报告了 broker 下发的内容，不把 broker 未实现的能力说成已互操作。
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
        f"MQTT5_REQUEST_RESPONSE executed={checker.executed} "
        f"passed={checker.passed} failed={checker.failed}",
        flush=True,
    )
    if checker.failed > 0 and checker.first_failure:
        annotate("MQTT5_REQUEST_RESPONSE failed: " + checker.first_failure)
    return 0 if checker.failed == 0 else 1


def main() -> int:
    checker = Checker()
    mosquitto = find_mosquitto()
    if not mosquitto:
        print(
            "FAIL mosquitto-not-found :: set MOON_MQTT_MOSQUITTO or install mosquitto 2.x",
            flush=True,
        )
        print("MQTT5_REQUEST_RESPONSE executed=1 passed=0 failed=1", flush=True)
        return 1
    print(f"broker: {mosquitto}", flush=True)
    print(sandbox_summary(mosquitto), flush=True)

    tmp = tempfile.mkdtemp(prefix="moon-mqtt5-reqresp-")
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
        f"moon-mqtt5-reqresp-{os.getpid()}.conf",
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
                "examples/live_mqtt5_request_response",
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
            "subscriber-connect-request-response-info",
            "CONNECT role=subscriber client_id=moon-mqtt5-reqresp-sub-" in out
            and "level=5 request_response_information=1" in out,
        )
        checker.check(
            "publisher-connect-default",
            "CONNECT role=publisher client_id=moon-mqtt5-reqresp-pub-" in out
            and "level=5 request_response_information=0" in out,
        )
        checker.check(
            "connack-subscriber-props-reported",
            bool(re.search(r"CONNACK role=subscriber props_bytes=\d+ props_hex=", out)),
        )
        resp_lines = [
            line
            for line in out.splitlines()
            if line.startswith("RESPONSE_INFORMATION role=subscriber ")
        ]
        checker.check(
            "connack-response-information-reported",
            len(resp_lines) == 1
            and (
                resp_lines[0] == "RESPONSE_INFORMATION role=subscriber status=absent"
                or resp_lines[0].startswith(
                    "RESPONSE_INFORMATION role=subscriber status=present value="
                )
                or resp_lines[0].startswith(
                    "RESPONSE_INFORMATION role=subscriber status=unparsed detail="
                )
            ),
            resp_lines[0] if resp_lines else "missing",
        )
        checker.check(
            "subscriber-suback",
            "SUBSCRIBE filter=moon/mqtt5/reqresp/# packet_id=1 accepted=true" in out,
        )
        checker.check(
            "publish-with-response-topic-and-correlation-data",
            "PUBLISH_SENT topic=moon/mqtt5/reqresp/request payload=reqresp-request "
            "response_topic=moon/mqtt5/reqresp/reply/1 correlation_data=cafe0102" in out,
        )
        checker.check(
            "publish-without-properties",
            "PUBLISH_SENT topic=moon/mqtt5/reqresp/plain payload=reqresp-plain "
            "response_topic=absent correlation_data=absent" in out,
        )
        checker.check(
            "recv-forwarded-response-topic-and-correlation-data",
            "RECV topic=moon/mqtt5/reqresp/request payload=reqresp-request "
            "response_topic=moon/mqtt5/reqresp/reply/1 correlation_data=cafe0102 "
            "props_bytes=" in out,
        )
        checker.check(
            "forward-properties-exact",
            "FORWARD_CHECK topic=moon/mqtt5/reqresp/request "
            "response_topic_exact=true correlation_data_exact=true" in out,
        )
        checker.check(
            "recv-plain-has-no-request-response-properties",
            "RECV topic=moon/mqtt5/reqresp/plain payload=reqresp-plain "
            "response_topic=absent correlation_data=absent props_bytes=0" in out,
        )
        checker.check(
            "plain-properties-absent",
            "ABSENT_CHECK topic=moon/mqtt5/reqresp/plain "
            "response_topic_absent=true correlation_data_absent=true" in out,
        )
        checker.check("done-line", "DONE request_response" in out)

        time.sleep(0.2)
        broker_text = open(log_path, encoding="utf-8", errors="replace").read()
        print("---- broker log (last 25 lines) ----", flush=True)
        for line in broker_text.splitlines()[-25:]:
            print("broker:", line, flush=True)
        checker.check(
            "broker-saw-request-topic",
            "moon/mqtt5/reqresp/request" in broker_text,
        )
        checker.check(
            "broker-saw-plain-topic",
            "moon/mqtt5/reqresp/plain" in broker_text,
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
