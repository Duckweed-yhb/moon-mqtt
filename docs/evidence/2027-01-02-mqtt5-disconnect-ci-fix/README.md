# 2027-01-02 M5.3 第十六段 DISCONNECT harness 的 Mosquitto 2.0.22 CI 兼容性修复（0.7.27）

- 日期：2027-01-02（本机 Windows 11，`Microsoft Windows NT 10.0.22631.0`）
- 基线：`v0.7.26` = `7ad9bcc43b3dbbd2d755cc3fa14dab61e627e3f3`（annotated tag `v0.7.26` 已推送、Mooncakes 0.7.26 已发布、本机工作区干净）。本轮发布 **0.7.27**：只改测试 harness/CI 兼容性与版本发布文档，**不改任何 `.mbt` 源文件、不增删 MoonBit 测试、不改协议/API/字节/3.1.1 默认路径**。
- 工具版本：`moon 0.1.20261207`、Python `3.13.5`、Node `v22.23.2`、Mosquitto `2.1.4`（本机）/ `2.0.22`（GitHub Actions Ubuntu runner）、PowerShell `5.1.22621.2506`、git `2.51.1.windows.1`。
- 证据日志在 `logs/`。`logs/00-ci-failure-53289622107.log` 是从失败 CI job 日志提取的摘要（含真实 2.0.22 日志行格式）；`logs/01–11` 是本轮本地门禁与回归；`logs/12-post-release-clean-install.log` 是 0.7.27 发布后的干净目录安装验证。

## 0.7.26 CI 失败摘要（阻塞来源）

- GitHub Actions CI run `53289622107`（head `7ad9bcc`，tag `v0.7.26`）：12 个 job 中 **11 success / 1 failure**；失败 job `165030866263`（MQTT 5.0 interop），失败步骤 25「Run MQTT 5.0 DISCONNECT harness against Mosquitto」：**`MQTT5_DISCONNECT executed=65 passed=61 skipped=0 failed=4`**，exit 1。
- 四条失败全部是 `*-broker-log-disconnected-normal`；四个 profile 的 `wire-capture-exact` 与 `Received DISCONNECT from <id>` 均 PASS。根因是 Ubuntu runner 的 **Mosquitto 2.0.22** 正常断开日志行没有 `[addr]` 段：
  - Mosquitto 2.0.22：`1798888644: Client moon-mqtt5-disc-full_props disconnected.`
  - Mosquitto 2.1.4：`1798887553: Client moon-mqtt5-disc-minimal [127.0.0.1:50371] disconnected.`
  - 0.7.26 的旧正则 `Client <id> \[[^\]]+\] disconnected\.` 强制要求 `[addr]` 段，故 2.0.22 不匹配。
- 0.7.26 已发布到 Mooncakes 并推送 tag；**没有为 v0.7.26 创建 GitHub Release**（`releases/tags/v0.7.26` 为 404），本轮也不补建、不改写/删除 v0.7.26 的 tag、提交或已发布包。

## 修复内容（仅 `scripts/check_mqtt5_disconnect.py`）

- 正常断开日志匹配改为：
  `rf"Client {re.escape(client_id)}(?: \[[^\]]+\])? disconnected\."`
  同时兼容 2.1.4 带地址段与 2.0.22 无地址段，仍逐字精确锚定 client_id；未放宽 `Received DISCONNECT from`、线上逐字节抓包（CONNECT + DISCONNECT 两帧，DISCONNECT 十六进制逐字节相等）、broker `p=5`/CONNACK、protocol error 检查或任何其它断言。
- 新增 `python scripts/check_mqtt5_disconnect.py --self-test-log-format`：用合成日志行验证
  2.1.4 带地址段、2.0.22 无地址段两种格式均匹配；其它 client_id、其它 client_id 前缀、缺 `disconnected.` 后缀、缺句点、仅 `Received DISCONNECT` 的行不会误匹配（7 个断言）。
- 输出打印检测到的 `mosquitto version`（及摘要前的 `MQTT5_DISCONNECT_BROKER mosquitto_version=...`），便于定位环境差异；正常 harness 的摘要行格式与计数契约保持 `MQTT5_DISCONNECT executed=65 passed=65 skipped=0 failed=0`。
- 未修改任何 `.mbt` 源文件、`examples/`、CI workflow 或旧证据；四后端测试数保持 0.7.26 的 529/455/444/446。

## 验收命令与结果

| # | 命令 | 结果 | 说明 |
|---|---|---|---|
| 00 | CI run `53289622107`（0.7.26） | 摘要已记录 | 11/12 success；`mqtt5-interop` 的 DISCONNECT harness 因 2.0.22 无地址段日志 4 项失败；见 `logs/00-ci-failure-53289622107.log` |
| 01 | `moon fmt --check` | PASS（exit 0） | 格式化检查 |
| 02 | `moon check --target all --deny-warn` | PASS（exit 0） | 四后端 0 警告 |
| 03 | `moon test --target native` | PASS 529/529 | 与 0.7.26 相同 |
| 04 | `moon test --target wasm` | PASS 455/455 | 与 0.7.26 相同 |
| 05 | `moon test --target wasm-gc` | PASS 444/444 | 与 0.7.26 相同 |
| 06 | `moon test --target js` | PASS 446/446 | 与 0.7.26 相同（Node 在 PATH 中） |
| 07 | `python scripts/check_mqtt5_disconnect.py --self-test-log-format` | PASS | `MQTT5_DISCONNECT_LOG_FORMAT_SELF_TEST executed=7 passed=7 failed=0` |
| 08 | `python scripts/check_mqtt5_disconnect.py` | PASS | 本机真实 Mosquitto 2.1.4，`mosquitto version 2.1.4`，`MQTT5_DISCONNECT executed=65 passed=65 skipped=0 failed=0` |
| 09 | `python scripts/check_mqtt5_connack_capabilities.py` | PASS | 回归：`MQTT5_CONNACK_CAPABILITIES executed=60 passed=57 skipped=3 failed=0` |
| 10 | `python scripts/check_mqtt5_connack_params.py` | PASS | 回归：`MQTT5_CONNACK_PARAMS executed=23 passed=23 failed=0` |
| 11 | `powershell -NoProfile -ExecutionPolicy Bypass -File scripts/check-release.ps1` | PASS | `release consistency OK: Duckweed/moon-mqtt@0.7.27 [README.md, README_EN.md]` |
| 12 | 干净目录 `moon add Duckweed/moon-mqtt@0.7.27` + `moon check` | PASS（exit 0） | 发布后执行；见 `logs/12-post-release-clean-install.log`，默认 `moon add Duckweed/moon-mqtt` 解析到 0.7.27 |

## 日志格式自检（`logs/07-disconnect-log-format-self-test.log`）

自检共 7 个断言，全部 PASS：

- `mosquitto-2.1.4-with-address`（期望匹配 true）：`1798887553: Client moon-mqtt5-disc-minimal [127.0.0.1:12345] disconnected.`
- `mosquitto-2.0.22-without-address`（期望匹配 true）：`1798887553: Client moon-mqtt5-disc-minimal disconnected.`
- `other-client-id`（false）：`Client moon-mqtt5-disc-full_props [127.0.0.1:12345] disconnected.`
- `other-client-id-prefix`（false）：`Client moon-mqtt5-disc-minimal-extra [127.0.0.1:12345] disconnected.`
- `missing-disconnected-suffix`（false）：`Client moon-mqtt5-disc-minimal [127.0.0.1:12345] connection closed.`
- `missing-period`（false）：`Client moon-mqtt5-disc-minimal disconnected`
- `received-disconnect-only`（false）：`Received DISCONNECT from moon-mqtt5-disc-minimal`

摘要：`MQTT5_DISCONNECT_LOG_FORMAT_SELF_TEST executed=7 passed=7 failed=0`。

## 边界与说明

- 本机 Windows 安装的是 Mosquitto 2.1.4，无法在本地直接启动 2.0.22；2.0.22 的日志格式由上述合成日志行自检覆盖，真实 Ubuntu Mosquitto 2.0.22 环境由 0.7.27 的 GitHub Actions CI（同一 `scripts/check_mqtt5_disconnect.py`）验证。其余断言未放宽，四个 profile 的线上抓包逐字节断言与 broker 日志核对逻辑保持原样。
- 证据中不写入任何访问 token；发布使用临时凭据，不落盘到仓库/证据/文档。
- 不改写已发布 0.7.26 的 CHANGELOG `[0.7.26]` 段、tag `v0.7.26`、提交 `7ad9bcc`、Mooncakes 0.7.26 包或旧证据；不补建 v0.7.26 GitHub Release。
