#!/usr/bin/env python3
"""MQTT 5.0 Assigned Client Identifier（0x12）/ Server Keep Alive（0x13）
（M5.3 第十四段）验收：真实 Mosquitto 2.1.4。

    python scripts/check_mqtt5_connack_params.py

流程（真实 Mosquitto 2.1.4，随机回环端口，allow_anonymous / persistence false，
`max_keepalive 10`，**不使用桩 broker**）：

1. `examples/live_mqtt5_connack_params` 以空 ClientID（Clean Start=1）与
   Keep Alive=60 发 5.0 CONNECT；核对 CONNACK 带 Assigned Client Identifier
   （0x12，非空、由 broker 分配）与 Server Keep Alive（0x13=10），会话状态机
   采纳分配值并把生效 Keep Alive 覆盖为 10（PING 阈值 5000ms）。
2. 正常 PINGREQ/PINGRESP 后断开；用会话构造的重连 CONNECT（ClientID=分配值、
   Keep Alive=10）重连；核对 CONNACK 不再带 0x12，且客户端本次 Keep Alive=10
   已不超过 max_keepalive，CONNACK 不再带 0x13；生效值保持 10 并再次 PING。
3. 核对 broker `-v` 日志：两次连接使用同一个 broker 分配 ClientID（第二次使用
   分配值重连），且第二次 CONNECT 的 Keep Alive 为 10（k10），不是 60。

打印 `MQTT5_CONNACK_PARAMS executed=... passed=... failed=...`；任一失败退出 1。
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


class Checker:
    def __init__(self) -> None:
        self.executed = 0
        self.passed = 0
        self.failed = 0

    def check(self, name: str, condition: bool, detail: str = "") -> bool:
        self.executed += 1
        if condition:
            self.passed += 1
            print(f"PASS {name}" + (f" :: {detail}" if detail else ""), flush=True)
        else:
            self.failed += 1
            print(f"FAIL {name}" + (f" :: {detail}" if detail else ""), flush=True)
        return condition


def run_example(port: int) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [
            "moon",
            "run",
            "examples/live_mqtt5_connack_params",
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


def main() -> int:
    checker = Checker()
    mosquitto = find_mosquitto()
    if not mosquitto:
        print(
            "FAIL mosquitto-not-found :: set MOON_MQTT_MOSQUITTO or put mosquitto on PATH",
            flush=True,
        )
        checker.check("mosquitto-found", False)
        print(
            f"MQTT5_CONNACK_PARAMS executed={checker.executed} "
            f"passed={checker.passed} failed={checker.failed}",
            flush=True,
        )
        return 1
    print(sandbox_summary(mosquitto), flush=True)

    tmp = tempfile.mkdtemp(prefix="moon-mqtt5-connack-params-mosq-")
    os.chmod(tmp, 0o755)
    fixed_port = os.environ.get("MOON_MQTT5_PORT", "").strip()
    port = int(fixed_port) if fixed_port else free_port()
    conf_text = (
        f"listener {port} 127.0.0.1\n"
        "allow_anonymous true\n"
        "persistence false\n"
        "max_keepalive 10\n"
    )
    conf, conf_sudo = place_config(
        conf_text,
        f"moon-mqtt5-connack-params-{os.getpid()}.conf",
        pathlib.Path(tmp),
        mosquitto,
    )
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
            "mosquitto-started",
            ready,
            f"port={port} exit={broker.returncode}",
        ):
            return 1
        version_match = re.search(r"mosquitto version ([0-9][0-9A-Za-z.\-]*)", text)
        broker_version = version_match.group(1) if version_match else "unknown"
        checker.check(
            "mosquitto-is-real",
            bool(version_match) and broker_version.startswith("2."),
            f"version={broker_version} (no stub broker is used)",
        )
        print("---- real Mosquitto client stdout ----", flush=True)
        run = run_example(port)
        out = run.stdout
        print(out, flush=True)
        if run.stderr.strip():
            print("---- real Mosquitto client stderr ----", flush=True)
            print(run.stderr[:2000], flush=True)
        checker.check(
            "real-client-exit-0",
            run.returncode == 0,
            f"exit={run.returncode}",
        )
        checker.check(
            "real-connect-empty-client-id-keepalive-60",
            "CONNECT_SENT client_id=empty keep_alive=60 level=5" in out,
        )
        assign_match = re.search(
            r"CONNACK_ASSIGNMENT assigned=(\S+) assigned_present=true "
            r"server_keep_alive=10 server_keep_alive_present=true",
            out,
        )
        assigned_id = assign_match.group(1) if assign_match else ""
        checker.check(
            "real-connack-assigned-client-id-present",
            bool(assign_match) and assigned_id not in ("", "-"),
            f"assigned={assigned_id or '?'}",
        )
        checker.check(
            "real-params-adopted-assigned-id",
            bool(assigned_id)
            and (
                "PARAMS_ASSIGNED requested_client_id=empty "
                f"effective_client_id={assigned_id} source=assigned_0x12"
            )
            in out,
        )
        checker.check(
            "real-keepalive-overridden-by-0x13",
            "KEEPALIVE requested=60 effective=10 "
            "source=server_keep_alive_0x13 ping_due_ms=5000" in out,
        )
        checker.check("real-pingresp-normal", "PINGRESP_OK normal_flow=true" in out)
        checker.check(
            "real-disconnect-normal",
            "DISCONNECT level=5 reason=0x00" in out,
        )
        checker.check(
            "real-reconnect-uses-assigned-id-and-effective-keepalive",
            bool(assigned_id)
            and (
                f"RECONNECT_CONNECT_SENT client_id={assigned_id} "
                "keep_alive=10 level=5"
            )
            in out,
        )
        checker.check(
            "real-reconnect-connack-without-0x12-or-0x13",
            "CONNACK_RECONNECT_ASSIGNMENT assigned=- assigned_present=false "
            "server_keep_alive=- server_keep_alive_present=false" in out,
        )
        checker.check(
            "real-reconnect-params-stable",
            bool(assigned_id)
            and (
                "PARAMS_RECONNECT "
                f"effective_client_id={assigned_id} assigned_client_id={assigned_id} "
                "effective_keep_alive=10 source=connect_request "
                "server_keep_alive_present=false"
            )
            in out,
        )
        checker.check(
            "real-pingresp-reconnect",
            "PINGRESP_OK reconnect_flow=true" in out,
        )
        checker.check(
            "real-disconnect-reconnect",
            "DISCONNECT_RECONNECT level=5 reason=0x00" in out,
        )
        checker.check(
            "real-boundary-line",
            "BOUNDARY broker_allocated_client_id=observed "
            "assigned_format_not_assumed=true "
            "server_keep_alive_override_layer=session.ConnectParamsV5Session "
            "high_level_client_level4_unchanged=true" in out,
        )
        checker.check(
            "real-done",
            "DONE connack_params=assigned+server_keep_alive" in out,
        )
        time.sleep(0.3)
        broker_text = open(log_path, encoding="utf-8", errors="replace").read()
        print("---- real Mosquitto broker log (last 30 lines) ----", flush=True)
        for line in broker_text.splitlines()[-30:]:
            print("broker:", line, flush=True)
        connects = re.findall(
            r"New client connected from \S+ as (\S+) \(p\d+, c\d+, k(\d+)\)",
            broker_text,
        )
        print(f"[harness] connects={connects}", flush=True)
        checker.check(
            "real-broker-two-connects",
            len(connects) == 2,
            f"connects={connects}",
        )
        if assigned_id and len(connects) == 2:
            checker.check(
                "real-broker-first-client-id-is-assigned",
                connects[0][0] == assigned_id,
                f"log_id={connects[0][0]} assigned={assigned_id}",
            )
            checker.check(
                "real-broker-reconnect-client-id-same-assigned",
                connects[1][0] == assigned_id,
                f"log_id={connects[1][0]} assigned={assigned_id}",
            )
            checker.check(
                "real-broker-first-connect-keepalive-60",
                connects[0][1] == "60",
                f"k={connects[0][1]}",
            )
            checker.check(
                "real-broker-reconnect-connect-keepalive-10",
                connects[1][1] == "10",
                f"k={connects[1][1]}",
            )
        else:
            checker.check("real-broker-first-client-id-is-assigned", False)
            checker.check("real-broker-reconnect-client-id-same-assigned", False)
            checker.check("real-broker-first-connect-keepalive-60", False)
            checker.check("real-broker-reconnect-connect-keepalive-10", False)
        checker.check(
            "real-broker-no-protocol-error",
            "protocol error" not in broker_text.lower()
            and "error" not in broker_text.lower(),
        )
        checker.check(
            "real-broker-two-disconnects",
            broker_text.count("disconnected.") >= 2
            or broker_text.count("Received DISCONNECT") >= 2,
        )
    finally:
        broker.terminate()
        try:
            broker.wait(timeout=5)
        except subprocess.TimeoutExpired:
            broker.kill()
        log.close()
        drop_config(conf, conf_sudo)
        shutil.rmtree(tmp, ignore_errors=True)

    print(
        f"MQTT5_CONNACK_PARAMS executed={checker.executed} "
        f"passed={checker.passed} failed={checker.failed}",
        flush=True,
    )
    return 0 if checker.failed == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
