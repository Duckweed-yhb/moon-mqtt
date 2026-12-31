#!/usr/bin/env python3
"""async/AsyncClient 真实明文 TCP QoS 2 端到端与重连 DUP 验收。

    python scripts/check_async_qos2.py

流程：
1. 起真实 Mosquitto（`MOON_MQTT_MOSQUITTO` > PATH > 常见安装路径），随机回环端口，
   只监听 127.0.0.1 / allow_anonymous / persistence false；**不使用 stub broker**；
2. 跑 `moon run examples/async-qos2 --target native -- 127.0.0.1 <port>`：
   - 订阅方(clean_session=true)订阅 moon/async/qos2/# QoS2；
   - 发布方(clean_session=false)完成一次正常 QoS2 往返：
     PUBLISH(QoS2)→PUBREC→PUBREL→PUBCOMP，订阅方入站 QoS2 只派发一次并回
     PUBREC→PUBREL→PUBCOMP；
   - 再发一条 QoS2 PUBLISH 后不等 PUBREC 直接断 TCP，用同一 client id 重连；
     CONNACK session_present=1 时 AsyncClient 自动重放 DUP=1 的 QoS2 PUBLISH，
     随后完成 PUBREC→PUBREL→PUBCOMP，订阅方收到 replay 消息；
3. 同时核对客户端输出、逐帧 WIRE 日志与真实 broker 日志；打印
   `ASYNC_QOS2 executed=... passed=... failed=...`；任一失败退出码 1。

边界：broker 内部 QoS2 去重表与持久会话状态不可观测；本脚本只验证线上握手帧、
CONNACK session_present=1 下的 DUP 重放与客户端事件/字节日志，示例打印 BOUNDARY 行。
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
        f"ASYNC_QOS2 executed={checker.executed} "
        f"passed={checker.passed} failed={checker.failed}",
        flush=True,
    )
    if checker.failed > 0 and checker.first_failure:
        annotate("ASYNC_QOS2 failed: " + checker.first_failure)
    return 0 if checker.failed == 0 else 1


def main() -> int:
    checker = Checker()
    mosquitto = find_mosquitto()
    if not mosquitto:
        print(
            "FAIL mosquitto-not-found :: set MOON_MQTT_MOSQUITTO or install mosquitto 2.x",
            flush=True,
        )
        print("ASYNC_QOS2 executed=1 passed=0 failed=1", flush=True)
        return 1
    print(f"broker: {mosquitto}", flush=True)
    print(sandbox_summary(mosquitto), flush=True)

    tmp = tempfile.mkdtemp(prefix="moon-async-qos2-")
    os.chmod(tmp, 0o755)
    port_env = os.environ.get("MOON_MQTT_ASYNC_QOS2_PORT", "").strip()
    port = int(port_env) if port_env else free_port()
    conf_text = (
        f"listener {port} 127.0.0.1\n"
        "allow_anonymous true\n"
        "persistence false\n"
    )
    conf, conf_sudo = place_config(
        conf_text,
        f"moon-async-qos2-{os.getpid()}.conf",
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
                "examples/async-qos2",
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
        sub_match = re.search(
            r"CONNECT role=subscriber client_id=(\S+) host=\S+ level=4 clean_session=true",
            out,
        )
        pub_match = re.search(
            r"CONNECT role=publisher client_id=(\S+) host=\S+ level=4 clean_session=false",
            out,
        )
        cid_sub = sub_match.group(1) if sub_match else ""
        cid_pub = pub_match.group(1) if pub_match else ""
        checker.check("subscriber-connect", bool(sub_match), cid_sub)
        checker.check(
            "subscriber-connack",
            "CONNACK role=subscriber accepted=true session_present=false" in out,
        )
        checker.check(
            "subscribe-qos2",
            "SUBSCRIBE role=subscriber filter=moon/async/qos2/# qos=2" in out,
        )
        checker.check("suback-accepted", "SUBACK role=subscriber accepted=true" in out)
        checker.check("publisher-connect", bool(pub_match), cid_pub)
        checker.check(
            "publisher-connack",
            "CONNACK role=publisher accepted=true session_present=false" in out,
        )
        checker.check(
            "normal-publish-sent",
            "PUBLISH_SENT role=publisher phase=normal "
            "topic=moon/async/qos2/data payload=async-qos2-ok qos=2" in out,
        )
        checker.check(
            "normal-publisher-pubrec",
            "PUBREC_RECV role=publisher phase=normal" in out,
        )
        checker.check(
            "normal-publisher-pubrel",
            "PUBREL_SENT role=publisher phase=normal" in out,
        )
        checker.check(
            "normal-publisher-pubcomp",
            "PUBCOMP_RECV role=publisher phase=normal" in out,
        )
        checker.check(
            "normal-publisher-complete",
            "QOS2_NORMAL_PUBLISHER_COMPLETE" in out,
        )
        checker.check(
            "normal-subscriber-received",
            "PUBLISH_RECEIVED role=subscriber phase=normal "
            "topic=moon/async/qos2/data payload=async-qos2-ok qos=2" in out,
        )
        checker.check(
            "normal-subscriber-pubrec",
            "PUBREC_SENT role=subscriber phase=normal" in out,
        )
        checker.check(
            "normal-subscriber-pubrel",
            "PUBREL_RECV role=subscriber phase=normal" in out,
        )
        checker.check(
            "normal-subscriber-pubcomp",
            "PUBCOMP_SENT role=subscriber phase=normal" in out,
        )
        checker.check(
            "normal-subscriber-complete",
            "QOS2_NORMAL_SUBSCRIBER_COMPLETE" in out,
        )
        checker.check(
            "replay-publish-sent",
            "PUBLISH_SENT role=publisher phase=replay "
            "topic=moon/async/qos2/replay payload=async-qos2-replay qos=2" in out,
        )
        checker.check(
            "abrupt-disconnect",
            "DISCONNECT_ABRUPT role=publisher phase=replay "
            "note=closed_tcp_before_pubrec" in out,
        )
        checker.check(
            "publisher-reconnect",
            "RECONNECT role=publisher phase=replay attempt=1" in out,
        )
        checker.check(
            "replay-connack-session-present",
            "CONNACK role=publisher phase=replay accepted=true session_present=true"
            in out,
        )
        checker.check(
            "replay-dup-publish-line",
            bool(
                re.search(
                    r"REPLAY_DUP_PUBLISH role=publisher phase=replay "
                    r"dup=true qos=2 packet_id=\d+",
                    out,
                )
            ),
        )
        checker.check(
            "replay-dup-wire-frame",
            bool(
                re.search(
                    r"WIRE_WRITE role=publisher PUBLISH qos=2 dup=true packet_id=\d+",
                    out,
                )
            ),
        )
        checker.check(
            "replay-publisher-pubrec",
            "PUBREC_RECV role=publisher phase=replay" in out,
        )
        checker.check(
            "replay-publisher-pubrel",
            "PUBREL_SENT role=publisher phase=replay" in out,
        )
        checker.check(
            "replay-publisher-pubcomp",
            "PUBCOMP_RECV role=publisher phase=replay" in out,
        )
        checker.check(
            "replay-publisher-complete",
            "QOS2_REPLAY_PUBLISHER_COMPLETE" in out,
        )
        checker.check(
            "replay-subscriber-received",
            "PUBLISH_RECEIVED role=subscriber phase=replay "
            "topic=moon/async/qos2/replay payload=async-qos2-replay qos=2" in out,
        )
        checker.check(
            "replay-subscriber-pubrec",
            "PUBREC_SENT role=subscriber phase=replay" in out,
        )
        checker.check(
            "replay-subscriber-pubrel",
            "PUBREL_RECV role=subscriber phase=replay" in out,
        )
        checker.check(
            "replay-subscriber-pubcomp",
            "PUBCOMP_SENT role=subscriber phase=replay" in out,
        )
        checker.check(
            "replay-subscriber-complete",
            "QOS2_REPLAY_SUBSCRIBER_COMPLETE" in out,
        )
        checker.check(
            "disconnect-lines",
            "DISCONNECT role=subscriber" in out
            and "DISCONNECT role=publisher" in out,
        )
        checker.check(
            "boundary-line",
            "BOUNDARY broker_internal_qos2_state=not-observable "
            "note=only_wire_qos2_handshake_and_client_dup_replay_observed" in out,
        )
        checker.check("done-line", "DONE async_qos2" in out)

        time.sleep(0.2)
        broker_text = open(log_path, encoding="utf-8", errors="replace").read()
        print("---- broker log (last 45 lines) ----", flush=True)
        for line in broker_text.splitlines()[-45:]:
            print("broker:", line, flush=True)
        checker.check(
            "broker-saw-subscriber",
            bool(cid_sub)
            and bool(
                re.search(
                    rf"New client connected from .* as {re.escape(cid_sub)} \(p[0-9]+,",
                    broker_text,
                )
            ),
            cid_sub,
        )
        checker.check(
            "broker-saw-publisher-reconnect",
            bool(cid_pub)
            and len(
                re.findall(
                    rf"New client connected from .* as {re.escape(cid_pub)} ",
                    broker_text,
                )
            )
            >= 2,
            cid_pub,
        )
        checker.check(
            "broker-saw-subscribe-qos2",
            bool(cid_sub)
            and bool(
                re.search(
                    rf"Received SUBSCRIBE from {re.escape(cid_sub)}",
                    broker_text,
                )
            )
            and "moon/async/qos2/# (QoS 2)" in broker_text,
        )
        checker.check(
            "broker-saw-normal-publish",
            bool(cid_pub)
            and bool(
                re.search(
                    rf"Received PUBLISH from {re.escape(cid_pub)} "
                    r"\(d0, q2, .*'moon/async/qos2/data'",
                    broker_text,
                )
            ),
        )
        checker.check(
            "broker-saw-dup-replay-publish",
            bool(cid_pub)
            and bool(
                re.search(
                    rf"Received PUBLISH from {re.escape(cid_pub)} "
                    r"\(d1, q2, .*'moon/async/qos2/replay'",
                    broker_text,
                )
            ),
        )
        checker.check(
            "broker-saw-subscriber-two-qos2-deliveries",
            bool(cid_sub)
            and len(
                re.findall(
                    rf"Sending PUBLISH to {re.escape(cid_sub)} \(d0, q2, ",
                    broker_text,
                )
            )
            >= 2,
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
