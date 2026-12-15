#!/usr/bin/env python3
"""M5.1/M5.2 真实对端验收：本机 Mosquitto 2.x，3.1.1 与 5.0 各一次会话往返。

    python scripts/check_mqtt5_interop.py

做四件事：
1. 找一个 mosquitto（`MOON_MQTT_MOSQUITTO` 环境变量 > PATH > 常见安装路径），
   在随机回环端口起一个只监听 127.0.0.1 的实例（`allow_anonymous true`）；
2. 跑 `moon run examples/live_mqtt5 --target native -- 127.0.0.1 <port> 4`，
   要求 CONNECT→CONNACK→SUBSCRIBE/SUBACK→PUBLISH(QoS1)/PUBACK→回声→DISCONNECT
   全部走完、退出码 0，且日志里没有属性段（3.1.1）；
3. 跑同一个例子以协议级别 5，要求同样走完、退出码 0，并且：
   - 每一条 `PROPERTIES <what> skipped=N bytes=<hex> frame=<hex>` 都用**独立的
     Python 解析器**重解一遍 `<frame>`，核对 skipped 等于帧里实际声明的属性长度
     与属性字节数（这就是「被跳过的字节数与 broker 实际下发的一致性」）；
   - broker 日志里能认到该客户端的协议级别是 5（`p5`），3.1.1 那次是 2（`p2`）；
4. 打印 `MQTT5_INTEROP executed=... passed=... failed=...`；任一失败退出码 1。

不是 mock：broker 是真实的 Mosquitto 进程，客户端是本仓 examples/live_mqtt5。
"""

from __future__ import annotations

import os
import pathlib
import shutil
import socket
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8", errors="replace")
    except (AttributeError, OSError):
        pass


def find_mosquitto() -> str | None:
    env = os.environ.get("MOON_MQTT_MOSQUITTO")
    if env and os.path.exists(env):
        return env
    found = shutil.which("mosquitto")
    if found:
        return found
    for candidate in (
        r"C:\Program Files\mosquitto\mosquitto.exe",
        r"C:\Program Files (x86)\mosquitto\mosquitto.exe",
        r"C:\mosquitto\mosquitto.exe",
        "/usr/sbin/mosquitto",
        "/usr/local/sbin/mosquitto",
    ):
        if os.path.exists(candidate):
            return candidate
    return None


def free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


# 与 scripts/check_mosquitto_interop.py / scripts/check_websocket_interop.py 同一套
# 判定：Ubuntu 的 mosquitto 包带 AppArmor 策略，enforce 模式下只放行策略里列出的
# 配置与数据目录。临时目录里的配置会让 broker 直接 `Unable to open config file
# /tmp/...` 退出 3——CI run #170（2027c3b）与 run #171（572a5a7）在 runner 上都是
# 这一条；只把临时目录 chmod 755 / 配置 chmod 644 不够（#171 仍红），必须识别策略
# 并把配置落到 /etc/mosquitto。策略文件名随发行版变（22.04 没有、24.04 是
# usr.sbin.mosquitto、26.04 叫 mosquitto），所以不押注文件名：先扫 /etc/apparmor.d，
# 扫不到就直接拿 broker 试读一份 /tmp 配置，用实测结果决定走哪条路径。
APPARMOR_DIR = pathlib.Path("/etc/apparmor.d")
APPARMOR_FORCE_ENV = "MOON_MQTT_APPMARMOR"  # force / off，便于手工复现
BROKER_CONF_DIR = pathlib.Path("/etc/mosquitto")
SANDBOX_CACHE: dict[str, bool] = {}


def annotate(message: str) -> None:
    """失败首行落成 check-run 注解（Actions 日志要认证才能下载，注解匿名可读）。"""
    if os.environ.get("GITHUB_ACTIONS") != "true":
        return
    head = " ".join(message.strip().splitlines()[:1]) or message.strip()
    print(f"::error::{head[:900]}", flush=True)


def sudo_available() -> bool:
    if shutil.which("sudo") is None:
        return False
    return subprocess.run(["sudo", "-n", "true"], capture_output=True).returncode == 0


def apparmor_profiles() -> list[str]:
    if not APPARMOR_DIR.is_dir():
        return []
    return sorted(
        entry.name for entry in APPARMOR_DIR.glob("*mosquitto*") if entry.is_file()
    )


def config_rejected(broker: str, conf: pathlib.Path, wait: float = 1.0) -> bool:
    """让 broker 试读一份配置：起不来且报 Unable to open config file 即被拦。"""
    probe = subprocess.Popen(
        [broker, "-c", str(conf)],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    try:
        output, _ = probe.communicate(timeout=wait)
    except subprocess.TimeoutExpired:
        probe.terminate()
        try:
            probe.communicate(timeout=5)
        except subprocess.TimeoutExpired:
            probe.kill()
            probe.communicate()
        return False  # 能跑住说明这份配置读得进来
    return probe.returncode == 3 and "Unable to open config file" in (output or "")


def probe_temp_config(broker: str) -> bool:
    """扫不到策略文件时实测一次：临时目录里的配置能不能被 broker 读到。"""
    probe_dir = pathlib.Path(tempfile.mkdtemp(prefix="moon-mqtt5-probe-"))
    try:
        conf = probe_dir / "probe.conf"
        conf.write_text(
            f"listener {free_port()} 127.0.0.1\n"
            "allow_anonymous true\n"
            "persistence false\n",
            encoding="utf-8",
        )
        return config_rejected(broker, conf)
    finally:
        shutil.rmtree(probe_dir, ignore_errors=True)


def broker_sandboxed(broker: str) -> bool:
    """broker 是否只能读策略目录里的配置；同一进程内按 broker 路径缓存。"""
    if broker in SANDBOX_CACHE:
        return SANDBOX_CACHE[broker]
    force = os.environ.get(APPARMOR_FORCE_ENV, "").strip().lower()
    if force == "off":
        result = False
    elif force == "force":
        result = True
    elif not sudo_available():
        result = False
    elif apparmor_profiles():
        result = True
    else:
        result = probe_temp_config(broker)
    SANDBOX_CACHE[broker] = result
    return result


def sandbox_summary(broker: str) -> str:
    """一行说明本轮走了哪条路径，CI 日志里直接能对账。"""
    restricted = broker_sandboxed(broker)
    return (
        f"broker config path: {'policy dirs' if restricted else 'temp dir'} "
        f"(sudo={'yes' if sudo_available() else 'no'}, "
        f"apparmor profiles={', '.join(apparmor_profiles()) or 'none'})"
    )


def ensure_broker_dir(path: pathlib.Path, mode: str) -> None:
    """策略只放行固定目录，包没建好时补建一次（幂等）。"""
    if path.is_dir():
        return
    subprocess.run(
        ["sudo", "-n", "install", "-d", "-m", mode, str(path)],
        check=True,
        capture_output=True,
    )


def place_config(
    text: str, name: str, directory: pathlib.Path, broker: str
) -> tuple[pathlib.Path, bool]:
    """落一份 broker 配置，返回 (路径, 是否需要 sudo 清理)。

    被策略限制时写到 /etc/mosquitto（root 拥有、644 可读），broker 本身仍是
    普通用户，读配置不需要提权。临时目录分支也显式 chmod 644，并在调用方把
    目录 chmod 755：即使没有 AppArmor，掉权到 mosquitto 用户的 broker 也读得到。
    """
    if not broker_sandboxed(broker):
        path = directory / name
        path.write_text(text, encoding="utf-8")
        os.chmod(path, 0o644)
        return path, False
    ensure_broker_dir(BROKER_CONF_DIR, "755")
    path = BROKER_CONF_DIR / name
    subprocess.run(
        ["sudo", "-n", "tee", str(path)],
        input=text,
        text=True,
        check=True,
        capture_output=True,
    )
    subprocess.run(
        ["sudo", "-n", "chmod", "644", str(path)],
        check=True,
        capture_output=True,
    )
    return path, True


def drop_config(path: pathlib.Path, needs_sudo: bool) -> None:
    if needs_sudo:
        subprocess.run(
            ["sudo", "-n", "rm", "-f", str(path)], check=False, capture_output=True
        )


def decode_varint(data: bytes, pos: int) -> tuple[int, int]:
    value = 0
    multiplier = 1
    count = 0
    while True:
        if pos >= len(data):
            raise ValueError("varint truncated")
        if count >= 4:
            raise ValueError("varint exceeds 4 bytes")
        byte = data[pos]
        value += (byte & 0x7F) * multiplier
        pos += 1
        if not (byte & 0x80):
            return value, pos
        multiplier *= 128
        count += 1


def parse_v5_frame(frame: bytes, kind: str) -> tuple[int, bytes]:
    """独立解析 5.0 帧，返回 (声明的属性长度, 属性原始字节)。

    只覆盖本 harness 会看到的四种帧：CONNACK(2) / PUBLISH(3) / PUBACK(4) / SUBACK(9)。
    解析规则按 MQTT 5.0 规范，不依赖客户端的任何输出。
    """
    if len(frame) < 2:
        raise ValueError("frame too short")
    header = frame[0]
    ptype = header >> 4
    rlen, pos = decode_varint(frame, 1)
    if pos + rlen != len(frame):
        raise ValueError(f"remaining length {rlen} does not match frame size {len(frame)}")
    end = pos + rlen
    if ptype == 2:  # CONNACK: ack flags + reason + properties
        pos += 2
    elif ptype == 3:  # PUBLISH: topic + [pid] + properties + payload
        topic_len = int.from_bytes(frame[pos:pos + 2], "big")
        pos += 2 + topic_len
        qos = (header >> 1) & 0x03
        if qos:
            pos += 2
        # 属性段之后是载荷，长度只能从属性长度字段本身推出
        props_len, after = decode_varint(frame, pos)
        props = frame[after:after + props_len]
        if after + props_len > end:
            raise ValueError("publish properties exceed frame")
        return props_len, props
    elif ptype == 4:  # PUBACK: pid + optional reason + optional properties
        pos += 2
        if pos == end:
            return 0, b""
        pos += 1  # reason code
        if pos == end:
            return 0, b""
    elif ptype == 9:  # SUBACK: pid + properties + payload(codes)
        pos += 2
    else:
        raise ValueError(f"unsupported packet type {ptype}")
    props_len, after = decode_varint(frame, pos)
    if after + props_len > end:
        raise ValueError(f"{kind}: properties length {props_len} exceeds frame")
    return props_len, frame[after:after + props_len]


class Checker:
    def __init__(self) -> None:
        self.executed = 0
        self.passed = 0
        self.failed = 0
        self.messages: list[str] = []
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

    def fail(self, name: str, detail: str) -> None:
        self.check(name, False, detail)


def run_example(port: int, level: int) -> subprocess.CompletedProcess:
    return subprocess.run(
        [
            "moon", "run", "examples/live_mqtt5", "--target", "native", "--",
            "127.0.0.1", str(port), str(level),
        ],
        cwd=ROOT,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=180,
    )


def verify_properties_lines(out: str, checker: Checker, label: str) -> int:
    """对每条 PROPERTIES 行做独立的帧解析，返回核对的行数。"""
    count = 0
    for line in out.splitlines():
        if not line.startswith("PROPERTIES "):
            continue
        parts = line.split()
        what = parts[1]
        fields = {}
        for token in parts[2:]:
            if "=" in token:
                key, value = token.split("=", 1)
                fields[key] = value
        if "skipped" not in fields or "bytes" not in fields or "frame" not in fields:
            checker.fail(f"{label}-properties-format-{what}", line)
            continue
        skipped = int(fields["skipped"])
        raw_hex = fields["bytes"]
        frame = bytes.fromhex(fields["frame"])
        try:
            declared, props = parse_v5_frame(frame, what)
        except Exception as e:  # noqa: BLE001
            checker.fail(f"{label}-properties-parse-{what}", f"{e} / {line}")
            continue
        ok = (
            declared == skipped
            and len(props) == skipped
            and props.hex() == raw_hex
        )
        checker.check(
            f"{label}-properties-match-{what}",
            ok,
            f"skipped={skipped} independent_frame_length={declared} bytes={len(props)} frame={len(frame)}B",
        )
        count += 1
    return count


def main() -> int:
    mosquitto = find_mosquitto()
    if not mosquitto:
        print("FAIL mosquitto-not-found :: set MOON_MQTT_MOSQUITTO or install mosquitto 2.x",
              flush=True)
        print("MQTT5_INTEROP executed=1 passed=0 failed=1", flush=True)
        return 1
    print(f"broker: {mosquitto}", flush=True)
    print(sandbox_summary(mosquitto), flush=True)

    tmp = tempfile.mkdtemp(prefix="moon-mqtt5-")
    # 两层原因都要处理：
    # 1) run #170（2027c3b）：runner 上以 root 启动的 mosquitto 会掉权到 `mosquitto`
    #    用户，mkdtemp 建的 0700 目录与 0600 配置读不到 → 显式 chmod 755 / 644，
    #    不依赖 root、也不写 `user root`；
    # 2) run #171（572a5a7）：chmod 之后仍报 `Unable to open config file`，因为
    #    Ubuntu 的 AppArmor 策略不放行 /tmp 里的配置 → 由 place_config 识别并在
    #    需要时把配置落到 /etc/mosquitto（与其它两个 Mosquitto harness 同一套做法）。
    os.chmod(tmp, 0o755)
    # CI 用 MOON_MQTT5_PORT 固定端口（例如 18830）；本地不给就用空闲端口。
    fixed_port = os.environ.get("MOON_MQTT5_PORT", "").strip()
    port = int(fixed_port) if fixed_port else free_port()
    conf_text = (
        f"listener {port} 127.0.0.1\n"
        "allow_anonymous true\n"
        "persistence false\n"
    )
    conf, conf_sudo = place_config(
        conf_text,
        f"moon-mqtt5-{os.getpid()}.conf",
        pathlib.Path(tmp),
        mosquitto,
    )
    print(f"broker config: {conf}", flush=True)
    log_path = os.path.join(tmp, "broker.log")
    log = open(log_path, "w", encoding="utf-8")

    checker = Checker()
    broker = subprocess.Popen(
        [mosquitto, "-c", str(conf), "-v"],
        cwd=ROOT, stdout=log, stderr=subprocess.STDOUT,
    )
    try:
        deadline = time.time() + 15
        ready = False
        text = ""
        while time.time() < deadline:
            broker.poll()
            text = open(log_path, encoding="utf-8", errors="replace").read()
            if (f"Opening ipv4 listen socket on port {port}" in text
                    or ("mosquitto version" in text and "running" in text)):
                ready = True
                break
            if broker.returncode is not None:
                break
            time.sleep(0.1)
        if not ready:
            checker.check(
                "broker-started",
                False,
                f"port={port} exit={broker.returncode} "
                f"first={text[:200].replace(chr(10), ' | ')}",
            )
            # 不只打一句 FAIL：把 mosquitto 最后 10 行原样写进日志，下一次红点
            # 能直接从 harness 输出读出根因，不用再等 artifact。
            print("---- mosquitto output (last 10 lines) ----", flush=True)
            for line in text.splitlines()[-10:]:
                print("broker:", line, flush=True)
            err_line = next(
                (line for line in text.splitlines() if "Error" in line),
                next((line for line in text.splitlines() if line.strip()), ""),
            )
            annotate(
                "mqtt5 interop broker-started failed: "
                + (err_line.strip() or "no broker output")
            )
            return finish(checker)
        checker.check("broker-started", True, f"port={port}")

        # 先 3.1.1
        r4 = run_example(port, 4)
        print("---- level 4 stdout ----", flush=True)
        print(r4.stdout, flush=True)
        checker.check("level4-exit-0", r4.returncode == 0, f"exit={r4.returncode}")
        checker.check("level4-connack", "CONNACK level=4 negotiated=4" in r4.stdout)
        checker.check("level4-suback", "SUBACK packet_id=1 accepted=true" in r4.stdout)
        checker.check("level4-puback", "PUBACK packet_id=2" in r4.stdout)
        checker.check("level4-echo", "ECHO topic=moon/mqtt5/echo" in r4.stdout)
        checker.check("level4-disconnect", "DISCONNECT level=4" in r4.stdout)
        checker.check("level4-done", "DONE level=4" in r4.stdout)
        checker.check(
            "level4-no-properties",
            "skipped=0 (3.1.1: no properties field)" in r4.stdout
            and "PROPERTIES" in r4.stdout,
        )

        # 再 5.0
        r5 = run_example(port, 5)
        print("---- level 5 stdout ----", flush=True)
        print(r5.stdout, flush=True)
        checker.check("level5-exit-0", r5.returncode == 0, f"exit={r5.returncode}")
        checker.check("level5-connack", "CONNACK level=5 negotiated=5" in r5.stdout)
        checker.check("level5-suback", "SUBACK packet_id=1 accepted=true" in r5.stdout)
        checker.check("level5-puback", "PUBACK packet_id=2" in r5.stdout)
        checker.check("level5-echo", "ECHO topic=moon/mqtt5/echo" in r5.stdout)
        checker.check("level5-disconnect", "DISCONNECT level=5" in r5.stdout)
        checker.check("level5-done", "DONE level=5" in r5.stdout)

        lines = verify_properties_lines(r5.stdout, checker, "level5")
        checker.check("level5-properties-lines", lines >= 4, f"verified {lines} PROPERTIES lines")

        # broker 侧日志：两级别都认出来。
        # 注意 Mosquitto 2.0.x 与 2.1.x 对 3.1.1 的日志记号不同：run #172 的
        # artifact 里 Ubuntu runner（mosquitto 2.0.x）对级别 4 客户端打的是
        # `(p2, c1, k60)`（内部枚举值），本机 Mosquitto 2.1.4 打的是 `(p4, ...)`
        # （协议级别）；5.0 两边都是 p5。这里按客户端 id 找对应行，3.1.1 接受
        # p2 或 p4 两种写法，5.0 必须是 p5。
        text = open(log_path, encoding="utf-8", errors="replace").read()
        line4 = next(
            (ln for ln in text.splitlines() if "as moon-mqtt5-4-" in ln), ""
        )
        line5 = next(
            (ln for ln in text.splitlines() if "as moon-mqtt5-5-" in ln), ""
        )
        checker.check(
            "broker-log-level4",
            "(p2," in line4 or "(p4," in line4,
            "mosquitto log marks the level-4 client as p2 (2.0.x enum) or p4 "
            "(2.1.x level); line=" + (line4.strip()[:160] or "<missing>"),
        )
        checker.check(
            "broker-log-level5",
            "(p5," in line5,
            "mosquitto log marks the level-5 client as p5; line="
            + (line5.strip()[:160] or "<missing>"),
        )
        for line in text.splitlines():
            if "as moon-mqtt5-" in line or "CONNACK" in line:
                print("broker:", line, flush=True)
    finally:
        broker.terminate()
        try:
            broker.wait(timeout=10)
        except subprocess.TimeoutExpired:
            broker.kill()
        log.close()
        drop_config(conf, conf_sudo)

    return finish(checker)


def finish(checker: Checker) -> int:
    print(
        f"MQTT5_INTEROP executed={checker.executed} passed={checker.passed} failed={checker.failed}",
        flush=True,
    )
    if checker.failed > 0 and checker.first_failure:
        annotate("MQTT5_INTEROP failed: " + checker.first_failure)
    return 0 if checker.failed == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
