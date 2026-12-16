#!/usr/bin/env python3
"""MQTT 5.0 Will Properties / Will Delay 真实 Mosquitto 验收（M5.3 第四段）。

    python scripts/check_mqtt5_will_delay.py

流程：
1. 起真实 Mosquitto（`MOON_MQTT_MOSQUITTO` > PATH > 常见安装路径），随机回环端口，
   只监听 127.0.0.1 / allow_anonymous / persistence false；**不使用 stub broker**；
2. 跑 `moon run examples/live_mqtt5_will_delay --target native -- 127.0.0.1 <port> 3`：
   - 5.0 CONNECT 携带 Will Properties（0x18 Will Delay=3、0x01、0x03、0x08、0x09、
     0x26）与 Session Expiry=60，建立连接后不发 DISCONNECT 直接关闭 TCP；
   - 订阅方在 3s 量级后收到遗嘱（客户端打印精确 closed_at_ms / received_at_ms /
     elapsed_ms，不取整不美化）；
   - 第二段同样带 Will Delay=3，断开后 1000ms 左右用同 clientId + Clean Start=0
     重连，订阅方在 5s 超时窗口内必须收不到任何 PUBLISH（断言「未收到」也有窗口）；
3. 同时核对客户端输出与真实 broker 日志，打印
   `MQTT5_WILL_DELAY executed=... passed=... failed=...`；任一失败退出码 1。

真实对端是 Mosquitto 进程；stub broker 不实现遗嘱，本脚本不启动、不引用它。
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

DELAY_SECONDS = 3
# 3s 延迟的验收窗口：下界为规范下界 3000ms 减去 50ms 调度/测量容差（不是
# 放宽到能接受立即投递），上界防止卡死/异常长延迟。客户端日志保留精确
# elapsed_ms，不取整、不美化。
MIN_DELAY_MS = DELAY_SECONDS * 1000 - 50
MAX_DELAY_MS = 5000
CANCEL_WINDOW_MS = DELAY_SECONDS * 1000 + 2000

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
        f"MQTT5_WILL_DELAY executed={checker.executed} "
        f"passed={checker.passed} failed={checker.failed}",
        flush=True,
    )
    if checker.failed > 0 and checker.first_failure:
        annotate("MQTT5_WILL_DELAY failed: " + checker.first_failure)
    return 0 if checker.failed == 0 else 1


def find_line(text: str, prefix: str) -> str:
    for line in text.splitlines():
        if line.startswith(prefix):
            return line
    return ""


def parse_kv(line: str) -> dict[str, str]:
    fields: dict[str, str] = {}
    for token in line.split():
        if "=" in token:
            key, value = token.split("=", 1)
            fields[key] = value
    return fields


def main() -> int:
    checker = Checker()
    mosquitto = find_mosquitto()
    if not mosquitto:
        print(
            "FAIL mosquitto-not-found :: set MOON_MQTT_MOSQUITTO or install mosquitto 2.x",
            flush=True,
        )
        print("MQTT5_WILL_DELAY executed=1 passed=0 failed=1", flush=True)
        return 1
    print(f"broker: {mosquitto}", flush=True)
    print(sandbox_summary(mosquitto), flush=True)

    tmp = tempfile.mkdtemp(prefix="moon-mqtt5-will-")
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
        f"moon-mqtt5-will-{os.getpid()}.conf",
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
                "examples/live_mqtt5_will_delay",
                "--target",
                "native",
                "--",
                "127.0.0.1",
                str(port),
                str(DELAY_SECONDS),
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
            "subscriber-connected",
            "CONNECT role=subscriber" in out
            and "level=5" in out
            and "SUBSCRIBE filter=moon/mqtt5/will/# packet_id=1 accepted=true" in out,
        )

        encoded_line = find_line(out, "WILL_PROPERTIES_ENCODED ")
        checker.check(
            "will-properties-encoded-and-decoded",
            encoded_line
            == "WILL_PROPERTIES_ENCODED will_delay=3 payload_format=1 "
            "content_type=text/plain response_topic=moon/mqtt5/will/response "
            "correlation_data=cafe user_properties=source:moon-mqtt unknown_bytes=0",
            encoded_line,
        )

        setter_a_line = find_line(out, "WILLSETTER_A_CONNECT ")
        checker.check(
            "willsetter-a-connect",
            "session_expiry=60" in setter_a_line
            and "will_delay=3" in setter_a_line
            and "will_topic=moon/mqtt5/will/delay" in setter_a_line
            and "clean_start=1" in setter_a_line,
            setter_a_line,
        )
        checker.check(
            "willsetter-a-abrupt-close",
            "WILLSETTER_A_CLOSED_ABRUPTLY closed_at_ms=" in out,
        )

        will_lines = [
            line for line in out.splitlines() if line.startswith("WILL_RECEIVED ")
        ]
        checker.check(
            "will-delayed-delivery-single",
            len(will_lines) == 1,
            f"WILL_RECEIVED lines={len(will_lines)}",
        )
        if will_lines:
            fields = parse_kv(will_lines[0])
            ok_topic = fields.get("topic") == "moon/mqtt5/will/delay"
            ok_payload = fields.get("payload") == "will-delay-fired"
            try:
                closed_ms = int(fields.get("closed_at_ms", "-1"))
                received_ms = int(fields.get("received_at_ms", "-1"))
                elapsed_ms = int(fields.get("elapsed_ms", "-1"))
            except ValueError:
                closed_ms = received_ms = elapsed_ms = -1
            checker.check(
                "will-delivery-topic-payload",
                ok_topic and ok_payload,
                f"topic={fields.get('topic')} payload={fields.get('payload')}",
            )
            checker.check(
                "will-delivery-timestamps-consistent",
                closed_ms > 0 and received_ms >= closed_ms
                and received_ms - closed_ms == elapsed_ms,
                f"closed_at_ms={closed_ms} received_at_ms={received_ms} elapsed_ms={elapsed_ms}",
            )
            checker.check(
                "will-delivered-near-3s",
                MIN_DELAY_MS <= elapsed_ms <= MAX_DELAY_MS,
                f"elapsed_ms={elapsed_ms} expected_range={MIN_DELAY_MS}..{MAX_DELAY_MS}",
            )
            print(
                f"MEASURED will_delay_elapsed_ms={elapsed_ms} "
                f"closed_at_ms={closed_ms} received_at_ms={received_ms}",
                flush=True,
            )

        setter_b_line = find_line(out, "WILLSETTER_B_CONNECT ")
        checker.check(
            "willsetter-b-connect",
            "session_expiry=60" in setter_b_line
            and "will_delay=3" in setter_b_line
            and "will_topic=moon/mqtt5/will/cancel" in setter_b_line
            and "clean_start=1" in setter_b_line,
            setter_b_line,
        )
        early_line = find_line(out, "NO_EARLY_DELIVERY ")
        early_fields = parse_kv(early_line)
        try:
            early_ms = int(early_fields.get("elapsed_ms", "-1"))
        except ValueError:
            early_ms = -1
        checker.check(
            "no-early-delivery-in-window",
            early_line.endswith("frames=0") and 0 < early_ms < DELAY_SECONDS * 1000,
            early_line,
        )
        reconnect_line = find_line(out, "RECONNECT ")
        reconnect_fields = parse_kv(reconnect_line)
        try:
            reconnect_ms = int(reconnect_fields.get("after_ms", "-1"))
        except ValueError:
            reconnect_ms = -1
        checker.check(
            "same-client-id-reconnect-within-3s",
            "client_id=" in reconnect_line
            and "within_window=true" in reconnect_line
            and 0 < reconnect_ms < DELAY_SECONDS * 1000,
            reconnect_line,
        )
        cancelled_line = find_line(out, "WILL_CANCELLED ")
        cancelled_fields = parse_kv(cancelled_line)
        try:
            waited_ms = int(cancelled_fields.get("waited_ms", "-1"))
            window_ms = int(cancelled_fields.get("window_ms", "-1"))
        except ValueError:
            waited_ms = window_ms = -1
        checker.check(
            "will-cancelled-after-timeout-window",
            cancelled_fields.get("topic") == "moon/mqtt5/will/cancel"
            and cancelled_fields.get("frames") == "0"
            and window_ms == CANCEL_WINDOW_MS
            and waited_ms >= CANCEL_WINDOW_MS
            and waited_ms >= DELAY_SECONDS * 1000,
            f"waited_ms={waited_ms} window_ms={window_ms} frames={cancelled_fields.get('frames')}",
        )
        checker.check("done-line", f"DONE will_delay={DELAY_SECONDS}" in out)

        time.sleep(0.2)
        broker_text = open(log_path, encoding="utf-8", errors="replace").read()
        print("---- broker log (last 25 lines) ----", flush=True)
        for line in broker_text.splitlines()[-25:]:
            print("broker:", line, flush=True)
        checker.check(
            "broker-saw-will-publish",
            "moon/mqtt5/will/delay" in broker_text,
            "broker log mentions will topic moon/mqtt5/will/delay",
        )
        # Mosquitto -v 日志会记录 will 主题；取消场景的主题不应出现在 PUBLISH 行里。
        publish_cancel_lines = [
            line
            for line in broker_text.splitlines()
            if "moon/mqtt5/will/cancel" in line and "Sending PUBLISH" in line
        ]
        checker.check(
            "broker-sent-no-cancelled-will",
            len(publish_cancel_lines) == 0,
            f"Sending PUBLISH lines for cancel topic={len(publish_cancel_lines)}",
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
