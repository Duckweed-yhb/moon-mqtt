#!/usr/bin/env python3
"""Local-only WebSocket MQTT interop check.

Starts an independent Mosquitto listener with `protocol websockets` on a
random loopback port and round-trips one QoS 1 message between two MQTT.js
peers over ``ws://``. This proves the local WebSocket broker link without the
public EMQX endpoint.

This script intentionally does NOT share the main Mosquitto harness's scenario
count contract: it has its own one-line summary
``WEBSOCKET_INTEROP executed=1 ws=1`` and does not touch
``check_mosquitto_interop.py``'s ``EXPECTED_TOTAL`` / category baseline.

Runner note: 已在 GitHub runner 上复现过一次失败——不是 broker 没编进 websockets，
而是 Ubuntu 的 mosquitto AppArmor 策略只放行 /etc/mosquitto 下的配置文件，
/tmp 里的 conf 让 broker 以 ``Unable to open config file`` 退出 3。检测到策略
且有 sudo -n 时，配置改放 /etc/mosquitto，broker 仍以普通用户运行。
"""

from __future__ import annotations

import os
import pathlib
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time


ROOT = pathlib.Path(__file__).resolve().parents[1]
MQTTJS = ROOT / "scripts" / "interop" / "mqttjs_peer.mjs"

BROKER_HOST = os.environ.get("MOON_MQTT_BROKER_HOST", "127.0.0.1")

SUMMARY = "WEBSOCKET_INTEROP executed=1 ws=1"

# 与主 harness 同口径：apt 装的 mosquitto 在 /usr/sbin，而该目录不一定在 PATH 里。
BIN_DIR_ENV = "MOON_MQTT_BIN_DIR"
FALLBACK_BIN_DIRS = (
    "/usr/sbin",
    "/usr/local/sbin",
    "/usr/local/bin",
    "/opt/homebrew/bin",
    "/opt/local/bin",
)


def require(name: str) -> str:
    """PATH 未命中时再查常见 sbin 目录，失败时把 PATH 一起报出来。"""
    path = shutil.which(name)
    if path:
        return path
    extra = [p for p in (os.environ.get(BIN_DIR_ENV), *FALLBACK_BIN_DIRS) if p]
    for directory in extra:
        candidate = pathlib.Path(directory) / name
        if candidate.is_file() and os.access(candidate, os.X_OK):
            return str(candidate)
    raise SystemExit(
        f"required executable not found: {name} "
        f"(PATH={os.environ.get('PATH', '')}; also looked in {', '.join(extra)})"
    )


def annotate(message: str) -> None:
    """把失败首行落成 check-run 注解（日志需要权限，注解匿名可读）。"""
    if os.environ.get("GITHUB_ACTIONS") != "true":
        return
    head = " ".join(message.strip().splitlines()[:1]) or message.strip()
    print(f"::error::{head[:900]}")


# Ubuntu 的 mosquitto 包带 AppArmor 策略，enforce 模式只放行 /etc/mosquitto 与
# /var/lib/mosquitto 下的文件。临时目录里的配置会让 broker 直接
# `Unable to open config file /tmp/...` 退出 3——GitHub runner 就是这么红的。
APPARMOR_PROFILE = pathlib.Path("/etc/apparmor.d/usr.sbin.mosquitto")
APPARMOR_FORCE_ENV = "MOON_MQTT_APPMARMOR"  # force / off，便于复现
BROKER_CONF_DIR = pathlib.Path("/etc/mosquitto")


def sudo_available() -> bool:
    if shutil.which("sudo") is None:
        return False
    return subprocess.run(["sudo", "-n", "true"], capture_output=True).returncode == 0


def apparmor_restricts_broker() -> bool:
    """只看策略文件是否存在：profile 列表在 securityfs 里普通用户读不到，
    误判成"没策略"就会退回 /tmp 再红一次。"""
    force = os.environ.get(APPARMOR_FORCE_ENV, "").strip().lower()
    if force == "off":
        return False
    if force == "force":
        return True
    return APPARMOR_PROFILE.exists() and sudo_available()


def place_config(
    text: str, name: str, directory: pathlib.Path
) -> tuple[pathlib.Path, bool]:
    """落一份 broker 配置，返回 (路径, 是否需要 sudo 清理)。"""
    if not apparmor_restricts_broker():
        path = directory / name
        path.write_text(text, encoding="utf-8")
        return path, False
    path = BROKER_CONF_DIR / name
    subprocess.run(
        ["sudo", "-n", "tee", str(path)],
        input=text, text=True, check=True, capture_output=True,
    )
    subprocess.run(
        ["sudo", "-n", "chmod", "644", str(path)], check=True, capture_output=True
    )
    return path, True


def drop_config(path: pathlib.Path, needs_sudo: bool) -> None:
    if needs_sudo:
        subprocess.run(
            ["sudo", "-n", "rm", "-f", str(path)], check=False, capture_output=True
        )


def free_port() -> int:
    with socket.socket() as sock:
        sock.bind((BROKER_HOST, 0))
        return sock.getsockname()[1]


def attach_reader(process: subprocess.Popen[str]) -> list[str]:
    """常驻读取子进程 stdout，避免管道缓冲填满后阻塞写端。"""
    existing = getattr(process, "drained", None)
    if isinstance(existing, list):
        return existing
    lines: list[str] = []

    def read() -> None:
        if process.stdout:
            for line in process.stdout:
                lines.append(line.rstrip())

    thread = threading.Thread(target=read, daemon=True)
    thread.start()
    process.drained = lines  # type: ignore[attr-defined]
    process._reader = thread  # type: ignore[attr-defined]
    return lines


def wait_broker(port: int, server: subprocess.Popen[str]) -> None:
    deadline = time.monotonic() + 5.0
    while time.monotonic() < deadline:
        if server.poll() is not None:
            output = "\n".join(getattr(server, "drained", []))
            raise RuntimeError(
                f"Mosquitto WS broker exited with code {server.returncode}:\n"
                + output.strip()
            )
        try:
            with socket.create_connection((BROKER_HOST, port), timeout=0.2):
                return
        except OSError:
            time.sleep(0.05)
    raise RuntimeError("Mosquitto WS broker did not start")


def wait_line(process: subprocess.Popen[str], expected: str, timeout: float = 10.0) -> None:
    lines = attach_reader(process)
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if any(expected in line for line in lines):
            return
        if process.poll() is not None:
            break
        time.sleep(0.02)
    error = process.stderr.read().strip() if process.stderr else ""
    raise RuntimeError(
        f"timed out waiting for {expected!r}; got {lines}: {error}"
    )


def finish(process: subprocess.Popen[str], timeout: float = 10.0) -> tuple[str, str]:
    process.wait(timeout=timeout)
    reader = getattr(process, "_reader", None)
    if reader is not None:
        reader.join(timeout=2.0)
    error = process.stderr.read().strip() if process.stderr else ""
    output = "\n".join(getattr(process, "drained", []))
    return output, error


def ws_peer(*args: str) -> subprocess.Popen[str]:
    env = dict(os.environ)
    env["MOON_MQTT_URL_SCHEME"] = "ws"
    return subprocess.Popen(
        [require("node"), str(MQTTJS), *args],
        cwd=ROOT,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
        encoding="utf-8",
        env=env,
    )


def main() -> int:
    broker = require("mosquitto")
    port = free_port()
    work_dir = tempfile.mkdtemp(prefix="moon-mqtt-ws-")
    conf, conf_sudo = place_config(
        f"listener {port} {BROKER_HOST}\n"
        "protocol websockets\n"
        "allow_anonymous true\n",
        f"moon-mqtt-ws-{os.getpid()}.conf",
        pathlib.Path(work_dir),
    )

    server = subprocess.Popen(
        [broker, "-c", str(conf), "-v"],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding="utf-8",
    )
    attach_reader(server)
    try:
        wait_broker(port, server)

        topic = "ws/interop/hello"
        payload = "ws-local-hello"

        sub = ws_peer("sub", str(port), topic, "", "1")
        wait_line(sub, "READY")

        pub = ws_peer("pub", str(port), topic, payload, "1")
        wait_line(pub, "PUBLISHED")

        sub_out, sub_err = finish(sub, 10)
        pub_out, pub_err = finish(pub, 10)
        if pub.returncode != 0:
            raise RuntimeError("WS publisher failed: " + pub_out + pub_err)
        expected = f"MESSAGE {topic} {payload}"
        if expected not in sub_out:
            raise RuntimeError(
                f"WS subscriber did not receive {expected!r}:\n"
                + sub_out
                + sub_err
            )

        print("WebSocket local round trip: connect / subscribe / publish / receive PASS")
        print(SUMMARY)
        return 0
    finally:
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()
        drop_config(conf, conf_sudo)


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (AssertionError, RuntimeError, subprocess.SubprocessError) as error:
        annotate(str(error))
        print(f"websocket interop failure: {error}", file=sys.stderr)
        raise SystemExit(1)
    except SystemExit as error:
        if error.code not in (0, None):
            annotate(str(error.code))
        raise
