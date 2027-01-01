# 2027-01 季度赛最终验收复跑证据

- 日期：2027-01-01（本机 Windows 11，`Microsoft Windows NT 10.0.22631.0`）
- 仓库：`E:\future\yhb\01-北冥\08-竞赛\MoonBit-Hackathon\2026-10\moon-mqtt`
- 被测提交：`v0.7.23` = `951b554c65e451190d5a35acc5f2ed329c5dfffd`（`main` 与 `v0.7.23` 同点）；本目录日志 01–36 采集时库代码为 `951b554`（已发布 0.7.23 快照），其中 09 mosquitto-interop 使用后来提交为 `a84922e` 的 harness Windows 兼容修复（仅 `scripts/check_mosquitto_interop.py`，库代码仍 `951b554`）后运行；10 websocket-interop 未受该修复影响，仅补 Mosquitto PATH 后重跑；M5.3 第十四段切片在本目录采集之后落地（见 `docs/evidence/2027-01-01-mqtt5-connack-params/`），采集当时 `moon.mod` 版本仍为 0.7.23，该切片已随 0.7.24 发布；本目录表格中的 503/429/418/420 是已发布 0.7.23 快照数字，0.7.24 加 9 条白盒后为 512/438/427/429
- 工具版本：
  - MoonBit `moon 0.1.20261207 (454d7df 2026-12-07)`
  - Python `3.13.5`
  - Node `v22.23.2`
  - Mosquitto `2.1.4`
  - PowerShell `5.1.22621.2506`
  - git `2.51.1.windows.1`
- 环境说明：
  - 本机 `PATH` 默认不含 `C:\Program Files\mosquitto`，`check_mosquitto_interop.py` / `check_websocket_interop.py` 首次运行时以 `required executable not found: mosquitto` 退出（exit 1）；在复跑命令的 `PATH` 前加 `C:/Program Files/mosquitto` 后重跑，两次原始失败日志已被复跑日志覆盖并在 `00-summary.txt` 记录说明。这是环境 PATH 原因，不是代码回归。
  - `moon test --target js` 使用工具链自带 Node 目录 `.../sandbox_runtime/.../node` 置于 `PATH` 前（与既有本地验证口径一致）。
  - `check_mosquitto_interop.py` 在 Windows 上首次带 Mosquitto PATH 复跑时，前 18 个场景 PASS，随后在 R2-C 持久化场景准备阶段因脚本的 `verify_writable()` 直接调用 `os.getuid()`（Windows 无此函数）抛 `AttributeError` 退出；本轮在未发布 HEAD 增加 `_process_uid()` / `_process_gid()` 兼容回退（POSIX 下与 `os.getuid()` / `os.getgid()` 输出一致），再跑完整 19/19 PASS。该修复属于 harness 跨平台健壮性修复，不改变任何断言或 Linux 行为。
  - `check_mosquitto_tls_interop.py` 运行时会重写 `docs/evidence/mosquitto-tls-interop.md`；本轮仅保留其日志在 `logs/30-mosquitto-tls-interop.log`，该旧证据文件恢复原样，避免无意义的临时端口/时间戳 diff。

## 命令与结果

逐条日志在 `logs/`，汇总见 `00-summary.txt`。

| # | 命令 | 结果 | 说明 |
|---|---|---|---|
| 01 | `moon fmt --check` | PASS（exit 0） | 格式检查 |
| 02 | `moon check --target all --deny-warn` | PASS（exit 0） | 四后端 0 警告 |
| 03 | `moon test --target native` | PASS 503/503 | |
| 04 | `moon test --target wasm` | PASS 429/429 | |
| 05 | `moon test --target wasm-gc` | PASS 418/418 | |
| 06 | `moon test --target js` | PASS 420/420 | Node 工具链路径 |
| 07 | `python scripts/check_cli_loopback.py` | PASS | 回环 CLI 发布/订阅/QoS2 重连 |
| 08 | `python scripts/check_codec_baseline.py` | PASS | 20000 × 1 KiB round trips，10407 roundtrips/s |
| 09 | `python scripts/check_mosquitto_interop.py` | PASS | `MOSQUITTO_INTEROP executed=19 core=10 will=5 recovery=4 skipped=0`（PATH 含 mosquitto；含 Windows 兼容修复） |
| 10 | `python scripts/check_websocket_interop.py` | PASS | `WEBSOCKET_INTEROP executed=1 ws=1`（PATH 含 mosquitto） |
| 11 | `python scripts/check_mqtt5_interop.py` | PASS | `MQTT5_INTEROP executed=23 passed=23 failed=0` |
| 12 | `python scripts/check_mqtt5_fallback.py` | PASS | `MQTT5_FALLBACK executed=19 passed=19 failed=0` |
| 13 | `python scripts/check_mqtt5_session_expiry.py` | PASS | `MQTT5_SESSION_EXPIRY executed=17 passed=17 failed=0` |
| 14 | `python scripts/check_mqtt5_subscribe_options.py` | PASS | `MQTT5_SUBSCRIBE_OPTIONS executed=30 passed=30 failed=0` |
| 15 | `python scripts/check_mqtt5_subscription_identifier.py` | PASS | `MQTT5_SUBSCRIPTION_IDENTIFIER executed=28 passed=28 failed=0` |
| 16 | `python scripts/check_mqtt5_will_delay.py` | PASS | `MQTT5_WILL_DELAY executed=18 passed=18 failed=0` |
| 17 | `python scripts/check_mqtt5_message_expiry.py` | PASS | `MQTT5_MESSAGE_EXPIRY executed=15 passed=15 failed=0` |
| 18 | `python scripts/check_mqtt5_request_response.py` | PASS | `MQTT5_REQUEST_RESPONSE executed=17 passed=17 failed=0` |
| 19 | `python scripts/check_mqtt5_publish_properties.py` | PASS | `MQTT5_PUBLISH_PROPS executed=14 passed=14 failed=0` |
| 20 | `python scripts/check_mqtt5_topic_alias.py` | PASS | `MQTT5_TOPIC_ALIAS executed=20 passed=20 failed=0` |
| 21 | `python scripts/check_mqtt5_flow_control.py` | PASS | `MQTT5_FLOW_CONTROL executed=29 passed=29 skipped=0 failed=0` |
| 22 | `python scripts/check_mqtt5_request_problem_information.py` | PASS | `MQTT5_REQUEST_PROBLEM_INFO executed=18 passed=18 failed=0` |
| 23 | `python scripts/check_mqtt5_qos2.py` | PASS | `MQTT5_QOS2 executed=37 passed=37 failed=0` |
| 24 | `python scripts/check_mqtt5_unsubscribe.py` | PASS | `MQTT5_UNSUBSCRIBE executed=27 passed=27 failed=0` |
| 25 | `python scripts/check_mqtt5_auth.py` | PASS | `MQTT5_AUTH executed=38 passed=38 failed=0` |
| 26 | `python scripts/check_async_pubsub.py` | PASS | `ASYNC_PUBSUB executed=17 passed=17 failed=0` |
| 27 | `python scripts/check_async_qos2.py` | PASS | `ASYNC_QOS2 executed=43 passed=43 failed=0` |
| 28 | `python scripts/tls/run_tls_probe.py` | PASS | `tls-probe: 7/7 scenarios passed`，协商 `TLSv1.3 / TLS_AES_256_GCM_SHA384` |
| 29 | `python scripts/tls/run_mtls_probe.py` | PASS | `MTLS_PROBE executed=5 passed=5`，`mtls-probe: 5/5 scenarios passed` |
| 30 | `python scripts/check_mosquitto_tls_interop.py` | PASS | `MOSQUITTO_TLS_INTEROP executed=4 ok=1 missing=1 mismatch=1 untrusted=1`（3 个真实服务端互操作 + 1 个客户端本地私钥不匹配拒绝） |
| 31 | `python scripts/check_browser_e2e.py` | PASS | `browser E2E: PASS (local 127.0.0.1:58120; ... )` |
| 32 | `python scripts/check_signal_graceful_exit.py` | **SKIP（未验证）** | `SIGNAL_GRACEFUL_EXIT skipped=1 reason=windows-no-console-ctrlc`；Windows 无 POSIX SIGTERM/SIGINT，不计 PASS |
| 33 | `python scripts/test_persist_db_check.py` | PASS（带 2 条跳过） | `Ran 8 tests ... OK (skipped=2)`，2 条 POSIX-only 跳过 |
| 34 | `python scripts/check_windows_console_ctrlc.py` | **SKIP（已知限制）** | `WINDOWS_CONSOLE_CTRLC probe=0 cli=skipped reason=runtime-no-cancellation-in-15s`，不计 PASS |
| 35 | `powershell -NoProfile -ExecutionPolicy Bypass -File scripts/check-release.ps1` | PASS | `release consistency OK: Duckweed/moon-mqtt@0.7.23 [README.md, README_EN.md]` |
| 36 | 干净目录 `moon add Duckweed/moon-mqtt@0.7.23` + `moon check` | PASS（exit 0） | 目录 `scratch/clean-check-2027-01`；从注册表安装已发布 0.7.23 并检查通过 |

## 未执行 / 未验证

- `moon publish` 未执行：本轮由任务约束禁止 `moon publish`、push、打 tag、建 Release；0.7.23 已在注册表，以干净目录安装 + `moon check` 作为消费者校验。
- 远端 CI 未在本轮触发：0.7.23 的 CI run `52968329823` 为既有 12/12 success；0.7.23 之后的未发布改动仅本地验证，未推送。
- `check_signal_graceful_exit.py` / 真实控制台 Ctrl+C 在 Windows 未验证（见上）。
- `check_persist_degraded.py`、`bench_mqtt_qos_throughput.py` 正式基线、`compare_paho_qos1.py` 未重跑（非“受影响互操作”最小集合；既有证据保留，0.7.13 及以前吞吐数字不可引用）。
- `moon update` 在干净目录 `moon add` 时由工具自动更新索引；未单独作为验收项。
