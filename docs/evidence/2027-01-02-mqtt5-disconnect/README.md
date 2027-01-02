# 2027-01-02 M5.3 第十六段 MQTT 5.0 DISCONNECT 完整语义证据

- 日期：2027-01-02（本机 Windows 11，`Microsoft Windows NT 10.0.22631.0`）
- 仓库上下文：基线 `v0.7.25` = `e0b513f816a470302829711f29222a6a8294da63` 之上的发布版本 **0.7.26**（tag `v0.7.26`）；`moon.mod` 版本更新为 0.7.26，不改 0.7.25 已发布快照与历史证据。
- 工具版本：`moon 0.1.20261207`、Python `3.13.5`、Node `v22.23.2`、Mosquitto `2.1.4`、PowerShell `5.1.22621.2506`、git `2.51.1.windows.1`。
- 规范核对（OASIS MQTT 5.0）：
  - §3.14.1 DISCONNECT 固定头：字节 0 必须是 `0xE0`（type=14，flags 全 0，[MQTT-3.14.1-1]），Remaining Length 是可变头长度。
  - §3.14.2 / §3.14.2.1 Disconnect Reason Code：Remaining Length < 1 时 reason=0x00；Reason Code 0x00 且无属性时可省略 reason 与 Property Length（RL=0，`E0 00`）；RL=1 仅原因码（§3.14.2.2.1：RL < 2 时 Properties Length 视为 0）；RL≥2 带 Property Length + Properties。表 3-10 共 29 个合法原因码，并按 Sent by 区分 Client or Server / Client only（0x04）/ Server only（0x87/0x89/0x8B/0x8D/0x8E/0x8F/0x9A/0x9B/0x9C/0x9D/0x9E/0x9F/0xA0/0xA1/0xA2）；[MQTT-3.14.2-1] 必须使用表 3-10 的值。
  - §3.14.2.2 DISCONNECT Properties（表 2-4 只允许四项）：0x11 Session Expiry Interval（Four Byte Integer，最多一次，重复为 Protocol Error；Server MUST NOT 发送 [MQTT-3.14.2-2]；CONNECT 的 SEI 为 0 时 Client 设非零为 Protocol Error §3.14.2.2.2）、0x1C Server Reference（UTF-8 Encoded String，最多一次，重复为 Protocol Error；仅 Server 在 Reason Code 0x9C Use another server / 0x9D Server moved 时携带 §3.14.2.2.5 / §4.11）、0x1F Reason String（UTF-8 Encoded String，最多一次，重复为 Protocol Error）、0x26 User Property（UTF-8 String Pair，可重复且保序，同名可重复）。
  - §3.14.3 DISCONNECT 没有 Payload。

## 新增实现

- `protocol/disconnect_v5.mbt`：
  - 0xE0 5.0 编解码：RL=0 最小形态 `E0 00`、RL=1 仅原因码、RL≥2 带 Property Length + Properties；`decode_remaining_length` 与 `skip_properties` 长度严格匹配；拒绝过短/固定头 flags 非 0/非 DISCONNECT/尾随字节/长度超出/属性长度不匹配/属性内容畸形，错误文本精确。
  - 表 3-10 全部 29 个 Disconnect Reason Code 的 `disconnect_reason_code_name`、`disconnect_reason_sender`、`validate_disconnect_reason_code`（越界/非法值精确错误）与 `validate_disconnect_reason_for_sender`（Client only / Server only 方向）。
  - `DisconnectV5Properties`（`session_expiry_interval` / `server_reference` / `reason_string` / `user_properties`）与 `encode_disconnect_properties` / `decode_disconnect_properties`（固定顺序 0x11→0x1C→0x1F→0x26；0x26 多条保序；重复 0x11/0x1C/0x1F、未知 id、截断、非法 UTF-8、NUL 精确错误文本）、`encode_server_reference` / `decode_server_reference`。
  - `encode_disconnect_v5` / `decode_disconnect_v5`、`encode_disconnect_at_level` / `decode_disconnect_at_level`（level 4 只接受 `E0 00` 并拒绝 5.0 属性/非默认原因码；默认 `encode_disconnect()` 仍逐字节 `E0 00`）、`validate_disconnect_properties_for_sender` / `encode_disconnect_v5_for` / `decode_disconnect_v5_for`（方向与适用限制、CONNECT 上下文 SEI=0 规则）。
  - 旧的 `encode_disconnect_v5_with_session_expiry` / `decode_disconnect_v5_session_expiry`（0.7.3）与 `protocol/reason_codes.mbt` 白名单分类保持不变；不改 `decode_packet` 与 3.1.1 既有字节/公开签名。
- 白盒 7 条：`protocol/disconnect_v5_test.mbt`，覆盖全部 29 个合法原因码与发送方方向、RL=0/1/≥2 形态、0x11/0x1C/0x1F/0x26 单独与组合、User Property 多条保序、重复/未知/截断/非法 UTF-8/NUL、level 4 拒绝、默认字节不变与方向/适用限制。
- 真实链路示例与 harness：`examples/live_mqtt5_disconnect`、`scripts/check_mqtt5_disconnect.py`（真实 **Mosquitto 2.1.4**，不使用桩 broker）。
- CI：`.github/workflows/ci.yml` 的 `mqtt5-interop` 增加 `moon build examples/live_mqtt5_disconnect --target native`、运行脚本与摘要行 grep step，failure artifact 增加 `/tmp/mqtt5-disconnect.log`。

## 验收命令与结果

逐条日志在 `logs/`：

| # | 命令 | 结果 | 说明 |
|---|---|---|---|
| 01 | `moon fmt --check` | PASS（exit 0） | 格式化检查 |
| 02 | `moon check --target all --deny-warn` | PASS（exit 0） | 四后端 0 警告 |
| 03 | `moon test --target native` | PASS 529/529 | 0.7.25 的 522 + 7 |
| 04 | `moon test --target wasm` | PASS 455/455 | 448 + 7 |
| 05 | `moon test --target wasm-gc` | PASS 444/444 | 437 + 7 |
| 06 | `moon test --target js` | PASS 446/446 | 439 + 7（Node 在 PATH 中运行） |
| 07 | `python scripts/check_mqtt5_disconnect.py` | PASS | `MQTT5_DISCONNECT executed=65 passed=65 skipped=0 failed=0`，真实 Mosquitto 2.1.4 + 本地 TCP 抓包逐字节断言 |
| 08 | `python scripts/check_mqtt5_connack_capabilities.py` | PASS | 回归：`MQTT5_CONNACK_CAPABILITIES executed=60 passed=57 skipped=3 failed=0` |
| 09 | `python scripts/check_mqtt5_connack_params.py` | PASS | 回归：`MQTT5_CONNACK_PARAMS executed=23 passed=23 failed=0` |
| 10 | `powershell -NoProfile -ExecutionPolicy Bypass -File scripts/check-release.ps1` | PASS | `release consistency OK: Duckweed/moon-mqtt@0.7.26 [README.md, README_EN.md]` |

## 真实链路（`logs/07-mqtt5-disconnect.log`）

harness 启动真实 Mosquitto 2.1.4（`allow_anonymous true`、`persistence false`），在客户端与 broker 之间插入**本地 TCP 透明抓包转发器**（wire tap，只逐字节转发并记录客户端→broker 方向，不解析/不改写，**不是桩对端**；broker 仍是真实 Mosquitto 2.1.4），对四个 profile 逐一运行 `examples/live_mqtt5_disconnect`：

| profile | CONNECT | DISCONNECT 线上字节（逐字节断言） | 解码结果 |
|---|---|---|---|
| `minimal` | 5.0，无 SEI | `E0 00` | reason 0x00，无属性 |
| `reason_only_will` | 5.0，无 SEI | `E0 01 04` | reason 0x04（Client only），RL=1 无属性长度 |
| `session_expiry` | 5.0，SEI=60 | `E0 07 00 05 11 0000001E` | reason 0x00，0x11=30 |
| `full_props` | 5.0，SEI=60 | `E0 1B 00 19 11 0000001E 1F 0003 627965 26 0001 6B 0001 31 26 0001 6B 0001 32` | reason 0x00，0x11=30，0x1F="bye"，User Property (`k`,`1`)、(`k`,`2`) 保序 |

每个 profile 的断言：客户端退出码 0；输出 `PROFILE`/`CONNECT_SENT`/`CONNACK_ACCEPTED`/`DISCONNECT_REASON`/`DISCONNECT_FRAME`/`DISCONNECT_DECODED`/`DISCONNECT_SENT`/`BROKER_CLOSED eof=true`/`DONE`；抓包转发器记录到的客户端→broker 字节恰好是 CONNECT + DISCONNECT 两帧（逐帧解析）且 DISCONNECT 帧十六进制与期望逐字节相等；broker `-v` 日志有 `New client connected ... as moon-mqtt5-disc-<profile> (p5, c1, k30)`、`Sending CONNACK ... (0, 0)`、`Received DISCONNECT from ...`、`Client ... [addr] disconnected.`，且全日志无 `protocol error`；示例观察到 broker 在 DISCONNECT 后关闭 TCP（`TCP read: EOF`）。

方向规则与本机编码断言（示例 `DIRECTION` / `SERVER_REDIRECT_FRAME` 行，harness 核对）：

- `DIRECTION reason_0x04_from_server rejected error="disconnect reason code 0x04 is client-only"`
- `DIRECTION reason_0x8b_from_client rejected error="disconnect reason code 0x8b is server-only"`
- `DIRECTION session_expiry_from_server rejected error="session expiry interval must not be sent on a disconnect by the server"`
- `DIRECTION server_reference_from_client rejected error="server reference can only be sent by the server"`
- `DIRECTION server_reference_wrong_reason rejected error="server reference requires disconnect reason code 0x9C or 0x9D"`
- `DIRECTION client_session_expiry_after_zero_connect rejected error="session expiry interval on disconnect must be 0 when connect session expiry interval was 0"`
- `DIRECTION server_reference_use_another_server allowed`
- `DIRECTION client_session_expiry_with_matching_connect allowed`
- `SERVER_REDIRECT_FRAME hex=e0089c061c000362616b covered_by=whitebox sandbox_only=true`

Server Reference（0x1C）按规范仅 Server 在 0x9C/0x9D 时携带，Client 探针**不向真实 broker 发送**该帧；其精确帧字节与方向/适用限制由上述本机编码断言与白盒覆盖。broker 内部是否记录或执行某个原因码/属性不可观测，示例打印 `BOUNDARY real_broker_records_disconnect_reason_or_properties=false server_redirect_frame_sent_to_broker=false covered_by=whitebox`，本证据不宣称覆盖 broker 内部行为。

## 边界与未验证

- 只在显式 5.0 层承载：`protocol/disconnect_v5.mbt`（0xE0 编解码与方向/适用限制校验）；未接入 3.1.1 `client/` / `core/` / `browser/` / `async/` 高层默认路径，不改 `decode_packet` 与既有 3.1.1 签名/字节。
- 默认 3.1.1 `encode_disconnect()` 仍逐字节输出 `E0 00`；level 4 的 `encode_disconnect_at_level` / `decode_disconnect_at_level` 只接受默认形态并拒绝 5.0 属性/非默认原因码。
- 真实 Mosquitto 2.1.4 验证四个合法 Client profile 被接受并正常关闭连接，以及客户端→broker 线上字节逐字节相等；broker 内部对原因码/属性的记录或执行不可观测，不做宣称。
- 0x1C Server Reference 的真实 Server→Client 链路未构造（本仓探针是 Client）；仅白盒与本机编码断言覆盖。
- 不扩展其它报文属性、不做全量 reason code/属性一次性铺开；不改已发布 0.7.25 的 CHANGELOG 历史段与历史证据；远端 CI 待 push 后触发。
