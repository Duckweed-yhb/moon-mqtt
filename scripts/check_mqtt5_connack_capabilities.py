#!/usr/bin/env python3
"""MQTT 5.0 CONNACK 服务器能力标志（M5.3 第十五段）验收：真实 Mosquitto 2.1.4。

    python scripts/check_mqtt5_connack_capabilities.py

流程（真实 Mosquitto 2.1.4，不使用桩 broker）：

1. 默认配置：CONNACK 不下发五个能力属性，按规范缺省折算为 Maximum QoS=2、
   四项 Available 均 true，策略全部允许。
2. `max_qos 1` + `retain_available false`：真实 broker 下发 0x24=1 与 0x25=0；
   策略拒绝 QoS 2 PUBLISH 与 retained PUBLISH，允许 QoS 1/0 与非 retained。
3. `max_qos 0` + `retain_available false`：0x24=0 拒绝 QoS 1/2，允许 QoS 0。
4. 0x28 Wildcard Subscription Available / 0x29 Subscription Identifiers
   Available / 0x2A Shared Subscription Available 的 0 值：Mosquitto 2.1.4
   没有对应配置项（实测候选键 `wildcard_subscriptions` /
   `subscription_identifier_available` / `shared_subscription_available` 均被
   报 `Unknown configuration variable`），无法在真实 broker 上构造 0 值；
   按规则记 SKIP（不计 PASS），其编解码与策略拒绝由白盒
   `protocol/connack_capabilities_v5_test.mbt` /
   `session/connack_capabilities_v5_test.mbt` 覆盖。

打印 `MQTT5_CONNACK_CAPABILITIES executed=... passed=... skipped=... failed=...`；
任一失败退出 1。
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
        self.skipped = 0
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

    def skip(self, name: str, reason: str) -> None:
        self.executed += 1
        self.skipped += 1
        print(f"SKIP {name} :: {reason}", flush=True)


def run_example(port: int) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [
            "moon",
            "run",
            "examples/live_mqtt5_connack_capabilities",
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


def run_profile(
    checker: Checker,
    mosquitto: str,
    name: str,
    extra_config: str,
    presence: str,
    capabilities: str,
    policy: dict[str, str],
    props_substrings: list[str],
) -> None:
    tmp = tempfile.mkdtemp(prefix=f"moon-mqtt5-connack-caps-{name}-")
    os.chmod(tmp, 0o755)
    fixed_port = os.environ.get("MOON_MQTT5_PORT", "").strip()
    port = int(fixed_port) if fixed_port else free_port()
    conf_text = (
        f"listener {port} 127.0.0.1\n"
        "allow_anonymous true\n"
        "persistence false\n"
        + extra_config
    )
    conf, conf_sudo = place_config(
        conf_text,
        f"moon-mqtt5-connack-caps-{name}-{os.getpid()}.conf",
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
            f"{name}-broker-started",
            ready,
            f"port={port} exit={broker.returncode} (no stub broker is used)",
        ):
            return
        version_match = re.search(
            r"mosquitto version ([0-9][0-9A-Za-z.\-]*)", text
        )
        version = version_match.group(1) if version_match else "unknown"
        checker.check(
            f"{name}-broker-is-real",
            bool(version_match) and version.startswith("2."),
            f"version={version}",
        )
        run = run_example(port)
        out = run.stdout
        print(f"---- {name} client stdout ----", flush=True)
        print(out, flush=True)
        if run.stderr.strip():
            print(f"---- {name} client stderr ----", flush=True)
            print(run.stderr[:2000], flush=True)
        broker_text = open(log_path, encoding="utf-8", errors="replace").read()
        checker.check(
            f"{name}-client-exit-0", run.returncode == 0, f"exit={run.returncode}"
        )
        checker.check(
            f"{name}-connect-sent",
            "CONNECT_SENT client_id=moon-mqtt5-cap-probe level=5" in out,
        )
        raw_match = re.search(
            r"CONNACK_ACCEPTED props_bytes=(\d+) props_hex=([0-9a-f]+)", out
        )
        raw_hex = raw_match.group(2) if raw_match else ""
        checker.check(
            f"{name}-connack-raw-props",
            bool(raw_match)
            and all(sub in raw_hex for sub in props_substrings),
            f"props_hex={raw_hex}",
        )
        checker.check(f"{name}-presence", presence in out)
        checker.check(f"{name}-capabilities", capabilities in out)
        for policy_name, expected in policy.items():
            needle = f"POLICY {policy_name} {expected}"
            checker.check(f"{name}-policy-{policy_name}", needle in out)
        checker.check(f"{name}-pingresp", "PINGRESP_OK" in out)
        checker.check(
            f"{name}-disconnect",
            "DISCONNECT level=5 reason=0x00" in out,
        )
        checker.check(
            f"{name}-boundary",
            "BOUNDARY mosquitto_2_1_4_constructible_capabilities=0x24,0x25 "
            "real_0x28_0x29_0x2A_zero_constructed=false covered_by=whitebox"
            in out,
        )
        checker.check(f"{name}-done", "DONE connack_capabilities" in out)
        checker.check(
            f"{name}-broker-no-protocol-error",
            "protocol error" not in broker_text.lower(),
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


def probe_unknown_config_clean(
    mosquitto: str, option: str
) -> tuple[bool, str]:
    """启动带候选配置键的 broker，观察 Mosquitto 是否报未知配置变量。"""
    tmp = tempfile.mkdtemp(prefix=f"moon-mqtt5-connack-caps-probe-{option}-")
    os.chmod(tmp, 0o755)
    port = free_port()
    conf_text = (
        f"listener {port} 127.0.0.1\n"
        "allow_anonymous true\n"
        "persistence false\n"
        f"{option} false\n"
    )
    conf, conf_sudo = place_config(
        conf_text,
        f"probe-{option}-{os.getpid()}.conf",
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
    deadline = time.time() + 5
    unknown = False
    text = ""
    try:
        while time.time() < deadline:
            text = open(log_path, encoding="utf-8", errors="replace").read()
            if f"Unknown configuration variable '{option}'" in text:
                unknown = True
                break
            if broker.poll() is not None:
                break
            time.sleep(0.1)
    finally:
        broker.terminate()
        try:
            broker.wait(timeout=5)
        except subprocess.TimeoutExpired:
            broker.kill()
        log.close()
        drop_config(conf, conf_sudo)
        shutil.rmtree(tmp, ignore_errors=True)
    return unknown, text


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
            f"MQTT5_CONNACK_CAPABILITIES executed={checker.executed} "
            f"passed={checker.passed} skipped={checker.skipped} "
            f"failed={checker.failed}",
            flush=True,
        )
        return 1
    print(sandbox_summary(mosquitto), flush=True)

    # 1. 默认配置：五个属性缺席，规范默认 Maximum QoS=2、四项 Available=true。
    run_profile(
        checker,
        mosquitto,
        "default",
        "",
        "CONNACK_CAPABILITIES_PRESENT maximum_qos=false "
        "retain_available=false wildcard_subscription_available=false "
        "subscription_identifier_available=false "
        "shared_subscription_available=false",
        "CAPABILITIES maximum_qos=2 retain_available=true "
        "wildcard_subscription_available=true "
        "subscription_identifier_available=true "
        "shared_subscription_available=true",
        {
            "publish_qos0_retain0": "allowed",
            "publish_qos1_retain0": "allowed",
            "publish_qos2_retain0": "allowed",
            "publish_qos1_retain1": "allowed",
            "subscribe_wildcard_subid7": "allowed",
            "subscribe_shared": "allowed",
            "subscribe_plain": "allowed",
        },
        [],
    )
    # 2. max_qos 1 + retain_available false：真实 broker 下发 0x24=1、0x25=0。
    run_profile(
        checker,
        mosquitto,
        "restricted",
        "max_qos 1\nretain_available false\n",
        "CONNACK_CAPABILITIES_PRESENT maximum_qos=true "
        "retain_available=true wildcard_subscription_available=false "
        "subscription_identifier_available=false "
        "shared_subscription_available=false",
        "CAPABILITIES maximum_qos=1 retain_available=false "
        "wildcard_subscription_available=true "
        "subscription_identifier_available=true "
        "shared_subscription_available=true",
        {
            "publish_qos0_retain0": "allowed",
            "publish_qos1_retain0": "allowed",
            "publish_qos2_retain0": 'rejected error="publish qos 2 exceeds server maximum qos 1"',
            "publish_qos1_retain1": 'rejected error="retain not supported: server retain available=0"',
            "subscribe_wildcard_subid7": "allowed",
            "subscribe_shared": "allowed",
            "subscribe_plain": "allowed",
        },
        ["2401", "2500"],
    )
    # 3. max_qos 0 + retain_available false：0x24=0 拒绝 QoS 1/2。
    run_profile(
        checker,
        mosquitto,
        "qos0",
        "max_qos 0\nretain_available false\n",
        "CONNACK_CAPABILITIES_PRESENT maximum_qos=true "
        "retain_available=true wildcard_subscription_available=false "
        "subscription_identifier_available=false "
        "shared_subscription_available=false",
        "CAPABILITIES maximum_qos=0 retain_available=false "
        "wildcard_subscription_available=true "
        "subscription_identifier_available=true "
        "shared_subscription_available=true",
        {
            "publish_qos0_retain0": "allowed",
            "publish_qos1_retain0": 'rejected error="publish qos 1 exceeds server maximum qos 0"',
            "publish_qos2_retain0": 'rejected error="publish qos 2 exceeds server maximum qos 0"',
            "publish_qos1_retain1": 'rejected error="publish qos 1 exceeds server maximum qos 0"',
            "subscribe_wildcard_subid7": "allowed",
            "subscribe_shared": "allowed",
            "subscribe_plain": "allowed",
        },
        ["2400", "2500"],
    )
    # 4. 0x28/0x29/0x2A 的 0 值在 Mosquitto 2.1.4 无配置项可构造：实测候选键均被拒。
    for option, prop_name in [
        ("wildcard_subscriptions", "0x28 wildcard subscription available=0"),
        (
            "subscription_identifier_available",
            "0x29 subscription identifier available=0",
        ),
        ("shared_subscription_available", "0x2A shared subscription available=0"),
    ]:
        unknown, _ = probe_unknown_config_clean(mosquitto, option)
        if unknown:
            reason = (
                f"mosquitto 2.1.4 rejects config variable '{option}' as unknown "
                f"({prop_name} not constructed on real broker; covered by white-box "
                "protocol/session tests)"
            )
            print(f"OBSERVE unknown_config_variable={option}", flush=True)
        else:
            reason = (
                f"candidate config variable '{option}' was not observed as unknown "
                f"on this broker; {prop_name} zero flag still not counted as PASS "
                "(covered by white-box protocol/session tests)"
            )
            print(f"OBSERVE config_probe_no_unknown:{option}", flush=True)
        checker.skip(f"real-{option}-not-constructible", reason)

    print(
        f"MQTT5_CONNACK_CAPABILITIES executed={checker.executed} "
        f"passed={checker.passed} skipped={checker.skipped} "
        f"failed={checker.failed}",
        flush=True,
    )
    return 0 if checker.failed == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
