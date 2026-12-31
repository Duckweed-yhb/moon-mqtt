#!/usr/bin/env python3
"""MQTT 5.0 AUTH / 增强认证（M5.3 第十三段）验收：真实 Mosquitto 拒绝 + 测试夹具往返。

    python scripts/check_mqtt5_auth.py

两部分：
1. 真实 Mosquitto（`MOON_MQTT_MOSQUITTO` > PATH > 常见安装路径，随机回环端口，
   allow_anonymous / persistence false）：跑 `examples/live_mqtt5_auth`，核对
   CONNECT 携带 Authentication Method 0x15 / Data 0x16 时 broker 返回
   CONNACK 0x8C（Bad authentication method）并断连；原始字节与 broker `-v`
   日志同时核对。**不伪造认证成功**。
2. `scripts/stub_broker_311.py --v5-auth` 测试夹具：跑同一示例，核对完整
   AUTH 0x18 Continue → 客户端 AUTH 0x18 → CONNACK 0x00（带 auth method/data）
   → PINGRESP → AUTH 0x19 Re-authenticate → AUTH 0x18 → 客户端 AUTH 0x18 →
   AUTH 0x00 Success → PINGRESP → DISCONNECT 往返。桩是**测试夹具，不是可互操作
   对端**；真实链路结论只有上面的 Mosquitto 拒绝行为。

打印 `MQTT5_AUTH executed=... passed=... failed=...`；任一失败退出码 1。
"""

from __future__ import annotations

import os
import pathlib
import re
import socket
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
            "examples/live_mqtt5_auth",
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


def run_real_mosquitto(checker: Checker, mosquitto: str) -> None:
    tmp = tempfile.mkdtemp(prefix="moon-mqtt5-auth-mosq-")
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
        f"moon-mqtt5-auth-{os.getpid()}.conf",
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
            return
        version_match = re.search(r"mosquitto version ([0-9][0-9A-Za-z.\-]*)", text)
        broker_version = version_match.group(1) if version_match else "unknown"
        checker.check(
            "mosquitto-is-real",
            bool(version_match) and broker_version.startswith("2."),
            f"version={broker_version} (no stub broker is used for this part)",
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
            "real-connect-sent-auth-props",
            bool(
                re.search(
                    r"CONNECT_SENT client_id=moon-mqtt5-auth-\S+ host=\S+ "
                    r"level=5 method=moon-auth-v1 data=client-hello",
                    out,
                )
            ),
        )
        checker.check(
            "real-connack-raw-0x8c",
            "CONNACK_RAW hex=2003008c00" in out,
        )
        checker.check(
            "real-mosquitto-reject-line",
            "MOSQUITTO_REJECT reason=0x8c bad_authentication_method" in out,
        )
        checker.check(
            "real-boundary-line",
            "BOUNDARY real_broker_auth_method=rejected_0x8c "
            "broker_closes_connection=true" in out,
        )
        checker.check("real-done-rejected", "DONE auth=rejected" in out)
        time.sleep(0.2)
        broker_text = open(log_path, encoding="utf-8", errors="replace").read()
        print("---- real Mosquitto broker log (last 20 lines) ----", flush=True)
        for line in broker_text.splitlines()[-20:]:
            print("broker:", line, flush=True)
        checker.check(
            "real-broker-saw-connack-0x8c",
            bool(
                re.search(
                    r"Sending CONNACK to moon-mqtt5-auth-\S+ \(0, 140\)",
                    broker_text,
                )
            ),
        )
        checker.check(
            "real-broker-bad-auth-method-log",
            "bad AUTH method" in broker_text,
        )
    finally:
        broker.terminate()
        try:
            broker.wait(timeout=5)
        except subprocess.TimeoutExpired:
            broker.kill()
        log.close()
        drop_config(conf, conf_sudo)
        import shutil

        shutil.rmtree(tmp, ignore_errors=True)


def run_stub_flow(checker: Checker) -> None:
    port = free_port()
    log_path = os.path.join(
        tempfile.gettempdir(), f"moon-mqtt5-auth-stub-{os.getpid()}-{port}.log"
    )
    log = open(log_path, "w", encoding="utf-8")
    stub = subprocess.Popen(
        [
            sys.executable,
            os.path.join(ROOT, "scripts", "stub_broker_311.py"),
            "--port",
            str(port),
            "--v5-auth",
        ],
        cwd=ROOT,
        stdout=log,
        stderr=subprocess.STDOUT,
    )
    try:
        deadline = time.time() + 15
        ready = False
        text = ""
        while time.time() < deadline:
            if stub.poll() is not None:
                break
            text = open(log_path, encoding="utf-8", errors="replace").read()
            if "stub broker ready" in text and "mode=v5-auth" in text:
                ready = True
                break
            time.sleep(0.1)
        if not checker.check(
            "stub-started",
            ready,
            f"port={port} mode=v5-auth (fixture, not an interoperable peer)",
        ):
            return
        print("---- stub fixture client stdout ----", flush=True)
        run = run_example(port)
        out = run.stdout
        print(out, flush=True)
        if run.stderr.strip():
            print("---- stub fixture client stderr ----", flush=True)
            print(run.stderr[:2000], flush=True)
        checker.check(
            "stub-client-exit-0",
            run.returncode == 0,
            f"exit={run.returncode}",
        )
        expected_lines = [
            (
                "stub-auth-recv-challenge",
                "AUTH_RECV reason=0x18 name=Continue authentication "
                "method=moon-auth-v1 data=server-challenge",
            ),
            (
                "stub-auth-sent-client-proof",
                "AUTH_SENT reason=0x18 name=Continue authentication "
                "method=moon-auth-v1 data=client-proof",
            ),
            (
                "stub-connack-accepted",
                "CONNACK_ACCEPTED accepted=true",
            ),
            (
                "stub-connack-auth-props",
                "CONNACK_AUTH method=moon-auth-v1 data=server-final",
            ),
            (
                "stub-auth-state-authenticated",
                "AUTH_STATE phase=Authenticated normal_flow=true",
            ),
            ("stub-pingresp", "PINGRESP_OK normal_flow=true"),
            (
                "stub-auth-sent-reauth",
                "AUTH_SENT reason=0x19 name=Re-authenticate "
                "method=moon-auth-v1 data=reauth-start",
            ),
            (
                "stub-auth-recv-reauth-challenge",
                "AUTH_RECV reason=0x18 name=Continue authentication "
                "method=moon-auth-v1 data=reauth-challenge",
            ),
            (
                "stub-auth-sent-reauth-proof",
                "AUTH_SENT reason=0x18 name=Continue authentication "
                "method=moon-auth-v1 data=reauth-proof",
            ),
            (
                "stub-auth-recv-success",
                "AUTH_RECV reason=0x00 name=Success "
                "method=moon-auth-v1 data=reauth-done",
            ),
            ("stub-auth-success", "AUTH_SUCCESS reason=0x00 name=Success"),
            (
                "stub-reauth-success",
                "REAUTH_SUCCESS phase=Authenticated normal_flow=true",
            ),
            (
                "stub-pingresp-after-reauth",
                "PINGRESP_AFTER_REAUTH_OK normal_flow=true",
            ),
            ("stub-disconnect", "DISCONNECT level=5 reason=0x00"),
            (
                "stub-boundary-line",
                "BOUNDARY real_mosquitto_rejects_auth_method=0x8c "
                "stub_peer=not-interoperable-peer",
            ),
            ("stub-done-enhanced", "DONE auth=enhanced"),
        ]
        for name, needle in expected_lines:
            checker.check(name, needle in out)
        time.sleep(0.3)
        stub_text = open(log_path, encoding="utf-8", errors="replace").read()
        print("---- stub fixture log ----", flush=True)
        print(stub_text, flush=True)
        stub_expected = [
            (
                "stub-log-connect-auth-props",
                "auth_method=moon-auth-v1 auth_data=636c69656e742d68656c6c6f",
            ),
            (
                "stub-log-sent-challenge",
                "AUTH 0x18 Continue authentication method=moon-auth-v1 "
                "data=server-challenge",
            ),
            (
                "stub-log-recv-client-proof",
                "recv AUTH reason=0x18 method=moon-auth-v1 data=client-proof",
            ),
            (
                "stub-log-sent-connack-auth",
                "CONNACK 0x00 Success auth_method=moon-auth-v1 "
                "auth_data=server-final",
            ),
            (
                "stub-log-recv-reauth-start",
                "recv AUTH reason=0x19 method=moon-auth-v1 data=reauth-start",
            ),
            (
                "stub-log-sent-reauth-challenge",
                "AUTH 0x18 Continue authentication method=moon-auth-v1 "
                "data=reauth-challenge",
            ),
            (
                "stub-log-recv-reauth-proof",
                "recv AUTH reason=0x18 method=moon-auth-v1 data=reauth-proof",
            ),
            (
                "stub-log-sent-auth-success",
                "AUTH 0x00 Success method=moon-auth-v1 data=reauth-done",
            ),
            (
                "stub-log-recv-disconnect",
                "recv DISCONNECT level=5 reason=0",
            ),
        ]
        for name, needle in stub_expected:
            checker.check(name, needle in stub_text)
        checker.check(
            "stub-log-pingresp-twice",
            stub_text.count("sent PINGRESP") >= 2,
        )
    finally:
        stub.terminate()
        try:
            stub.wait(timeout=10)
        except subprocess.TimeoutExpired:
            stub.kill()
        log.close()
        try:
            os.remove(log_path)
        except OSError:
            pass


def main() -> int:
    checker = Checker()
    mosquitto = find_mosquitto()
    if not mosquitto:
        print(
            "FAIL mosquitto-not-found :: set MOON_MQTT_MOSQUITTO or install mosquitto 2.x",
            flush=True,
        )
        print("MQTT5_AUTH executed=1 passed=0 failed=1", flush=True)
        return 1
    print(f"broker: {mosquitto}", flush=True)
    print(sandbox_summary(mosquitto), flush=True)
    run_real_mosquitto(checker, mosquitto)
    run_stub_flow(checker)
    print(
        f"MQTT5_AUTH executed={checker.executed} passed={checker.passed} "
        f"failed={checker.failed}",
        flush=True,
    )
    print(
        "BOUNDARY mosquitto_default=rejected_0x8c stub_fixture=not-an-interoperable-peer",
        flush=True,
    )
    return 0 if checker.failed == 0 else 1


if __name__ == "__main__":
    with __import__("contextlib").suppress(KeyboardInterrupt):
        raise SystemExit(main())
    raise SystemExit(130)
