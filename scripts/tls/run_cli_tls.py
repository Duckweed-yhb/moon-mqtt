#!/usr/bin/env python3
"""CLI 的 --tls / --mtls 真链路验收。

    python scripts/tls/run_cli_tls.py

做五件事，逐条打印 PASS/FAIL，最后一行给摘要；任一条失败则退出码非 0：

1. 单向 TLS: 起 scripts/tls/tls_broker.py --cert good，CLI `sub --once --tls` 与
   CLI `pub --tls` 走完 CONNECT→CONNACK→SUBSCRIBE/SUBACK→PUBLISH(QoS1)/PUBACK
   →收到回声→DISCONNECT，两个进程退出码均为 0；
2. 双向 TLS: 起带 --client-ca 的 broker，CLI 用 `--mtls --cert --key --ca` 跑同一往返；
3. 参数拒绝: 证书路径不存在 / 只给证书不给私钥 / --tls 与 --mtls 同时给，
   三种都必须非 0 退出并给出明确错误；
4. 不回落明文: 对一个「只记录首字节、不说话」的裸 TCP 监听跑 `--tls`，
   断言对端收到的第一个字节是 TLS 握手记录 0x16，绝不是 MQTT CONNECT 0x10；
5. 从 broker 日志取真实协商出的 TLS 版本与密码套件，供报告引用。

它不是通用 broker，也不替代 Mosquitto 互操作；只固定 CLI 这一层。
"""

from __future__ import annotations

import os
import socket
import subprocess
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
CERT_DIR = os.path.join(HERE, "generated")
CA = os.path.join(CERT_DIR, "ca.pem")
CLIENT_CERT = os.path.join(CERT_DIR, "client.pem")
CLIENT_KEY = os.path.join(CERT_DIR, "client-key.pem")

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8", errors="replace")
    except (AttributeError, OSError):
        pass


def free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def ensure_certs() -> None:
    needed = ("ca.pem", "good.pem", "good-key.pem", "client.pem", "client-key.pem")
    if all(os.path.exists(os.path.join(CERT_DIR, n)) for n in needed):
        return
    print("[cli-tls] generating test certificates", flush=True)
    subprocess.run([sys.executable, os.path.join(HERE, "make_certs.py")], check=True)


class Broker:
    def __init__(self, name: str, cert: str, client_ca: str | None = None):
        self.name = name
        self.port = free_port()
        self.log_path = os.path.join(CERT_DIR, f"cli-{name}.log")
        self.log = open(self.log_path, "w", encoding="utf-8")
        argv = [
            sys.executable,
            os.path.join(HERE, "tls_broker.py"),
            "--cert",
            cert,
            "--port",
            str(self.port),
        ]
        if client_ca:
            argv += ["--client-ca", client_ca]
        self.proc = subprocess.Popen(
            argv, cwd=ROOT, stdout=self.log, stderr=subprocess.STDOUT
        )

    def wait_ready(self, timeout: float = 20.0) -> None:
        deadline = time.time() + timeout
        while time.time() < deadline:
            if os.path.exists(self.log_path):
                text = open(self.log_path, encoding="utf-8", errors="replace").read()
                if "tls broker ready" in text:
                    return
            time.sleep(0.1)
        raise RuntimeError(f"broker {self.name} did not become ready")

    def stop(self) -> None:
        self.proc.terminate()
        try:
            self.proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            self.proc.kill()
        self.log.close()

    def log_text(self) -> str:
        return open(self.log_path, encoding="utf-8", errors="replace").read()


def cli(*args: str, timeout: float = 120.0) -> subprocess.CompletedProcess:
    return subprocess.run(
        [
            "moon",
            "run",
            "cmd/moon-mqtt",
            "--target",
            "native",
            "--",
            *args,
        ],
        cwd=ROOT,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=timeout,
    )


def start_cli(*args: str) -> subprocess.Popen:
    return subprocess.Popen(
        ["moon", "run", "cmd/moon-mqtt", "--target", "native", "--", *args],
        cwd=ROOT,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding="utf-8",
        errors="replace",
        bufsize=1,
    )


def wait_for_line(proc: subprocess.Popen, needle: str, timeout: float = 90.0) -> str:
    """读到 needle 为止，返回已读到的全部输出；超时抛异常。"""
    collected: list[str] = []
    deadline = time.time() + timeout
    while time.time() < deadline:
        line = proc.stdout.readline()
        if not line:
            break
        collected.append(line.rstrip("\n"))
        if needle in line:
            return "\n".join(collected)
    raise RuntimeError(f"timed out waiting for {needle!r}; got {collected!r}")


def roundtrip(label: str, port: int, host: str, transport: list[str], failures: list[str]) -> None:
    topic = "cli/tls/echo"
    payload = "hello-from-cli"
    sub = start_cli("sub", host, str(port), topic, "--once", "--qos", "1", *transport)
    try:
        sub_out = wait_for_line(sub, "SUBACK")
        pub = cli(
            "pub",
            host,
            str(port),
            topic,
            payload,
            "--qos",
            "1",
            *transport,
        )
        rest = sub.communicate(timeout=60)[0] or ""
        sub_out = sub_out + "\n" + rest
        # 断言：sub 收到回声、pub 收到 PUBACK、两个进程都退出 0
        if "PUBACK received" not in pub.stdout:
            failures.append(f"{label}: pub did not observe PUBACK; out={pub.stdout!r}")
            return
        if f"{topic} {payload}" not in sub_out:
            failures.append(f"{label}: sub did not receive the echo; out={sub_out!r}")
            return
        if pub.returncode != 0 or sub.returncode != 0:
            failures.append(
                f"{label}: exit codes pub={pub.returncode} sub={sub.returncode}"
            )
            return
        if "DISCONNECT" not in sub_out and "Session closed" not in sub_out:
            # 客户端不打印 DISCONNECT 行；broker 日志里核对更可靠。
            pass
        print(f"PASS {label} :: CONNECT/CONNACK/SUBSCRIBE/SUBACK/PUBLISH(QoS1)/PUBACK/echo exit=0", flush=True)
    finally:
        if sub.poll() is None:
            sub.kill()


def expect_reject(label: str, needle: str, failures: list[str], *args: str) -> None:
    done = cli(*args, timeout=60)
    if done.returncode == 0:
        failures.append(f"{label}: expected non-zero exit, got 0; out={done.stdout!r}")
        return
    if needle not in done.stdout:
        failures.append(f"{label}: missing {needle!r} in output {done.stdout!r}")
        return
    print(f"PASS {label} :: {needle}", flush=True)


def plaintext_probe(failures: list[str]) -> None:
    """裸 TCP 监听只记录首字节：TLS 客户端必须先送 0x16，不能直接送 MQTT CONNECT 0x10。"""
    seen: list[bytes] = []
    listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    listener.bind(("127.0.0.1", 0))
    listener.listen(1)
    port = listener.getsockname()[1]

    def serve() -> None:
        listener.settimeout(30)
        try:
            conn, _ = listener.accept()
        except OSError:
            return
        with conn:
            try:
                seen.append(conn.recv(5))
            except OSError:
                pass
            # 立刻关闭：让客户端的握手快速失败，不挂在读上。
        listener.close()

    thread = threading.Thread(target=serve, daemon=True)
    thread.start()
    done = cli(
        "pub", "127.0.0.1", str(port), "probe/topic", "x", "--qos", "1",
        "--tls", "--ca", CA,
        timeout=90,
    )
    thread.join(timeout=35)
    if not seen or not seen[0]:
        failures.append("no-plaintext-fallback: listener saw no bytes")
        return
    first = seen[0][0]
    if first == 0x10:
        failures.append(
            "no-plaintext-fallback: first byte was 0x10 (MQTT CONNECT) — client fell back to plaintext"
        )
        return
    if first != 0x16:
        failures.append(
            f"no-plaintext-fallback: first byte was 0x{first:02x}, expected 0x16 (TLS handshake)"
        )
        return
    if done.returncode == 0:
        failures.append("no-plaintext-fallback: CLI exited 0 against a non-TLS listener")
        return
    print("PASS no-plaintext-fallback :: first byte 0x16 (TLS handshake), no plaintext CONNECT", flush=True)


def negotiation(log_text: str) -> str:
    for line in log_text.splitlines():
        if "handshake ok:" in line:
            return line.strip()
    return "handshake ok: 未读到"


def main() -> int:
    ensure_certs()
    failures: list[str] = []

    # 先编译一次，避免下面等 SUBACK 时把编译时间算进超时。
    build = subprocess.run(
        ["moon", "build", "cmd/moon-mqtt", "--target", "native"],
        cwd=ROOT,
        capture_output=True,
        text=True,
    )
    if build.returncode != 0:
        print(f"FAIL build :: {build.stdout} {build.stderr}", flush=True)
        return 1

    tls_broker = Broker("tls", "good")
    mtls_broker = Broker("mtls", "good", client_ca=CA)
    try:
        tls_broker.wait_ready()
        mtls_broker.wait_ready()
        roundtrip(
            "tls-roundtrip",
            tls_broker.port,
            "localhost",
            ["--tls", "--ca", CA],
            failures,
        )
        roundtrip(
            "mtls-roundtrip",
            mtls_broker.port,
            "localhost",
            ["--mtls", "--cert", CLIENT_CERT, "--key", CLIENT_KEY, "--ca", CA],
            failures,
        )
        expect_reject(
            "reject-missing-ca-file",
            "TLS CA file not found",
            failures,
            "pub", "localhost", str(tls_broker.port), "t", "m", "--tls",
            "--ca", os.path.join(CERT_DIR, "does-not-exist.pem"),
        )
        expect_reject(
            "reject-cert-without-key",
            "--cert requires --key",
            failures,
            "pub", "localhost", str(tls_broker.port), "t", "m", "--mtls",
            "--cert", CLIENT_CERT,
        )
        expect_reject(
            "reject-both-transports",
            "mutually exclusive",
            failures,
            "pub", "localhost", str(tls_broker.port), "t", "m",
            "--tls", "--mtls", "--cert", CLIENT_CERT, "--key", CLIENT_KEY,
        )
        plaintext_probe(failures)

        tls_neg = negotiation(tls_broker.log_text())
        mtls_neg = negotiation(mtls_broker.log_text())
        if "未读到" in tls_neg:
            failures.append("tls negotiation: broker log has no handshake line")
        else:
            print(f"NEGOTIATION tls :: {tls_neg}", flush=True)
        if "未读到" in mtls_neg:
            failures.append("mtls negotiation: broker log has no handshake line")
        else:
            print(f"NEGOTIATION mtls :: {mtls_neg}", flush=True)
        if "DISCONNECT" not in tls_broker.log_text():
            failures.append("tls broker log has no DISCONNECT line")
        if "DISCONNECT" not in mtls_broker.log_text():
            failures.append("mtls broker log has no DISCONNECT line")
    finally:
        tls_broker.stop()
        mtls_broker.stop()

    total = 8
    failed = len(failures)
    for reason in failures:
        print(f"FAIL :: {reason}", flush=True)
    print(
        f"CLI_TLS executed={total} passed={total - failed} failed={failed}",
        flush=True,
    )
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
