#!/usr/bin/env python3
"""MQTT 3.1.1 QoS 0/1/2 真实 broker 吞吐与端到端时延基线。

    python scripts/bench_mqtt_qos_throughput.py [--output baseline.json]
    python scripts/bench_mqtt_qos_throughput.py --build-mode both --output baseline-v2.json
    python scripts/bench_mqtt_qos_throughput.py --ci

流程：
1. 起真实 Mosquitto（`MOON_MQTT_MOSQUITTO` > PATH > 常见安装路径），随机回环端口，
   只监听 127.0.0.1 / allow_anonymous / persistence false；**不使用 stub broker**；
2. 对每个用例调用 `examples/bench_mqtt_qos`（native，`@core.ClientCore` +
   `@transport.TcpClient`，默认 3.1.1，与高层客户端同一路径）：
   - 小载荷：QoS 0 / QoS 1 / QoS 2，各 10000 条，载荷 64 字节（前 4 字节大端序号），
     在途窗口 16；
   - 大载荷：QoS 1，256 KiB（100 条）与 1 MiB（50 条），在途窗口 8；
   - 每条发布到 `moon/bench/qos`，同时订阅同一主题收回声；吞吐 = 条数 / 从首条
     发布到全部回声到达并完成握手的时间，时延 = 调用发布到收到回声的毫秒分位；
     max_unacked = QoS 1/2 时库内 `SessionStore` 的最大未确认出站 PUBLISH 数，
     QoS 0 没有协议确认，记为 0；
3. 对大载荷与 2 MiB 超限探针，先跑 `probe` 模式（MQTT 5.0 CONNECT 读 CONNACK
   0x21/0x27，用 `FlowControlState` 判是否超过对端 Maximum Packet Size），把结果
   写进每个用例的 `peer_size_rejected` 与顶层 `oversize_probe`；
4. 输出确定性 schema v2 的 JSON（固定字段与顺序、无时间戳/随机 id/主机路径；顶层
   `build_modes`、每条 case 带 `build_mode`）；`--build-mode both` 为 debug/release
   各起一个全新 broker 进程并合并两组用例；`--ci` 只跑 2000 条 QoS 1 并用固定摘要行
   断言完成数与吞吐 > 0。

数字只是本机同版本纵向基线，不代表上限，也不与其他客户端做横向比较。
"""

from __future__ import annotations

import argparse
import json
import os
import pathlib
import re
import shutil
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

SMALL_PAYLOAD = 64
SMALL_COUNT = 10000
# Mosquitto 默认 max_inflight_messages=20；3.1.1 没有 Receive Maximum 协商，
# 单连接同时自发自收 QoS 2 时在途超过 20 会被 broker 用 PUBREC 0x97 拒收，
# 所以统一把端到端在途窗口压到 16（大载荷 8），这是测量配置不是库上限。
SMALL_WINDOW = 16
LARGE_WINDOW = 8
LARGE_CASES = [
    ("large-256kib-qos1", 262144, 100),
    ("large-1mib-qos1", 1048576, 50),
]
OVERSIZE_PROBE_BYTES = 2097152
SCHEMA = "moon-mqtt-real-broker-throughput-v2"


def log(message: str) -> None:
    print(message, file=sys.stderr, flush=True)


def run_bench_client(
    args: list[str], timeout: int = 300, release: bool = False
) -> dict:
    cmd = [
        "moon",
        "run",
        *(["--release"] if release else []),
        "examples/bench_mqtt_qos",
        "--target",
        "native",
        "--",
        *args,
    ]
    run = subprocess.run(
        cmd,
        cwd=ROOT,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=timeout,
    )
    if run.returncode != 0:
        raise RuntimeError(
            f"bench client failed (exit={run.returncode}) args={args}\n"
            f"stdout:\n{run.stdout}\nstderr:\n{run.stderr}"
        )
    lines = [line.strip() for line in run.stdout.splitlines() if line.strip()]
    if not lines:
        raise RuntimeError(f"bench client produced no output: args={args}")
    try:
        return json.loads(lines[-1])
    except json.JSONDecodeError as exc:
        raise RuntimeError(
            f"bench client output is not JSON ({exc}): {lines[-1]}"
        ) from exc


def probe_peer_size(
    host: str, port: int, payload_bytes: int, release: bool = False
) -> dict:
    return run_bench_client(
        ["probe", host, str(port), str(payload_bytes)], release=release
    )


def run_case(
    host: str,
    port: int,
    name: str,
    qos: int,
    count: int,
    payload_bytes: int,
    window: int,
    probe: dict,
    build_mode: str = "debug",
) -> dict:
    log(
        f"case {name}: build_mode={build_mode} qos={qos} count={count} "
        f"payload={payload_bytes} window={window}"
    )
    if probe.get("peer_size_rejected"):
        log(f"case {name}: skipped, peer maximum packet size rejects the frame")
        return {
            "name": name,
            "build_mode": build_mode,
            "qos": qos,
            "payload_bytes": payload_bytes,
            "count": count,
            "completed": 0,
            "window": window,
            "throughput_msg_per_s": 0.0,
            "latency_ms": {"p50": 0.0, "p95": 0.0, "p99": 0.0},
            "max_unacked": 0,
            "peer_size_rejected": True,
        }
    args = [
        "bench",
        host,
        str(port),
        str(qos),
        str(count),
        str(payload_bytes),
        str(window),
    ]
    result = run_bench_client(
        args, timeout=600, release=(build_mode == "release")
    )
    if result.get("completed") != count:
        raise RuntimeError(
            f"case {name}: completed={result.get('completed')} != count={count}: {result}"
        )
    return {
        "name": name,
        "build_mode": build_mode,
        "qos": int(result["qos"]),
        "payload_bytes": int(result["payload_bytes"]),
        "count": int(result["count"]),
        "completed": int(result["completed"]),
        "window": int(result["window"]),
        "throughput_msg_per_s": float(result["throughput_msg_per_s"]),
        "latency_ms": {
            "p50": float(result["latency_ms"]["p50"]),
            "p95": float(result["latency_ms"]["p95"]),
            "p99": float(result["latency_ms"]["p99"]),
        },
        "max_unacked": int(result["max_unacked"]),
        "peer_size_rejected": bool(result["peer_size_rejected"]),
    }


def parse_broker_version(log_text: str) -> str:
    match = re.search(r"mosquitto version ([0-9][0-9A-Za-z.\-]*)", log_text)
    return match.group(1) if match else "unknown"


def run_both_modes(opts: argparse.Namespace) -> int:
    """debug/release 各用一个全新的 broker 进程跑一轮，再合并 schema v2 JSON。

    避免同一 broker 进程跨 build_mode 运行带来的顺序/状态影响；两个子进程
    各自起停真实 Mosquitto、各自输出单 build_mode JSON。
    """
    tmp = tempfile.mkdtemp(prefix="moon-mqtt-bench-qos-both-")
    docs: dict[str, dict] = {}
    try:
        for mode in ("debug", "release"):
            out_path = os.path.join(tmp, f"{mode}.json")
            log(f"mode {mode}: starting fresh broker run")
            child = subprocess.run(
                [
                    sys.executable,
                    os.path.abspath(__file__),
                    "--build-mode",
                    mode,
                    "--output",
                    out_path,
                ],
                cwd=ROOT,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=1800,
            )
            for line in child.stderr.splitlines():
                log(line)
            if child.returncode != 0:
                log(child.stdout[-4000:])
                log(child.stderr[-4000:])
                raise RuntimeError(
                    f"build_mode={mode} failed (exit={child.returncode})"
                )
            docs[mode] = json.loads(
                pathlib.Path(out_path).read_text(encoding="utf-8")
            )
        debug_doc = docs["debug"]
        release_doc = docs["release"]
        doc = {
            "schema": SCHEMA,
            "broker": debug_doc["broker"],
            "broker_version": debug_doc["broker_version"],
            "transport": debug_doc["transport"],
            "protocol_level": debug_doc["protocol_level"],
            "build_modes": ["debug", "release"],
            "cases": debug_doc["cases"] + release_doc["cases"],
            "oversize_probe": debug_doc["oversize_probe"],
        }
        rendered = json.dumps(doc, indent=2, ensure_ascii=False) + "\n"
        if opts.output:
            out_path = pathlib.Path(opts.output)
            out_path.parent.mkdir(parents=True, exist_ok=True)
            out_path.write_text(rendered, encoding="utf-8", newline="\n")
            print(
                "MQTT_QOS_BENCH mode=baseline "
                f"broker_version={doc['broker_version']} cases={len(doc['cases'])} "
                f"output={out_path}"
            )
        else:
            print(rendered, end="")
        return 0
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", default="")
    parser.add_argument("--ci", action="store_true")
    parser.add_argument("--ci-count", type=int, default=2000)
    parser.add_argument(
        "--build-mode",
        choices=("debug", "release", "both"),
        default="debug",
        help="native 构建模式：debug | release | both（both 时两组用例并列输出）",
    )
    opts = parser.parse_args()

    mosquitto = find_mosquitto()
    if not mosquitto:
        log("FAIL mosquitto-not-found :: set MOON_MQTT_MOSQUITTO or install mosquitto 2.x")
        return 1
    if opts.build_mode == "both" and not opts.ci:
        return run_both_modes(opts)
    log(f"broker: {mosquitto}")
    log(sandbox_summary(mosquitto))

    tmp = tempfile.mkdtemp(prefix="moon-mqtt-bench-qos-")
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
        f"moon-mqtt-bench-qos-{os.getpid()}.conf",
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

        broker_version = parse_broker_version(text)
        log(f"broker version: {broker_version}")

        if opts.ci:
            probe = probe_peer_size("127.0.0.1", port, SMALL_PAYLOAD)
            ci_count = opts.ci_count
            case = run_case(
                "127.0.0.1",
                port,
                f"ci-qos1-{ci_count}",
                1,
                ci_count,
                SMALL_PAYLOAD,
                SMALL_WINDOW,
                probe,
                build_mode="debug",
            )
            doc = {
                "schema": SCHEMA,
                "broker": "mosquitto",
                "broker_version": broker_version,
                "transport": "tcp-loopback",
                "protocol_level": 4,
                "build_modes": ["debug"],
                "cases": [case],
            }
            print(json.dumps(doc, indent=2, ensure_ascii=False))
            throughput = case["throughput_msg_per_s"]
            positive = case["completed"] == ci_count and throughput > 0.0
            print(
                f"MQTT_QOS_BENCH ci=1 qos=1 count={ci_count} "
                f"completed={case['completed']} "
                f"throughput_positive={'true' if positive else 'false'} "
                f"throughput_msg_per_s={throughput:.2f}",
                flush=True,
            )
            return 0 if positive else 1

        # Full baseline run.
        modes = ["debug", "release"] if opts.build_mode == "both" else [opts.build_mode]
        if "release" in modes:
            log("build: moon build --release --target native")
            build = subprocess.run(
                ["moon", "build", "--release", "--target", "native"],
                cwd=ROOT,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=600,
            )
            if build.returncode != 0:
                log(build.stdout[-4000:])
                log(build.stderr[-4000:])
                raise RuntimeError(
                    f"moon build --release failed (exit={build.returncode})"
                )
        probe_release = modes[0] == "release"
        payload_probes: dict[int, dict] = {}
        for payload_bytes in [SMALL_PAYLOAD, *[c[1] for c in LARGE_CASES]]:
            payload_probes[payload_bytes] = probe_peer_size(
                "127.0.0.1", port, payload_bytes, release=probe_release
            )
            log(
                f"probe payload={payload_bytes}: "
                f"peer_maximum_packet_size={payload_probes[payload_bytes].get('peer_maximum_packet_size')} "
                f"frame_bytes={payload_probes[payload_bytes].get('frame_bytes')} "
                f"rejected={payload_probes[payload_bytes].get('peer_size_rejected')}"
            )
        cases: list[dict] = []
        for build_mode in modes:
            for qos in (0, 1, 2):
                cases.append(
                    run_case(
                        "127.0.0.1",
                        port,
                        f"qos{qos}-small",
                        qos,
                        SMALL_COUNT,
                        SMALL_PAYLOAD,
                        SMALL_WINDOW,
                        payload_probes[SMALL_PAYLOAD],
                        build_mode=build_mode,
                    )
                )
            for name, payload_bytes, count in LARGE_CASES:
                cases.append(
                    run_case(
                        "127.0.0.1",
                        port,
                        name,
                        1,
                        count,
                        payload_bytes,
                        LARGE_WINDOW,
                        payload_probes[payload_bytes],
                        build_mode=build_mode,
                    )
                )
        oversize_probe = probe_peer_size(
            "127.0.0.1", port, OVERSIZE_PROBE_BYTES
        )
        log(
            "oversize probe payload="
            f"{OVERSIZE_PROBE_BYTES}: rejected={oversize_probe.get('peer_size_rejected')}"
        )
        doc = {
            "schema": SCHEMA,
            "broker": "mosquitto",
            "broker_version": broker_version,
            "transport": "tcp-loopback",
            "protocol_level": 4,
            "build_modes": modes,
            "cases": cases,
            "oversize_probe": {
                "payload_bytes": int(oversize_probe["payload_bytes"]),
                "frame_bytes": int(oversize_probe["frame_bytes"]),
                "peer_receive_maximum": oversize_probe["peer_receive_maximum"],
                "peer_maximum_packet_size": oversize_probe["peer_maximum_packet_size"],
                "peer_size_rejected": bool(oversize_probe["peer_size_rejected"]),
            },
        }
        rendered = json.dumps(doc, indent=2, ensure_ascii=False) + "\n"
        if opts.output:
            out_path = pathlib.Path(opts.output)
            out_path.parent.mkdir(parents=True, exist_ok=True)
            out_path.write_text(rendered, encoding="utf-8", newline="\n")
            print(
                "MQTT_QOS_BENCH mode=baseline "
                f"broker_version={broker_version} cases={len(cases)} "
                f"output={out_path}"
            )
        else:
            print(rendered, end="")
        return 0
    except Exception:
        log_file.flush()
        tail = open(log_path, encoding="utf-8", errors="replace").read()
        log("---- broker log (last 40 lines) ----")
        for line in tail.splitlines()[-40:]:
            log("broker: " + line)
        raise
    finally:
        broker.terminate()
        try:
            broker.wait(timeout=10)
        except subprocess.TimeoutExpired:
            broker.kill()
        log_file.close()
        drop_config(conf, conf_sudo)
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
