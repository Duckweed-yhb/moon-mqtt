# 2027-01-01 M5.3 第十五段 CONNACK 服务器能力/限制标志证据

- 日期：2027-01-01（本机 Windows 11，`Microsoft Windows NT 10.0.22631.0`）
- 仓库上下文：`v0.7.24` = `80950d1314208d2055274e2aaec39a7aa73c9e2b` 之上的未发布 HEAD（建议下一版号 0.7.25）；`moon.mod` 版本仍为 0.7.24，未改 0.7.24 已发布快照。
- 工具版本：`moon 0.1.20261207 (454d7df 2026-12-07)`、Python `3.13.5`、Node `v22.23.2`、Mosquitto `2.1.4`、PowerShell `5.1.22621.2506`、git `2.51.1.windows.1`。
- 规范核对（OASIS MQTT 5.0）：
  - §3.2.2.3.4 Maximum QoS（0x24，Byte）：值只能是 0 或 1；重复或非 0/1 为 Protocol Error；缺席时 Client 使用 Maximum QoS 2；不支持 QoS 1/2 的 Server 必须发送该属性 [MQTT-3.2.2-9]，Client MUST NOT 发送超过该值的 QoS PUBLISH [MQTT-3.2.2-11]。
  - §3.2.2.3.5 Retain Available（0x25，Byte）：0 不支持 retained、1 支持，缺席默认支持；重复或非 0/1 为 Protocol Error；收到 0 后 Client MUST NOT 发送 RETAIN=1 的 PUBLISH [MQTT-3.2.2-14]。
  - §3.2.2.3.11 Wildcard Subscription Available（0x28，Byte）、§3.2.2.3.12 Subscription Identifiers Available（0x29，Byte）、§3.2.2.3.13 Shared Subscription Available（0x2A，Byte）：值 0/1，缺席默认支持，重复或非 0/1 为 Protocol Error。

## 新增实现

- `protocol/connack_capabilities_v5.mbt`：五个服务器能力/限制属性（0x24/0x25/0x28/0x29/0x2A）的编解码与精确错误文本（重复、截断、越界、未知 id、Maximum QoS 仅 0/1）；`ConnackCapabilitiesV5Properties`、`encode_connack_capabilities_properties`（固定输出顺序 0x24→0x25→0x28→0x29→0x2A）、严格解析 `decode_connack_capabilities_properties`（只认这五个 id）、混合段 `decode_connack_capabilities_mixed`（额外跳过本仓已实现的 0x11/0x19/0x21/0x22/0x27 与 0x12/0x13，不猜其它 id）、整帧 `decode_connack_capabilities_frame`（经 `decode_connack_at_level(..., 5)`）。
- `protocol/connack_assignment_v5.mbt`、`protocol/flow_control.mbt`：混合属性跳过表同步加入五个 1 字节能力属性，使既有 `decode_connack_assignment_mixed/frame` 与 `decode_connack_flow_control` 能容忍新能力标志；`protocol/flow_control_test.mbt` 的“未知 id”断言改用真正未知的 `0x30`（原 `0x24` 已是已知能力属性，断言语义未放宽）。
- `session/connack_capabilities_v5.mbt`：`ConnackCapabilitiesV5` 把 CONNACK 属性落成出站策略——默认值（Maximum QoS 2、四个 Available=true）与缺省折算；`from_properties` 拒绝非法值；`check_publish_qos` / `check_publish_retain` / `check_publish`、`check_wildcard_subscription`（含 `+`/`#`）、`check_shared_subscription`（`$share/` 前缀）、`check_subscription_identifier`、`check_subscribe`（顺序 shared→wildcard→subid），返回精确拒绝原因。纯策略判定，调用方在发送前执行；不改编码器、不改 `decode_packet`、不接入高层。
- 白盒 10 条（四后端）：`protocol/connack_capabilities_v5_test.mbt` 6 条 + `session/connack_capabilities_v5_test.mbt` 4 条。
- 真实链路示例与 harness：`examples/live_mqtt5_connack_capabilities`、`scripts/check_mqtt5_connack_capabilities.py`（真实 **Mosquitto 2.1.4**，不使用桩）；CI `mqtt5-interop` 增加 build/run/grep step 与 failure artifact `/tmp/mqtt5-connack-capabilities.log`。

## 验收命令与结果

逐条日志在 `logs/`：

| # | 命令 | 结果 | 说明 |
|---|---|---|---|
| 01 | `moon fmt --check` | PASS（exit 0） | 格式化检查 |
| 02 | `moon check --target all --deny-warn` | PASS（exit 0） | 四后端 0 警告 |
| 03 | `moon test --target native` | PASS 522/522 | 0.7.24 的 512 + 10 |
| 04 | `moon test --target wasm` | PASS 448/448 | 438 + 10 |
| 05 | `moon test --target wasm-gc` | PASS 437/437 | 427 + 10 |
| 06 | `moon test --target js` | PASS 439/439 | 429 + 10 |
| 07 | `python scripts/check_mqtt5_connack_capabilities.py` | PASS | `MQTT5_CONNACK_CAPABILITIES executed=60 passed=57 skipped=3 failed=0`（3 项 SKIP 见下），真实 Mosquitto 2.1.4，不使用桩 |
| 08 | `python scripts/check_mqtt5_connack_params.py` | PASS | 回归：`MQTT5_CONNACK_PARAMS executed=23 passed=23 failed=0` |
| 09 | `python scripts/check_mqtt5_interop.py` | PASS | 回归：`MQTT5_INTEROP executed=23 passed=23 failed=0` |
| 10 | `python scripts/check_mqtt5_flow_control.py` | PASS | 回归：`MQTT5_FLOW_CONTROL executed=29 passed=29 skipped=0 failed=0`（混合属性跳过表新增五项后保持通过） |

## 真实链路（`logs/07-mqtt5-connack-capabilities.log`）

三个可构造 profile，均以显式 5.0 CONNECT（client_id `moon-mqtt5-cap-probe`，keep_alive 30）连接真实 Mosquitto 2.1.4，解码 CONNACK 属性帧并经 `ConnackCapabilitiesV5::from_properties` 得到策略后打印判定，PINGREQ/PINGRESP 后 DISCONNECT(0x00)：

- `default`（无额外配置）：原始 CONNACK `22000a27001e8480210014`（能力属性全部缺席）→ `CAPABILITIES maximum_qos=2 retain_available=true wildcard_subscription_available=true subscription_identifier_available=true shared_subscription_available=true`，全部策略 allowed。
- `restricted`（`max_qos 1` + `retain_available false`）：原始 CONNACK `22000a250027001e84802100142401`（`24 01` + `25 00` 出现）→ `maximum_qos=1 retain_available=false`，`publish_qos2_retain0` 与 `publish_qos1_retain1` 被拒绝（`publish qos 2 exceeds server maximum qos 1` / `retain not supported: server retain available=0`），其余 allowed。
- `qos0`（`max_qos 0` + `retain_available false`）：原始 CONNACK `22000a250027001e84802100142400`（`24 00` + `25 00`）→ `maximum_qos=0 retain_available=false`，`publish_qos1_retain0`、`publish_qos2_retain0`、`publish_qos1_retain1` 被拒绝，其余 allowed。
- 每个 profile 均核对 broker `-v` 日志无 protocol error、客户端 exit 0、PINGRESP 与 DISCONNECT 正常收尾。

### SKIP 说明（0x28 / 0x29 / 0x2A 零值）

真实 Mosquitto 2.1.4 无法通过配置构造 `wildcard_subscription_available=0`、`subscription_identifier_available=0`、`shared_subscription_available=0`：harness 依次探测候选配置键 `wildcard_subscriptions`、`subscription_identifier_available`、`shared_subscription_available`，broker 均报 `Unknown configuration variable`，故如实记为 SKIP（不计 PASS）。这三项的编解码、缺省、拒绝原因与白盒边界由 `protocol/connack_capabilities_v5_test.mbt` / `session/connack_capabilities_v5_test.mbt` 覆盖；能力属性缺席/出现及 0x24/0x25 的 0/1 值已在真实 broker 实测。

## 边界与未验证

- 只在显式 5.0 层承载：`protocol/connack_capabilities_v5.mbt`（编解码/混合解析）与 `session/connack_capabilities_v5.mbt`（出站策略判定）；未接入 3.1.1 `client/` / `core/` / `browser/` / `async/` 高层默认路径，也不改 `decode_packet` 与既有 3.1.1 签名/字节。
- 策略判定为纯函数，需调用方在发送 PUBLISH/SUBSCRIBE 前调用；本仓未把能力标志自动注入高层发布/订阅路径。
- 真实 Mosquitto 2.1.4 仅验证 0x24/0x25 的存在与 0/1 取值以及缺席默认语义；0x28/0x29/0x2A 的 0 值真实链路不可构造，重复/截断/越界/非 0-1 值/未知 id/混合属性链与所有策略拒绝分支由白盒覆盖。
- 未改 `moon.mod`（仍 0.7.24）；未扩展其它 5.0 属性或原因码；不使用测试桩作为链路证据；远端 CI 未触发。
