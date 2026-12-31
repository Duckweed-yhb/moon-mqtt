#!/usr/bin/env python3
"""MQTT 5.0 UNSUBSCRIBE / UNSUBACK（M5.3 第十二段）真实 Mosquitto 验收。

    python scripts/check_mqtt5_unsubscribe.py

流程：
1. 起真实 Mosquitto（`MOON_MQTT_MOSQUITTO` > PATH > 常见安装路径），随机回环端口，
   只监听 127.0.0.1 / allow_anonymous / persistence false；**不使用 stub broker**；
2. 跑 `moon run examples/live_mqtt5_unsubscribe --target native -- 127.0.0.1 <port>`：
   - 订阅方与发布方 5.0 CONNECT 协商 level 5；订阅方订阅 moon/mqtt5/unsubscribe/#；
   - 发布方发一条 QoS1 PUBLISH，订阅方收到一次并回 PUBACK；
   - 订阅方发 5.0 UNSUBSCRIBE（packet_id=2，带 0x26 User Property），读 5.0
     UNSUBACK：已订阅过滤器退订成功 Reason Code 0x00；
   - 发布方再发一条 QoS1 PUBLISH，订阅方在 500ms 窗口确认不再收到；发布方读回
     broker 的 PUBACK（打印实际 reason，不预设）；
   - 对从未订阅过的过滤器发 5.0 UNSUBSCRIBE（packet_id=3），读 UNSUBACK 并如实
     记录 Mosquitto 2.1.4 返回的 Reason Code（不预设具体分支，只核对是表 3-9
     合法值并在输出详情中记录实际值）；
3. 同时核对客户端输出与真实 broker 日志；打印
   `MQTT5_UNSUBSCRIBE executed=... passed=... failed=...`；任一失败退出码 1。

边界：本 harness 只观察线上 UNSUBACK Reason Code/属性与退订后无投递；broker
内部订阅表状态不可观测，由示例打印 BOUNDARY 行并在 README 如实记录。UNSUBACK
的其它拒绝原因码（0x80/0x83/0x87/0x8F/0x91）未在真实链路构造，由白盒覆盖。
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
        f"MQTT5_UNSUBSCRIBE executed={checker.executed} "
        f"passed={checker.passed} failed={checker.failed}",
        flush=True,
    )
    if checker.failed > 0 and checker.first_failure:
        annotate("MQTT5_UNSUBSCRIBE failed: " + checker.first_failure)
    return 0 if checker.failed == 0 else 1


def main() -> int:
    checker = Checker()
    mosquitto = find_mosquitto()
    if not mosquitto:
        print(
            "FAIL mosquitto-not-found :: set MOON_MQTT_MOSQUITTO or install mosquitto 2.x",
            flush=True,
        )
        print("MQTT5_UNSUBSCRIBE executed=1 passed=0 failed=1", flush=True)
        return 1
    print(f"broker: {mosquitto}", flush=True)
    print(sandbox_summary(mosquitto), flush=True)

    tmp = tempfile.mkdtemp(prefix="moon-mqtt5-unsub-")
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
        f"moon-mqtt5-unsub-{os.getpid()}.conf",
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
                "examples/live_mqtt5_unsubscribe",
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
            timeout=240,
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
            "subscriber-connect-level5",
            bool(re.search(
                r"CONNECT role=subscriber client_id=\S+ host=\S+ level=5",
                out,
            )),
        )
        checker.check(
            "publisher-connect-level5",
            bool(re.search(
                r"CONNECT role=publisher client_id=\S+ host=\S+ level=5",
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
            "subscribe-qos1",
            "SUBSCRIBE filter=moon/mqtt5/unsubscribe/# packet_id=1 accepted=true"
            in out,
        )
        checker.check(
            "before-publish-sent",
            "PUBLISH_SENT phase=before topic=moon/mqtt5/unsubscribe/data "
            "payload=before-unsub qos=1 packet_id=1" in out,
        )
        checker.check(
            "before-publish-received",
            bool(re.search(
                r"RECV phase=before topic=moon/mqtt5/unsubscribe/data "
                r"payload=before-unsub qos=1 props_bytes=\d+",
                out,
            )),
        )
        checker.check(
            "before-subscriber-puback-sent",
            "PUBACK_SENT role=subscriber phase=before packet_id=1" in out,
        )
        checker.check(
            "before-publisher-puback-received",
            bool(re.search(
                r"PUBACK_RECV role=publisher phase=before packet_id=1 "
                r"reason=0x[0-9a-f]{2} props_bytes=\d+",
                out,
            )),
        )
        checker.check(
            "unsubscribe-success-sent",
            "UNSUBSCRIBE_SENT role=subscriber packet_id=2 "
            "filter=moon/mqtt5/unsubscribe/# user_properties=1" in out,
        )
        checker.check(
            "unsubscribe-success-unsuback-0x00",
            "UNSUBACK_RECV role=subscriber packet_id=2 reason=0x00 "
            "reason_codes=1 reason_string=absent user_properties=0" in out,
        )
        checker.check(
            "after-publish-sent",
            "PUBLISH_SENT phase=after topic=moon/mqtt5/unsubscribe/data "
            "payload=after-unsub qos=1 packet_id=2" in out,
        )
        checker.check(
            "after-publisher-puback-received",
            bool(re.search(
                r"PUBACK_RECV role=publisher phase=after packet_id=2 "
                r"reason=0x[0-9a-f]{2} props_bytes=\d+",
                out,
            )),
        )
        checker.check(
            "no-delivery-after-unsubscribe",
            "NO_DELIVERY_AFTER_UNSUBSCRIBE timeout_ms=500 received=false" in out,
        )
        checker.check(
            "unsubscribe-missing-filter-sent",
            "UNSUBSCRIBE_SENT role=subscriber packet_id=3 "
            "filter=moon/mqtt5/unsubscribe/never-subscribed user_properties=0"
            in out,
        )
        missing_match = re.search(
            r"UNSUBACK_RECV role=subscriber packet_id=3 reason=0x([0-9a-f]{2}) "
            r"reason_codes=1 reason_string=absent user_properties=0",
            out,
        )
        checker.check(
            "unsubscribe-missing-filter-unsuback-observed",
            bool(missing_match)
            and missing_match.group(1) in {"00", "11", "80", "83", "87", "8f", "91"},
            f"observed reason=0x{missing_match.group(1)}" if missing_match else "missing line",
        )
        checker.check("disconnect-line", "DISCONNECT level=5 reason=0x00" in out)
        checker.check(
            "boundary-not-observable-declared",
            "BOUNDARY broker_internal_subscription_state=not-observable" in out,
        )
        checker.check("done-line", "DONE mqtt5_unsubscribe" in out)

        time.sleep(0.2)
        broker_text = open(log_path, encoding="utf-8", errors="replace").read()
        print("---- broker log (last 30 lines) ----", flush=True)
        for line in broker_text.splitlines()[-30:]:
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
            "broker-saw-two-qos1-publishes",
            bool(cid_pub)
            and len(re.findall(
                rf"Received PUBLISH from {re.escape(cid_pub)} .*q1.*moon/mqtt5/unsubscribe/data",
                broker_text,
            )) >= 2,
        )
        checker.check(
            "broker-saw-unsubscribe",
            bool(cid_sub)
            and bool(re.search(
                rf"Received UNSUBSCRIBE from {re.escape(cid_sub)}", broker_text
            )),
        )
        checker.check(
            "broker-saw-unsuback",
            bool(cid_sub)
            and bool(re.search(
                rf"Sending UNSUBACK to {re.escape(cid_sub)}", broker_text
            )),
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
