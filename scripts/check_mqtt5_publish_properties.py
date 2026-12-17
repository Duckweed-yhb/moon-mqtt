#!/usr/bin/env python3
"""MQTT 5.0 PUBLISH 属性（0x01/0x03/0x26，M5.3 第七段）真实 Mosquitto 验收。

    python scripts/check_mqtt5_publish_properties.py

流程：
1. 起真实 Mosquitto（`MOON_MQTT_MOSQUITTO` > PATH > 常见安装路径），随机回环端口，
   只监听 127.0.0.1 / allow_anonymous / persistence false；**不使用 stub broker**；
2. 跑 `moon run examples/live_mqtt5_publish_properties --target native -- 127.0.0.1 <port>`：
   - 发布方 5.0 PUBLISH 带 Payload Format Indicator（0x01=1）、Content Type（0x03）
     与 5 条 User Property（0x26，含同名重复、固定顺序），并与 Response Topic（0x08）
     和 Correlation Data（0x09）同帧；
   - 另有 5.0 PUBLISH 不带属性（三项默认缺席）；
   - 订阅方解码并逐项比对：0x01=1、Content Type 原值、User Property 条数与顺序
     （`trace-id|seq|color|seq|color` 原样）、0x08/0x09 原样；无属性那条 props_bytes=0；
3. 同时核对客户端输出与真实 broker 日志；打印
   `MQTT5_PUBLISH_PROPS executed=... passed=... failed=...`；任一失败退出码 1。

规范依据：MQTT 5.0 §3.3.2.3.2 / §3.3.2.3.7 / §3.3.2.3.9（[MQTT-3.3.2-4] /
[MQTT-3.3.2-17] / [MQTT-3.3.2-18] / [MQTT-3.3.2-19] / [MQTT-3.3.2-20]）：
服务端转发 PUBLISH 时 MUST 原样带出 0x01、0x03 与全部 0x26，且 MUST 保持
User Property 顺序。本 harness 只验证这些属性经真实 Mosquitto 2.1.4 转发后的
逐项到达；0x01=1 时的载荷格式校验（§3.3.2.3.2 接收端 MAY 校验）与 0x01 其它
取值的拒绝由白盒覆盖，broker 不校验载荷格式的部分不冒充已验证。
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
        f"MQTT5_PUBLISH_PROPS executed={checker.executed} "
        f"passed={checker.passed} failed={checker.failed}",
        flush=True,
    )
    if checker.failed > 0 and checker.first_failure:
        annotate("MQTT5_PUBLISH_PROPS failed: " + checker.first_failure)
    return 0 if checker.failed == 0 else 1


def main() -> int:
    checker = Checker()
    mosquitto = find_mosquitto()
    if not mosquitto:
        print(
            "FAIL mosquitto-not-found :: set MOON_MQTT_MOSQUITTO or install mosquitto 2.x",
            flush=True,
        )
        print("MQTT5_PUBLISH_PROPS executed=1 passed=0 failed=1", flush=True)
        return 1
    print(f"broker: {mosquitto}", flush=True)
    print(sandbox_summary(mosquitto), flush=True)

    tmp = tempfile.mkdtemp(prefix="moon-mqtt5-pubprops-")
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
        f"moon-mqtt5-pubprops-{os.getpid()}.conf",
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
                "examples/live_mqtt5_publish_properties",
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
            "SUBSCRIBE filter=moon/mqtt5/pubprops/# packet_id=1 accepted=true" in out,
        )
        checker.check(
            "publish-with-publish-properties",
            "PUBLISH_SENT topic=moon/mqtt5/pubprops/with payload=pubprops-payload "
            "payload_format_indicator=1 content_type=application/json;charset=utf-8 "
            "user_properties=5 response_topic=moon/mqtt5/pubprops/reply/1 "
            "correlation_data=cafe0102" in out,
        )
        checker.check(
            "publish-without-properties",
            "PUBLISH_SENT topic=moon/mqtt5/pubprops/plain payload=pubprops-plain "
            "payload_format_indicator=absent content_type=absent user_properties=0 "
            "response_topic=absent correlation_data=absent" in out,
        )
        checker.check(
            "recv-publish-properties-exact",
            "RECV topic=moon/mqtt5/pubprops/with payload=pubprops-payload "
            "payload_format_indicator=1 "
            "content_type=application/json;charset=utf-8 user_properties=5 "
            "props_bytes=137" in out,
        )
        checker.check(
            "user-properties-order-preserved",
            "USER_PROPERTIES_ORDER "
            "trace-id=abc-123|seq=1|color=red|seq=2|color=blue" in out,
        )
        checker.check(
            "publish-properties-check-flags",
            "CHECK payload_format_indicator_exact=true content_type_exact=true "
            "user_properties_order_exact=true response_topic_exact=true "
            "correlation_data_exact=true" in out,
        )
        checker.check(
            "recv-plain-properties-absent",
            "RECV topic=moon/mqtt5/pubprops/plain payload=pubprops-plain "
            "payload_format_indicator=absent content_type=absent user_properties=0 "
            "props_bytes=0" in out,
        )
        checker.check(
            "plain-absence-flags",
            "ABSENT_CHECK payload_format_indicator_absent=true "
            "content_type_absent=true user_properties_empty=true "
            "response_topic_absent=true correlation_data_absent=true" in out,
        )
        checker.check("done-line", "DONE publish_properties" in out)

        time.sleep(0.2)
        broker_text = open(log_path, encoding="utf-8", errors="replace").read()
        print("---- broker log (last 25 lines) ----", flush=True)
        for line in broker_text.splitlines()[-25:]:
            print("broker:", line, flush=True)
        checker.check(
            "broker-saw-with-topic",
            "moon/mqtt5/pubprops/with" in broker_text,
        )
        checker.check(
            "broker-saw-plain-topic",
            "moon/mqtt5/pubprops/plain" in broker_text,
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
