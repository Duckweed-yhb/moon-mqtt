#!/usr/bin/env python3
"""MQTT 5.0 Topic Alias（0x22/0x23，M5.3 第八段）真实 Mosquitto 验收。

    python scripts/check_mqtt5_topic_alias.py

流程：
1. 起真实 Mosquitto（`MOON_MQTT_MOSQUITTO` > PATH > 常见安装路径），随机回环端口，
   只监听 127.0.0.1 / allow_anonymous / persistence false；**不使用 stub broker**；
2. 跑 `moon run examples/live_mqtt5_topic_alias --target native -- 127.0.0.1 <port>`：
   - 订阅方 5.0 CONNECT 带 Topic Alias Maximum（0x22=5），发布方带 0x22=3；
     解码 CONNACK 首位 0x22 得到 broker 允许客户端发送的别名上限；
   - 发布方按客户端→服务端映射表发送 4 条 PUBLISH：
     * 主题 A 首帧带全名 + alias 1 建立映射；
     * 主题 A 第二帧零长度主题名 + alias 1；
     * 主题 B 首帧带全名 + alias 2；
     * 主题 A 第四帧零长度主题名 + alias 1；
   - 订阅方用服务端→客户端映射表解码，验证 4 帧主题名还原正确；并记录 broker
     是否在服务端→客户端方向下发 0x23（`SERVER_TO_CLIENT_ALIAS observed=...`）；
3. 同时核对客户端输出与真实 broker 日志；打印
   `MQTT5_TOPIC_ALIAS executed=... passed=... failed=...`；任一失败退出码 1。

规范依据：MQTT 5.0 §3.1.2.11.5（CONNECT 0x22）、§3.2.2.3.8（CONNACK 0x22）、
§3.3.2.3.4（PUBLISH 0x23）与 §3.3.2.1（零长度主题名必须有 Topic Alias）。
本 harness 只断言真实 Mosquitto 2.1.4 的实测行为：客户端→服务端别名映射使
broker 转发给订阅端时主题名还原正确；若 broker 不下发服务端→客户端别名，
则只声明单向（客户端→服务端）真实验证，不宣称双向真实覆盖。
"""

from __future__ import annotations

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


def annotate(message: str) -> None:
    if os.environ.get("GITHUB_ACTIONS") != "true":
        return
    head = " ".join(message.strip().splitlines()[:1]) or message.strip()
    print(f"::error::{head[:900]}", flush=True)


class Checker:
    def __init__(self) -> None:
        self.executed = 0
        self.passed = 0
        self.failed = 0
        self.first_failure = ""

    def check(self, name: str, condition: bool, detail: str = "") -> bool:
        self.executed += 1
        if condition:
            self.passed += 1
            print(f"PASS {name}" + (f" :: {detail}" if detail else ""), flush=True)
        else:
            self.failed += 1
            if not self.first_failure:
                self.first_failure = f"{name} :: {detail}" if detail else name
            print(f"FAIL {name}" + (f" :: {detail}" if detail else ""), flush=True)
        return condition


def finish(checker: Checker) -> int:
    print(
        f"MQTT5_TOPIC_ALIAS executed={checker.executed} "
        f"passed={checker.passed} failed={checker.failed}",
        flush=True,
    )
    if checker.failed > 0 and checker.first_failure:
        annotate("MQTT5_TOPIC_ALIAS failed: " + checker.first_failure)
    return 0 if checker.failed == 0 else 1


def main() -> int:
    checker = Checker()
    mosquitto = find_mosquitto()
    if not mosquitto:
        print(
            "FAIL mosquitto-not-found :: set MOON_MQTT_MOSQUITTO or install mosquitto 2.x",
            flush=True,
        )
        print("MQTT5_TOPIC_ALIAS executed=1 passed=0 failed=1", flush=True)
        return 1
    print(f"broker: {mosquitto}", flush=True)
    print(sandbox_summary(mosquitto), flush=True)

    tmp = tempfile.mkdtemp(prefix="moon-mqtt5-topicalias-")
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
        f"moon-mqtt5-topicalias-{os.getpid()}.conf",
        pathlib.Path(tmp),
        mosquitto,
    )
    print(f"broker config: {conf}", flush=True)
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
            f"port={port} exit={broker.returncode}",
        ):
            print("---- mosquitto output (last 10 lines) ----", flush=True)
            for line in text.splitlines()[-10:]:
                print("broker:", line, flush=True)
            return finish(checker)
        version_match = re.search(r"mosquitto version ([0-9][0-9A-Za-z.\-]*)", text)
        broker_version = version_match.group(1) if version_match else "unknown"
        print(f"broker version: {broker_version}", flush=True)
        checker.check(
            "broker-is-real-mosquitto",
            bool(version_match) and broker_version.startswith("2."),
            f"version={broker_version} (no stub broker is used)",
        )

        run = subprocess.run(
            [
                "moon",
                "run",
                "examples/live_mqtt5_topic_alias",
                "--target",
                "native",
                "--",
                "127.0.0.1",
                str(port),
            ],
            cwd=ROOT,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=180,
        )
        out = run.stdout
        print("---- client stdout ----", flush=True)
        print(out, flush=True)
        if run.stderr.strip():
            print("---- client stderr ----", flush=True)
            print(run.stderr[:2000], flush=True)

        checker.check("client-exit-0", run.returncode == 0, f"exit={run.returncode}")
        checker.check(
            "subscriber-connect-alias-max",
            "CONNECT role=subscriber client_id=moon-mqtt5-topicalias-sub-" in out
            and "level=5 topic_alias_maximum=5" in out,
        )
        checker.check(
            "publisher-connect-alias-max",
            "CONNECT role=publisher client_id=moon-mqtt5-topicalias-pub-" in out
            and "level=5 topic_alias_maximum=3" in out,
        )
        pub_max = re.search(
            r"CONNACK role=publisher props_bytes=\d+ props_hex=[0-9a-f]+ "
            r"broker_topic_alias_maximum=(\d+)",
            out,
        )
        checker.check(
            "publisher-connack-broker-alias-max",
            bool(pub_max) and int(pub_max.group(1)) > 0,
            pub_max.group(0) if pub_max else "missing",
        )
        checker.check(
            "subscriber-suback",
            "SUBSCRIBE filter=moon/mqtt5/topicalias/# packet_id=1 accepted=true" in out,
        )
        checker.check(
            "sent-establish-alias-1",
            "PUBLISH_SENT seq=1 topic=moon/mqtt5/topicalias/request "
            "payload=alias-1 alias=1 topic_omitted=false" in out,
        )
        checker.check(
            "sent-reuse-alias-1",
            "PUBLISH_SENT seq=2 topic=moon/mqtt5/topicalias/request "
            "payload=alias-2 alias=1 topic_omitted=true" in out,
        )
        checker.check(
            "sent-establish-alias-2",
            "PUBLISH_SENT seq=3 topic=moon/mqtt5/topicalias/other "
            "payload=alias-3 alias=2 topic_omitted=false" in out,
        )
        checker.check(
            "sent-reuse-alias-1-again",
            "PUBLISH_SENT seq=4 topic=moon/mqtt5/topicalias/request "
            "payload=alias-4 alias=1 topic_omitted=true" in out,
        )
        checker.check(
            "recv-1-topic-restored",
            "RECV seq=1 topic=moon/mqtt5/topicalias/request "
            "payload=alias-1 wire_alias=" in out,
        )
        checker.check(
            "recv-2-topic-restored",
            "RECV seq=2 topic=moon/mqtt5/topicalias/request "
            "payload=alias-2 wire_alias=" in out,
        )
        checker.check(
            "recv-3-topic-restored",
            "RECV seq=3 topic=moon/mqtt5/topicalias/other "
            "payload=alias-3 wire_alias=" in out,
        )
        checker.check(
            "recv-4-topic-restored",
            "RECV seq=4 topic=moon/mqtt5/topicalias/request "
            "payload=alias-4 wire_alias=" in out,
        )
        checker.check(
            "client-to-server-alias-check",
            "CLIENT_TO_SERVER_ALIAS_CHECK frames=4 established_aliases=2 "
            "restored_topics_exact=true" in out,
        )
        # 服务端→客户端方向是否真的下发别名：按实测行内 wire_alias 汇总，脚本只核对
        # 输出与观察一致，不把 broker 不下发的方向说成已验证。
        recv_lines = [
            line for line in out.splitlines() if line.startswith("RECV seq=")
        ]
        wire_alias_seen = any(" wire_alias=absent" not in line for line in recv_lines)
        observed_match = re.search(
            r"SERVER_TO_CLIENT_ALIAS observed=(true|false)", out
        )
        observed_value = observed_match.group(1) if observed_match else ""
        checker.check(
            "server-to-client-alias-observation-consistent",
            len(recv_lines) == 4
            and observed_value == ("true" if wire_alias_seen else "false"),
            f"wire_alias_seen={wire_alias_seen} line={observed_value or 'missing'}",
        )
        checker.check("done-line", "DONE topic_alias" in out)

        time.sleep(0.2)
        broker_text = open(log_path, encoding="utf-8", errors="replace").read()
        print("---- broker log (last 25 lines) ----", flush=True)
        for line in broker_text.splitlines()[-25:]:
            print("broker:", line, flush=True)
        checker.check(
            "broker-saw-request-topic",
            "moon/mqtt5/topicalias/request" in broker_text,
        )
        checker.check(
            "broker-saw-other-topic",
            "moon/mqtt5/topicalias/other" in broker_text,
        )
    finally:
        broker.terminate()
        try:
            broker.wait(timeout=10)
        except subprocess.TimeoutExpired:
            broker.kill()
        log.close()
        drop_config(conf, conf_sudo)
        shutil.rmtree(tmp, ignore_errors=True)

    return finish(checker)


if __name__ == "__main__":
    sys.exit(main())
