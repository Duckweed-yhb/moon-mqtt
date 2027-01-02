#!/usr/bin/env python3
"""MQTT 5.0 DISCONNECT（0xE0）完整语义（M5.3 第十六段）验收：真实 Mosquitto 2.1.4。

    python scripts/check_mqtt5_disconnect.py

流程（真实 Mosquitto 2.1.4，不使用桩 broker）：

1. `minimal`：5.0 CONNECT/CONNACK 后发送 `E0 00`（RL=0 最小形态，reason 0x00
   + 无属性），验证 broker 接受并关闭连接。
2. `reason_only_will`：发送 `E0 01 04`（RL=1 仅原因码，0x04 Disconnect with
   Will Message 是 Client only 原因码；本探针未设置 Will，broker 只需正常断开）。
3. `session_expiry`：CONNECT 带 Session Expiry Interval=60，DISCONNECT 带
   0x11=30（`E0 07 00 05 11 0000001E`），验证 broker 接受属性并关闭连接。
4. `full_props`：CONNECT SEI=60，DISCONNECT `E0 1B 00 19 ...` 带 0x11=30、
   0x1F Reason String="bye"、两条 0x26 User Property（`k=1`, `k=2`，顺序保持）。

每个 profile 都在客户端与真实 Mosquitto 之间插入一个**本地 TCP 透明抓包转发器**
（wire tap，只逐字节转发，不解析/不改写，不是桩对端），对客户端→broker 方向的
线上字节做逐帧解析与精确断言：CONNECT 帧 + DISCONNECT 帧，最后一条必须与期望
十六进制逐字节相等。broker `-v` 日志核对 `p=5` 客户端、`Received DISCONNECT from`
与正常 `disconnected.`，且没有 protocol error。正常断开日志行同时兼容
Mosquitto 2.1.4（`Client <id> [127.0.0.1:12345] disconnected.`）与 Ubuntu
runner 的 Mosquitto 2.0.22（`Client <id> disconnected.`，无地址段），client_id
仍逐字精确锚定；输出打印检测到的 `mosquitto version`。
`python scripts/check_mqtt5_disconnect.py --self-test-log-format` 运行合成日志行
的轻量自检（不启动 broker）。

Server Reference（0x1C）按规范只能由 Server 在 Reason Code 0x9C / 0x9D 时发送，
Client 探针不向真实 broker 发送；其方向/原因码适用限制与精确帧
`E0 08 9C 06 1C 00 03 62 61 6B` 由示例的 DIRECTION/SERVER_REDIRECT_FRAME 行与
白盒覆盖。broker 内部是否记录/执行原因码或属性不可观测，示例打印 BOUNDARY 行，
证据 README 如实记录，不写成已覆盖。

打印 `MQTT5_DISCONNECT executed=... passed=... skipped=... failed=...`；
任一失败退出 1。
"""

from __future__ import annotations

import os
import pathlib
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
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


class CaptureProxy:
    """localhost 透明 TCP 抓包转发器：只转发字节并记录 client→broker 方向。"""

    def __init__(self, target_port: int) -> None:
        self.target_port = target_port
        self.client_bytes = bytearray()
        self.server_bytes = bytearray()
        self.error: str | None = None
        self.done = threading.Event()
        self.listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.listener.bind(("127.0.0.1", 0))
        self.listener.listen(1)
        self.port = self.listener.getsockname()[1]
        self.thread = threading.Thread(target=self._serve, daemon=True)
        self.thread.start()

    def _serve(self) -> None:
        conn: socket.socket | None = None
        upstream: socket.socket | None = None
        try:
            self.listener.settimeout(15)
            conn, _ = self.listener.accept()
            upstream = socket.create_connection(
                ("127.0.0.1", self.target_port), timeout=10
            )

            def pump(
                src: socket.socket, dst: socket.socket, capture: bytearray
            ) -> None:
                try:
                    while True:
                        chunk = src.recv(4096)
                        if not chunk:
                            break
                        capture.extend(chunk)
                        dst.sendall(chunk)
                except OSError:
                    pass
                finally:
                    try:
                        dst.shutdown(socket.SHUT_WR)
                    except OSError:
                        pass

            t1 = threading.Thread(
                target=pump,
                args=(conn, upstream, self.client_bytes),
                daemon=True,
            )
            t2 = threading.Thread(
                target=pump,
                args=(upstream, conn, self.server_bytes),
                daemon=True,
            )
            t1.start()
            t2.start()
            t1.join(10)
            t2.join(10)
        except Exception as exc:  # noqa: BLE001 - recorded into check detail
            self.error = repr(exc)
        finally:
            for sock in (conn, upstream, self.listener):
                if sock is not None:
                    try:
                        sock.close()
                    except OSError:
                        pass
            self.done.set()

    def stop(self) -> None:
        try:
            self.listener.close()
        except OSError:
            pass
        self.thread.join(timeout=5)


def parse_mqtt_frames(data: bytes) -> list[bytes]:
    frames: list[bytes] = []
    i = 0
    while i < len(data):
        start = i
        if i + 1 >= len(data):
            raise ValueError("truncated fixed header")
        i += 1
        multiplier = 1
        value = 0
        while True:
            if i >= len(data):
                raise ValueError("truncated remaining length")
            byte = data[i]
            i += 1
            value += (byte & 0x7F) * multiplier
            if (byte & 0x80) == 0:
                break
            multiplier *= 128
            if multiplier > 128 * 128 * 128:
                raise ValueError("remaining length too long")
        end = i + value
        if end > len(data):
            raise ValueError("frame truncated")
        frames.append(data[start:end])
        i = end
    return frames


PROFILES = [
    {
        "name": "minimal",
        "reason": "00",
        "reason_name": "Normal disconnection",
        "sender": "client_or_server",
        "connect_sei": "-",
        "expected_hex": "e000",
        "decoded_tail": "session_expiry=- reason_string=- user_properties=-",
    },
    {
        "name": "reason_only_will",
        "reason": "04",
        "reason_name": "Disconnect with Will Message",
        "sender": "client_only",
        "connect_sei": "-",
        "expected_hex": "e00104",
        "decoded_tail": "session_expiry=- reason_string=- user_properties=-",
    },
    {
        "name": "session_expiry",
        "reason": "00",
        "reason_name": "Normal disconnection",
        "sender": "client_or_server",
        "connect_sei": "60",
        "expected_hex": "e0070005110000001e",
        "decoded_tail": "session_expiry=30 reason_string=- user_properties=-",
    },
    {
        "name": "full_props",
        "reason": "00",
        "reason_name": "Normal disconnection",
        "sender": "client_or_server",
        "connect_sei": "60",
        "expected_hex": (
            "e01b0019110000001e1f0003627965"
            "2600016b0001312600016b000132"
        ),
        "decoded_tail": "session_expiry=30 reason_string=bye user_properties=k:1,k:2",
    },
]

DIRECTION_EXPECTATIONS = [
    (
        "DIRECTION reason_0x04_from_server rejected "
        'error="disconnect reason code 0x04 is client-only"'
    ),
    (
        "DIRECTION reason_0x8b_from_client rejected "
        'error="disconnect reason code 0x8b is server-only"'
    ),
    (
        "DIRECTION session_expiry_from_server rejected "
        'error="session expiry interval must not be sent on a disconnect by the server"'
    ),
    (
        "DIRECTION server_reference_from_client rejected "
        'error="server reference can only be sent by the server"'
    ),
    (
        "DIRECTION server_reference_wrong_reason rejected "
        'error="server reference requires disconnect reason code 0x9C or 0x9D"'
    ),
    (
        "DIRECTION client_session_expiry_after_zero_connect rejected "
        'error="session expiry interval on disconnect must be 0 when connect '
        'session expiry interval was 0"'
    ),
    "DIRECTION server_reference_use_another_server allowed",
    "DIRECTION client_session_expiry_with_matching_connect allowed",
    (
        "SERVER_REDIRECT_FRAME hex=e0089c061c000362616b "
        "covered_by=whitebox sandbox_only=true"
    ),
]


def disconnected_log_regex(client_id: str) -> re.Pattern[str]:
    """匹配指定 client_id 的正常断开日志行。

    Mosquitto 2.1.4: `Client <id> [127.0.0.1:12345] disconnected.`
    Mosquitto 2.0.22: `Client <id> disconnected.`（没有地址段）
    client_id 仍逐字精确锚定，不匹配其它客户端或缺少 `disconnected.` 的行。
    """
    return re.compile(
        rf"Client {re.escape(client_id)}(?: \[[^\]]+\])? disconnected\."
    )


def run_log_format_self_test() -> int:
    """合成日志行的轻量自检，兼容 2.1.4 与 2.0.22 两种断开格式。"""
    client_id = "moon-mqtt5-disc-minimal"
    rx = disconnected_log_regex(client_id)
    cases = [
        (
            "mosquitto-2.1.4-with-address",
            f"1798887553: Client {client_id} [127.0.0.1:12345] disconnected.",
            True,
        ),
        (
            "mosquitto-2.0.22-without-address",
            f"1798887553: Client {client_id} disconnected.",
            True,
        ),
        (
            "other-client-id",
            "1798887553: Client moon-mqtt5-disc-full_props "
            "[127.0.0.1:12345] disconnected.",
            False,
        ),
        (
            "other-client-id-prefix",
            f"1798887553: Client {client_id}-extra "
            "[127.0.0.1:12345] disconnected.",
            False,
        ),
        (
            "missing-disconnected-suffix",
            f"1798887553: Client {client_id} [127.0.0.1:12345] connection closed.",
            False,
        ),
        (
            "missing-period",
            f"1798887553: Client {client_id} disconnected",
            False,
        ),
        (
            "received-disconnect-only",
            f"1798887553: Received DISCONNECT from {client_id}",
            False,
        ),
    ]
    failures = 0
    for name, line, expected in cases:
        actual = bool(rx.search(line))
        ok = actual == expected
        if not ok:
            failures += 1
        print(
            f"{'PASS' if ok else 'FAIL'} log-format-self-test-{name} "
            f":: expected={str(expected).lower()} "
            f"actual={str(actual).lower()} line={line!r}",
            flush=True,
        )
    print(
        f"MQTT5_DISCONNECT_LOG_FORMAT_SELF_TEST executed={len(cases)} "
        f"passed={len(cases) - failures} failed={failures}",
        flush=True,
    )
    return 0 if failures == 0 else 1


def run_example(port: int, profile: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [
            "moon",
            "run",
            "examples/live_mqtt5_disconnect",
            "--target",
            "native",
            "--",
            "127.0.0.1",
            str(port),
            profile,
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
            f"MQTT5_DISCONNECT executed={checker.executed} "
            f"passed={checker.passed} skipped={checker.skipped} "
            f"failed={checker.failed}",
            flush=True,
        )
        return 1
    print(sandbox_summary(mosquitto), flush=True)

    tmp = tempfile.mkdtemp(prefix="moon-mqtt5-disconnect-")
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
        f"moon-mqtt5-disconnect-{os.getpid()}.conf",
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
            "broker-started",
            ready,
            f"port={port} exit={broker.returncode} (no stub broker is used)",
        ):
            return 1
        version_match = re.search(r"mosquitto version ([0-9][0-9A-Za-z.\-]*)", text)
        version = version_match.group(1) if version_match else "unknown"
        checker.check(
            "broker-is-real",
            bool(version_match) and version.startswith("2."),
            f"version={version}",
        )
        print(f"mosquitto version {version}", flush=True)

        first_out = ""
        for profile in PROFILES:
            name = profile["name"]
            expected_hex = profile["expected_hex"]
            client_id = f"moon-mqtt5-disc-{name}"
            proxy = CaptureProxy(port)
            try:
                run = run_example(proxy.port, name)
            finally:
                proxy.done.wait(timeout=10)
                proxy.stop()
            out = run.stdout
            if name == PROFILES[0]["name"]:
                first_out = out
            print(f"---- {name} client stdout ----", flush=True)
            print(out, flush=True)
            if run.stderr.strip():
                print(f"---- {name} client stderr ----", flush=True)
                print(run.stderr[:2000], flush=True)
            checker.check(
                f"{name}-client-exit-0",
                run.returncode == 0,
                f"exit={run.returncode}",
            )
            checker.check(
                f"{name}-connect-sent",
                f"PROFILE {name} CONNECT_SENT client_id={client_id} level=5 "
                f"session_expiry={profile['connect_sei']}" in out,
            )
            checker.check(
                f"{name}-connack-accepted",
                f"CONNACK_ACCEPTED profile={name}" in out,
            )
            reason_line = (
                f'DISCONNECT_REASON code=0x{profile["reason"]} '
                f'name="{profile["reason_name"]}" sender={profile["sender"]}'
            )
            checker.check(f"{name}-disconnect-reason", reason_line in out)
            frame_line = (
                f"DISCONNECT_FRAME profile={name} "
                f"bytes={len(expected_hex) // 2} hex={expected_hex}"
            )
            checker.check(f"{name}-disconnect-frame", frame_line in out)
            sent_line = (
                f"DISCONNECT_SENT profile={name} "
                f"bytes={len(expected_hex) // 2} hex={expected_hex}"
            )
            checker.check(f"{name}-disconnect-sent", sent_line in out)
            decoded_line = (
                f"DISCONNECT_DECODED profile={name} "
                f"reason=0x{profile['reason']} {profile['decoded_tail']}"
            )
            checker.check(f"{name}-disconnect-decoded", decoded_line in out)
            checker.check(
                f"{name}-broker-closed",
                f"BROKER_CLOSED profile={name} eof=true" in out,
            )
            captured = bytes(proxy.client_bytes)
            captured_hex = captured.hex()
            wire_ok = False
            wire_detail = f"captured={captured_hex[:240]}"
            if proxy.error:
                wire_detail += f" proxy_error={proxy.error}"
            else:
                try:
                    frames = parse_mqtt_frames(captured)
                    wire_ok = (
                        len(frames) == 2
                        and frames[0][0] == 0x10
                        and frames[1].hex() == expected_hex
                    )
                    wire_detail = (
                        f"frames={len(frames)} disconnect_wire={frames[-1].hex() if frames else '-'} "
                        f"expected={expected_hex}"
                    )
                except ValueError as exc:
                    wire_detail += f" parse_error={exc}"
            checker.check(f"{name}-wire-capture-exact", wire_ok, wire_detail)
            checker.check(
                f"{name}-done", f"DONE disconnect profile={name}" in out
            )
            # broker 日志可能比进程退出稍晚落盘，轮询等待对应行出现。
            log_deadline = time.time() + 5
            broker_text = ""
            connected = False
            received = False
            disconnected_re = disconnected_log_regex(client_id)
            disconnected = False
            while time.time() < log_deadline:
                broker_text = open(
                    log_path, encoding="utf-8", errors="replace"
                ).read()
                connected = (
                    f"as {client_id} (p5," in broker_text
                    and f"Sending CONNACK to {client_id} (0, 0)"
                    in broker_text
                )
                received = f"Received DISCONNECT from {client_id}" in broker_text
                disconnected = bool(disconnected_re.search(broker_text))
                if connected and received and disconnected:
                    break
                time.sleep(0.1)
            checker.check(
                f"{name}-broker-log-connected-level5",
                connected,
                f"client_id={client_id}",
            )
            checker.check(
                f"{name}-broker-log-received-disconnect",
                received,
                f"client_id={client_id}",
            )
            checker.check(
                f"{name}-broker-log-disconnected-normal",
                disconnected,
                f"client_id={client_id}",
            )

        final_log = open(log_path, encoding="utf-8", errors="replace").read()
        checker.check(
            "broker-no-protocol-error",
            "protocol error" not in final_log.lower(),
        )
        for index, needle in enumerate(DIRECTION_EXPECTATIONS):
            checker.check(
                f"direction-policy-{index}",
                needle in first_out,
                needle[:90],
            )
        boundary_line = (
            "BOUNDARY real_broker_records_disconnect_reason_or_properties=false "
            "server_redirect_frame_sent_to_broker=false covered_by=whitebox"
        )
        checker.check(
            "boundary-line",
            boundary_line in first_out,
            "broker-internal effect is unobservable and not claimed",
        )
        print("---- broker log (last 30 lines) ----", flush=True)
        print("\n".join(final_log.splitlines()[-30:]), flush=True)
    finally:
        broker.terminate()
        try:
            broker.wait(timeout=5)
        except subprocess.TimeoutExpired:
            broker.kill()
        log.close()
        drop_config(conf, conf_sudo)
        shutil.rmtree(tmp, ignore_errors=True)

    print(f"MQTT5_DISCONNECT_BROKER mosquitto_version={version}", flush=True)
    print(
        f"MQTT5_DISCONNECT executed={checker.executed} "
        f"passed={checker.passed} skipped={checker.skipped} "
        f"failed={checker.failed}",
        flush=True,
    )
    return 0 if checker.failed == 0 else 1


if __name__ == "__main__":
    if "--self-test-log-format" in sys.argv[1:]:
        raise SystemExit(run_log_format_self_test())
    raise SystemExit(main())
