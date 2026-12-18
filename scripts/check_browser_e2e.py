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
import time
from urllib.parse import urlencode


ROOT = pathlib.Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "scripts"
if str(SCRIPTS) not in sys.path:
    sys.path.insert(0, str(SCRIPTS))

# 复用本地 WS harness 的 broker 探测 / 沙箱 / 配置落盘逻辑，避免两套实现漂移。
import check_websocket_interop as ws  # noqa: E402
import check_mqtt5_interop as mqtt5  # noqa: E402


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


E2E_WAIT_PATH = "/__e2e_wait__"
GIF_1X1 = bytes.fromhex(
    "47494638396101000100800000000000ffffff21f90401000000002c00000000010001000002024401003b"
)


class QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, _format: str, *_args: object) -> None:
        pass

    def do_GET(self) -> None:  # noqa: N802 - stdlib handler API
        path_only = self.path.split("?", 1)[0]
        if path_only == E2E_WAIT_PATH:
            # 用一张延迟返回的 1x1 图片把 Chrome 的 load 事件拖住：`--dump-dom` /
            # `--screenshot` 都会等 load，而不是像 `--virtual-time-budget` 那样
            # 把计时器快进完就退出，导致 WebSocket 的 CONNACK 来不及处理。
            wait = float(os.environ.get("MOON_MQTT_E2E_WAIT_SECONDS", "9"))
            if wait > 0:
                time.sleep(wait)
            self.send_response(200)
            self.send_header("Content-Type", "image/gif")
            self.send_header("Content-Length", str(len(GIF_1X1)))
            self.end_headers()
            self.wfile.write(GIF_1X1)
            return
        if path_only == "/docs/demo/" and "autotest" in self.path:
            index_path = pathlib.Path(self.directory) / "docs" / "demo" / "index.html"
            content = index_path.read_text(encoding="utf-8")
            if E2E_WAIT_PATH not in content:
                content = content.replace(
                    "</body>",
                    f'<img src="{E2E_WAIT_PATH}" alt="" style="display:none">\n</body>',
                )
            data = content.encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        super().do_GET()


class _ThreadingServer(socketserver.ThreadingTCPServer):
    daemon_threads = True
    allow_reuse_address = True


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

    broker = (
        os.environ.get("MOON_MQTT_MOSQUITTO")
        or mqtt5.find_mosquitto()
        or ws.require("mosquitto")
    )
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
    completed: subprocess.CompletedProcess[str] | None = None
    try:
        with _ThreadingServer(("127.0.0.1", 0), handler) as server_http:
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
                screenshot = os.environ.get("MOON_MQTT_E2E_SCREENSHOT", "").strip()
                if (
                    screenshot
                    and completed is not None
                    and completed.returncode == 0
                    and ">AUTOTEST: PASS</div>" in completed.stdout
                ):
                    shot_path = pathlib.Path(screenshot)
                    shot_path.parent.mkdir(parents=True, exist_ok=True)
                    subprocess.run(
                        [
                            find_chrome(),
                            "--headless=new",
                            "--disable-gpu",
                            "--no-sandbox",
                            "--disable-dev-shm-usage",
                            "--ignore-certificate-errors",
                            "--window-size=1280,1400",
                            f"--screenshot={shot_path.resolve()}",
                            url,
                        ],
                        cwd=ROOT,
                        capture_output=True,
                        timeout=100,
                    )
                server_http.shutdown()
                thread.join(timeout=5)

        dump_path = os.environ.get("MOON_MQTT_E2E_DUMP_DOM", "").strip()
        if dump_path:
            pathlib.Path(dump_path).parent.mkdir(parents=True, exist_ok=True)
            pathlib.Path(dump_path).write_text(completed.stdout, encoding="utf-8")

        if completed.returncode != 0:
            print(completed.stderr[-4000:], file=sys.stderr)
            return completed.returncode
        if ">AUTOTEST: PASS</div>" not in completed.stdout:
            marker = (
                "AUTOTEST: FAIL"
                if ">AUTOTEST: FAIL</div>" in completed.stdout
                else "result missing"
            )
            print(f"browser E2E failed: {marker} (endpoint={endpoint})", file=sys.stderr)
            print(completed.stdout[-6000:], file=sys.stderr)
            return 1
        for needle in ("[OK] manual publish input", "[OK] receive manual publish"):
            if needle not in completed.stdout:
                print(
                    f"browser E2E failed: manual publish step missing ({needle})",
                    file=sys.stderr,
                )
                print(completed.stdout[-6000:], file=sys.stderr)
                return 1
        print(
            f"browser E2E: PASS ({endpoint}; connect, subscribe, publish, reconnect, "
            "resubscribe, manual publish input)"
        )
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
