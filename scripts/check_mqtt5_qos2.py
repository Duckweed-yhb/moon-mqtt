#!/usr/bin/env python3
"""MQTT 5.0 QoS 2 端到端（PUBREC/PUBREL/PUBCOMP，M5.3 第十一段）真实 Mosquitto 验收。

    python scripts/check_mqtt5_qos2.py

流程：
1. 起真实 Mosquitto（`MOON_MQTT_MOSQUITTO` > PATH > 常见安装路径），随机回环端口，
   只监听 127.0.0.1 / allow_anonymous / persistence false；**不使用 stub broker**；
2. 跑 `moon run examples/live_mqtt5_qos2 --target native -- 127.0.0.1 <port>`：
   - 订阅方与发布方 5.0 CONNECT 协商 level 5，订阅方以 QoS2 订阅 topic；
   - 第 1 次 QoS 2 往返（packet_id=1）：PUBLISH → PUBREC → PUBREL → PUBCOMP，
     发布方在发完 PUBREL 后再发一帧重复 PUBREL（重发/重复场景），并核对
     订阅方对 broker 转发的 PUBREL 回 PUBCOMP；
   - 第 2 次 QoS 2 往返复用同一 packet_id=1（前一次 PUBCOMP 已完成释放），
     再次完成 PUBLISH → PUBREC → PUBREL → PUBCOMP；
3. 同时核对客户端输出与真实 broker 日志；打印
   `MQTT5_QOS2 executed=... passed=... failed=...`；任一失败退出码 1。

边界：本 harness 只观察线上 QoS 2 握手、重复 PUBREL 的 broker 响应与客户端状态机
计数；broker 内部去重表、packet id 生命周期与重传策略不可观测，由示例打印
BOUNDARY 行并在 README 如实记录，不把不可观测行为写成已覆盖。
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
        f"MQTT5_QOS2 executed={checker.executed} "
        f"passed={checker.passed} failed={checker.failed}",
        flush=True,
    )
    if checker.failed > 0 and checker.first_failure:
        annotate("MQTT5_QOS2 failed: " + checker.first_failure)
    return 0 if checker.failed == 0 else 1


def main() -> int:
    checker = Checker()
    mosquitto = find_mosquitto()
    if not mosquitto:
        print(
            "FAIL mosquitto-not-found :: set MOON_MQTT_MOSQUITTO or install mosquitto 2.x",
            flush=True,
        )
        print("MQTT5_QOS2 executed=1 passed=0 failed=1", flush=True)
        return 1
    print(f"broker: {mosquitto}", flush=True)
    print(sandbox_summary(mosquitto), flush=True)

    tmp = tempfile.mkdtemp(prefix="moon-mqtt5-qos2-")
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
        f"moon-mqtt5-qos2-{os.getpid()}.conf",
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
                "examples/live_mqtt5_qos2",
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
            "subscribe-qos2",
            "SUBSCRIBE filter=moon/mqtt5/qos2/# packet_id=1 qos=2 accepted=true"
            in out,
        )
        # 第 1 次 QoS 2 往返 + 重复 PUBREL 场景
        checker.check(
            "seq1-publish-sent-qos2",
            "PUBLISH_SENT seq=1 topic=moon/mqtt5/qos2/data payload=qos2-one "
            "qos=2 packet_id=1 dup=false" in out,
        )
        checker.check(
            "seq1-publish-recv-delivered-once",
            bool(re.search(
                r"PUBLISH_RECV seq=1 topic=moon/mqtt5/qos2/data payload=qos2-one "
                r"qos=2 packet_id=\d+ publisher_packet_id=1 delivered=true props_bytes=\d+",
                out,
            )),
        )
        checker.check(
            "seq1-subscriber-pubrec-sent",
            bool(re.search(
                r"PUBREC_SENT role=subscriber packet_id=\d+ reason=0x00 duplicate=false",
                out,
            )),
        )
        checker.check(
            "seq1-publisher-pubrec-recv",
            "PUBREC_RECV role=publisher packet_id=1 reason=0x00" in out,
        )
        checker.check(
            "seq1-publisher-pubrel-sent",
            "PUBREL_SENT role=publisher packet_id=1 retransmit=false" in out,
        )
        checker.check(
            "seq1-publisher-pubrel-duplicate-sent",
            "PUBREL_DUP_SENT role=publisher packet_id=1 retransmit=true" in out,
        )
        checker.check(
            "seq1-subscriber-pubrel-recv",
            bool(re.search(
                r"PUBREL_RECV role=subscriber packet_id=\d+ reason=0x00", out
            )),
        )
        checker.check(
            "seq1-subscriber-pubcomp-sent",
            bool(re.search(
                r"PUBCOMP_SENT role=subscriber packet_id=\d+ reason=0x00", out
            )),
        )
        checker.check(
            "seq1-publisher-pubcomp-completed",
            bool(re.search(
                r"PUBCOMP_RECV role=publisher packet_id=1 reason=0x00 "
                r"state=completed",
                out,
            )),
        )
        dup_seen = re.search(
            r"PUBCOMP_DUP_RECV role=publisher packet_id=1 "
            r"(reason=0x([0-9a-f]{2}) state=(ignored|rejected) present=true|present=false)",
            out,
        )
        checker.check(
            "seq1-duplicate-pubrel-pubcomp-handled",
            bool(dup_seen)
            and (
                "present=false" in dup_seen.group(0)
                or dup_seen.group(3) == "ignored"
            ),
            dup_seen.group(0) if dup_seen else "missing PUBCOMP_DUP_RECV line",
        )
        # 第 2 次 QoS 2 往返：packet_id=1 复用
        checker.check(
            "seq2-publish-sent-reused-packet-id",
            "PUBLISH_SENT seq=2 topic=moon/mqtt5/qos2/data payload=qos2-two "
            "qos=2 packet_id=1 dup=false" in out,
        )
        checker.check(
            "seq2-publish-recv-delivered-once",
            bool(re.search(
                r"PUBLISH_RECV seq=2 topic=moon/mqtt5/qos2/data payload=qos2-two "
                r"qos=2 packet_id=\d+ publisher_packet_id=1 delivered=true props_bytes=\d+",
                out,
            )),
        )
        checker.check(
            "seq2-subscriber-pubrec-sent",
            len(re.findall(
                r"PUBREC_SENT role=subscriber packet_id=\d+ reason=0x00 duplicate=false",
                out,
            )) >= 2,
        )
        checker.check(
            "seq2-publisher-pubrec-recv",
            out.count("PUBREC_RECV role=publisher packet_id=1 reason=0x00") >= 2,
        )
        checker.check(
            "seq2-publisher-pubrel-sent",
            out.count("PUBREL_SENT role=publisher packet_id=1 retransmit=false") >= 2,
        )
        checker.check(
            "seq2-subscriber-pubrel-recv",
            len(re.findall(
                r"PUBREL_RECV role=subscriber packet_id=\d+ reason=0x00", out
            )) >= 2,
        )
        checker.check(
            "seq2-subscriber-pubcomp-sent",
            len(re.findall(
                r"PUBCOMP_SENT role=subscriber packet_id=\d+ reason=0x00", out
            )) >= 2,
        )
        checker.check(
            "seq2-publisher-pubcomp-completed",
            out.count(
                "PUBCOMP_RECV role=publisher packet_id=1 reason=0x00 state=completed"
            ) >= 2,
        )
        checker.check(
            "packet-id-reuse-line",
            "PACKET_ID_REUSED packet_id=1 seq=1_completed=true "
            "seq=2_completed=true completed_after_seq1=1" in out,
        )
        checker.check(
            "qos2-state-counters",
            "QOS2_STATE pub_completed=2 pub_rejected=0 pub_duplicate_pubrec=0 "
            "sub_delivered=2 sub_duplicate_publish=0 sub_duplicate_pubrel=0"
            in out,
        )
        checker.check("disconnect-line", "DISCONNECT level=5 reason=0x00" in out)
        checker.check(
            "boundary-not-observable-declared",
            "BOUNDARY broker_internal_qos2_dedup_and_packet_id_state=not-observable"
            in out,
        )
        checker.check("done-line", "DONE mqtt5_qos2" in out)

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
            "broker-saw-qos2-publish",
            bool(cid_pub)
            and bool(re.search(
                rf"Received PUBLISH from {re.escape(cid_pub)} .*q2.*moon/mqtt5/qos2/data",
                broker_text,
            )),
        )
        pubrel_count = 0
        if cid_pub:
            pubrel_count = len(re.findall(
                rf"Received PUBREL from {re.escape(cid_pub)}", broker_text
            ))
        checker.check(
            "broker-saw-duplicate-pubrel-from-publisher",
            pubrel_count >= 3,
            f"count={pubrel_count}",
        )
        checker.check(
            "broker-saw-pubcomp-to-publisher",
            bool(cid_pub)
            and bool(re.search(
                rf"Sending PUBCOMP to {re.escape(cid_pub)}", broker_text
            )),
        )
        checker.check(
            "broker-saw-pubcomp-from-subscriber",
            bool(cid_sub)
            and bool(re.search(
                rf"Received PUBCOMP from {re.escape(cid_sub)}", broker_text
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
