#!/usr/bin/env python3
"""Run bidirectional MQTT 3.1.1 interoperability checks with Mosquitto."""

from __future__ import annotations

import pathlib
import shutil
import socket
import subprocess
import sys
import threading
import time

import paho.mqtt.client as paho

ROOT = pathlib.Path(__file__).resolve().parents[1]
MQTTJS = ROOT / "scripts" / "interop" / "mqttjs_peer.mjs"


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


def wait_line(process: subprocess.Popen[str], expected: str, timeout: float = 10.0) -> str:
    """Read a child marker without allowing a silent interoperability timeout."""
    result: list[str] = []

    def read() -> None:
        if process.stdout:
            result.append(process.stdout.readline().strip())

    thread = threading.Thread(target=read, daemon=True)
    thread.start()
    thread.join(timeout)
    if thread.is_alive():
        process.kill()
        raise RuntimeError(f"timed out waiting for {expected}")
    line = result[0] if result else ""
    if line != expected:
        error = process.stderr.read().strip() if process.stderr else ""
        raise RuntimeError(f"expected {expected!r}, got {line!r}: {error}")
    return line


def mqttjs(*args: str) -> subprocess.Popen[str]:
    return subprocess.Popen(
        [require("node"), str(MQTTJS), *args], cwd=ROOT,
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, encoding="utf-8",
    )


def moon_subscriber(port: int, topic: str, qos: int = 1) -> subprocess.Popen[str]:
    return subprocess.Popen(
        ["moon", "run", "cmd/moon-mqtt", "--target", "native", "--", "sub",
         "127.0.0.1", str(port), topic, "--once", "--qos", str(qos)],
        cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
        text=True, encoding="utf-8",
    )


def paho_client(client_id: str) -> paho.Client:
    return paho.Client(
        callback_api_version=paho.CallbackAPIVersion.VERSION2,
        client_id=client_id,
        protocol=paho.MQTTv311,
    )


def main() -> int:
    broker, pub, sub = map(require, ("mosquitto", "mosquitto_pub", "mosquitto_sub"))
    port = free_port()
    # With no config file Mosquitto 2.x enters local-only mode and accepts
    # anonymous loopback clients. Passing only a random port avoids Ubuntu's
    # Mosquitto/AppArmor policy, which blocks daemon access to config files in
    # /tmp even when their Unix mode bits allow reading.
    server = subprocess.Popen(
        [broker, "-p", str(port), "-v"],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    try:
        wait_broker(port, server)

        # MoonBit publisher -> Mosquitto subscriber (QoS 1 and UTF-8 payload).
        peer = subprocess.Popen([sub, "-h", "127.0.0.1", "-p", str(port), "-q", "1",
                                 "-t", "interop/moon/out", "-C", "1"],
                                stdout=subprocess.PIPE, text=True, encoding="utf-8")
        time.sleep(0.15)
        sent = moon("pub", "127.0.0.1", str(port), "interop/moon/out", "温度=23.5")
        received, _ = peer.communicate(timeout=10)
        assert sent.returncode == 0 and "PUBLISHED interop/moon/out QoS 1" in sent.stdout, sent.stdout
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
        assert "SUBACK interop/+/value QoS 1" in output and "interop/mosquitto/value 42" in output, output
        print("Mosquitto -> MoonBit: QoS1 wildcard PASS")

        # Retained delivery is broker behaviour but exercises the client's retained PUBLISH path.
        subprocess.run([pub, "-h", "127.0.0.1", "-p", str(port), "-q", "1", "-r",
                        "-t", "interop/retained", "-m", "retained-value"], check=True)
        retained = moon("sub", "127.0.0.1", str(port), "interop/retained", "--once")
        assert retained.returncode == 0 and "interop/retained retained-value" in retained.stdout, retained.stdout
        print("Mosquitto -> MoonBit: retained QoS1 PASS")

        # MoonBit publisher -> MQTT.js subscriber.
        js_sub = mqttjs("sub", str(port), "interop/mqttjs/in")
        wait_line(js_sub, "READY")
        sent = moon("pub", "127.0.0.1", str(port), "interop/mqttjs/in", "moon-to-mqttjs")
        js_output, js_error = js_sub.communicate(timeout=10)
        assert sent.returncode == 0, sent.stdout
        assert "MESSAGE interop/mqttjs/in moon-to-mqttjs" in js_output, (js_output, js_error)
        print("MoonBit -> MQTT.js: QoS1 PASS")

        # MQTT.js publisher -> MoonBit subscriber.
        listener = moon_subscriber(port, "interop/mqttjs/out")
        time.sleep(0.4)
        js_pub = mqttjs("pub", str(port), "interop/mqttjs/out", "mqttjs-to-moon")
        js_output, js_error = js_pub.communicate(timeout=10)
        output, error = listener.communicate(timeout=15)
        assert js_pub.returncode == 0 and "PUBLISHED" in js_output, (js_output, js_error)
        assert listener.returncode == 0 and "interop/mqttjs/out mqttjs-to-moon" in output, (output, error)
        print("MQTT.js -> MoonBit: QoS1 PASS")

        # MoonBit publisher -> Eclipse Paho subscriber.
        received: list[tuple[str, str]] = []
        ready = threading.Event()
        paho_sub = paho_client("moon-interop-paho-sub")

        def on_connect(client, _userdata, _flags, reason_code, _properties):
            if reason_code != 0:
                raise RuntimeError(f"Paho connect failed: {reason_code}")
            client.subscribe("interop/paho/in", qos=1)

        def on_subscribe(_client, _userdata, _mid, reason_codes, _properties):
            if not reason_codes or reason_codes[0].is_failure:
                raise RuntimeError(f"Paho subscribe failed: {reason_codes}")
            ready.set()

        def on_message(_client, _userdata, message):
            received.append((message.topic, message.payload.decode("utf-8")))

        paho_sub.on_connect = on_connect
        paho_sub.on_subscribe = on_subscribe
        paho_sub.on_message = on_message
        paho_sub.connect("127.0.0.1", port, 10)
        paho_sub.loop_start()
        assert ready.wait(5), "Paho subscriber did not become ready"
        sent = moon("pub", "127.0.0.1", str(port), "interop/paho/in", "moon-to-paho")
        deadline = time.monotonic() + 5
        while not received and time.monotonic() < deadline:
            time.sleep(0.05)
        paho_sub.disconnect()
        paho_sub.loop_stop()
        assert sent.returncode == 0 and received == [("interop/paho/in", "moon-to-paho")], received
        print("MoonBit -> Paho: QoS1 PASS")

        # Eclipse Paho publisher -> MoonBit subscriber.
        listener = moon_subscriber(port, "interop/paho/out")
        time.sleep(0.4)
        paho_pub = paho_client("moon-interop-paho-pub")
        paho_pub.connect("127.0.0.1", port, 10)
        paho_pub.loop_start()
        publish = paho_pub.publish("interop/paho/out", "paho-to-moon", qos=1)
        publish.wait_for_publish(timeout=5)
        paho_pub.disconnect()
        paho_pub.loop_stop()
        output, error = listener.communicate(timeout=15)
        assert publish.is_published(), "Paho publish was not acknowledged"
        assert listener.returncode == 0 and "interop/paho/out paho-to-moon" in output, (output, error)
        print("Paho -> MoonBit: QoS1 PASS")

        # MoonBit QoS 2 publisher -> MQTT.js QoS 2 subscriber. This exercises
        # PUBREC/PUBREL/PUBCOMP across two independent client implementations.
        js_sub = mqttjs("sub", str(port), "interop/mqttjs/qos2/in", "", "2")
        wait_line(js_sub, "READY")
        sent = moon("pub", "127.0.0.1", str(port), "interop/mqttjs/qos2/in",
                    "moon-qos2-to-mqttjs", "--qos", "2")
        js_output, js_error = js_sub.communicate(timeout=10)
        assert sent.returncode == 0 and "PUBLISHED interop/mqttjs/qos2/in QoS 2" in sent.stdout, sent.stdout
        assert "MESSAGE interop/mqttjs/qos2/in moon-qos2-to-mqttjs" in js_output, (js_output, js_error)
        print("MoonBit -> MQTT.js: QoS2 PASS")

        # MQTT.js QoS 2 publisher -> MoonBit QoS 2 subscriber.
        listener = moon_subscriber(port, "interop/mqttjs/qos2/out", qos=2)
        time.sleep(0.4)
        js_pub = mqttjs("pub", str(port), "interop/mqttjs/qos2/out",
                        "mqttjs-qos2-to-moon", "2")
        js_output, js_error = js_pub.communicate(timeout=10)
        output, error = listener.communicate(timeout=15)
        assert js_pub.returncode == 0 and "PUBLISHED" in js_output, (js_output, js_error)
        assert listener.returncode == 0 and "interop/mqttjs/qos2/out mqttjs-qos2-to-moon" in output, (output, error)
        print("MQTT.js -> MoonBit: QoS2 PASS")

        # Paho QoS 2 publisher -> MoonBit QoS 2 subscriber.
        listener = moon_subscriber(port, "interop/paho/qos2/out", qos=2)
        time.sleep(0.4)
        paho_pub = paho_client("moon-interop-paho-qos2-pub")
        paho_pub.connect("127.0.0.1", port, 10)
        paho_pub.loop_start()
        publish = paho_pub.publish("interop/paho/qos2/out", "paho-qos2-to-moon", qos=2)
        publish.wait_for_publish(timeout=5)
        paho_pub.disconnect()
        paho_pub.loop_stop()
        output, error = listener.communicate(timeout=15)
        assert publish.is_published(), "Paho QoS2 publish was not completed"
        assert listener.returncode == 0 and "interop/paho/qos2/out paho-qos2-to-moon" in output, (output, error)
        print("Paho -> MoonBit: QoS2 PASS")
    finally:
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()
    print("Mosquitto interoperability: PASS (10 scenarios, QoS1/2, Mosquitto CLI + MQTT.js + Paho)")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (AssertionError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"interop failure: {error}", file=sys.stderr)
        raise SystemExit(1)
