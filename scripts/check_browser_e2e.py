#!/usr/bin/env python3
"""Run the browser demo's reconnect scenario in headless Chrome.

This is an actual browser/WebSocket check against the public EMQX endpoint. It
serves the committed demo locally, waits for the page's five-step autotest and
requires the rendered DOM to contain ``AUTOTEST: PASS``.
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
import threading
from urllib.parse import urlencode


ROOT = pathlib.Path(__file__).resolve().parents[1]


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


def main() -> int:
    handler = lambda *args, **kwargs: QuietHandler(  # noqa: E731
        *args, directory=str(ROOT), **kwargs
    )
    with socketserver.TCPServer(("127.0.0.1", 0), handler) as server:
        port = server.server_address[1]
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        params: dict[str, str] = {"autotest": "1"}
        # Optional local WebSocket broker endpoint. When unset the demo keeps
        # its default public EMQX endpoint; a local harness can pass
        # MOON_MQTT_WS_HOST / MOON_MQTT_WS_PORT to target a local broker.
        ws_host = os.environ.get("MOON_MQTT_WS_HOST")
        ws_port = os.environ.get("MOON_MQTT_WS_PORT")
        if ws_host:
            params["host"] = ws_host
        if ws_port:
            params["port"] = ws_port
        url = f"http://127.0.0.1:{port}/docs/demo/?{urlencode(params)}"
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
            server.shutdown()
            thread.join(timeout=5)

    if completed.returncode != 0:
        print(completed.stderr[-4000:], file=sys.stderr)
        return completed.returncode
    if "AUTOTEST: PASS" not in completed.stdout:
        marker = "AUTOTEST: FAIL" if "AUTOTEST: FAIL" in completed.stdout else "result missing"
        print(f"browser E2E failed: {marker}", file=sys.stderr)
        print(completed.stdout[-6000:], file=sys.stderr)
        return 1
    print("browser E2E: PASS (connect, subscribe, publish, reconnect, resubscribe)")
    return 0


if __name__ == "__main__":
    with contextlib.suppress(KeyboardInterrupt):
        raise SystemExit(main())
    raise SystemExit(130)
