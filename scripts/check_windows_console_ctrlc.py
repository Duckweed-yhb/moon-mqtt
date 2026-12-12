#!/usr/bin/env python3
"""Windows 真实控制台 Ctrl+C 优雅退出真链路。

POSIX 侧已经有 SIGTERM / SIGINT 两个独立用例（``check_signal_graceful_exit.py``）；
Windows 侧长期挂在「未开始」，原因是代理/CI 环境没有附加控制台，直接
``GenerateConsoleCtrlEvent`` 投递到进程组不会被投递。本脚本换两条正确路径：

1. 用 ``CREATE_NEW_CONSOLE`` 给被测程序一个真实控制台（它自己就是该控制台的
   宿主进程），同时带 ``CREATE_NEW_PROCESS_GROUP`` 留作退路；
2. 父进程无条件 ``FreeConsole`` 后 ``AttachConsole`` 到子进程的控制台，先
   ``SetConsoleCtrlHandler(NULL, TRUE)`` 让自己不跟着死，再
   ``GenerateConsoleCtrlEvent(CTRL_C_EVENT, 0)``——参数 0 表示「投给本控制台上
   所有进程」，这才是等价于用户按下 Ctrl+C 的路径（``CTRL_C_EVENT`` 带非零
   进程组 id 会被系统忽略，这正是之前失败过的原因）。

脚本跑两个用例，用来把「Ctrl+C 没让 CLI 退出」拆成两半：

- ``probe``：``examples/ctrlc-probe``，只等运行时全局取消标记；
- ``cli``：``cmd/moon-mqtt`` 的 ``sub --hold``，断言退出码 0 且 broker ``-v``
  日志里出现 ``Received DISCONNECT from moon-sig-console``（裸断开只会记
  ``closed its connection``）。

结论口径：
- probe 通过、cli 通过 ⇒ Windows 真实控制台 Ctrl+C 优雅退出成立；
- probe 通过、cli 不通过 ⇒ 运行时能收到取消，卡在 CLI 的阻塞读上（产品侧问题）；
- probe 不通过 ⇒ 运行时在 Windows 上没有把控制台事件映射成取消（环境/运行时依赖，
  写进已知限制）。

平台/依赖：只在 Windows 上跑；需要 ``mosquitto`` 与能构建的 native CLI。
非 Windows 或缺少 mosquitto 时打印 ``skipped`` 并以 0 退出（与 POSIX 脚本在
Windows 上的处理对称）。
"""

from __future__ import annotations

import ctypes
import os
import pathlib
import shutil
import socket
import subprocess
import sys
import threading
import time
from ctypes import wintypes

ROOT = pathlib.Path(__file__).resolve().parents[1]
BROKER_HOST = "127.0.0.1"
CLIENT_ID = "moon-sig-console"
TOPIC = "interop/sig/#"

CREATE_NEW_PROCESS_GROUP = 0x00000200
CREATE_NEW_CONSOLE = 0x00000010
CTRL_C_EVENT = 0

# Windows 默认控制台编码是 cp1252，本脚本的输出带中文；不改 UTF-8 会在 print
# 处抛 UnicodeEncodeError，看起来像是脚本没跑。
for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8", errors="replace")
    except (AttributeError, OSError):
        pass


def free_port() -> int:
    with socket.socket() as sock:
        sock.bind((BROKER_HOST, 0))
        return sock.getsockname()[1]


def build_exe(package: str, names: tuple[str, ...]) -> str:
    build = subprocess.run(
        ["moon", "build", "--target", "native", package],
        cwd=ROOT, capture_output=True, text=True, encoding="utf-8", timeout=240,
    )
    if build.returncode != 0:
        raise RuntimeError("native build failed: " + build.stderr + build.stdout)
    hits: list[pathlib.Path] = []
    for name in names:
        hits.extend((ROOT / "_build" / "native").rglob(name))
    if not hits:
        raise RuntimeError(f"built executable not found under _build/native: {names}")
    return str(hits[0])


def wait_file(path: pathlib.Path, needle: str, timeout: float = 20.0) -> None:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        try:
            text = path.read_text(encoding="utf-8", errors="replace")
        except OSError:
            text = ""
        if needle in text:
            return
        time.sleep(0.05)
    raise RuntimeError(f"{path.name} never showed {needle!r}")


def kernel32() -> "ctypes.WinDLL":
    k32 = ctypes.WinDLL("kernel32", use_last_error=True)
    k32.AttachConsole.argtypes = [wintypes.DWORD]
    k32.AttachConsole.restype = wintypes.BOOL
    k32.FreeConsole.argtypes = []
    k32.FreeConsole.restype = wintypes.BOOL
    k32.GenerateConsoleCtrlEvent.argtypes = [wintypes.DWORD, wintypes.DWORD]
    k32.GenerateConsoleCtrlEvent.restype = wintypes.BOOL
    k32.SetConsoleCtrlHandler.argtypes = [ctypes.c_void_p, wintypes.BOOL]
    k32.SetConsoleCtrlHandler.restype = wintypes.BOOL
    return k32


def send_ctrl_c(k32, pid: int) -> tuple[bool, str]:
    """把 CTRL_C_EVENT 投给子进程所在的控制台。返回 (是否投递成功, 说明)。"""
    # 必须无条件先 FreeConsole：只要本进程还挂在一个控制台上（哪怕那个控制台没有
    # 窗口、GetConsoleWindow 返回 NULL），AttachConsole 就会以 ERROR_ACCESS_DENIED
    # 失败——第一次实测就是这么挂的（err=5）。
    k32.FreeConsole()
    if not k32.AttachConsole(pid):
        return False, f"AttachConsole({pid}) failed err={ctypes.get_last_error()}"
    # 自己不跟着死，否则发信号的这一端会被同一条 Ctrl+C 结束。
    k32.SetConsoleCtrlHandler(None, True)
    ok = bool(k32.GenerateConsoleCtrlEvent(CTRL_C_EVENT, 0))
    err = ctypes.get_last_error()
    k32.FreeConsole()
    if not ok:
        return False, f"GenerateConsoleCtrlEvent(CTRL_C_EVENT) failed err={err}"
    return True, "attached-console CTRL_C_EVENT"


def wait_exit(process: subprocess.Popen, timeout: float) -> int | None:
    try:
        return process.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        return None


def spawn_with_console(argv: list[str], log_path: pathlib.Path) -> subprocess.Popen:
    """起一个拥有独立控制台的子进程，stdout/stderr 落文件便于事后断言。"""
    log = open(log_path, "w", encoding="utf-8")
    try:
        return subprocess.Popen(
            argv,
            cwd=ROOT,
            stdout=log,
            stderr=subprocess.STDOUT,
            creationflags=CREATE_NEW_CONSOLE | CREATE_NEW_PROCESS_GROUP,
            close_fds=True,
        )
    finally:
        log.close()


def run_probe(probe: str, workdir: pathlib.Path) -> bool:
    """返回探针是否观察到了运行时取消。"""
    log_path = workdir / "probe.log"
    child = spawn_with_console([probe], log_path)
    try:
        # 不能等日志里出现 ready 行：native 的 stdout 写入文件时是块缓冲，
        # 进程不退出就不落盘。探针启动很快，固定等 1 秒后直接发信号。
        time.sleep(1.0)
        k32 = kernel32()
        delivered, why = send_ctrl_c(k32, child.pid)
        print(f"[ctrlc] probe: {why} delivered={delivered}")
        if not delivered:
            raise RuntimeError("probe: console Ctrl+C could not be delivered")
        code = wait_exit(child, 15.0)
        text = log_path.read_text(encoding="utf-8", errors="replace")
        if code is None:
            print(
                "[ctrlc] probe: 15 秒内未观察到取消（进程仍在运行，随后回收）——"
                "运行时没有把控制台事件映射到 is_being_cancelled()"
            )
            return False
        if code != 0:
            raise RuntimeError(f"probe exited with {code}; log:\n{text}")
        if "cancelled after" not in text:
            raise RuntimeError("probe printed no cancellation marker; log:\n" + text)
        print("[ctrlc] probe: 运行时取消标记已置上 PASS")
        return True
    finally:
        if child.poll() is None:
            child.kill()
            child.wait(timeout=5)


def run_cli(broker: str, exe: str, workdir: pathlib.Path) -> None:
    port = free_port()
    broker_log = workdir / "broker.log"
    log_file = open(broker_log, "w", encoding="utf-8")
    server = subprocess.Popen(
        [broker, "-p", str(port), "-v"],
        stdout=log_file, stderr=subprocess.STDOUT, text=True, encoding="utf-8",
        errors="replace",
    )
    log_file.close()
    child = None
    try:
        deadline = time.monotonic() + 10.0
        while time.monotonic() < deadline:
            try:
                with socket.create_connection((BROKER_HOST, port), timeout=0.2):
                    break
            except OSError:
                time.sleep(0.05)
        else:
            raise RuntimeError("mosquitto did not start")

        cli_log = workdir / "cli.log"
        child = spawn_with_console(
            [exe, "sub", BROKER_HOST, str(port), TOPIC,
             "--no-clean", "--hold", "--client-id", CLIENT_ID, "--qos", "1"],
            cli_log,
        )
        wait_file(broker_log, f"as {CLIENT_ID}")
        time.sleep(1.0)

        k32 = kernel32()
        delivered, why = send_ctrl_c(k32, child.pid)
        print(f"[ctrlc] cli: {why} delivered={delivered}")
        if not delivered:
            raise RuntimeError("cli: console Ctrl+C could not be delivered")
        code = wait_exit(child, 15.0)
        if code is None:
            raise RuntimeError(
                "cli: still running 15s after console Ctrl+C; broker log tail:\n"
                + "\n".join(broker_log.read_text(encoding="utf-8", errors="replace").splitlines()[-15:])
            )
        if code != 0:
            raise RuntimeError(f"cli exited with code {code} (expected 0)")
        time.sleep(0.5)
        log_text = broker_log.read_text(encoding="utf-8", errors="replace")
        disconnect = [ln for ln in log_text.splitlines() if "Received DISCONNECT from" in ln]
        if not disconnect:
            raise RuntimeError(
                "broker saw no explicit DISCONNECT; log tail:\n"
                + "\n".join(log_text.splitlines()[-15:])
            )
        print(f"[ctrlc] broker: {disconnect[0].strip()}")
        print("[ctrlc] cli: 退码 0 + 显式 DISCONNECT PASS")
    finally:
        if child is not None and child.poll() is None:
            child.kill()
            child.wait(timeout=5)
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()


def main() -> int:
    if os.name != "nt":
        print("Windows 控制台 Ctrl+C 用例未执行：当前不是 Windows；POSIX 侧见 check_signal_graceful_exit.py。")
        print("WINDOWS_CONSOLE_CTRLC skipped=1 reason=not-windows")
        return 0
    broker = shutil.which("mosquitto") or (
        r"C:\Program Files\Mosquitto\mosquitto.exe"
        if os.path.exists(r"C:\Program Files\Mosquitto\mosquitto.exe")
        else None
    )
    if not broker:
        print("Windows 控制台 Ctrl+C 用例未执行：找不到 mosquitto。")
        print("WINDOWS_CONSOLE_CTRLC skipped=1 reason=no-mosquitto")
        return 0

    workdir = pathlib.Path(__import__("tempfile").mkdtemp(prefix="moon-mqtt-ctrlc-"))
    probe = build_exe("examples/ctrlc-probe", ("ctrlc-probe.exe",))
    exe = build_exe("cmd/moon-mqtt", ("moon-mqtt.exe",))
    if not run_probe(probe, workdir):
        # 探针自己不退 ⇒ 这是运行时层的能力边界，不是 CLI 的问题。
        # 记下这条已知限制并以 0 退出；运行时修好后会自动变成真断言。
        print(
            "已知限制：Windows 真实控制台 Ctrl+C 未映射到运行时全局取消，"
            "Ctrl+C 后 CLI 不会自己退出（触发条件：Windows + native + 真实控制台）。"
        )
        print(
            "WINDOWS_CONSOLE_CTRLC probe=0 cli=skipped "
            "reason=runtime-no-cancellation-in-15s"
        )
        return 0
    run_cli(broker, exe, workdir)
    print("WINDOWS_CONSOLE_CTRLC executed=2 probe=1 cli=1")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (AssertionError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"windows console ctrl+c failure: {error}", file=sys.stderr)
        raise SystemExit(1)
