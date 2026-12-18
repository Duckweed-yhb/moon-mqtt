#!/usr/bin/env python3
"""MQTT 5.0 报文流控与尺寸协商（0x21/0x27，M5.3 第九段）真实 Mosquitto 验收。

    python scripts/check_mqtt5_flow_control.py

流程：
1. 起真实 Mosquitto（`MOON_MQTT_MOSQUITTO` > PATH > 常见安装路径），随机回环端口，
   只监听 127.0.0.1 / allow_anonymous / persistence false；**不使用 stub broker**；
2. 跑 `moon run examples/live_mqtt5_flow_control --target native -- 127.0.0.1 <port>`：
   - 订阅方与发布方 5.0 CONNECT 都带 Receive Maximum（0x21）与 Maximum Packet
     Size（0x27）；客户端打印 CONNACK 原始属性段与解析到的两项，harness 独立
     解析 `props_hex` 与客户端打印逐项核对（①）；
   - 订阅方本端 Receive Maximum=1，发布方发 3 条 QoS1；订阅方读第一条后不发
     PUBACK，在 500ms 窗口确认没有第二条到达（服务端在途不超过 1）；再逐条
     PUBACK 收完 3 条（②，记录 broker 是否遵守小上限；超限时本地守卫的 0x93
     错误由示例演示）；
   - 发布方构造超过对端 Maximum Packet Size 的 PUBLISH，确认 `plan_outgoing_publish`
     返回明确错误且 broker 日志没有看到该主题（③）；随后小 QoS0 仍能发送；
3. 同时核对客户端输出与真实 broker 日志；打印
   `MQTT5_FLOW_CONTROL executed=... passed=... skipped=... failed=...`；任一失败退出码 1。
   对端能力不足的检查记 SKIP（不等于 PASS）：Mosquitto 2.0.x（Ubuntu 24.04 的 apt 包）
   只在 CONNACK 回 0x21、不回 0x27，此时「0x27 已宣告」与「超对端上限拒发」两项
   按缺席即不限制处理，如实记为 SKIP 并打印原因，不计入 passed。

规范依据：MQTT 5.0 §3.1.2.11.3（CONNECT 0x21）、§3.1.2.11.4（CONNECT 0x27）、
§3.2.2.3.3（CONNACK 0x21）、§3.2.2.3.6（CONNACK 0x27）、§3.3.4（超限 0x93）与
§4.9 Flow Control。本 harness 只断言真实 Mosquitto 2.1.4 的实测行为。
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
        self.skipped = 0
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

    def skip(self, name: str, reason: str) -> None:
        """Record a check the peer cannot make constructible.

        A skipped check is neither passed nor failed: the peer (here Mosquitto)
        does not offer the property or behaviour the check needs, so the run
        stays green only while the reason is printed and the summary counts it
        as skipped rather than passed.
        """
        self.executed += 1
        self.skipped += 1
        print(f"SKIP {name} :: {reason}", flush=True)


def finish(checker: Checker) -> int:
    print(
        f"MQTT5_FLOW_CONTROL executed={checker.executed} "
        f"passed={checker.passed} skipped={checker.skipped} "
        f"failed={checker.failed}",
        flush=True,
    )
    if checker.failed > 0 and checker.first_failure:
        annotate("MQTT5_FLOW_CONTROL failed: " + checker.first_failure)
    return 0 if checker.failed == 0 else 1


def parse_connack_props(hexstr: str) -> dict[int, int]:
    """Parse the fixed-width CONNECT/CONNACK properties Mosquitto may send.

    Only the properties this repo already implements are decoded; unknown ids
    stop parsing (returns what was read so far) rather than guessing lengths.
    """
    try:
        data = bytes.fromhex(hexstr)
    except ValueError:
        return {}
    widths = {
        0x11: 4,  # Session Expiry Interval
        0x19: 1,  # Request Response Information
        0x21: 2,  # Receive Maximum
        0x22: 2,  # Topic Alias Maximum
        0x27: 4,  # Maximum Packet Size
        0x24: 1,  # Maximum QoS
        0x25: 1,  # Retain Available
        0x28: 1,  # Wildcard Subscription Available
        0x29: 1,  # Subscription Identifier Available
        0x2A: 1,  # Shared Subscription Available
    }
    out: dict[int, int] = {}
    pos = 0
    while pos < len(data):
        pid = data[pos]
        width = widths.get(pid)
        if width is None or pos + 1 + width > len(data):
            break
        value = int.from_bytes(data[pos + 1 : pos + 1 + width], "big")
        out[pid] = value
        pos += 1 + width
    return out


def parse_connack_line(out: str, role: str):
    match = re.search(
        rf"CONNACK role={role} props_bytes=(\d+) props_hex=([0-9a-f]*) "
        r"broker_receive_maximum=(\S+) broker_maximum_packet_size=(\S+)",
        out,
    )
    return match


def main() -> int:
    checker = Checker()
    mosquitto = find_mosquitto()
    if not mosquitto:
        print(
            "FAIL mosquitto-not-found :: set MOON_MQTT_MOSQUITTO or install mosquitto 2.x",
            flush=True,
        )
        print(
            "MQTT5_FLOW_CONTROL executed=1 passed=0 skipped=0 failed=1", flush=True
        )
        return 1
    print(f"broker: {mosquitto}", flush=True)
    print(sandbox_summary(mosquitto), flush=True)

    tmp = tempfile.mkdtemp(prefix="moon-mqtt5-flowcontrol-")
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
        f"moon-mqtt5-flowcontrol-{os.getpid()}.conf",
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
                "examples/live_mqtt5_flow_control",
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
        checker.check(
            "subscriber-connect-declares-flow-control",
            "CONNECT role=subscriber client_id=moon-mqtt5-flowcontrol-sub-" in out
            and "level=5 receive_maximum=1 maximum_packet_size=65536" in out,
        )
        checker.check(
            "publisher-connect-declares-flow-control",
            "CONNECT role=publisher client_id=moon-mqtt5-flowcontrol-pub-" in out
            and "level=5 receive_maximum=10 maximum_packet_size=65536" in out,
        )
        # ① CONNACK 里两项的实际取值与本库解析一致：harness 独立解析 props_hex
        sub_line = parse_connack_line(out, "subscriber")
        pub_line = parse_connack_line(out, "publisher")
        observed_rm: int | None = None
        observed_mps: int | None = None
        for role, match in (("subscriber", sub_line), ("publisher", pub_line)):
            if match is None:
                checker.check(f"{role}-connack-flow-control-consistent", False, "missing CONNACK line")
                continue
            props = parse_connack_props(match.group(2))
            rm_raw = props.get(0x21)
            mps_raw = props.get(0x27)
            printed_rm = match.group(3)
            printed_mps = match.group(4)
            expected_rm = "absent" if rm_raw is None else str(rm_raw)
            expected_mps = "absent" if mps_raw is None else str(mps_raw)
            if role == "subscriber":
                observed_rm, observed_mps = rm_raw, mps_raw
            checker.check(
                f"{role}-connack-flow-control-consistent",
                printed_rm == expected_rm and printed_mps == expected_mps,
                (
                    f"props_hex={match.group(2)} raw_0x21={expected_rm} "
                    f"raw_0x27={expected_mps} printed_receive_maximum={printed_rm} "
                    f"printed_maximum_packet_size={printed_mps}"
                ),
            )
        # Mosquitto 2.0.x（Ubuntu 24.04 的 apt 包）只在 CONNACK 里回 0x21，不回 0x27。
        # 0x27 缺席按规范就是“对端不限制报文大小”，此时构造不出“超出对端上限”，
        # 记 SKIP 并写明原因：不能算 PASS（没验证到），也不算 FAIL（对端没做错）。
        # Receive Maximum 必须真的宣告，否则后面的配额/节流测量失去对象。
        checker.check(
            "connack-receive-maximum-observed",
            observed_rm is not None,
            f"broker_receive_maximum={observed_rm}",
        )
        if observed_mps is None:
            checker.skip(
                "connack-flow-control-observed",
                f"peer omits 0x27 Maximum Packet Size "
                f"(broker_receive_maximum={observed_rm}); absence means no peer limit",
            )
        else:
            checker.check(
                "connack-flow-control-observed",
                True,
                f"broker_receive_maximum={observed_rm} "
                f"broker_maximum_packet_size={observed_mps}",
            )
        checker.check(
            "subscriber-suback",
            "SUBSCRIBE filter=moon/mqtt5/flowcontrol/data packet_id=1 accepted=true" in out,
        )
        for seq in (1, 2, 3):
            checker.check(
                f"publisher-sent-qos1-{seq}",
                (
                    f"PUBLISH_SENT seq={seq} topic=moon/mqtt5/flowcontrol/data "
                    f"payload=fc-{seq} packet_id={seq}"
                )
                in out,
            )
            checker.check(
                f"publisher-puback-{seq}",
                f"PUBACK_RECV seq={seq} packet_id={seq} in_flight=0 send_quota=" in out,
            )
        for seq in (1, 2, 3):
            checker.check(
                f"subscriber-recv-{seq}",
                (
                    f"RECV seq={seq} topic=moon/mqtt5/flowcontrol/data "
                    f"payload=fc-{seq} "
                )
                in out,
            )
        checker.check(
            "inbound-receive-maximum-guard",
            "INBOUND_GUARD local_receive_maximum=1 unacked=1 second_rejected=true "
            "reason_has_0x93=true"
            in out,
        )
        # ② 服务端在途受小 Receive Maximum 限制（500ms 窗口内不超发）
        checker.check(
            "inflight-window-server-respects-limit",
            "INFLIGHT_WINDOW timeout_ms=500 frames_before_ack=1 server_exceeded=false"
            in out,
        )
        checker.check(
            "server-inflight-within-limit",
            "SERVER_INFLIGHT observed_max_unacked=1 limit=1 within_limit=true" in out,
        )
        # ③ 超过对端 Maximum Packet Size 的 PUBLISH 被拒发
        # 对端没宣告 0x27 就没有可比的上限，实用程序会打 OVERSIZE_SKIPPED；此时记 SKIP
        # 并把“客户端没发出去”这件事照常核（示例没尝试发送，broker 自然看不到该主题）。
        over = re.search(
            r"OVERSIZE_REJECT limit=(\d+) size=(\d+) rejected=true error=(.+)",
            out,
        )
        if observed_mps is None:
            checker.check(
                "oversize-skipped-because-peer-limit-absent",
                "OVERSIZE_SKIPPED broker_maximum_packet_size=absent" in out,
                "example must print the skip marker instead of attempting the send",
            )
            checker.skip(
                "oversize-publish-rejected",
                "peer sends no 0x27, so no peer packet-size limit exists to exceed",
            )
        elif over is None:
            checker.check("oversize-publish-rejected", False, "missing OVERSIZE_REJECT line")
        else:
            limit = int(over.group(1))
            size = int(over.group(2))
            err = over.group(3)
            checker.check(
                "oversize-publish-rejected",
                size > limit
                and "exceeds peer maximum packet size" in err
                and str(limit) in err,
                f"limit={limit} size={size} error={err}",
            )
        checker.check(
            "publish-after-reject-sent",
            "PUBLISH_AFTER_REJECT topic=moon/mqtt5/flowcontrol/after sent=true" in out,
        )
        checker.check("done-line", "DONE flow_control" in out)

        time.sleep(0.2)
        broker_text = open(log_path, encoding="utf-8", errors="replace").read()
        print("---- broker log (last 30 lines) ----", flush=True)
        for line in broker_text.splitlines()[-30:]:
            print("broker:", line, flush=True)
        checker.check(
            "broker-saw-data-topic",
            "moon/mqtt5/flowcontrol/data" in broker_text,
        )
        received_from_pub = sum(
            1
            for line in broker_text.splitlines()
            if "Received PUBLISH from moon-mqtt5-flowcontrol-pub-" in line
            and "'moon/mqtt5/flowcontrol/data'" in line
        )
        checker.check(
            "broker-saw-three-qos1-publishes",
            received_from_pub == 3,
            f"received_data_publishes_from_publisher={received_from_pub}",
        )
        checker.check(
            "broker-did-not-see-oversize-topic",
            "moon/mqtt5/flowcontrol/oversize" not in broker_text,
        )
        checker.check(
            "broker-saw-after-reject-topic",
            "moon/mqtt5/flowcontrol/after" in broker_text,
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
