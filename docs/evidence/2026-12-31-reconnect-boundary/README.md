# 0.7.22 重连 / 断线边界验收证据

- 日期：2026-12-31
- 内容：`core/reconnect_policy.mbt`（browser `MAX_RECONNECT=3` 计数语义四后端可测）、14 条边界测试（`core/reconnect_policy_test.mbt` 3、`core/reconnect_boundary_test.mbt` 4、`async/reconnect_boundary_test.mbt` 5、`browser/reconnect_wbtest.mbt` 2）、`async/async.mbt` 同批 `CONNACK(session_present=1)` + 入站 PUBLISH 重放顺序修复。

## 日志

`01-reconnect-boundary.log` 记录本机 Windows 实测：

- `moon fmt --check` 与 `moon check --target all --deny-warn` 通过；
- 四后端 `moon test`：native `492/492`、wasm `418/418`、wasm-gc `407/407`、js `409/409`（js 含 2 条 `browser/reconnect_wbtest.mbt`）；
- `python scripts/check_browser_e2e.py`：`browser E2E: PASS`（本地 Mosquitto WS 端点；一次重连 `#1` + 自动重订 + 手动 publish 输入）；
- `scripts/check-release.ps1`：`release consistency OK: Duckweed/moon-mqtt@0.7.22 [README.md, README_EN.md]`。

## 边界

- 真实无头浏览器 E2E 仍只覆盖一次断开 / 重连；连续失败上限、成功归零、主动断开不扣配额、手动重新连接重置由 `core/reconnect_policy_test.mbt`（四后端）与 `browser/reconnect_wbtest.mbt`（js）覆盖。
- `session_present=1` 重连只重放未完成握手的 PUBLISH / PUBREL（按原发送序）且不重订；未收到 SUBACK 的挂起订阅不会在 `session_present=1` 时重放，也不进入本地订阅表；`session_present=0` 清空旧在途 / 入站 QoS2 去重 / 挂起订阅并自动重订；Connecting 窗口操作被忽略且不产生字节。
