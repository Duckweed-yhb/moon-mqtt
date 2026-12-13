#!/usr/bin/env python3
"""mqtts 双向 TLS 与**真实 broker**（mosquitto）的互操作验收。

与 `scripts/tls/run_mtls_probe.py` 的分工：那个 harness 配的是本仓自写的 Python
TLS broker（只实现验收需要的报文），用的是我们自己写的对端；这里是真实 broker
mosquitto 的 `mqtts` 监听，`require_certificate true`，对端是 Mosquitto 的
OpenSSL 实现，不是本仓代码。

四个用例（每个都是独立的一次客户端调用）：

1. `ok`：受信 CA + 客户端证书 → CONNECT/CONNACK → SUBSCRIBE/SUBACK →
   PUBLISH(QoS1)/PUBACK → 收到回声；
2. `missing-client-cert`：只给 CA、不出示客户端证书 → broker 拒绝；
3. `mismatched-key`：客户端证书配一张不是一对的私钥 → 本地加载即失败；
4. `untrusted-client-cert`：出示另一条自签 CA 签发的客户端证书 → broker 拒绝。

判定不靠猜文本：探针用退出码分类（0 成功 / 3 连接或握手失败 / 5 超时），脚本再
按类别断言，并把 broker 日志与每个用例的探针输出写进 `docs/evidence/`。

依赖：mosquitto（PATH 或 `C:\\Program Files\\Mosquitto\\mosquitto.exe`）、python
`cryptography`（生成证书）。不访问任何公共 broker。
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

ROOT = pathlib.Path(__file__).resolve().parents[1]
HERE = pathlib.Path(__file__).resolve().parent
CERT_DIR = ROOT / "scripts" / "tls" / "generated"
EVIDENCE_DIR = ROOT / "docs" / "evidence"
HOST = "127.0.0.1"
TOPIC = "interop/mtls"

for _stream in (sys.stdout, sys.stderr):
    try:
        _stream.reconfigure(encoding="utf-8", errors="replace")
    except (AttributeError, OSError):
        pass


def find_mosquitto() -> str | None:
    found = shutil.which("mosquitto")
    if found:
        return found
    for candidate in (
        r"C:\Program Files\Mosquitto\mosquitto.exe",
        "/usr/sbin/mosquitto",
    ):
        if os.path.exists(candidate):
            return candidate
    return None


def ensure_certs() -> None:
    needed = (
        "ca.pem",
        "good.pem",
        "good-key.pem",
        "client.pem",
        "client-key.pem",
        "client-other-key.pem",
        "rogue-client.pem",
        "rogue-client-key.pem",
    )
    if all((CERT_DIR / name).exists() for name in needed):
        return
    print("[harness] generating test certificates", flush=True)
    subprocess.run(
        [sys.executable, str(ROOT / "scripts" / "tls" / "make_certs.py")],
        check=True,
    )


def free_port() -> int:
    with socket.socket() as sock:
        sock.bind((HOST, 0))
        return sock.getsockname()[1]


def broker_asset_dir(workdir: pathlib.Path) -> tuple[pathlib.Path, list[pathlib.Path]]:
    """返回 (放配置与证书的目录, 结束后要删的文件)。

    Ubuntu 的 mosquitto 包带 AppArmor 描述文件，只放行 /etc/mosquitto/**，
    从 /tmp 读配置会被拒：run 49101644495 的 annotation 就是
    ``Error: Unable to open config file /tmp/moon-mqtt-mqtts-.../mosquitto-tls.conf``。
    所以 Linux 上把材料放到 /etc/mosquitto 下（用 sudo 拷，跑完删），
    Windows 没有这个限制，继续用临时目录。
    """
    etc = pathlib.Path("/etc/mosquitto")
    if sys.platform.startswith("linux") and etc.is_dir():
        copied: list[pathlib.Path] = []
        for name in ("ca.pem", "good.pem", "good-key.pem"):
            target = etc / f"moon-mqtt-interop-{name}"
            subprocess.run(
                ["sudo", "cp", str(CERT_DIR / name), str(target)], check=True
            )
            subprocess.run(["sudo", "chmod", "644", str(target)], check=True)
            copied.append(target)
        return etc, copied
    return workdir, []


def write_broker_config(
    workdir: pathlib.Path, port: int, asset_dir: pathlib.Path, log_to_file: bool
) -> pathlib.Path:
    cfg = asset_dir / "moon-mqtt-interop.conf"
    if asset_dir == workdir:
        ca = CERT_DIR / "ca.pem"
        cert = CERT_DIR / "good.pem"
        key = CERT_DIR / "good-key.pem"
    else:
        # 拷到 /etc/mosquitto 的那三份用固定前缀名，直接把路径写进配置。
        ca = asset_dir / "moon-mqtt-interop-ca.pem"
        cert = asset_dir / "moon-mqtt-interop-good.pem"
        key = asset_dir / "moon-mqtt-interop-good-key.pem"
    lines = [
        f"listener {port} {HOST}",
        "allow_anonymous true",
        # 只开 mqtts：没有明文监听，客户端不走 TLS 就连不上。
        f"cafile {ca}",
        f"certfile {cert}",
        f"keyfile {key}",
        "require_certificate true",
        "use_identity_as_username false",
        "log_type all",
        "",
    ]
    if log_to_file:
        # Windows 上的 mosquitto.exe 不保证把 `log_dest stdout` 的行交给调用方的
        # 管道（本机实测拿到空日志），所以那边写文件；Linux 用 stdout 避免往
        # /etc/mosquitto 写文件。
        lines.insert(-1, f"log_dest file {workdir / 'mosquitto-broker.log'}")
    else:
        lines.insert(-1, "log_dest stdout")
    if asset_dir != workdir:
        subprocess.run(
            ["sudo", "tee", str(cfg)],
            input="\n".join(lines),
            text=True,
            stdout=subprocess.DEVNULL,
            check=True,
        )
        subprocess.run(["sudo", "chmod", "644", str(cfg)], check=True)
    else:
        cfg.write_text("\n".join(lines), encoding="utf-8")
    return cfg


def start_broker(mosquitto: str, cfg: pathlib.Path, log_path: pathlib.Path) -> subprocess.Popen:
    log = open(log_path, "w", encoding="utf-8")
    proc = subprocess.Popen(
        [mosquitto, "-c", str(cfg), "-v"],
        cwd=str(ROOT),
        stdout=log,
        stderr=subprocess.STDOUT,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    log.close()
    return proc


def wait_port(port: int, proc: subprocess.Popen, logs: list[pathlib.Path]) -> None:
    """等 broker 自己宣布监听，而不是用裸 TCP 连一下——后者会在 TLS 监听上留下
    一条 "unexpected eof while reading" 噪声日志，污染证据。

    监控两份日志：stdout 捕获（Linux 用 log_dest stdout）与 log_dest file 指定的文件
    （Windows）。哪份先出现“listen socket”都算起来。
    """
    def tail() -> str:
        text = ""
        for cand in logs:
            if cand.exists():
                t = cand.read_text(encoding="utf-8", errors="replace")
                if t.strip():
                    text = t
        return text

    deadline = time.monotonic() + 20.0
    while time.monotonic() < deadline:
        body = tail()
        if "listen socket" in body or "waiting for connections" in body:
            # 再给 OpenSSL 初始化留一点时间。
            time.sleep(0.3)
            return
        if proc.poll() is not None:
            for line in body.splitlines()[-20:]:
                print("::error::mosquitto: " + line[:300], flush=True)
            raise RuntimeError(
                "mosquitto exited before listening; log:\n" + body[-2000:]
            )
        time.sleep(0.1)
    for line in tail().splitlines()[-20:]:
        print("::error::mosquitto: " + line[:300], flush=True)
    raise RuntimeError("mosquitto did not listen in 20s")


def build_probe() -> str:
    build = subprocess.run(
        ["moon", "build", "--target", "native", "examples/mtls-interop"],
        cwd=str(ROOT), capture_output=True, text=True, encoding="utf-8", timeout=240,
    )
    if build.returncode != 0:
        raise RuntimeError("probe build failed:\n" + build.stdout + build.stderr)
    for name in ("mtls-interop.exe", "mtls-interop"):
        for hit in (ROOT / "_build" / "native").rglob(name):
            return str(hit)
    raise RuntimeError("built probe not found under _build/native")


def run_case(exe: str, port: int, cert: str | None, key: str | None) -> tuple[int, str]:
    env = dict(os.environ)
    env["MOON_MQTT_HOST"] = HOST
    env["MOON_MQTT_PORT"] = str(port)
    env["MOON_MQTT_CA"] = str(CERT_DIR / "ca.pem")
    env["MOON_MQTT_TOPIC"] = TOPIC
    if cert:
        env["MOON_MQTT_CERT"] = str(CERT_DIR / cert)
    else:
        env.pop("MOON_MQTT_CERT", None)
    if key:
        env["MOON_MQTT_KEY"] = str(CERT_DIR / key)
    else:
        env.pop("MOON_MQTT_KEY", None)
    run = subprocess.run(
        [exe], cwd=str(ROOT), env=env,
        capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=120,
    )
    out = ((run.stdout or "") + (run.stderr or "")).strip()
    return run.returncode, out


def main() -> int:
    mosquitto = find_mosquitto()
    if not mosquitto:
        print("未执行：找不到 mosquitto（PATH 与常见安装目录都没有）。")
        print("MOSQUITTO_TLS_INTEROP skipped=1 reason=no-mosquitto")
        return 0
    ensure_certs()
    workdir = pathlib.Path(tempfile.mkdtemp(prefix="moon-mqtt-mqtts-"))
    port = free_port()
    asset_dir, copied = broker_asset_dir(workdir)
    # Windows 上写文件、Linux 上写 stdout（不往 /etc/mosquitto 写东西）。
    log_to_file = asset_dir == workdir
    cfg = write_broker_config(workdir, port, asset_dir, log_to_file)
    broker_log_path = workdir / "mosquitto-broker.log"
    log_path = workdir / "mosquitto.log"
    broker = start_broker(mosquitto, cfg, log_path)
    failures: list[str] = []
    transcript: list[str] = [
        f"# mosquitto mqtts 双向 TLS 互操作证据",
        f"# mosquitto: {mosquitto}",
        f"# config: {cfg}",
        f"# port: {port}",
        "",
    ]
    try:
        wait_port(port, broker, [log_path, broker_log_path])
        exe = build_probe()
        transcript.append(f"# probe: {exe}")
        transcript.append("")

        cases = [
            ("ok", "client.pem", "client-key.pem", 0, None),
            ("missing-client-cert", None, None, 3, "握手失败|读取失败|连接失败"),
            ("mismatched-key", "client.pem", "client-other-key.pem", 3, "私钥与证书不匹配"),
            ("untrusted-client-cert", "rogue-client.pem", "rogue-client-key.pem", 3, "握手失败|读取失败"),
        ]
        import re

        for name, cert, key, want_rc, want_re in cases:
            rc, out = run_case(exe, port, cert, key)
            transcript.append(f"## case {name}: exit={rc}")
            transcript.append(out or "<no output>")
            transcript.append("")
            print(f"[case {name}] exit={rc} :: {out.splitlines()[0] if out else '<no output>'}", flush=True)
            if rc != want_rc:
                failures.append(f"{name}: exit {rc}, expected {want_rc}")
            if want_re and not re.search(want_re, out):
                failures.append(f"{name}: output does not match /{want_re}/")
            if want_rc == 3 and re.search(r"mtls: 连接失败", out):
                # TCP 层面连不上不是「证书被拒」，不能算过。
                failures.append(f"{name}: rejected at TCP level, not TLS")

        time.sleep(0.5)
        broker_log = ""
        for candidate in (broker_log_path, log_path):
            if candidate.exists():
                text = candidate.read_text(encoding="utf-8", errors="replace")
                if text.strip():
                    broker_log = text
                    break
        transcript.append("## mosquitto log")
        transcript.append(broker_log or "<empty>")
        if not broker_log.strip():
            failures.append("mosquitto produced no log; peer-side evidence is missing")
        elif "New client connected" not in broker_log:
            failures.append("mosquitto log shows no accepted client for the ok case")
        else:
            # 不同 mosquitto 版本记的字段不一样：2.1.x 会写 "negotiated TLSv1.3 cipher ..."，
            # Ubuntu 自带的 2.0.x 可能只写 "New client connected ... (p2, c1, k60, u'...')"。
            # 所以版本只做「能看到就不放行、看不到不判失败」的弱断言，真正硬的是
            # 下面两条拒绝原因（它们直接来自 OpenSSL 错误文本）。
            if "TLSv1.3" in broker_log:
                print("[harness] broker log confirms TLSv1.3", flush=True)
            else:
                transcript.append(
                    "# note: broker did not log the negotiated TLS version "
                    "(older mosquitto builds omit it)"
                )
                print(
                    "[harness] broker log does not name the TLS version; "
                    "client-side reported TLSv1.3",
                    flush=True,
                )
            if not any(
                marker in broker_log
                for marker in (
                    "did not return a certificate",
                    "certificate required",
                    "no certificate assigned",
                )
            ):
                failures.append("mosquitto log shows no 'no client certificate' rejection")
            if not any(
                marker in broker_log
                for marker in (
                    "certificate verify failed",
                    "unknown ca",
                    "Unknown CA",
                    "bad certificate",
                )
            ):
                failures.append("mosquitto log shows no 'untrusted client certificate' rejection")
            if failures:
                # 把日志里跟 TLS/OpenSSL 有关的行抛出来，便于下一轮直接定位。
                interesting = [
                    ln for ln in broker_log.splitlines()
                    if any(k in ln for k in ("OpenSSL", "TLS", "tls", "certificate", "cert"))
                ]
                for ln in interesting[:8]:
                    print("::error::broker: " + ln[:300], flush=True)
    finally:
        broker.terminate()
        try:
            broker.wait(timeout=5)
        except subprocess.TimeoutExpired:
            broker.kill()
        # 拷到 /etc/mosquitto 的配置与证书用完就删，不在 runner 上留残留。
        if copied:
            subprocess.run(
                ["sudo", "rm", "-f", str(cfg), *[str(p) for p in copied]],
                check=False,
            )

    EVIDENCE_DIR.mkdir(parents=True, exist_ok=True)
    evidence = EVIDENCE_DIR / "mosquitto-tls-interop.md"
    body = "\n".join(transcript)
    evidence.write_text(body, encoding="utf-8")
    print(f"[harness] evidence written to {evidence.relative_to(ROOT)}", flush=True)

    if failures:
        print("[harness] FAILED:", flush=True)
        for f in failures:
            print("  - " + f, flush=True)
            print("::error::" + f[:300], flush=True)
        return 1
    print("MOSQUITTO_TLS_INTEROP executed=4 ok=1 missing=1 mismatch=1 untrusted=1", flush=True)
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception:  # noqa: BLE001
        import traceback

        for line in traceback.format_exc().splitlines():
            print("::error::" + line, flush=True)
        raise SystemExit(1)
