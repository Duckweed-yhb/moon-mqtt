#!/usr/bin/env python3
"""Run bidirectional MQTT 3.1.1 interoperability checks with Mosquitto."""

from __future__ import annotations

import errno
import json
import os
import pathlib
import shutil
import signal
import socket
import stat
import subprocess
import sys
import tempfile
import threading
import time

import paho.mqtt.client as paho

ROOT = pathlib.Path(__file__).resolve().parents[1]
MQTTJS = ROOT / "scripts" / "interop" / "mqttjs_peer.mjs"

# Broker endpoint is configurable so the same harness can target a Mosquitto
# instance outside the loopback interface (e.g. a CI sidecar). Defaults keep
# the hermetic local setup: loopback host plus a random free port.
BROKER_HOST = os.environ.get("MOON_MQTT_BROKER_HOST", "127.0.0.1")
BROKER_PORT_ENV = os.environ.get("MOON_MQTT_BROKER_PORT")

# 可执行文件兜底目录：apt 把 mosquitto 装到 /usr/sbin，而 sbin 不一定在 PATH 里。
# 可用 MOON_MQTT_BIN_DIR 指定一个前置目录，便于在非标准安装位置复现。
BIN_DIR_ENV = "MOON_MQTT_BIN_DIR"
FALLBACK_BIN_DIRS = (
    "/usr/sbin",
    "/usr/local/sbin",
    "/usr/local/bin",
    "/opt/homebrew/bin",
    "/opt/local/bin",
)

# Expected scenario counts by category. Adding a scenario without bumping
# these numbers makes the final coverage assertion fail instead of passing
# silently.
EXPECTED_TOTAL = 19
EXPECTED_CATEGORIES = {"core": 10, "will": 5, "recovery": 4}


class ScenarioRegistry:
    """Records every executed scenario once and produces a grepable summary."""

    def __init__(self) -> None:
        self.labels: list[str] = []
        self.categories: dict[str, int] = {}
        self.skipped: list[dict[str, str]] = []

    def record(self, category: str, label: str) -> None:
        if label in self.labels:
            raise RuntimeError(f"scenario recorded twice: {label}")
        self.labels.append(label)
        self.categories[category] = self.categories.get(category, 0) + 1

    def skip(self, category: str, label: str, reason: str) -> None:
        """登记一个因环境能力不足而降级的场景；不计入通过数。"""
        if any(entry["label"] == label for entry in self.skipped):
            raise RuntimeError(f"scenario skipped twice: {label}")
        self.skipped.append({"category": category, "label": label, "reason": reason})

    def summary(self) -> str:
        return (
            f"MOSQUITTO_INTEROP executed={len(self.labels)} "
            f"core={self.categories.get('core', 0)} "
            f"will={self.categories.get('will', 0)} "
            f"recovery={self.categories.get('recovery', 0)} "
            f"skipped={len(self.skipped)}"
        )


def annotate(message: str) -> None:
    """在 GitHub Actions 里把首行失败原因落成 check-run 注解。

    日志下载需要仓库权限，注解则匿名可读，所以失败时先把首行压成一条
    ``::error::`` 注解，再照常往 stderr 打完整信息。
    """
    if os.environ.get("GITHUB_ACTIONS") != "true":
        return
    head = " ".join(message.strip().splitlines()[:1]) or message.strip()
    print(f"::error::{head[:900]}")


def require(name: str) -> str:
    """查找外部可执行文件，PATH 未命中时再查常见 sbin 目录。

    GitHub Ubuntu runner 上 apt 装的 mosquitto 落在 /usr/sbin，而该目录并不总在
    步骤 PATH 里；只依赖 shutil.which 会让整条 harness 以"找不到可执行文件"退出，
    报错还看不出是哪一层环境差异。所以保留 which 优先，再按固定目录兜底，
    并在失败时把 PATH 与已查目录一起打出来。
    """
    path = shutil.which(name)
    if path:
        return path
    extra = [p for p in (os.environ.get(BIN_DIR_ENV), *FALLBACK_BIN_DIRS) if p]
    for directory in extra:
        candidate = pathlib.Path(directory) / name
        if candidate.is_file() and os.access(candidate, os.X_OK):
            return str(candidate)
    raise SystemExit(
        f"required executable not found: {name} "
        f"(PATH={os.environ.get('PATH', '')}; also looked in {', '.join(extra)})"
    )


def free_port() -> int:
    with socket.socket() as sock:
        sock.bind((BROKER_HOST, 0))
        return sock.getsockname()[1]


def resolve_port() -> int:
    if not BROKER_PORT_ENV:
        return free_port()
    try:
        port = int(BROKER_PORT_ENV)
    except ValueError as error:
        raise SystemExit(f"MOON_MQTT_BROKER_PORT must be an integer: {error}")
    if not 1 <= port <= 65535:
        raise SystemExit("MOON_MQTT_BROKER_PORT must be in 1..65535")
    return port


def moon(cmd: str, *rest: str, timeout: int = 30) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["moon", "run", "cmd/moon-mqtt", "--target", "native", "--",
         cmd, BROKER_HOST, *rest],
        cwd=ROOT, capture_output=True, text=True, encoding="utf-8", timeout=timeout,
    )


def interop_tmp(prefix: str) -> pathlib.Path:
    """为需要落盘的场景准备一个临时目录。

    默认放系统临时目录，可用 `MOON_MQTT_INTEROP_TMP` 覆盖。路径必须是纯 ASCII：
    Windows 版 Mosquitto 用 fopen 打开 `persistence_location`，路径里只要出现非
    ASCII 字符（比如仓库在 `03-竞赛` 下）就打不开库文件，持久化会静默失效——
    表现为重启后 `session_present=false`，而不是启动报错。这里直接拒绝带非 ASCII
    的基目录，免得再踩一次静默失败。
    """
    base = pathlib.Path(os.environ.get("MOON_MQTT_INTEROP_TMP") or tempfile.gettempdir())
    try:
        base.as_posix().encode("ascii")
    except UnicodeEncodeError:
        raise SystemExit(
            f"interop temp dir must be ASCII-only, got {base}; "
            "set MOON_MQTT_INTEROP_TMP to an ASCII path"
        )
    base.mkdir(parents=True, exist_ok=True)
    return pathlib.Path(tempfile.mkdtemp(prefix=prefix, dir=base))


# Ubuntu 的 mosquitto 包带 AppArmor 策略，enforce 模式下只放行策略里列出的
# 配置与数据目录。临时目录里的配置会让 broker 直接 `Unable to open config
# file /tmp/...` 退出 3——GitHub runner 上两次红都是这个。
# 策略文件名随发行版变（22.04 没有、24.04 是 usr.sbin.mosquitto、26.04 叫
# mosquitto），所以探测不押注文件名：先扫 /etc/apparmor.d，扫不到就直接拿
# broker 试读一份 /tmp 配置，用实测结果决定走哪条路径。
APPARMOR_DIR = pathlib.Path("/etc/apparmor.d")
APPARMOR_FORCE_ENV = "MOON_MQTT_APPMARMOR"  # force / off，便于手工复现
BROKER_CONF_DIR = pathlib.Path("/etc/mosquitto")
BROKER_DATA_DIR = pathlib.Path("/var/lib/mosquitto")
SANDBOX_CACHE: dict[str, bool] = {}


def sudo_available() -> bool:
    if shutil.which("sudo") is None:
        return False
    return subprocess.run(
        ["sudo", "-n", "true"], capture_output=True
    ).returncode == 0


def apparmor_profiles() -> list[str]:
    """列出 /etc/apparmor.d 下与 mosquitto 有关的策略文件名（不看加载状态）。"""
    if not APPARMOR_DIR.is_dir():
        return []
    return sorted(
        entry.name for entry in APPARMOR_DIR.glob("*mosquitto*") if entry.is_file()
    )


def config_rejected(broker: str, conf: pathlib.Path, wait: float = 1.0) -> bool:
    """启动 broker 试着读这份配置：起不来且报 `Unable to open config file` 即被拦。"""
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
    probe_dir = pathlib.Path(tempfile.mkdtemp(prefix="moon-mqtt-probe-"))
    try:
        conf = probe_dir / "probe.conf"
        conf.write_text(
            f"listener {free_port()} {BROKER_HOST}\nallow_anonymous true\n",
            encoding="utf-8",
        )
        return config_rejected(broker, conf)
    finally:
        shutil.rmtree(probe_dir, ignore_errors=True)


def broker_sandboxed(broker: str) -> bool:
    """broker 是否只能读策略目录里的配置；同一进程内按 broker 路径缓存。

    没有 sudo 就搬不进策略目录，只能照旧用临时目录，让失败按原样报出来。
    """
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


def sandbox_path_rules() -> str:
    """把策略里涉及 /var/lib 或 /etc/mosquitto 的规则摘出来。

    runner 上写库被拒时，日志里只有一句 `Permission denied`；把策略原文的
    相关行打出来，才能分清是 LSM 拦的还是目录权限不够。
    """
    rows: list[str] = []
    for profile in apparmor_profiles():
        try:
            text = (APPARMOR_DIR / profile).read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        for line in text.splitlines():
            stripped = line.strip()
            if stripped.startswith("#") or not stripped:
                continue
            if "/var/lib/mosquitto" in stripped or "/etc/mosquitto" in stripped:
                rows.append(f"{profile}: {stripped}")
    return " | ".join(rows) or "none"


def ensure_broker_dir(path: pathlib.Path, mode: str) -> None:
    """策略只放行固定目录，包没建好时补建一次（幂等）。"""
    if path.is_dir():
        return
    subprocess.run(
        ["sudo", "-n", "install", "-d", "-m", mode, str(path)],
        check=True, capture_output=True,
    )


def place_config(
    text: str, name: str, directory: pathlib.Path, broker: str
) -> tuple[pathlib.Path, bool]:
    """落一份 broker 配置，返回 (路径, 是否需要 sudo 清理)。

    被策略限制时写到 /etc/mosquitto（root 拥有、644 可读），broker 本身仍是
    普通用户，读配置不需要提权。
    """
    if not broker_sandboxed(broker):
        path = directory / name
        path.write_text(text, encoding="utf-8")
        return path, False
    ensure_broker_dir(BROKER_CONF_DIR, "755")
    path = BROKER_CONF_DIR / name
    subprocess.run(
        ["sudo", "-n", "tee", str(path)],
        input=text, text=True, check=True, capture_output=True,
    )
    subprocess.run(
        ["sudo", "-n", "chmod", "644", str(path)], check=True, capture_output=True
    )
    return path, True


def drop_config(path: pathlib.Path, needs_sudo: bool) -> None:
    if needs_sudo:
        subprocess.run(
            ["sudo", "-n", "rm", "-f", str(path)], check=False, capture_output=True
        )


def _process_uid() -> int:
    """Current process uid; 0 on platforms without os.getuid (Windows)."""
    getuid = getattr(os, "getuid", None)
    return int(getuid()) if getuid is not None else 0


def _process_gid() -> int:
    getgid = getattr(os, "getgid", None)
    return int(getgid()) if getgid is not None else 0


def current_user() -> str:
    """broker 持久化目录的属主。runner 的 run step 不保证设置 USER，
    回落到真实 uid 的用户名，别把目录留成 root:700 让 broker 写不进去。"""
    for key in ("USER", "LOGNAME"):
        value = os.environ.get(key)
        if value:
            return value
    try:
        import pwd

        return pwd.getpwuid(_process_uid()).pw_name
    except (ImportError, KeyError):
        return str(_process_uid())


TRAVERSAL_RESTORES: list[tuple[str, int]] = []


def ensure_traversal(path: pathlib.Path) -> None:
    """父目录对 other 不可遍历时，普通用户的 broker 连库文件路径都打不开。

    /var/lib/mosquitto 由包按 0750 mosquitto:mosquitto 建出来，root 能进去不代表
    runner 能进去：`sudo install -d` 建出的子目录再对，遍历父目录也还是 EACCES。
    这里只补 other 的 x 位，原 mode 记下来，清理时还原。
    """
    for parent in path.parents:
        if parent == pathlib.Path("/") or not parent.exists():
            break
        if os.access(parent, os.X_OK):
            continue
        mode = parent.stat().st_mode & 0o7777
        subprocess.run(
            ["sudo", "-n", "chmod", f"{mode | 0o001:03o}", str(parent)],
            check=True, capture_output=True,
        )
        TRAVERSAL_RESTORES.append((str(parent), mode))
        print(f"traversal restored: {parent} {mode:03o} -> {mode | 0o001:03o}", flush=True)


def ensure_observable_directory(path: pathlib.Path) -> None:
    """让 runner 能列出本场景数据库，结束时恢复包目录原 mode。"""
    mode = path.stat().st_mode & 0o7777
    wanted = mode | 0o005
    if wanted == mode:
        return
    subprocess.run(
        ["sudo", "-n", "chmod", f"{wanted:03o}", str(path)],
        check=True,
        capture_output=True,
    )
    TRAVERSAL_RESTORES.append((str(path), mode))
    print(f"observable dir: {path} {mode:03o} -> {wanted:03o}", flush=True)


def verify_writable(path: pathlib.Path) -> bool:
    """用 broker 同一个 uid 试写一次，启动 broker 前把可写性定性清楚。

    返回 True 表示探针可写；False 时打印失败句与祖先目录 mode 列表，由上层
    走显式降级标记，不再由这里直接抛错。判据意义：探针可写而 broker 仍写不进，
    只能是 LSM（AppArmor 等）拦的，不是目录属主/权限问题。
    """
    probe = path / f".moon-mqtt-probe-{os.getpid()}"
    try:
        probe.write_bytes(b"probe")
        probe.unlink()
    except OSError as error:
        parents = " / ".join(
            f"{p} {p.stat().st_mode & 0o777:03o}" for p in path.parents if p.exists()
        )
        print(
            f"persist-probe writable=false uid={_process_uid()} dir={path} "
            f"error={errno_text(error)} ancestors: {parents}",
            flush=True,
        )
        return False
    print(
        f"persist-probe writable=true uid={_process_uid()} dir={path}",
        flush=True,
    )
    return True


def verify_writable_as(path: pathlib.Path, user: str) -> bool:
    """用受限 broker 的真实运行账号做 DAC 写探针。"""
    probe = path / f".moon-mqtt-probe-{os.getpid()}"
    touched = subprocess.run(
        ["sudo", "-n", "-u", user, "touch", str(probe)],
        capture_output=True,
        text=True,
    )
    if touched.returncode != 0:
        detail = (touched.stderr or touched.stdout or "touch failed").strip()
        print(
            f"persist-probe writable=false user={user} dir={path} error={detail}",
            flush=True,
        )
        return False
    subprocess.run(
        ["sudo", "-n", "-u", user, "rm", "-f", str(probe)],
        check=False,
        capture_output=True,
    )
    print(f"persist-probe writable=true user={user} dir={path}", flush=True)
    return True


def persistence_dir(
    directory: pathlib.Path, broker: str
) -> tuple[pathlib.Path, bool, bool]:
    """为 `persistence_location` 准备一个 runner 用户可写的临时目录。

    旧实现把目录建在 /var/lib/mosquitto 下，同时踩两个雷：包默认
    0750 mosquitto:mosquitto（other 无 x，runner 用户遍历父目录即 EACCES），
    以及 AppArmor 对该路径的规则。这里改到 `RUNNER_TEMP`（GitHub Actions 保证
    存在、属 runner 用户、不受包策略约束），退路 /tmp；不再依赖对共享系统目录
    做 sudo chmod。

    ensure_traversal / verify_writable 保留为判据工具：探针能写、broker 仍写不
    进，才能归因到 LSM。执行顺序固定为：准备目录 → ensure_traversal →
    verify_writable（与 broker 同 uid）→ 启动 broker。
    """
    del directory
    if broker_sandboxed(broker):
        # Runner profile only allows the exact mosquitto.db(.new) policy path.
        # Keep the broker uid aligned with the package-owned data directory.
        ensure_broker_dir(BROKER_DATA_DIR, "750")
        for name in ("mosquitto.db", "mosquitto.db.new"):
            existing = BROKER_DATA_DIR / name
            # The runner cannot traverse a package-owned 0750 directory yet;
            # test existence through sudo before changing any mode, so a
            # refusal leaves the host completely untouched.
            if subprocess.run(
                ["sudo", "-n", "test", "-e", str(existing)],
                check=False,
                capture_output=True,
            ).returncode == 0:
                raise RuntimeError(
                    "refusing to overwrite existing Mosquitto persistence file: "
                    + str(existing)
                )
        ensure_observable_directory(BROKER_DATA_DIR)
        writable = verify_writable_as(BROKER_DATA_DIR, "mosquitto")
        print(
            f"broker persistence dir: {BROKER_DATA_DIR} "
            "(policy path, broker-user=mosquitto)",
            flush=True,
        )
        return BROKER_DATA_DIR, True, writable

    base = pathlib.Path(os.environ.get("RUNNER_TEMP") or tempfile.gettempdir())
    base.mkdir(parents=True, exist_ok=True)
    path = base / f"moon-mqtt-persist-{os.getpid()}-{int(time.time() * 1000)}"
    path.mkdir(mode=0o700, exist_ok=False)
    ensure_traversal(path)
    writable = verify_writable(path)
    print(f"broker persistence dir: {path} (runner-owned)", flush=True)
    return path, False, writable


def drop_persistence_dir(path: pathlib.Path, needs_sudo: bool) -> None:
    if needs_sudo:
        # The policy path is package-managed: remove only files created by this
        # scenario. Pre-existing files are rejected before the broker starts.
        subprocess.run(
            [
                "sudo", "-n", "rm", "-f",
                str(path / "mosquitto.db"), str(path / "mosquitto.db.new"),
            ],
            check=False,
            capture_output=True,
        )
    else:
        shutil.rmtree(path, ignore_errors=True)
    for target, mode in reversed(TRAVERSAL_RESTORES):
        subprocess.run(
            ["sudo", "-n", "chmod", f"{mode:03o}", target],
            check=False, capture_output=True,
        )
    TRAVERSAL_RESTORES.clear()


def persistence_broker_command(
    broker: str, conf: pathlib.Path, restricted: bool
) -> list[str]:
    """持久化 broker 的启动命令，受限环境与数据目录属主保持同一身份。"""
    command = [broker, "-c", str(conf), "-v"]
    if restricted:
        return ["sudo", "-n", "-u", "mosquitto", *command]
    return command


def dir_listing(path: pathlib.Path) -> list[str]:
    """列出目录内每个文件的字节数，用于判断库文件是否真的落盘。"""
    if not path.is_dir():
        return [f"(missing dir) {path}"]
    rows: list[str] = []
    for entry in sorted(path.rglob("*")):
        if entry.is_file():
            rows.append(f"{entry.relative_to(path)}  {entry.stat().st_size} bytes")
        else:
            rows.append(f"{entry.relative_to(path)}/")
    return rows or ["(empty dir)"]


# broker ``-v`` 日志里库文件打开/加载失败的特征片段（小写匹配）。
DB_LOAD_FAILURE_MARKERS = (
    "unable to open database",
    "unable to read database",
    "unable to open mosquitto.db",
    "error loading persistent",
    "corrupt",
    "permission denied",
)


def errno_text(error: OSError) -> str:
    """把 OSError 压成 ``strerror (EXXX)`` 形式，便于异常信息直接定位。"""
    name = errno.errorcode.get(error.errno, "") if error.errno else ""
    base = error.strerror or "OSError"
    return f"{base} ({name})" if name else base


def inspect_persist_db(path: pathlib.Path) -> dict[str, object]:
    """在 OS 层探测库文件是否可打开读取，返回存在性/可读/定位描述。

    只读前 16 字节，不解析 mosquitto.db 二进制格式；损坏判定交给 broker
    启动日志（见 ``db_load_failure``）。
    """
    if not path.exists():
        return {"exists": False, "readable": False, "detail": f"missing: {path}"}
    try:
        with open(path, "rb") as handle:
            handle.read(16)
        return {"exists": True, "readable": True, "detail": f"readable: {path}"}
    except OSError as error:
        return {
            "exists": True,
            "readable": False,
            "detail": f"{errno_text(error)}: {path}",
        }


def db_load_failure(log_lines: list[str]) -> str | None:
    """扫描 broker 重启日志里的库文件打开/加载失败行，返回首条定位行。"""
    for line in log_lines:
        lowered = line.lower()
        if any(marker in lowered for marker in DB_LOAD_FAILURE_MARKERS):
            return line
    return None


def assert_persist_db_recoverable(
    db_file: pathlib.Path, log_lines: list[str]
) -> dict[str, object]:
    """二次启动后 fail-fast：库存在但打不开/不可读/损坏，带路径+errno 抛出。

    返回 OS 层探测结果，供诊断包留档。正常可读且日志无加载失败时原样返回，
    不改变 ``session_present=true`` 的断言。
    """
    inspection = inspect_persist_db(db_file)
    if inspection["exists"] and not inspection["readable"]:
        raise RuntimeError(
            "persistence database unreadable after restart: "
            f"{inspection['detail']}"
        )
    failure = db_load_failure(log_lines)
    if failure is not None:
        raise RuntimeError(
            "persistence database failed to load after restart: "
            f"{failure}; db={db_file}"
        )
    return inspection


def _proc_uid_gid(pid: int) -> tuple[str, str]:
    """读 ``/proc/<pid>/status`` 的 Uid/Gid；读不到回落到本进程身份。"""
    try:
        text = pathlib.Path(f"/proc/{pid}/status").read_text(
            encoding="utf-8", errors="replace"
        )
        uid = gid = "?"
        for line in text.splitlines():
            if line.startswith("Uid:"):
                parts = line.split()
                uid = parts[1] if len(parts) > 1 else "?"
            elif line.startswith("Gid:"):
                parts = line.split()
                gid = parts[1] if len(parts) > 1 else "?"
        return uid, gid
    except OSError:
        return str(_process_uid()), str(_process_gid())


def _path_access(path: pathlib.Path) -> str:
    """目录 mode 位 + 实测 ``access()`` 结果，压成一段可读片段。"""
    if not path.exists():
        return "missing"
    mode = stat.S_IMODE(path.stat().st_mode)
    ro = os.access(path, os.R_OK)
    wo = os.access(path, os.W_OK)
    xo = os.access(path, os.X_OK)
    flags = "".join(ch for ok, ch in ((ro, "r"), (wo, "w"), (xo, "x")) if ok)
    return f"mode={oct(mode)} access={flags or 'none'}"


def _apparmor_status(pid: int) -> str:
    """读进程当前 AppArmor 上下文；读不到写 ``apparmor=unknown``，并标注内核是否挂载。"""
    kernel = pathlib.Path("/sys/kernel/security/apparmor").exists()
    mounted = "yes" if kernel else "no"
    if not kernel:
        # 内核没挂载 AppArmor 时，``/proc/<pid>/attr/current`` 可能回落到
        # 占位值（如 kernel），不应当成策略文件名输出。
        return f"kernel={mounted} apparmor=unknown"
    try:
        current = pathlib.Path(f"/proc/{pid}/attr/current").read_text().strip()
        if current:
            return f"kernel={mounted} profile={current}"
    except OSError:
        pass
    return f"kernel={mounted} apparmor=unknown"


def persist_env_diag(persist_dir: pathlib.Path, pid: int) -> str:
    """一行结构化诊断：broker 身份、目录与父目录权限实测、AppArmor 上下文。

    格式固定到一行内读完，便于推送后直接在 CI 注解/日志里对账；只采集证据，
    不放宽任何断言。
    """
    uid, gid = _proc_uid_gid(pid)
    return (
        "persist diag: "
        f"uid={uid} gid={gid} "
        f"dir={persist_dir} {_path_access(persist_dir)} "
        f"parent={persist_dir.parent} {_path_access(persist_dir.parent)} "
        f"apparmor={_apparmor_status(pid)}"
    )


def write_persist_diag(
    facts: dict[str, object], old_log: list[str], new_log: list[str]
) -> pathlib.Path:
    """把 persist 场景失败时的现场证据落盘，供 CI 失败 artifact 收集。

    只采集证据，不改变任何断言：``session_present=true`` 的期望保持不变。
    采集项包括 broker 前后 PID / 退出码、库文件存在性与字节数、目录清单、
    配置原文、两段 broker ``-v`` 日志，以及等待窗口内观察到的客户端行。
    目录可用 ``MOON_MQTT_INTEROP_DIAG`` 覆盖基目录；默认走系统临时目录。
    """
    base = pathlib.Path(
        os.environ.get("MOON_MQTT_INTEROP_DIAG") or tempfile.gettempdir()
    )
    base.mkdir(parents=True, exist_ok=True)
    out = pathlib.Path(
        tempfile.mkdtemp(prefix="moon-mqtt-interop-diag-", dir=base)
    )
    facts_lines = [f"{key}: {value}" for key, value in facts.items()]
    (out / "facts.txt").write_text(
        "\n".join(facts_lines) + "\n", encoding="utf-8", errors="replace"
    )
    (out / "config.conf").write_text(
        str(facts.get("config_text", "")), encoding="utf-8", errors="replace"
    )
    listing = facts.get("persist_dir_listing", [])
    (out / "persist_dir_listing.txt").write_text(
        "\n".join(listing) + "\n", encoding="utf-8", errors="replace"
    )
    (out / "old_broker.log").write_text(
        "\n".join(old_log) + "\n", encoding="utf-8", errors="replace"
    )
    (out / "new_broker.log").write_text(
        "\n".join(new_log) + "\n", encoding="utf-8", errors="replace"
    )
    return out


def attach_reader(process: subprocess.Popen[str]) -> list[str]:
    """常驻读取子进程 stdout，返回持续累积的行列表。

    Mosquitto 用 `-v` 会把每个报文都打到 stdout；不消费管道，日志填满缓冲区后
    进程阻塞在 write 上不再应答 PINGREQ，后续客户端就报 keepalive exceeded。
    这里给每个长生命周期子进程挂一个 reader 线程，`finish` 再从同一列表取输出。
    """
    existing = getattr(process, "drained", None)
    if isinstance(existing, list):
        return existing
    lines: list[str] = []

    def read() -> None:
        if process.stdout:
            for line in process.stdout:
                lines.append(line.rstrip())

    thread = threading.Thread(target=read, daemon=True)
    thread.start()
    process.drained = lines  # type: ignore[attr-defined]
    process._reader = thread  # type: ignore[attr-defined]
    return lines


def wait_broker(port: int, server: subprocess.Popen[str]) -> None:
    deadline = time.monotonic() + 5.0
    while time.monotonic() < deadline:
        if server.poll() is not None:
            output = "\n".join(getattr(server, "drained", []))
            raise RuntimeError(
                f"Mosquitto exited with code {server.returncode}:\n{output.strip()}"
            )
        try:
            with socket.create_connection((BROKER_HOST, port), timeout=0.2):
                return
        except OSError:
            time.sleep(0.05)
    raise RuntimeError("Mosquitto did not start")


def wait_line(process: subprocess.Popen[str], expected: str, timeout: float = 10.0) -> str:
    """读到子进程输出的指定标记行；不允许静默超时。

    订阅方先打 CONNECTED 再打 SUBACK，发布方/遗嘱方首行就是 CONNECTED，
    所以这里逐条消费直到出现目标标记，而不是只读第一行。reader 线程常驻收集
    全部输出到 `process.drained`，退出后由 `finish` 合并，避免管道里的行被
    提前抽走、后续 `communicate` 拿不到。
    """
    lines = attach_reader(process)
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if any(expected in line for line in lines):
            break
        if process.poll() is not None:
            break
        time.sleep(0.02)
    if not any(expected in line for line in lines):
        process.kill()
        error = process.stderr.read().strip() if process.stderr else ""
        raise RuntimeError(
            f"timed out waiting for {expected!r}; got {lines}: {error}"
        )
    return expected


def finish(process: subprocess.Popen[str], timeout: float = 15.0) -> tuple[str, str]:
    """回收经 `wait_line` 接管的子进程，返回合并后的 stdout 行与 stderr。

    POSIX 上 `terminate()` 发 SIGTERM，CLI 收到后走优雅退出（发 DISCONNECT 再退出）；
    若到点仍未退出（卡住或平台差异）补一次 SIGKILL，避免把未回收进程当成场景失败。
    Windows 的 `terminate()` 是 TerminateProcess，立即生效、拦不住。
    """
    try:
        process.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait(timeout=5)
    reader = getattr(process, "_reader", None)
    if reader is not None:
        reader.join(timeout=2.0)
    error = process.stderr.read().strip() if process.stderr else ""
    output = "\n".join(getattr(process, "drained", []))
    return output, error


def sigkill(process: subprocess.Popen[str]) -> None:
    """显式投递 SIGKILL，用于「异常掉线」场景。

    这类场景的语义就是进程被无条件杀死、走不到优雅退出：不能让客户端收到
    SIGTERM 后发 DISCONNECT，否则 broker 会话被正常关闭，遗嘱 / 排队消息的
    断言就失去对照。POSIX 下直接送 SIGKILL；Windows 没有 POSIX 信号，
    ``kill()`` 即 TerminateProcess，等价于无条件杀死。
    """
    if os.name == "posix":
        process.send_signal(signal.SIGKILL)
    else:
        process.kill()


def mqttjs(*args: str) -> subprocess.Popen[str]:
    return subprocess.Popen(
        [require("node"), str(MQTTJS), *args], cwd=ROOT,
        stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, encoding="utf-8",
    )


def moon_subscriber(port: int, topic: str, qos: int = 1) -> subprocess.Popen[str]:
    p = subprocess.Popen(
        ["moon", "run", "cmd/moon-mqtt", "--target", "native", "--", "sub",
         BROKER_HOST, str(port), topic, "--once", "--qos", str(qos)],
        cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
        text=True, encoding="utf-8",
    )
    # 等订阅完成再返回给调用方发布消息；moon run 冷启动先编译，固定 sleep 不够。
    wait_line(p, f"SUBACK {topic} QoS {qos}")
    return p


def moon_native_exe() -> str:
    """Build the native CLI once and resolve its executable path.

    The Will kill scenario must terminate the real client process; going
    through `moon run` can leave the built binary orphaned on some platforms,
    which would keep the socket open and suppress the broker's Will.
    """
    build = subprocess.run(
        ["moon", "build", "--target", "native", "cmd/moon-mqtt"],
        cwd=ROOT, capture_output=True, text=True, encoding="utf-8", timeout=90,
    )
    if build.returncode != 0:
        raise RuntimeError("native CLI build failed: " + build.stderr + build.stdout)
    hits: list[pathlib.Path] = []
    for name in ("moon-mqtt.exe", "moon-mqtt"):
        hits.extend((ROOT / "_build" / "native").rglob(name))
    if not hits:
        raise RuntimeError("built CLI executable not found under _build/native")
    return str(hits[0])


def paho_will_subscriber(topics: list[str], qos: int = 1):
    """Paho subscriber recording (topic, qos, payload, retain) for Will checks."""
    received: list[tuple[str, int, str, bool]] = []
    ready = threading.Event()
    client = paho_client("moon-interop-will-sub")

    def on_connect(_c, _u, _flags, reason_code, _props):
        if reason_code != 0:
            raise RuntimeError(f"Paho will-sub connect failed: {reason_code}")
        for topic in topics:
            client.subscribe(topic, qos=qos)

    def on_subscribe(_c, _u, _mid, _codes, _props):
        ready.set()

    def on_message(_c, _u, message):
        received.append(
            (message.topic, message.qos, message.payload.decode("utf-8"), bool(message.retain))
        )

    client.on_connect = on_connect
    client.on_subscribe = on_subscribe
    client.on_message = on_message
    return client, received, ready


def paho_client(client_id: str) -> paho.Client:
    return paho.Client(
        callback_api_version=paho.CallbackAPIVersion.VERSION2,
        client_id=client_id,
        protocol=paho.MQTTv311,
    )


def main() -> int:
    broker, pub, sub = map(require, ("mosquitto", "mosquitto_pub", "mosquitto_sub"))
    port = resolve_port()
    registry = ScenarioRegistry()
    print(sandbox_summary(broker), flush=True)
    # With no config file Mosquitto 2.x enters local-only mode and accepts
    # anonymous loopback clients. Passing only a random port avoids Ubuntu's
    # Mosquitto/AppArmor policy, which blocks daemon access to config files in
    # /tmp even when their Unix mode bits allow reading.
    server = subprocess.Popen(
        [broker, "-p", str(port), "-v"],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    attach_reader(server)
    try:
        wait_broker(port, server)

        # MoonBit publisher -> Mosquitto subscriber (QoS 1 and UTF-8 payload).
        peer = subprocess.Popen([sub, "-h", BROKER_HOST, "-p", str(port), "-q", "1",
                                 "-t", "interop/moon/out", "-C", "1"],
                                stdout=subprocess.PIPE, text=True, encoding="utf-8")
        time.sleep(0.15)
        sent = moon("pub", str(port), "interop/moon/out", "温度=23.5")
        received, _ = peer.communicate(timeout=10)
        assert sent.returncode == 0 and "PUBLISHED interop/moon/out QoS 1" in sent.stdout, sent.stdout
        assert received.strip() == "温度=23.5", received
        registry.record("core", "moon->mosquitto qos1 utf8")
        print("MoonBit -> Mosquitto: QoS1 UTF-8 PASS")

        # Mosquitto publisher -> MoonBit subscriber, including wildcard match.
        listener = subprocess.Popen(
            ["moon", "run", "cmd/moon-mqtt", "--target", "native", "--", "sub",
             BROKER_HOST, str(port), "interop/+/value", "--once"],
            cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, encoding="utf-8",
        )
        # 等订阅方真正发出 SUBSCRIBE 并拿到 SUBACK 再发布；moon run 冷启动要
        # 先编译，固定 sleep 会在订阅未就绪时就把消息发出去，clean 会话下被丢弃。
        wait_line(listener, "SUBACK interop/+/value QoS 1")
        subprocess.run([pub, "-h", BROKER_HOST, "-p", str(port), "-q", "1",
                        "-t", "interop/mosquitto/value", "-m", "42"], check=True)
        output, error = finish(listener, 15)
        assert listener.returncode == 0, (output, error)
        assert "SUBACK interop/+/value QoS 1" in output and "interop/mosquitto/value 42" in output, output
        registry.record("core", "mosquitto->moon wildcard qos1")
        print("Mosquitto -> MoonBit: QoS1 wildcard PASS")

        # Retained delivery is broker behaviour but exercises the client's retained PUBLISH path.
        subprocess.run([pub, "-h", BROKER_HOST, "-p", str(port), "-q", "1", "-r",
                        "-t", "interop/retained", "-m", "retained-value"], check=True)
        retained = moon("sub", str(port), "interop/retained", "--once")
        assert retained.returncode == 0 and "interop/retained retained-value" in retained.stdout, retained.stdout
        registry.record("core", "mosquitto->moon retained qos1")
        print("Mosquitto -> MoonBit: retained QoS1 PASS")

        # MoonBit publisher -> MQTT.js subscriber.
        js_sub = mqttjs("sub", str(port), "interop/mqttjs/in")
        wait_line(js_sub, "READY")
        sent = moon("pub", str(port), "interop/mqttjs/in", "moon-to-mqttjs")
        js_output, js_error = finish(js_sub, 10)
        assert sent.returncode == 0, sent.stdout
        assert "MESSAGE interop/mqttjs/in moon-to-mqttjs" in js_output, (js_output, js_error)
        registry.record("core", "moon->mqttjs qos1")
        print("MoonBit -> MQTT.js: QoS1 PASS")

        # MQTT.js publisher -> MoonBit subscriber.
        listener = moon_subscriber(port, "interop/mqttjs/out")
        js_pub = mqttjs("pub", str(port), "interop/mqttjs/out", "mqttjs-to-moon")
        js_output, js_error = js_pub.communicate(timeout=10)
        output, error = finish(listener, 15)
        assert js_pub.returncode == 0 and "PUBLISHED" in js_output, (js_output, js_error)
        assert listener.returncode == 0 and "interop/mqttjs/out mqttjs-to-moon" in output, (output, error)
        registry.record("core", "mqttjs->moon qos1")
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
        paho_sub.connect(BROKER_HOST, port, 10)
        paho_sub.loop_start()
        assert ready.wait(5), "Paho subscriber did not become ready"
        sent = moon("pub", str(port), "interop/paho/in", "moon-to-paho")
        deadline = time.monotonic() + 5
        while not received and time.monotonic() < deadline:
            time.sleep(0.05)
        paho_sub.disconnect()
        paho_sub.loop_stop()
        assert sent.returncode == 0 and received == [("interop/paho/in", "moon-to-paho")], received
        registry.record("core", "moon->paho qos1")
        print("MoonBit -> Paho: QoS1 PASS")

        # Eclipse Paho publisher -> MoonBit subscriber.
        listener = moon_subscriber(port, "interop/paho/out")
        paho_pub = paho_client("moon-interop-paho-pub")
        paho_pub.connect(BROKER_HOST, port, 10)
        paho_pub.loop_start()
        publish = paho_pub.publish("interop/paho/out", "paho-to-moon", qos=1)
        publish.wait_for_publish(timeout=5)
        paho_pub.disconnect()
        paho_pub.loop_stop()
        output, error = finish(listener, 15)
        assert publish.is_published(), "Paho publish was not acknowledged"
        assert listener.returncode == 0 and "interop/paho/out paho-to-moon" in output, (output, error)
        registry.record("core", "paho->moon qos1")
        print("Paho -> MoonBit: QoS1 PASS")

        # MoonBit QoS 2 publisher -> MQTT.js QoS 2 subscriber. This exercises
        # PUBREC/PUBREL/PUBCOMP across two independent client implementations.
        js_sub = mqttjs("sub", str(port), "interop/mqttjs/qos2/in", "", "2")
        wait_line(js_sub, "READY")
        sent = moon("pub", str(port), "interop/mqttjs/qos2/in",
                    "moon-qos2-to-mqttjs", "--qos", "2")
        js_output, js_error = finish(js_sub, 10)
        assert sent.returncode == 0 and "PUBLISHED interop/mqttjs/qos2/in QoS 2" in sent.stdout, sent.stdout
        assert "MESSAGE interop/mqttjs/qos2/in moon-qos2-to-mqttjs" in js_output, (js_output, js_error)
        registry.record("core", "moon->mqttjs qos2")
        print("MoonBit -> MQTT.js: QoS2 PASS")

        # MQTT.js QoS 2 publisher -> MoonBit QoS 2 subscriber.
        listener = moon_subscriber(port, "interop/mqttjs/qos2/out", qos=2)
        js_pub = mqttjs("pub", str(port), "interop/mqttjs/qos2/out",
                        "mqttjs-qos2-to-moon", "2")
        js_output, js_error = js_pub.communicate(timeout=10)
        output, error = finish(listener, 15)
        assert js_pub.returncode == 0 and "PUBLISHED" in js_output, (js_output, js_error)
        assert listener.returncode == 0 and "interop/mqttjs/qos2/out mqttjs-qos2-to-moon" in output, (output, error)
        registry.record("core", "mqttjs->moon qos2")
        print("MQTT.js -> MoonBit: QoS2 PASS")

        # Paho QoS 2 publisher -> MoonBit QoS 2 subscriber.
        listener = moon_subscriber(port, "interop/paho/qos2/out", qos=2)
        paho_pub = paho_client("moon-interop-paho-qos2-pub")
        paho_pub.connect(BROKER_HOST, port, 10)
        paho_pub.loop_start()
        publish = paho_pub.publish("interop/paho/qos2/out", "paho-qos2-to-moon", qos=2)
        publish.wait_for_publish(timeout=5)
        paho_pub.disconnect()
        paho_pub.loop_stop()
        output, error = finish(listener, 15)
        assert publish.is_published(), "Paho QoS2 publish was not completed"
        assert listener.returncode == 0 and "interop/paho/qos2/out paho-qos2-to-moon" in output, (output, error)
        registry.record("core", "paho->moon qos2")
        print("Paho -> MoonBit: QoS2 PASS")

        # --- Will message (3.1.1 §3.1.2.8) ---
        exe = moon_native_exe()
        will_topics = [
            "interop/will/abn",
            "interop/will/ret",
            "interop/will/clean",
            "interop/will/absent",
        ]
        will_sub, will_received, will_ready = paho_will_subscriber(will_topics, qos=1)
        will_sub.connect(BROKER_HOST, port, 10)
        will_sub.loop_start()
        assert will_ready.wait(5), "Paho will subscriber did not become ready"

        # (a1) Abnormal drop: the process is killed without DISCONNECT; the
        # broker publishes the Will with topic/QoS/payload/retain unchanged.
        abn = subprocess.Popen(
            [exe, "will", BROKER_HOST, str(port),
             "--will-topic", "interop/will/abn",
             "--will-message", "will-abnormal",
             "--will-qos", "1", "--hold",
             "--client-id", "moon-will-abn"],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, encoding="utf-8",
        )
        wait_line(abn, "CONNECTED moon-will-abn session_present=false")
        abn.kill()
        abn.wait(timeout=5)
        deadline = time.monotonic() + 5
        while not any(r[0] == "interop/will/abn" for r in will_received) and time.monotonic() < deadline:
            time.sleep(0.05)
        abn_records = [r for r in will_received if r[0] == "interop/will/abn"]
        assert abn_records == [("interop/will/abn", 1, "will-abnormal", False)], abn_records
        registry.record("will", "will abnormal drop")
        print("Will: abnormal drop publishes Will (topic/QoS/payload/retain) PASS")

        # (a2) Retained Will: the client sets the retain bit on the Will PUBLISH,
        # so the broker stores it as retained state. Live delivery to an
        # established subscription still carries retain=0 (3.1.1 §3.3.1.3);
        # the retained flag only shows up for a later, new subscription.
        ret = subprocess.Popen(
            [exe, "will", BROKER_HOST, str(port),
             "--will-topic", "interop/will/ret",
             "--will-message", "will-retained",
             "--will-qos", "0", "--will-retain", "--hold",
             "--client-id", "moon-will-ret"],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, encoding="utf-8",
        )
        wait_line(ret, "CONNECTED moon-will-ret session_present=false")
        ret.kill()
        ret.wait(timeout=5)
        deadline = time.monotonic() + 5
        while not any(r[0] == "interop/will/ret" for r in will_received) and time.monotonic() < deadline:
            time.sleep(0.05)
        ret_records = [r for r in will_received if r[0] == "interop/will/ret"]
        assert ret_records == [("interop/will/ret", 0, "will-retained", False)], ret_records

        replay_records: list[tuple[str, str, bool]] = []
        replay = paho_client("moon-interop-will-replay")

        def replay_on_connect(_c, _u, _flags, reason_code, _props):
            if reason_code != 0:
                raise RuntimeError(f"Paho retained replay connect failed: {reason_code}")
            replay.subscribe("interop/will/ret", qos=0)

        def replay_on_message(_c, _u, message):
            replay_records.append(
                (message.topic, message.payload.decode("utf-8"), bool(message.retain))
            )

        replay.on_connect = replay_on_connect
        replay.on_message = replay_on_message
        replay.connect(BROKER_HOST, port, 10)
        replay.loop_start()
        deadline = time.monotonic() + 5
        while not replay_records and time.monotonic() < deadline:
            time.sleep(0.05)
        replay.disconnect()
        replay.loop_stop()
        assert replay_records == [("interop/will/ret", "will-retained", True)], replay_records
        registry.record("will", "will retained")
        print("Will: retained Will replays with retain flag PASS")

        # (b) Clean DISCONNECT: the broker must not publish the Will.
        clean = subprocess.Popen(
            [exe, "will", BROKER_HOST, str(port),
             "--will-topic", "interop/will/clean",
             "--will-message", "should-not-arrive",
             "--client-id", "moon-will-clean"],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, encoding="utf-8",
        )
        clean_out, clean_err = clean.communicate(timeout=10)
        assert clean.returncode == 0 and "CONNECTED" in clean_out, (clean_out, clean_err)
        time.sleep(1.5)
        clean_records = [r for r in will_received if r[0] == "interop/will/clean"]
        assert clean_records == [], clean_records
        registry.record("will", "will clean disconnect suppressed")
        print("Will: clean DISCONNECT suppresses Will PASS")

        # (c) Client without a Will configured: no Will appears on the watched topic.
        probe = moon("pub", str(port), "interop/absent-probe", "probe")
        assert probe.returncode == 0, probe.stdout
        time.sleep(1.0)
        absent_records = [r for r in will_received if r[0] == "interop/will/absent"]
        assert absent_records == [], absent_records
        registry.record("will", "will absent")
        print("Will: client without configured Will sends nothing PASS")

        # (d) Will published at QoS 2: a QoS 2 subscription receives the
        # abnormal-drop Will with QoS 2 preserved end to end.
        qos2_sub = paho_client("moon-interop-will-qos2-sub")
        qos2_received: list[tuple[str, int, str]] = []
        qos2_ready = threading.Event()

        def qos2_on_connect(_c, _u, _flags, reason_code, _props):
            if reason_code != 0:
                raise RuntimeError(f"Paho qos2 will-sub connect failed: {reason_code}")
            qos2_sub.subscribe("interop/will/qos2", qos=2)

        def qos2_on_subscribe(_c, _u, _mid, _codes, _props):
            qos2_ready.set()

        def qos2_on_message(_c, _u, message):
            qos2_received.append(
                (message.topic, message.qos, message.payload.decode("utf-8"))
            )

        qos2_sub.on_connect = qos2_on_connect
        qos2_sub.on_subscribe = qos2_on_subscribe
        qos2_sub.on_message = qos2_on_message
        qos2_sub.connect(BROKER_HOST, port, 10)
        qos2_sub.loop_start()
        assert qos2_ready.wait(5), "Paho qos2 will-sub did not become ready"

        qos2_will = subprocess.Popen(
            [exe, "will", BROKER_HOST, str(port),
             "--will-topic", "interop/will/qos2",
             "--will-message", "will-qos2",
             "--will-qos", "2", "--hold",
             "--client-id", "moon-will-qos2"],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, encoding="utf-8",
        )
        wait_line(qos2_will, "CONNECTED moon-will-qos2 session_present=false")
        qos2_will.kill()
        qos2_will.wait(timeout=5)
        deadline = time.monotonic() + 5
        while not qos2_received and time.monotonic() < deadline:
            time.sleep(0.05)
        assert qos2_received == [("interop/will/qos2", 2, "will-qos2")], qos2_received
        registry.record("will", "will qos2 end-to-end")
        print("Will: QoS 2 Will delivered end to end PASS")
        qos2_sub.disconnect()
        qos2_sub.loop_stop()

        will_sub.disconnect()
        will_sub.loop_stop()

        # --- Persistent session recovery against a real broker ---

        # R2-A: persistent client drops abnormally while the broker stays up.
        # The broker queues QoS1/QoS2 for the persistent session; reconnecting
        # with the same client id must report session_present=1 and redeliver
        # the queued messages.
        resume_sub = subprocess.Popen(
            [exe, "sub", BROKER_HOST, str(port), "interop/resume/#",
             "--no-clean", "--client-id", "moon-resume-sub", "--hold", "--qos", "1"],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, encoding="utf-8",
        )
        wait_line(resume_sub, "SUBACK interop/resume/# QoS 1")
        # 异常掉线：显式 SIGKILL，不走优雅退出（不发 DISCONNECT）。这里必须硬杀，
        # 若让客户端收到 SIGTERM 后正常关闭，broker 会清掉持久会话，后面排队
        # 消息重投的恢复对照就不成立。
        sigkill(resume_sub)
        resume_sub.wait(timeout=5)

        resume_pub = paho_client("moon-interop-resume-pub")
        resume_pub.connect(BROKER_HOST, port, 10)
        resume_pub.loop_start()
        for topic, payload, qos in (
            ("interop/resume/a", "queued-one", 1),
            ("interop/resume/b", "queued-two", 1),
            ("interop/resume/c", "queued-qos2", 2),
        ):
            published = resume_pub.publish(topic, payload, qos=qos)
            published.wait_for_publish(timeout=5)
        resume_pub.disconnect()
        resume_pub.loop_stop()

        resumed = subprocess.Popen(
            [exe, "sub", BROKER_HOST, str(port), "interop/resume/#",
             "--no-clean", "--client-id", "moon-resume-sub", "--hold", "--qos", "1"],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, encoding="utf-8",
        )
        wait_line(resumed, "CONNECTED moon-resume-sub session_present=true")
        time.sleep(3.0)
        resumed.terminate()
        resumed_out, resumed_err = finish(resumed, 10)
        for expected in (
            "interop/resume/a queued-one",
            "interop/resume/b queued-two",
            "interop/resume/c queued-qos2",
        ):
            assert expected in resumed_out, resumed_out + resumed_err
        registry.record("recovery", "persistent session queued redelivery")
        print("Persistent session: queued QoS1/QoS2 redelivered after reconnect PASS")

        # R2-B: broker restart without disk persistence. Mosquitto keeps
        # sessions in memory unless `persistence true` is configured, so this
        # restart drops the broker-side session. The client must come back
        # with session_present=0, resubscribe, and still receive a fresh probe.
        # This case evidences the degraded reconnect path only; it does not
        # claim broker-side session recovery across a restart.
        broker_sub = subprocess.Popen(
            [exe, "sub", BROKER_HOST, str(port), "interop/resume/#",
             "--no-clean", "--client-id", "moon-resume-broker", "--hold", "--qos", "1"],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, encoding="utf-8",
        )
        wait_line(broker_sub, "SUBACK interop/resume/# QoS 1")
        server.terminate()
        server.wait(timeout=5)
        server = subprocess.Popen(
            [broker, "-p", str(port), "-v"],
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, encoding="utf-8", errors="replace",
        )
        attach_reader(server)
        wait_broker(port, server)
        broker_sub.kill()
        broker_sub.wait(timeout=5)

        reopened = subprocess.Popen(
            [exe, "sub", BROKER_HOST, str(port), "interop/resume/#",
             "--no-clean", "--client-id", "moon-resume-broker", "--hold", "--qos", "1"],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, encoding="utf-8",
        )
        wait_line(reopened, "CONNECTED moon-resume-broker session_present=false")
        probe_pub = paho_client("moon-interop-restart-probe")
        probe_pub.connect(BROKER_HOST, port, 10)
        probe_pub.loop_start()
        probe_pub.publish(
            "interop/resume/probe", "after-restart", qos=1
        ).wait_for_publish(timeout=5)
        probe_pub.disconnect()
        probe_pub.loop_stop()
        time.sleep(2.0)
        reopened.terminate()
        reopened_out, reopened_err = finish(reopened, 10)
        assert "interop/resume/probe after-restart" in reopened_out, (
            reopened_out + reopened_err
        )
        registry.record("recovery", "broker restart degraded resubscribe")
        print("Broker restart without persistence: session_present=0 resubscribe PASS")

        # R3-A: inbound QoS2 dedup survives a client process restart through the
        # on-disk session snapshot. The subscriber replies PUBREC, is killed
        # before PUBREL, then reloads the snapshot on restart. The broker's
        # redelivered DUP PUBLISH must not be dispatched a second time, and the
        # QoS2 handshake must converge (PUBREL processed, dedup set cleared).
        snapshot_dir = interop_tmp("snap-")
        snapshot_path = pathlib.Path(snapshot_dir) / "session.json"
        qos2_sub1 = subprocess.Popen(
            [exe, "sub", BROKER_HOST, str(port), "interop/qos2/resume",
             "--no-clean", "--once", "--qos", "2",
             "--client-id", "moon-qos2-dedup",
             "--snapshot", str(snapshot_path)],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, encoding="utf-8",
        )
        wait_line(qos2_sub1, "SUBACK interop/qos2/resume QoS 2")
        qos2_pub = paho_client("moon-interop-qos2-dedup-pub")
        qos2_pub.connect(BROKER_HOST, port, 10)
        qos2_pub.loop_start()
        qos2_pub.publish(
            "interop/qos2/resume", "dedup-one", qos=2
        ).wait_for_publish(timeout=5)
        qos2_pub.disconnect()
        qos2_pub.loop_stop()
        wait_line(qos2_sub1, "interop/qos2/resume dedup-one", timeout=10)
        # --once 首条派发后即退出：退出路径落盘，此时 PUBREL 尚未被读取，
        # 快照保留处于 PUBREC 之后、PUBREL 之前的入站去重记录。
        out1, err1 = finish(qos2_sub1, 10)
        assert qos2_sub1.returncode == 0, out1 + err1
        first_snap = json.loads(snapshot_path.read_text(encoding="utf-8"))
        assert len(first_snap["inbound_qos2"]) == 1, first_snap

        qos2_sub2 = subprocess.Popen(
            [exe, "sub", BROKER_HOST, str(port), "interop/qos2/resume",
             "--no-clean", "--hold", "--qos", "2",
             "--client-id", "moon-qos2-dedup",
             "--snapshot", str(snapshot_path)],
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, encoding="utf-8",
        )
        wait_line(qos2_sub2, "CONNECTED moon-qos2-dedup session_present=true")
        wait_line(qos2_sub2, "RESTORED moon-qos2-dedup inbound=1", timeout=10)
        # 给 broker 重发 DUP PUBLISH/PUBREL、客户端收敛握手留时间。
        time.sleep(3.0)
        qos2_sub2.terminate()
        out2, err2 = finish(qos2_sub2, 10)
        assert out1.count("interop/qos2/resume dedup-one") == 1, out1
        assert "interop/qos2/resume dedup-one" not in out2, out2 + err2
        # 收敛证据：PUBREL 走完后快照里的入站去重集已清空。
        snap = json.loads(snapshot_path.read_text(encoding="utf-8"))
        assert snap["inbound_qos2"] == [], snap
        registry.record("recovery", "qos2 inbound dedup across client restart")
        print("QoS2 inbound dedup: survives client restart via snapshot PASS")

        # R2-C: broker-side disk persistence. A separate Mosquitto instance runs
        # with `persistence true`; a persistent client goes offline, QoS1/QoS2
        # messages are queued, the broker itself restarts, and reconnecting with
        # the same id must report session_present=1 and receive the queued
        # messages. Contrast with R2-B, which restarts a broker without
        # persistence and degrades to resubscribe.
        persist_dir, persist_dir_sudo, persist_writable = persistence_dir(
            pathlib.Path(), broker
        )
        persist_port = free_port()
        persist_conf: pathlib.Path | None = None
        persist_conf_sudo = False
        persist_server: subprocess.Popen[str] | None = None
        diag_facts: dict[str, object] = {}
        old_broker_log: list[str] = []
        # 探针不可写时 R2-C 显式降级为 skipped：单列计数、不计入通过数；
        # 不放宽 session_present=true 断言，也不把跳过包装成 PASS。
        if not persist_writable:
            registry.skip(
                "recovery",
                "broker persistence true session survives restart",
                "persist-path-not-writable",
            )
            diag_facts["env_diag"] = persist_env_diag(persist_dir, os.getpid())
            print(
                f"R2-C skipped=1 reason=persist-path-not-writable dir={persist_dir}",
                flush=True,
            )
            print(str(diag_facts["env_diag"]), flush=True)
            drop_persistence_dir(persist_dir, persist_dir_sudo)
        else:
            persist_conf, persist_conf_sudo = place_config(
                f"listener {persist_port} 127.0.0.1\n"
                "allow_anonymous true\n"
                "persistence true\n"
                # Windows 下子进程被硬终止时走不到优雅退出落盘，依赖变更触发
                # autosave 把会话与排队消息写进 mosquitto.db。
                "autosave_on_changes true\n"
                "autosave_interval 1\n"
                f"persistence_location {pathlib.Path(persist_dir).as_posix()}\n"
                "persistence_file mosquitto.db\n",
                f"moon-mqtt-persist-{os.getpid()}.conf",
                persist_dir,
                broker,
            )
            persist_server = subprocess.Popen(
                persistence_broker_command(broker, persist_conf, persist_dir_sudo),
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, encoding="utf-8", errors="replace",
            )
            attach_reader(persist_server)
            # 诊断现场：受限 runner 上该场景曾以 session_present=false 失败，旧版
            # 失败时既没有 broker 内部日志，也没有库文件落盘证据。这里把前后 PID、
            # 退出码、库文件存在性与字节数、目录清单、配置原文和两段 broker 日志
            # 全部留档。只采集证据，不放宽 session_present=true 的断言，也不把
            # 诊断化包装成「已修复」。
            try:
                wait_broker(persist_port, persist_server)
                diag_facts["env_diag"] = persist_env_diag(
                    persist_dir, persist_server.pid
                )
                print(str(diag_facts["env_diag"]), flush=True)
                persist_sub = subprocess.Popen(
                    [exe, "sub", BROKER_HOST, str(persist_port), "interop/persist/#",
                     "--no-clean", "--client-id", "moon-resume-persist",
                     "--hold", "--qos", "1"],
                    stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                    text=True, encoding="utf-8",
                )
                wait_line(persist_sub, "SUBACK interop/persist/# QoS 1")
                persist_sub.kill()
                persist_sub.wait(timeout=5)

                persist_pub = paho_client("moon-interop-persist-pub")
                persist_pub.connect(BROKER_HOST, persist_port, 10)
                persist_pub.loop_start()
                for topic, payload, qos in (
                    ("interop/persist/a", "persisted-one", 1),
                    ("interop/persist/b", "persisted-qos2", 2),
                ):
                    persist_pub.publish(topic, payload, qos=qos).wait_for_publish(timeout=5)
                persist_pub.disconnect()
                persist_pub.loop_stop()
                # 等 autosave 把排队消息与会话刷进 mosquitto.db，再硬终止 broker。
                time.sleep(1.5)

                diag_facts["old_broker_pid"] = persist_server.pid
                persist_server.terminate()
                persist_server.wait(timeout=5)
                diag_facts["old_broker_exit_code"] = persist_server.returncode
                db_file = pathlib.Path(persist_dir) / "mosquitto.db"
                if persist_dir_sudo:
                    # The file belongs to the dedicated mosquitto account. This
                    # harness created it and removes it in finally; make it
                    # runner-readable so the existing fail-fast diagnostics can
                    # inspect bytes without running the whole harness as root.
                    subprocess.run(
                        ["sudo", "-n", "chmod", "644", str(db_file)],
                        check=False,
                        capture_output=True,
                    )
                diag_facts["db_after_old_stop_exists"] = db_file.exists()
                diag_facts["db_after_old_stop_bytes"] = (
                    db_file.stat().st_size if db_file.exists() else 0
                )
                diag_facts["persist_dir_listing"] = dir_listing(persist_dir)
                diag_facts["config_text"] = persist_conf.read_text(
                    encoding="utf-8", errors="replace"
                )
                old_broker_log = list(getattr(persist_server, "drained", []))
                if not db_file.exists():
                    # 目录属主或策略写权限不对时，mosquitto 只会在日志里报一句
                    # "Error saving in-memory database"，重启就悄悄退化成
                    # session_present=false。这里把日志带进异常，别再静默失败。
                    raise RuntimeError(
                        "broker persistence directory has no mosquitto.db after shutdown: "
                        f"{db_file}; broker log tail: "
                        + " / ".join(old_broker_log[-8:])
                        + f"; apparmor rules: {sandbox_path_rules()}"
                    )

                # 重启带落盘持久化的 broker；会话应从 mosquitto.db 恢复。
                persist_server = subprocess.Popen(
                    persistence_broker_command(broker, persist_conf, persist_dir_sudo),
                    stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, encoding="utf-8", errors="replace",
                )
                attach_reader(persist_server)
                wait_broker(persist_port, persist_server)
                diag_facts["new_broker_pid"] = persist_server.pid
                # 第二 fail-fast 分支：库文件存在但二次启动打不开/不可读/损坏，
                # 异常必须带具体路径与 errno 文本，而不是笼统的「读库失败」。
                # 与上一分支（库根本没写成）判据分开，互不吞掉。
                db_inspection = assert_persist_db_recoverable(
                    db_file, list(getattr(persist_server, "drained", []))
                )
                diag_facts["db_after_new_start_inspection"] = db_inspection
                diag_facts["db_after_new_start_bytes"] = (
                    db_file.stat().st_size if db_file.exists() else 0
                )
                diag_facts["persist_dir_listing_after_restart"] = dir_listing(persist_dir)

                persist_re = subprocess.Popen(
                    [exe, "sub", BROKER_HOST, str(persist_port), "interop/persist/#",
                     "--no-clean", "--client-id", "moon-resume-persist",
                     "--hold", "--qos", "1"],
                    stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                    text=True, encoding="utf-8",
                )
                attach_reader(persist_re)
                # 逐轮记录等待窗口内观察到的客户端行；超时把现场落诊断包再抛出。
                expected = "CONNECTED moon-resume-persist session_present=true"
                observed: list[str] = []
                deadline = time.monotonic() + 10.0
                while time.monotonic() < deadline:
                    observed = list(getattr(persist_re, "drained", []))
                    if any(expected in line for line in observed):
                        break
                    if persist_re.poll() is not None:
                        break
                    time.sleep(0.02)
                if not any(expected in line for line in observed):
                    persist_re.kill()
                    diag_facts["reconnect_observed_client_lines"] = observed
                    diag_dir = write_persist_diag(
                        diag_facts,
                        old_broker_log,
                        list(getattr(persist_server, "drained", [])),
                    )
                    raise RuntimeError(
                        f"timed out waiting for {expected!r}; observed={observed}; "
                        f"persist diagnostics: {diag_dir}"
                    )
                time.sleep(3.0)
                persist_re.terminate()
                persist_out, persist_err = finish(persist_re, 10)
                for expected in (
                    "interop/persist/a persisted-one",
                    "interop/persist/b persisted-qos2",
                ):
                    assert expected in persist_out, persist_out + persist_err
                registry.record(
                    "recovery", "broker persistence true session survives restart"
                )
                print("Broker persistence: session and queued messages survive restart PASS")
            except Exception:
                # 失败路径同样落诊断包，避免 CI 红点只留下一行超时注解。
                try:
                    diag_dir = write_persist_diag(
                        diag_facts,
                        old_broker_log,
                        list(getattr(persist_server, "drained", [])),
                    )
                    print(
                        f"persist scenario diagnostics dumped: {diag_dir}",
                        file=sys.stderr,
                    )
                except Exception:
                    pass
                raise
            finally:
                if persist_server is not None:
                    persist_server.terminate()
                    try:
                        persist_server.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        persist_server.kill()
                # 提到 /etc/mosquitto 的配置副本必须清掉，否则下一轮 runner 会
                # 看到上一次的 stale 散落 conf。
                if persist_conf is not None:
                    drop_config(persist_conf, persist_conf_sudo)
                drop_persistence_dir(persist_dir, persist_dir_sudo)
    finally:
        server.terminate()
        try:
            server.wait(timeout=5)
        except subprocess.TimeoutExpired:
            server.kill()
    expected_total = EXPECTED_TOTAL - len(registry.skipped)
    if len(registry.labels) != expected_total:
        raise RuntimeError(
            f"expected {expected_total} scenarios, ran {len(registry.labels)}: "
            + ", ".join(registry.labels)
        )
    expected_categories = dict(EXPECTED_CATEGORIES)
    for entry in registry.skipped:
        expected_categories[entry["category"]] -= 1
    if registry.categories != expected_categories:
        raise RuntimeError(
            f"category counts mismatch: {registry.categories} != {expected_categories}"
        )
    print(registry.summary())
    if registry.skipped:
        reasons = ", ".join(
            f"{entry['label']} ({entry['reason']})" for entry in registry.skipped
        )
        print(
            f"Mosquitto interoperability: DEGRADED skipped={len(registry.skipped)}: "
            f"{reasons}",
            file=sys.stderr,
        )
        return 1
    print("Mosquitto interoperability: PASS (QoS1/2 + Will + session recovery, Mosquitto CLI + MQTT.js + Paho)")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (AssertionError, RuntimeError, subprocess.SubprocessError) as error:
        annotate(str(error))
        print(f"interop failure: {error}", file=sys.stderr)
        raise SystemExit(1)
    except SystemExit as error:
        # require() 找不到外部可执行文件时走的是 SystemExit，也要落注解，
        # 否则 CI 上只剩「Process completed with exit code 1」。
        if error.code not in (0, None):
            annotate(str(error.code))
        raise
