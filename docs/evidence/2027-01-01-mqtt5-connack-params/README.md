# 2027-01-01 M5.3 第十四段 Assigned Client Identifier / Server Keep Alive 证据

- 日期：2027-01-01（本机 Windows 11，`Microsoft Windows NT 10.0.22631.0`）
- 仓库上下文：`v0.7.23` = `951b554c65e451190d5a35acc5f2ed329c5dfffd` 之上的未发布 HEAD（建议下一版号 0.7.24）；`moon.mod` 版本仍为 0.7.23，未改 0.7.23 已发布快照。
- 工具版本：`moon 0.1.20261207`、Python `3.13.5`、Node `v22.23.2`、Mosquitto `2.1.4`、PowerShell `5.1.22621.2506`、git `2.51.1.windows.1`。
- 规范核对：OASIS MQTT 5.0 §3.2.2.3.7 Assigned Client Identifier（0x12，UTF-8 Encoded String；重复为 Protocol Error；客户端以零长度 Client Identifier 连接时 Server MUST 返回，[MQTT-3.2.2-16]）与 §3.2.2.3.14 Server Keep Alive（0x13，Two Byte Integer；出现时 Client MUST 使用该值替代 CONNECT 里的 Keep Alive [MQTT-3.2.2-21]，缺席沿用 CONNECT 值 [MQTT-3.2.2-22]；重复为 Protocol Error）。

## 新增实现

- `protocol/connack_assignment_v5.mbt`：0x12/0x13 属性编解码与精确错误文本；`ConnackAssignmentV5Properties`；严格解析 `decode_connack_assignment_properties`（只认 0x12/0x13）、混合段 `decode_connack_assignment_mixed`（跳过本仓已实现固定长度的 0x11/0x19/0x21/0x22/0x27，其它 id 报错）、整帧 `decode_connack_assignment_frame`；`protocol/connect.mbt` 增加 `ConnectPacket::with_client_id`。
- `session/connack_params_v5.mbt`：`ConnectParamsV5Session` 状态机把服务端参数落成语义——空 ClientID 的接受 CONNACK 必须带非空 0x12 并采纳为当前 Client Identifier，`reconnect_packet` 生成使用分配值的重连 CONNECT；Server Keep Alive 覆盖请求值并暴露 `effective_keep_alive` / `ping_due_ms`（阈值与 `core/keep_alive.mbt` 半周期一致），重连沿用生效值；缺 0x12、非空 ClientID 收到 0x12、拒绝 CONNACK 携带 0x12/0x13、阶段错误、非法 Keep Alive 与畸形帧精确拒绝且不污染状态。
- 白盒 9 条（四后端）：`protocol/connack_assignment_v5_test.mbt` 5 条 + `session/connack_params_v5_test.mbt` 4 条。

## 验收命令与结果

逐条日志在 `logs/`：

| # | 命令 | 结果 | 说明 |
|---|---|---|---|
| 01 | `moon fmt --check` | PASS（exit 0） | 格式化检查 |
| 02 | `moon check --target all --deny-warn` | PASS（exit 0） | 四后端 0 警告 |
| 03 | `moon test --target native` | PASS 512/512 | 0.7.23 的 503 + 9 |
| 04 | `moon test --target wasm` | PASS 438/438 | 429 + 9 |
| 05 | `moon test --target wasm-gc` | PASS 427/427 | 418 + 9 |
| 06 | `moon test --target js` | PASS 429/429 | 420 + 9 |
| 07 | `python scripts/check_mqtt5_connack_params.py` | PASS | `MQTT5_CONNACK_PARAMS executed=23 passed=23 failed=0`，真实 Mosquitto 2.1.4 `max_keepalive 10`，不使用桩 |
| 08 | `powershell -NoProfile -ExecutionPolicy Bypass -File scripts/check-release.ps1` | PASS | `release consistency OK: Duckweed/moon-mqtt@0.7.23 [README.md, README_EN.md]` |
| 09 | `python scripts/check_mqtt5_interop.py` | PASS | 回归：`MQTT5_INTEROP executed=23 passed=23 failed=0`（协议新增只改 CONNACK 0x12/0x13 与 `ConnectPacket::with_client_id`，既有 5.0 往返不变） |

## 真实链路（`logs/07-mqtt5-connack-params.log`）

- 空 ClientID（Clean Start=1）+ Keep Alive=60 的 5.0 CONNECT → 真实 Mosquitto 2.1.4 CONNACK 带 Assigned Client Identifier（实测 `auto-<UUID>`，示例/harness 不假设格式）与 Server Keep Alive=10。
- `ConnectParamsV5Session` 采纳分配值（`PARAMS_ASSIGNED requested_client_id=empty effective_client_id=<id> source=assigned_0x12`），Keep Alive 生效值 10（`KEEPALIVE requested=60 effective=10 source=server_keep_alive_0x13 ping_due_ms=5000`）；正常 PINGREQ/PINGRESP 后断开。
- 用会话构造的重连 CONNECT（`RECONNECT_CONNECT_SENT client_id=<id> keep_alive=10 level=5`）重连：第二次 CONNACK 不再带 0x12/0x13（`CONNACK_RECONNECT_ASSIGNMENT assigned=- assigned_present=false server_keep_alive=- server_keep_alive_present=false`），生效值保持 10，再次 PINGREQ/PINGRESP 与 DISCONNECT。
- broker `-v` 日志核对：两次连接为同一个分配 ClientID，`(p5, c1, k60)` → `(p5, c1, k10)`；无 protocol error，两次 DISCONNECT 收尾。
- 示例末尾打印 `BOUNDARY broker_allocated_client_id=observed assigned_format_not_assumed=true server_keep_alive_override_layer=session.ConnectParamsV5Session high_level_client_level4_unchanged=true`。

## 边界与未验证

- 只在显式 5.0 层承载：`protocol/connack_assignment_v5.mbt`（编解码）与 `session/connack_params_v5.mbt` 的 `ConnectParamsV5Session`（采纳分配 ClientID、重连包与生效 Keep Alive）；未接入 3.1.1 `client/` / `core/` / `browser/` / `async/` 高层默认路径（高层仍只发级别 4），也不改 `decode_packet`。
- 真实 Mosquitto 2.1.4 只验证接受路径（分配 ClientID、Server Keep Alive 覆盖与重连复用）；重复/空/截断/非法 UTF-8/NUL/越界、拒绝 CONNACK 携带 0x12/0x13、阶段错误与畸形帧由白盒覆盖。
- 不假设 broker 分配 ClientID 的具体格式；不使用测试桩作为链路证据；未扩展其它 5.0 属性或原因码。
- 未执行 `moon publish`、push、打 tag、建 Release 或远端 CI（本轮约束）；`moon.mod` 版本与 0.7.23 已发布快照不变，建议下一版号 0.7.24 由用户确认。
