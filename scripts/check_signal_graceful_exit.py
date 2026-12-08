#!/usr/bin/env python3
"""CLI 优雅退出真链路：SIGTERM 与 SIGINT 后 broker 必须收到 DISCONNECT。

起本地 Mosquitto，native CLI 以 ``--hold`` 挂住订阅，随后向进程分别投递
POSIX ``SIGTERM`` 与 ``SIGINT``（两个独立用例，各自起独立 broker）。每个用例
断言两件事：

(a) broker 侧日志里出现该 client 显式的 ``DISCONNECT``，而不是裸 TCP
    断开（裸断开在 Mosquitto ``-v`` 日志里只记 "Closed connection"，
    不会有 "Received DISCONNECT" 行）；
(b) 进程自己退出，退出码为 0（正常退出路径，不是被兜底杀死）。

运行时全局取消掩码在 Unix 上覆盖 SIGINT / SIGTERM / SIGHUP（见 MoonBit
``core/async/internal/event_loop/signal.mbt`` 与运行时 ``signal.c`` 的信号表），
产品层 ``handle_cancellation`` 把两类信号拦截成同一取消分支，走完快照落盘
与 ``DISCONNECT`` 后显式以 0 退出。本脚本把 SIGINT 从「共用同一分支」升级为
独立真链路断言。

平台说明：
- POSIX（Linux/macOS，CI 与 WSL 都走这条）：分别投递 ``SIGTERM``、``SIGINT``，
  两个都 PASS 才算通过，摘要 ``executed=2 sigterm=1 sigint=1``。
- Windows：没有 POSIX ``kill`` / SIGTERM / SIGINT，``TerminateProcess`` /
  ``taskkill /F`` 无条件杀死、不投递信号；本脚本在 Windows 上跳过真链路，
  摘要行记 ``skipped``。MoonBit 运行时在 Windows 注册了控制台处理器并默认
  把 SIGINT 纳入全局取消掩码，但本机代理与 CI 环境的 stdin/stdout 被重定向、
  进程没有附加真实控制台（``GetConsoleWindow`` 为空），无法稳定向子进程
  进程组投递 ``CTRL_C_EVENT``，因此「真实控制台 Ctrl+C → 优雅断连」这条
  链路未在本机跑通，结论以文档限制清单为准，不在此脚本里冒充通过。

本脚本独立于主 harness 的 19 场景计数契约，不改动
``check_mosquitto_interop.py`` 的 ``EXPECTED_TOTAL`` 与类别基线。
"""

from __future__ import annotations

import os
import pathlib
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time


ROOT = pathlib.Path(__file__).resolve().parents[1]
BROKER_HOST = os.environ.get("MOON_MQTT_BROKER_HOST", "127.0.0.1")
CLIENT_ID = "moon-sig-graceful"
# (摘要标签, POSIX 信号)。两个用例各自起独立 broker，避免会话/日志互相污染。
SIGNAL_CASES = [
    ("sigterm", signal.SIGTERM),
    ("sigint", signal.SIGINT),
]


def require(name: str) -> str:
    path = shutil.which(name)
    if not path:
        raise SystemExit(f"required executable not found: {name}")
    return path


def free_port() -> int:
    with socket.socket() as sock:
        sock.bind((BROKER_HOST, 0))
        return sock.getsockname()[1]


def attach_reader(process: subprocess.Popen[str]) -> list[str]:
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
                f"Mosquitto exited with code {server.returncode}:\n{output.strip()}"
            )
        try:
            with socket.create_connection((BROKER_HOST, port), timeout=0.2):
                return
        except OSError:
            time.sleep(0.05)
    raise RuntimeError("Mosquitto did not start")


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


def moon_native_exe() -> str:
    build = subprocess.run(
        ["moon", "build", "--target", "native", "cmd/moon-mqtt"],
        cwd=ROOT, capture_output=True, text=True, encoding="utf-8", timeout=90,
    )
    if build.returncode != 0:
        raise RuntimeError("native CLI build failed: " + build.stderr + build.stdout)
    hits: list[pathlib.Path] = []
    for name in ("moon-mqtt.exe", "moon-mqtt"):
        hits.extend((ROOT / "_build" / "native").rglob(name))
    if not hits:
        raise RuntimeError("built CLI executable not found under _build/native")
    return str(hits[0])


def run_case(broker: str, exe: str, label: str, sig: int) -> None:
    """跑单个信号用例：起独立 broker，挂住订阅，投信号，断言 rc=0 + DISCONNECT。"""
    port = free_port()
    server = subprocess.Popen(
        [broker, "-p", str(port), "-v"],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    broker_lines = attach_reader(server)
    sub: subprocess.Popen[str] | None = None
    try:
        wait_broker(port, server)

        sub = subprocess.Popen(
            [exe, "sub", BROKER_HOST, str(port), "interop/sig/#",
             "--no-clean", "--hold", "--client-id", CLIENT_ID, "--qos", "1"],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, encoding="utf-8",
        )
        client_lines = attach_reader(sub)
        wait_line(sub, "SUBACK interop/sig/# QoS 1")

        # 投递信号：MoonBit async 运行时把信号转成全局取消标记，服务循环在
        # 下一轮挂起点读到取消，handle_cancellation 拦截 unwind 后走完
        # disconnect() 发 DISCONNECT，再以退出码 0 返回。SIGINT 与 SIGTERM
        # 走同一取消分支，但这里各自独立断言真链路。
        sub.send_signal(sig)
        try:
            sub.wait(timeout=10)
        except subprocess.TimeoutExpired:
            sub.kill()
            sub.wait(timeout=5)
            raise RuntimeError(f"{label} 后进程未在 10s 内优雅退出")

        # (b) 正常退出码：清理完成后 CLI 显式以 0 退出，不走运行时按信号
        # 重抛的 KilledBySignal（那条路径退出码是 130/143）。
        if sub.returncode != 0:
            client_out = "\n".join(client_lines)
            raise RuntimeError(
                f"{label} 进程退出码 {sub.returncode}（期望 0）:\n{client_out}"
            )

        # 给 broker 处理并落一行 DISCONNECT 日志留一点时间。
        deadline = time.monotonic() + 3.0
        disconnect_line = ""
        while time.monotonic() < deadline:
            disconnect_line = next(
                (line for line in broker_lines
                 if "DISCONNECT" in line and CLIENT_ID in line),
                "",
            )
            if disconnect_line:
                break
            time.sleep(0.05)

        # (a) broker 侧显式 DISCONNECT。若只有 "Closed connection" 而无
        # "Received DISCONNECT"，说明是裸 TCP 断开，优雅路径没走到。
        if not disconnect_line:
            raise RuntimeError(
                f"{label}：broker 日志未收到该 client 的显式 DISCONNECT；\n"
                + "\n".join(broker_lines)
            )

        print(f"broker 收到显式 DISCONNECT: {disconnect_line.strip()}")
        print(f"{label} 优雅退出：进程退出码 0，broker 收到 DISCONNECT PASS")
    finally:
        if sub is not None and sub.poll() is None:
            sub.kill()
            sub.wait(timeout=5)
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()


def main() -> int:
    if os.name != "posix":
        print(
            "POSIX 信号真链路未执行：当前平台无 POSIX SIGTERM/SIGINT；"
            "Windows 真实控制台 Ctrl+C 未验证：代理/CI 环境无附加控制台，"
            "无法稳定注入 CTRL_C_EVENT；已由 POSIX SIGTERM/SIGINT 真链路覆盖。"
        )
        print("SIGNAL_GRACEFUL_EXIT skipped=1 reason=windows-no-console-ctrlc")
        return 0

    broker = require("mosquitto")
    exe = moon_native_exe()

    passed: dict[str, int] = {}
    for label, sig in SIGNAL_CASES:
        run_case(broker, exe, label, sig)
        passed[label] = 1

    counts = " ".join(f"{label}={passed[label]}" for label, _ in SIGNAL_CASES)
    print(f"SIGNAL_GRACEFUL_EXIT executed={len(SIGNAL_CASES)} {counts}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (AssertionError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"signal graceful exit failure: {error}", file=sys.stderr)
        raise SystemExit(1)
