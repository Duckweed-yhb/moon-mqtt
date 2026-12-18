#!/usr/bin/env python3
"""Same-machine QoS 0/1/2 comparison cases with Eclipse Paho Python.

该脚本在本机起一个独立的真实 Mosquitto（回环随机端口、
allow_anonymous true、persistence false），用 Eclipse Paho Python 客户端跑
和 ``examples/bench_mqtt_qos`` 的 ``qos{0,1,2}-small`` 相同的算例：

- MQTT 3.1.1，QoS 0 / 1 / 2 单档（``--qos 0|1|2|all``，默认 1 保留 QoS1 单跑），
  64 字节载荷（前 4 字节大端序号，其余 0x5A），10000 条，端到端在途窗口 16
  （已发未收到回声的条数上限）；
- 连接后订阅 ``moon/bench/qos``（与发布相同 QoS），向同一主题发布并等 broker 回声；
- 完成判据按档写清（每档 case 的 ``completion`` 字段）：
  * QoS0 没有 MQTT ack：发送循环全部返回 + 等待/排空全部回声 PUBLISH，
    ``acked`` 固定为 ``null``，不与 QoS1 的已确认条数混报；
  * QoS1：全部回声到达 + 全部 PUBACK 收完（Paho ``on_publish``）；
  * QoS2：全部回声到达 + 全部 PUBCOMP 收完（Paho ``on_publish``）；
- 吞吐 = 条数 / 从首条 ``publish`` 前到该档完成判据满足的墙钟时间；
- 时延 = 调用 ``publish`` 前到 ``on_message`` 收到同序号回声的毫秒分位。

Paho 侧同样启用 TCP_NODELAY（与 moon-mqtt 的 native 传输层一致），并设置
``max_inflight_messages=16``。输出确定性 JSON（固定字段与顺序、无时间戳/随机 id
/主机路径；``cases`` 数组每档一条）：同机对照，不同语言与运行时，不作优劣结论；
也不在脚本里计算任何「倍数」或胜负字段。

用法：
    python scripts/compare_paho_qos1.py [--output paho-qos1.json]          # 默认 QoS1 单档
    python scripts/compare_paho_qos1.py --qos all --output paho-qos-all.json
    python scripts/compare_paho_qos1.py --qos 2 --count 2000
"""

from __future__ import annotations

import argparse
import json
import os
import pathlib
import shutil
import socket
import struct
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

try:
    import paho.mqtt
    import paho.mqtt.client as mqtt_client
except ImportError as exc:  # pragma: no cover - environment guard
    print(
        "FAIL paho-mqtt-not-installed :: python -m pip install -r "
        f"scripts/requirements-interop.txt ({exc})",
        file=sys.stderr,
    )
    raise SystemExit(1)

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8", errors="replace")
    except (AttributeError, OSError):
        pass

TOPIC = "moon/bench/qos"
SMALL_PAYLOAD = 64
SMALL_COUNT = 10000
SMALL_WINDOW = 16
SCHEMA = "moon-mqtt-external-paho-qos-v2"
PAHO_VERSION = getattr(paho.mqtt, "__version__", "unknown")


def log(message: str) -> None:
    print(message, file=sys.stderr, flush=True)


def percentile(sorted_values: list[float], p: int) -> float:
    n = len(sorted_values)
    if n == 0:
        return 0.0
    idx = n * p // 100
    if idx >= n:
        idx = n - 1
    return sorted_values[idx]


def _broker_version(log_text: str) -> str:
    import re

    match = re.search(r"mosquitto version ([0-9][0-9A-Za-z.\-]*)", log_text)
    return match.group(1) if match else "unknown"


def run_paho_case(
    host: str,
    port: int,
    qos: int,
    count: int,
    payload_bytes: int,
    window: int,
) -> dict:
    if count <= 0 or payload_bytes < 4 or window <= 0:
        raise RuntimeError("invalid case parameters")

    fill = bytes([0x5A]) * (payload_bytes - 4)
    sent_at = [0] * count
    latencies = [0.0] * count
    seen = bytearray(count)
    state = {
        "completed": 0,
        "acked": 0,
        "next_seq": 0,
        "error": None,
    }
    cond = threading.Condition()
    connected = threading.Event()
    subacked = threading.Event()
    connect_rc: list[int] = [-1]

    client = mqtt_client.Client(
        client_id=f"paho-compare-qos{qos}-{payload_bytes}",
        protocol=mqtt_client.MQTTv311,
        clean_session=True,
        callback_api_version=mqtt_client.CallbackAPIVersion.VERSION2,
    )
    client.max_inflight_messages_set(window)
    client.max_queued_messages_set(0)

    def apply_nodelay() -> None:
        sock = client.socket()
        if sock is not None:
            try:
                sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            except OSError:
                pass

    def on_connect(_client, _userdata, _flags, reason_code, _properties=None) -> None:
        rc = getattr(reason_code, "value", reason_code)
        try:
            rc_int = int(rc)
        except (TypeError, ValueError):
            rc_int = -1
        connect_rc[0] = rc_int
        if rc_int == 0:
            _client.subscribe(TOPIC, qos=qos)
        connected.set()

    def on_subscribe(_client, _userdata, _mid, _granted_qos, _properties=None) -> None:
        apply_nodelay()
        subacked.set()

    def on_message(_client, _userdata, msg) -> None:
        now_ns = time.perf_counter_ns()
        data = msg.payload
        if len(data) < 4:
            return
        n = struct.unpack_from(">I", data, 0)[0]
        with cond:
            if n < count and not seen[n]:
                seen[n] = 1
                sent = sent_at[n]
                if sent != 0:
                    latencies[n] = (now_ns - sent) / 1_000_000.0
                else:
                    latencies[n] = 0.0
                state["completed"] += 1
                cond.notify_all()

    def on_publish(_client, _userdata, _mid, _reason_code=None, _properties=None) -> None:
        # QoS0 没有 MQTT ack；不把 on_publish 回调算进 acked，避免与 QoS1/2 的
        # 已确认条数混报。QoS1/2 的 on_publish 在 PUBACK/PUBCOMP 后触发。
        if qos == 0:
            return
        with cond:
            state["acked"] += 1
            cond.notify_all()

    client.on_connect = on_connect
    client.on_subscribe = on_subscribe
    client.on_message = on_message
    client.on_publish = on_publish

    client.connect(host, port, keepalive=60)
    apply_nodelay()
    client.loop_start()
    try:
        if not connected.wait(15.0):
            raise RuntimeError("timeout waiting for CONNACK")
        if connect_rc[0] != 0:
            raise RuntimeError(f"CONNACK rejected rc={connect_rc[0]}")
        if not subacked.wait(15.0):
            raise RuntimeError("timeout waiting for SUBACK")
        apply_nodelay()

        start_ns = time.perf_counter_ns()
        deadline = time.time() + 180.0
        for idx in range(count):
            with cond:
                while idx - state["completed"] >= window:
                    if state["error"] is not None:
                        raise RuntimeError(str(state["error"]))
                    remaining = deadline - time.time()
                    if remaining <= 0:
                        raise RuntimeError(
                            f"timeout filling window at seq={idx} "
                            f"completed={state['completed']}"
                        )
                    cond.wait(timeout=min(remaining, 1.0))
            payload = struct.pack(">I", idx) + fill
            ts = time.perf_counter_ns()
            sent_at[idx] = ts
            info = client.publish(TOPIC, payload, qos=qos)
            if info.rc != mqtt_client.MQTT_ERR_SUCCESS:
                raise RuntimeError(f"publish failed at seq={idx} rc={info.rc}")
            with cond:
                state["next_seq"] = idx + 1

        with cond:
            # QoS0 完成判据：发送循环已走完（每个 publish 都返回成功）+ 等待/排空
            # 全部回声 PUBLISH；不等待任何 ack（QoS0 没有 MQTT ack）。
            # QoS1/2 完成判据：全部回声 + 全部 PUBACK/PUBCOMP 收完。
            while state["completed"] < count or (
                qos > 0 and state["acked"] < count
            ):
                if state["error"] is not None:
                    raise RuntimeError(str(state["error"]))
                remaining = deadline - time.time()
                if remaining <= 0:
                    raise RuntimeError(
                        f"timeout waiting for completion: completed="
                        f"{state['completed']} acked={state['acked']}/{count} qos={qos}"
                    )
                cond.wait(timeout=min(remaining, 1.0))
            end_ns = time.perf_counter_ns()
            completed = state["completed"]
            acked = state["acked"] if qos > 0 else None
    finally:
        try:
            client.disconnect()
        except Exception:
            pass
        try:
            client.loop_stop()
        except Exception:
            pass

    elapsed_s = (end_ns - start_ns) / 1_000_000_000.0
    if elapsed_s <= 0:
        elapsed_s = 1e-9
    throughput = count / elapsed_s
    latencies.sort()
    if qos == 0:
        completion = (
            "publish loop returned for all messages + drain all echoed PUBLISH; "
            "QoS0 has no MQTT ack (acked=null)"
        )
    elif qos == 1:
        completion = "all echoed PUBLISH received + all QoS1 PUBACKs received"
    else:
        completion = "all echoed PUBLISH received + all QoS2 PUBCOMPs received"
    return {
        "qos": qos,
        "payload_bytes": payload_bytes,
        "count": count,
        "completed": completed,
        "acked": acked,
        "window": window,
        "throughput_msg_per_s": round(throughput, 2),
        "latency_ms": {
            "p50": round(percentile(latencies, 50), 3),
            "p95": round(percentile(latencies, 95), 3),
            "p99": round(percentile(latencies, 99), 3),
        },
        "completion": completion,
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", default="")
    parser.add_argument("--count", type=int, default=SMALL_COUNT)
    parser.add_argument("--payload-bytes", type=int, default=SMALL_PAYLOAD)
    parser.add_argument("--window", type=int, default=SMALL_WINDOW)
    parser.add_argument(
        "--qos",
        choices=("0", "1", "2", "all"),
        default="1",
        help="QoS to compare: 0, 1, 2 or all (default 1 preserves the QoS1 single run)",
    )
    opts = parser.parse_args()

    mosquitto = find_mosquitto()
    if not mosquitto:
        log("FAIL mosquitto-not-found :: set MOON_MQTT_MOSQUITTO or install mosquitto 2.x")
        return 1
    log(f"broker: {mosquitto}")
    log(sandbox_summary(mosquitto))

    tmp = tempfile.mkdtemp(prefix="moon-mqtt-paho-compare-")
    os.chmod(tmp, 0o755)
    fixed_port = os.environ.get("MOON_MQTT_PORT", "").strip()
    port = int(fixed_port) if fixed_port else free_port()
    conf_text = (
        f"listener {port} 127.0.0.1\n"
        "allow_anonymous true\n"
        "persistence false\n"
    )
    conf, conf_sudo = place_config(
        conf_text,
        f"moon-mqtt-paho-compare-{os.getpid()}.conf",
        pathlib.Path(tmp),
        mosquitto,
    )
    log(f"broker config: {conf}")
    log_path = os.path.join(tmp, "broker.log")
    log_file = open(log_path, "w", encoding="utf-8")
    broker = subprocess.Popen(
        [mosquitto, "-c", str(conf), "-v"],
        cwd=ROOT,
        stdout=log_file,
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
        if not ready:
            log(f"FAIL broker-started :: port={port} exit={broker.returncode}")
            for line in text.splitlines()[-10:]:
                log("broker: " + line)
            return 1

        broker_version = _broker_version(text)
        log(f"broker version: {broker_version}")
        qos_list = [0, 1, 2] if opts.qos == "all" else [int(opts.qos)]
        cases = []
        for qos in qos_list:
            log(
                f"case qos{qos}-small: qos={qos} count={opts.count} "
                f"payload={opts.payload_bytes} window={opts.window} "
                f"(paho-mqtt {PAHO_VERSION})"
            )
            case = run_paho_case(
                "127.0.0.1",
                port,
                qos=qos,
                count=opts.count,
                payload_bytes=opts.payload_bytes,
                window=opts.window,
            )
            full_case = {"name": f"qos{qos}-small", **case}
            cases.append(full_case)
            acked_text = "na" if full_case["acked"] is None else str(full_case["acked"])
            print(
                f"MQTT_PAHO_COMPARE qos={qos} count={opts.count} "
                f"completed={full_case['completed']} acked={acked_text} "
                f"throughput_msg_per_s={full_case['throughput_msg_per_s']:.2f} "
                f"p50_ms={full_case['latency_ms']['p50']:.3f} "
                f"p95_ms={full_case['latency_ms']['p95']:.3f}",
                flush=True,
            )
        doc = {
            "schema": SCHEMA,
            "broker": "mosquitto",
            "broker_version": broker_version,
            "transport": "tcp-loopback",
            "protocol_level": 4,
            "client": "paho-mqtt",
            "client_version": PAHO_VERSION,
            "cases": cases,
        }
        text_json = json.dumps(doc, indent=2, ensure_ascii=False)
        print(text_json)
        if opts.output:
            out_path = pathlib.Path(opts.output)
            out_path.parent.mkdir(parents=True, exist_ok=True)
            out_path.write_text(text_json + "\n", encoding="utf-8")
        return 0
    finally:
        broker.terminate()
        try:
            broker.wait(timeout=5)
        except Exception:
            broker.kill()
        log_file.close()
        if conf_sudo:
            drop_config(conf, conf_sudo)
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except KeyboardInterrupt:
        raise SystemExit(130)
