#!/usr/bin/env python3
"""受控模拟：受限持久化目录下 mosquitto 的行为与 session_present 结果。

四个对照：

- ``rw-baseline``：目录可读写（基线，应当绿）。
- ``dir-not-writable``：目录存在但不可写（``chmod 500``，属主仍为当前用户）。
- ``missing-parent-ro``：目标目录缺失、父目录不可写（``chmod 500``）。
- ``existing-db-ro-file``：旧库文件已存在但不可写（root 拥有、444，目录粘滞位）。

每个用例跑 R2-C 最小流程：持久客户端离线 → 排队 QoS1/QoS2 → 关停 broker →
重启 broker → 同 id 重连，记录 broker 启动是否成功、db 是否落盘、退出码、
重连 ``session_present``、排队消息是否送达、broker 日志错误尾行。

本脚本面向 POSIX（Linux/macOS）受限目录模拟，依赖 ``chmod`` 与可选 ``sudo``；
Windows 上不适用。只采集证据，不改主 harness 断言，也不据此宣称已修复 CI 红点。
"""

from __future__ import annotations

import os
import pathlib
import shutil
import socket
import subprocess
import tempfile
import threading
import time

import paho.mqtt.client as mqtt

ROOT = pathlib.Path(__file__).resolve().parents[1]
BROKER_HOST = "127.0.0.1"
CLIENT_ID = "moon-deg-persist"
TOPIC = "interop/deg/#"

CASES = [
    "rw-baseline",
    "dir-not-writable",
    "missing-parent-ro",
    "existing-db-ro-file",
]


def free_port() -> int:
    with socket.socket() as sock:
        sock.bind((BROKER_HOST, 0))
        return sock.getsockname()[1]


def attach_reader(proc: subprocess.Popen[str]) -> list[str]:
    existing = getattr(proc, "drained", None)
    if isinstance(existing, list):
        return existing
    lines: list[str] = []

    def read() -> None:
        if proc.stdout:
            for line in proc.stdout:
                lines.append(line.rstrip())

    threading.Thread(target=read, daemon=True).start()
    proc.drained = lines  # type: ignore[attr-defined]
    proc._reader = threading.Thread  # type: ignore[attr-defined]
    return lines


def wait_broker(port: int, proc: subprocess.Popen[str], timeout: float = 5.0) -> bool:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            return False
        try:
            with socket.create_connection((BROKER_HOST, port), timeout=0.2):
                return True
        except OSError:
            time.sleep(0.05)
    return False


def wait_line(proc: subprocess.Popen[str], expected: str, timeout: float = 10.0) -> list[str]:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        lines = list(getattr(proc, "drained", []))
        if any(expected in line for line in lines):
            return lines
        if proc.poll() is not None:
            return lines
        time.sleep(0.02)
    return list(getattr(proc, "drained", []))


def build_native() -> str:
    build = subprocess.run(
        ["moon", "build", "--target", "native", "cmd/moon-mqtt"],
        cwd=ROOT, capture_output=True, text=True, encoding="utf-8", timeout=90,
    )
    if build.returncode != 0:
        raise SystemExit("native build failed: " + build.stderr + build.stdout)
    hits = list((ROOT / "_build" / "native").rglob("moon-mqtt.exe"))
    if not hits:
        hits = list((ROOT / "_build" / "native").rglob("moon-mqtt"))
    if not hits:
        raise SystemExit("built CLI not found under _build/native")
    return str(hits[0])


def write_config(dir_path: pathlib.Path, port: int) -> pathlib.Path:
    text = (
        f"listener {port} {BROKER_HOST}\n"
        "allow_anonymous true\n"
        "persistence true\n"
        "autosave_on_changes true\n"
        "autosave_interval 1\n"
        f"persistence_location {dir_path.as_posix()}/\n"
        "persistence_file mosquitto.db\n"
    )
    conf = pathlib.Path(tempfile.mkdtemp(prefix="deg-conf-")) / "broker.conf"
    conf.write_text(text, encoding="utf-8")
    return conf


def start_broker(broker: str, conf: pathlib.Path, port: int) -> subprocess.Popen[str]:
    proc = subprocess.Popen(
        [broker, "-c", str(conf), "-v"],
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        text=True, encoding="utf-8", errors="replace",
    )
    attach_reader(proc)
    return proc


def prepare_case(case: str, work: pathlib.Path, seeded_db: pathlib.Path | None) -> pathlib.Path:
    if case == "rw-baseline":
        d = work / "persist-rw"
        d.mkdir(parents=True, exist_ok=True)
        return d
    if case == "dir-not-writable":
        d = work / "persist-rodir"
        d.mkdir(parents=True, exist_ok=True)
        os.chmod(d, 0o500)
        return d
    if case == "missing-parent-ro":
        parent = work / "ro-parent"
        parent.mkdir(parents=True, exist_ok=True)
        os.chmod(parent, 0o500)
        return parent / "sub" / "missing"
    if case == "existing-db-ro-file":
        d = work / "ro-db"
        d.mkdir(parents=True, exist_ok=True)
        os.chmod(d, 0o1755)
        target = d / "mosquitto.db"
        if seeded_db and seeded_db.exists():
            shutil.copy2(seeded_db, target)
            subprocess.run(["sudo", "-n", "chown", "root:root", str(target)], check=True, capture_output=True)
            subprocess.run(["sudo", "-n", "chmod", "444", str(target)], check=True, capture_output=True)
        return d
    raise ValueError(case)


def run_case(case: str, broker: str, exe: str, work: pathlib.Path,
             seeded_db: pathlib.Path | None) -> dict[str, object]:
    persist_dir = prepare_case(case, work, seeded_db)
    port = free_port()
    conf = write_config(persist_dir, port)
    db_file = persist_dir / "mosquitto.db"

    result: dict[str, object] = {"case": case}
    broker1 = start_broker(broker, conf, port)
    started = wait_broker(port, broker1)
    result["broker1_start"] = "ok" if started else "exited"

    sub = None
    try:
        if started:
            sub = subprocess.Popen(
                [exe, "sub", BROKER_HOST, str(port), TOPIC,
                 "--no-clean", "--client-id", CLIENT_ID, "--hold", "--qos", "1"],
                stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                text=True, encoding="utf-8",
            )
            attach_reader(sub)
            wait_line(sub, "SUBACK", timeout=10)
            sub.kill()
            sub.wait(timeout=5)

            # 持久客户端离线期间排队两条消息（QoS1 / QoS2）。
            pub = mqtt.Client(callback_api_version=mqtt.CallbackAPIVersion.VERSION2,
                             client_id="moon-deg-pub", protocol=mqtt.MQTTv311)
            pub.connect(BROKER_HOST, port, 10)
            pub.loop_start()
            pub.publish("interop/deg/a", "deg-one", qos=1).wait_for_publish(timeout=5)
            pub.publish("interop/deg/b", "deg-qos2", qos=2).wait_for_publish(timeout=5)
            pub.disconnect()
            pub.loop_stop()
            time.sleep(1.5)

        result["db_after_stop_exists"] = db_file.exists()
        result["db_after_stop_bytes"] = db_file.stat().st_size if db_file.exists() else 0

        broker1.terminate()
        try:
            broker1.wait(timeout=5)
        except subprocess.TimeoutExpired:
            broker1.kill()
        result["broker1_exit"] = broker1.returncode

        # 重启 broker，同 id 重连。
        broker2 = start_broker(broker, conf, port)
        started2 = wait_broker(port, broker2)
        result["broker2_start"] = "ok" if started2 else "exited"
        session_present = "n/a"
        queued: list[str] = []
        if started2:
            sub2 = subprocess.Popen(
                [exe, "sub", BROKER_HOST, str(port), TOPIC,
                 "--no-clean", "--client-id", CLIENT_ID, "--hold", "--qos", "1"],
                stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                text=True, encoding="utf-8",
            )
            attach_reader(sub2)
            lines = wait_line(sub2, "CONNECTED", timeout=10)
            for line in lines:
                if "session_present=" in line:
                    session_present = line.split("session_present=")[1].split()[0]
            deadline = time.monotonic() + 8.0
            while time.monotonic() < deadline:
                queued = [ln for ln in getattr(sub2, "drained", []) if ln.startswith("interop/deg/")]
                if len(queued) >= 2:
                    break
                time.sleep(0.05)
            sub2.terminate()
            try:
                sub2.wait(timeout=5)
            except subprocess.TimeoutExpired:
                sub2.kill()
        result["session_present"] = session_present
        result["queued_count"] = len(queued)

        logs = list(getattr(broker1, "drained", [])) + list(getattr(broker2, "drained", []))
        errs = [ln for ln in logs if any(k in ln.lower() for k in
                ("error", "unable to", "eacces", "denied", "saving in-memory", "persistence"))]
        result["broker_err_tail"] = errs[-6:]
        return result
    finally:
        if sub is not None and sub.poll() is None:
            sub.kill()
        broker1.terminate()
        try:
            broker1.wait(timeout=5)
        except subprocess.TimeoutExpired:
            broker1.kill()


def main() -> int:
    broker = shutil.which("mosquitto")
    if not broker:
        raise SystemExit("mosquitto not found")
    exe = build_native()
    work = pathlib.Path(tempfile.mkdtemp(prefix="deg-work-"))
    seeded_db: pathlib.Path | None = None

    summary: list[dict[str, object]] = []
    for case in CASES:
        res = run_case(case, broker, exe, work, seeded_db)
        summary.append(res)
        if case == "rw-baseline":
            seeded_db = work / "persist-rw" / "mosquitto.db"
        print(
            f"DEGRADED case={res['case']} broker1={res['broker1_start']} "
            f"db_exists={res['db_after_stop_exists']} db_bytes={res['db_after_stop_bytes']} "
            f"broker1_exit={res['broker1_exit']} broker2={res['broker2_start']} "
            f"session_present={res['session_present']} queued={res['queued_count']}",
            flush=True,
        )
        for ln in res["broker_err_tail"]:
            print(f"    log: {ln}", flush=True)

    # e451aa5 的 fail-fast：首次关停后 db 不存在即抛错。判断每种受限情形是否被它覆盖。
    print("\n--- fail-fast 覆盖判定 ---")
    for res in summary:
        if not res["db_after_stop_exists"]:
            cover = "caught-by-e451aa5 (首次关停后 db 缺失即抛错)"
        elif res["session_present"] == "0":
            cover = "missed (db 存在但二次启动读库失败，首次断言覆盖不到)"
        else:
            cover = "n/a"
        print(f"{res['case']}: {cover}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
