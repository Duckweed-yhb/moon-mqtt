#!/usr/bin/env python3
"""Run the browser demo's reconnect scenario in headless Chrome.

本地默认链路：先在回环随机端口起一个独立 Mosquitto WebSocket listener，
页面经 ``ws://127.0.0.1:<port>`` 连接本地 broker，完成连接、订阅、QoS1
收发、强制断开、重连与自动重订；要求渲染后的 DOM 含 ``AUTOTEST: PASS``。

端点选择（按优先级）：

1. ``MOON_MQTT_WS_HOST`` / ``MOON_MQTT_WS_PORT`` 显式注入外部 broker，
   本脚本不再自行起 broker（保留既有逃生口）。
2. ``MOON_MQTT_E2E_BROKER=local``（默认）：起本地 Mosquitto WS listener。
3. ``MOON_MQTT_E2E_BROKER=public``：不起 broker，页面走默认公共 EMQX
   （``broker.emqx.io:8084``），用于无本地 broker 可用的环境。

注意：本脚本只证明无头浏览器页面链路；本地 ws 报文往返由
``check_websocket_interop.py`` 独立覆盖，两者计数契约互不混用。
"""

from __future__ import annotations

import contextlib
import http.server
import os
import pathlib
import shutil
import socketserver
import subprocess
import sys
import tempfile
import threading
from urllib.parse import urlencode


ROOT = pathlib.Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "scripts"
if str(SCRIPTS) not in sys.path:
    sys.path.insert(0, str(SCRIPTS))

# 复用本地 WS harness 的 broker 探测 / 沙箱 / 配置落盘逻辑，避免两套实现漂移。
import check_websocket_interop as ws  # noqa: E402


def find_chrome() -> str:
    candidates = [
        shutil.which("google-chrome"),
        shutil.which("google-chrome-stable"),
        shutil.which("chromium"),
        shutil.which("chromium-browser"),
        shutil.which("chrome"),
        pathlib.Path(r"C:\Program Files\Google\Chrome\Application\chrome.exe"),
        pathlib.Path(r"C:\Program Files (x86)\Google\Chrome\Application\chrome.exe"),
    ]
    for candidate in candidates:
        if candidate and pathlib.Path(candidate).is_file():
            return str(candidate)
    raise SystemExit("Chrome/Chromium not found; install it or add it to PATH")


class QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, _format: str, *_args: object) -> None:
        pass


def resolve_endpoint(
    params: dict[str, str],
) -> tuple[str, subprocess.Popen[str] | None, pathlib.Path | None, pathlib.Path | None, bool]:
    """决定页面连哪个 broker。

    返回 (端点说明, broker 进程, 临时工作目录, 配置文件路径, 是否需要 sudo 清理)。
    broker 进程为 None 表示未自行起 broker（公共端点或外部注入）。
    """
    ws_host = os.environ.get("MOON_MQTT_WS_HOST")
    ws_port = os.environ.get("MOON_MQTT_WS_PORT")
    if ws_host:
        params["host"] = ws_host
    if ws_port:
        params["port"] = ws_port
    if ws_host or ws_port:
        return f"external {ws_host or ws.BROKER_HOST}:{ws_port or '8084'}", None, None, None, False

    mode = os.environ.get("MOON_MQTT_E2E_BROKER", "local").strip().lower()
    if mode == "public":
        return "public broker.emqx.io:8084", None, None, None, False

    if mode != "local":
        raise SystemExit(
            f"unknown MOON_MQTT_E2E_BROKER={mode!r}; use local | public"
        )

    broker = ws.require("mosquitto")
    port = ws.free_port()
    work_dir = pathlib.Path(tempfile.mkdtemp(prefix="moon-mqtt-e2e-"))
    conf, conf_sudo = ws.place_config(
        f"listener {port} {ws.BROKER_HOST}\n"
        "protocol websockets\n"
        "allow_anonymous true\n",
        f"moon-mqtt-e2e-{os.getpid()}.conf",
        work_dir,
        broker,
    )
    server = subprocess.Popen(
        [broker, "-c", str(conf), "-v"],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    ws.attach_reader(server)
    try:
        ws.wait_broker(port, server)
    except Exception:
        server.terminate()
        with contextlib.suppress(subprocess.TimeoutExpired):
            server.wait(timeout=5)
        ws.drop_config(conf, conf_sudo)
        shutil.rmtree(work_dir, ignore_errors=True)
        raise

    params["host"] = ws.BROKER_HOST
    params["port"] = str(port)
    return f"local {ws.BROKER_HOST}:{port}", server, work_dir, conf, conf_sudo


def main() -> int:
    params: dict[str, str] = {"autotest": "1"}
    endpoint, server, work_dir, conf, conf_sudo = resolve_endpoint(params)

    handler = lambda *args, **kwargs: QuietHandler(  # noqa: E731
        *args, directory=str(ROOT), **kwargs
    )
    try:
        with socketserver.TCPServer(("127.0.0.1", 0), handler) as server_http:
            http_port = server_http.server_address[1]
            thread = threading.Thread(target=server_http.serve_forever, daemon=True)
            thread.start()

            url = f"http://127.0.0.1:{http_port}/docs/demo/?{urlencode(params)}"
            command = [
                find_chrome(),
                "--headless=new",
                "--disable-gpu",
                "--no-sandbox",
                "--disable-dev-shm-usage",
                "--ignore-certificate-errors",
                "--virtual-time-budget=60000",
                "--dump-dom",
                url,
            ]
            try:
                completed = subprocess.run(
                    command,
                    cwd=ROOT,
                    capture_output=True,
                    text=True,
                    encoding="utf-8",
                    errors="replace",
                    timeout=100,
                )
            finally:
                server_http.shutdown()
                thread.join(timeout=5)

        if completed.returncode != 0:
            print(completed.stderr[-4000:], file=sys.stderr)
            return completed.returncode
        if "AUTOTEST: PASS" not in completed.stdout:
            marker = "AUTOTEST: FAIL" if "AUTOTEST: FAIL" in completed.stdout else "result missing"
            print(f"browser E2E failed: {marker} (endpoint={endpoint})", file=sys.stderr)
            print(completed.stdout[-6000:], file=sys.stderr)
            return 1
        print(f"browser E2E: PASS ({endpoint}; connect, subscribe, publish, reconnect, resubscribe)")
        return 0
    finally:
        if server is not None:
            server.terminate()
            try:
                server.wait(timeout=5)
            except subprocess.TimeoutExpired:
                server.kill()
                server.wait(timeout=5)
        if work_dir is not None:
            # 配置若落在策略目录需要 sudo 清理；临时目录直接删除。
            ws.drop_config(conf, conf_sudo)
            shutil.rmtree(work_dir, ignore_errors=True)


if __name__ == "__main__":
    with contextlib.suppress(KeyboardInterrupt):
        raise SystemExit(main())
    raise SystemExit(130)
