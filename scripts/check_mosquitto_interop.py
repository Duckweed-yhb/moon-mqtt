#!/usr/bin/env python3
"""Run bidirectional MQTT 3.1.1 interoperability checks with Mosquitto."""

from __future__ import annotations

import os
import pathlib
import shutil
import socket
import subprocess
import sys
import tempfile
import time

ROOT = pathlib.Path(__file__).resolve().parents[1]


def require(name: str) -> str:
    path = shutil.which(name)
    if not path:
        raise SystemExit(f"required executable not found: {name}")
    return path


def free_port() -> int:
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def moon(*args: str, timeout: int = 30) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["moon", "run", "cmd/moon-mqtt", "--target", "native", "--", *args],
        cwd=ROOT, capture_output=True, text=True, encoding="utf-8", timeout=timeout,
    )


def wait_broker(port: int, server: subprocess.Popen[str]) -> None:
    deadline = time.monotonic() + 5.0
    while time.monotonic() < deadline:
        if server.poll() is not None:
            output = server.stdout.read() if server.stdout else ""
            raise RuntimeError(
                f"Mosquitto exited with code {server.returncode}:\n{output.strip()}"
            )
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=0.2):
                return
        except OSError:
            time.sleep(0.05)
    raise RuntimeError("Mosquitto did not start")


def main() -> int:
    broker, pub, sub = map(require, ("mosquitto", "mosquitto_pub", "mosquitto_sub"))
    port = free_port()
    with tempfile.TemporaryDirectory(prefix="moon-mqtt-") as directory:
        # Ubuntu's Mosquitto drops privileges to the `mosquitto` user. Python's
        # temporary directories default to 0700, so the daemon otherwise cannot
        # traverse the directory to read its configuration.
        os.chmod(directory, 0o755)
        config = pathlib.Path(directory, "mosquitto.conf")
        config.write_text(
            f"listener {port} 127.0.0.1\nallow_anonymous true\npersistence false\n",
            encoding="utf-8",
        )
        config.chmod(0o644)
        server = subprocess.Popen([broker, "-v", "-c", str(config)], stdout=subprocess.PIPE,
                                  stderr=subprocess.STDOUT, text=True)
        try:
            wait_broker(port, server)

            # MoonBit publisher -> Mosquitto subscriber (QoS 1 and UTF-8 payload).
            peer = subprocess.Popen([sub, "-h", "127.0.0.1", "-p", str(port), "-q", "1",
                                     "-t", "interop/moon/out", "-C", "1"],
                                    stdout=subprocess.PIPE, text=True, encoding="utf-8")
            time.sleep(0.15)
            sent = moon("pub", "127.0.0.1", str(port), "interop/moon/out", "温度=23.5")
            received, _ = peer.communicate(timeout=10)
            assert sent.returncode == 0 and "PUBACK interop/moon/out" in sent.stdout, sent.stdout
            assert received.strip() == "温度=23.5", received
            print("MoonBit -> Mosquitto: QoS1 UTF-8 PASS")

            # Mosquitto publisher -> MoonBit subscriber, including wildcard match.
            listener = subprocess.Popen(
                ["moon", "run", "cmd/moon-mqtt", "--target", "native", "--", "sub",
                 "127.0.0.1", str(port), "interop/+/value", "--once"],
                cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                text=True, encoding="utf-8",
            )
            time.sleep(0.4)
            subprocess.run([pub, "-h", "127.0.0.1", "-p", str(port), "-q", "1",
                            "-t", "interop/mosquitto/value", "-m", "42"], check=True)
            output, error = listener.communicate(timeout=15)
            assert listener.returncode == 0, (output, error)
            assert "SUBACK interop/+/value" in output and "interop/mosquitto/value 42" in output, output
            print("Mosquitto -> MoonBit: QoS1 wildcard PASS")

            # Retained delivery is broker behaviour but exercises the client's retained PUBLISH path.
            subprocess.run([pub, "-h", "127.0.0.1", "-p", str(port), "-q", "1", "-r",
                            "-t", "interop/retained", "-m", "retained-value"], check=True)
            retained = moon("sub", "127.0.0.1", str(port), "interop/retained", "--once")
            assert retained.returncode == 0 and "interop/retained retained-value" in retained.stdout, retained.stdout
            print("Mosquitto -> MoonBit: retained QoS1 PASS")
        finally:
            server.terminate()
            try:
                server.wait(timeout=5)
            except subprocess.TimeoutExpired:
                server.kill()
    print("Mosquitto interoperability: PASS (3 scenarios)")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (AssertionError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"interop failure: {error}", file=sys.stderr)
        raise SystemExit(1)
