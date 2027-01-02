# Changelog

本项目遵循 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/) 与 [语义化版本](https://semver.org/lang/zh-CN/)。

## [0.7.27] - 2027-01-02

**0.7.26 的 CI harness 兼容性修复版**：0.7.26 已发布并推送 tag `v0.7.26` 与 Mooncakes 0.7.26，但 GitHub Actions CI run `53289622107` 的 `mqtt5-interop` job 因 Ubuntu runner 的 Mosquitto 2.0.22 正常断开日志行 `Client <id> disconnected.`（无 `[addr]` 地址段）与 `scripts/check_mqtt5_disconnect.py` 旧正则 `Client <id> \[[^\]]+\] disconnected\.` 不兼容而失败（`MQTT5_DISCONNECT executed=65 passed=61 failed=4`），因此未创建 GitHub Release。0.7.27 仅修复该 harness 兼容性并补建 Release；协议实现、公开 API、MoonBit 源文件、协议/字节行为与白盒测试期望与 0.7.26 完全一致（四后端测试数保持 native 529 / wasm 455 / wasm-gc 444 / js 446），不改写 `[0.7.26]` 历史段与旧证据。

### 修复

- `scripts/check_mqtt5_disconnect.py`：
  - 正常断开日志匹配改为 `Client <id>(?: \[[^\]]+\])? disconnected\.`，同时兼容 Mosquitto 2.1.4（带地址段）与 Mosquitto 2.0.22（无地址段），仍精确锚定 client_id；不放宽 `Received DISCONNECT from`、线上逐字节抓包、broker 连接/`p=5` 或 protocol error 等任何其它断言。
  - 新增 `--self-test-log-format` 合成日志自检：验证 2.1.4/2.0.22 两种格式均匹配，其它 client_id、其它 client_id 前缀、缺少 `disconnected.`、缺句点、仅 `Received DISCONNECT` 的行不会误匹配（`MQTT5_DISCONNECT_LOG_FORMAT_SELF_TEST executed=7 passed=7 failed=0`）。
  - 摘要输出打印检测到的 `mosquitto version` 与 `MQTT5_DISCONNECT_BROKER mosquitto_version=...`，便于定位环境差异；本机 Mosquitto 2.1.4 全量 harness 仍为 `MQTT5_DISCONNECT executed=65 passed=65 skipped=0 failed=0`。
- 新增证据 `docs/evidence/2027-01-02-mqtt5-disconnect-ci-fix/`（CI 失败摘要与 Mosquitto 2.0.22 日志格式说明、本地 2.1.4 运行输出、日志格式自检输出、四后端测试摘要、相邻 harness 回归、`check-release.ps1` 与发布后干净安装输出）。
- `moon.mod` 版本更新为 0.7.27；README/README_EN/DELIVERY/ROADMAP 同步当前版本锚点与测试数。本版只改 harness/CI 兼容性与发布文档；不改任何 `.mbt` 源文件、不增删 MoonBit 测试、不改 3.1.1 默认路径、不改已发布 0.7.26 的 tag/提交/Mooncakes 包与历史证据。

## [0.7.26] - 2027-01-02

**M5.3 第十六段 MQTT 5.0 DISCONNECT 完整语义**：0.7.25 已发布快照与 3.1.1 默认路径/协议字节不变；在显式 5.0 层按 §3.14 实现 DISCONNECT（0xE0）的 Reason Code、属性与方向/适用限制，新增白盒、真实 Mosquitto 2.1.4 链路（含本地 TCP 抓包逐字节断言）与证据。

### 新增

- 新增 M5.3 第十六段 MQTT 5.0 DISCONNECT 完整语义（0.7.26）：
  - `protocol/disconnect_v5.mbt`：按 §3.14 / §3.14.2.1 表 3-10 / §3.14.2.2 / §4.11 实现 0xE0 5.0 编解码——RL=0 最小形态 `E0 00`、RL=1 仅原因码（无属性长度）、RL≥2 带 Property Length + Properties；全部 29 个合法 Disconnect Reason Code 的名字与发送方分类（Client only 0x04；Server only 0x87/0x89/0x8B/0x8D/0x8E/0x8F/0x9A/0x9B/0x9C/0x9D/0x9E/0x9F/0xA0/0xA1/0xA2），越界/非法值精确错误；属性只允许 0x11 Session Expiry Interval、0x1C Server Reference、0x1F Reason String、0x26 User Property（可重复保序），拒绝重复/未知 id/截断/非法 UTF-8/NUL 并给精确错误文本；`DisconnectV5Properties`、`DisconnectSender` / `DisconnectReasonSender`、`encode_disconnect_properties` / `decode_disconnect_properties`、`encode_server_reference` / `decode_server_reference`、`encode_disconnect_v5` / `decode_disconnect_v5`、`encode_disconnect_at_level` / `decode_disconnect_at_level`（level 4 只接受 `E0 00`，拒绝 5.0 属性与非默认原因码）、`validate_disconnect_reason_for_sender` / `validate_disconnect_properties_for_sender` / `encode_disconnect_v5_for` / `decode_disconnect_v5_for`（表 3-10 发送方方向、Server MUST NOT 发 0x11 [MQTT-3.14.2-2]、0x1C 仅 Server 在 0x9C/0x9D 时携带 [§4.11]、CONNECT SEI=0 时 Client 不得设非零 [§3.14.2.2.2]）；默认 3.1.1 `encode_disconnect()` 仍逐字节输出 `E0 00`，旧 `encode_disconnect_v5_with_session_expiry` / `decode_disconnect_v5_session_expiry` 行为不变，不改 `decode_packet`。
  - 白盒 7 条（四后端）：`protocol/disconnect_v5_test.mbt` 覆盖全部 29 个合法原因码与发送方、RL=0/1/≥2 形态、0x11/0x1C/0x1F/0x26 单独与组合、User Property 多条保序、重复/未知/截断/非法 UTF-8/NUL、level 4 拒绝、默认字节不变与方向/适用限制；四后端测试数 native 529 / wasm 455 / wasm-gc 444 / js 446（0.7.25 已发布快照仍为 522/448/437/439）。
  - 真实链路：新增 `examples/live_mqtt5_disconnect` 与 `scripts/check_mqtt5_disconnect.py`（真实 **Mosquitto 2.1.4**，不使用桩 broker）：四个 profile（`minimal` 发 `E0 00`、`reason_only_will` 发 `E0 01 04`、`session_expiry` 在 CONNECT SEI=60 后发 `E0 07 00 05 11 0000001E`、`full_props` 发 `E0 1B 00 19 ...` 含 0x11=30 + 0x1F="bye" + 两条 0x26 User Property）均验证 broker 接受、`Received DISCONNECT from` 与正常 `disconnected.`、无 protocol error；客户端与 broker 之间插入本地 TCP 透明抓包转发器（wire tap，非桩对端），逐帧断言客户端→broker 只有 CONNECT 与 DISCONNECT 两帧且 DISCONNECT 线上字节与期望十六进制逐字节相等；`MQTT5_DISCONNECT executed=65 passed=65 skipped=0 failed=0`，证据 `docs/evidence/2027-01-02-mqtt5-disconnect/`；方向规则与 Server Reference 帧 `E0 08 9C 06 1C 00 03 62 61 6B` 由示例 DIRECTION/SERVER_REDIRECT_FRAME 行与白盒覆盖；broker 内部是否记录/执行原因码或属性不可观测（示例打印 `BOUNDARY real_broker_records_disconnect_reason_or_properties=false server_redirect_frame_sent_to_broker=false covered_by=whitebox`，未宣称覆盖）。
  - CI：`mqtt5-interop` 增加 `moon build examples/live_mqtt5_disconnect --target native`、运行脚本与摘要行 grep step，failure artifact 增加 `/tmp/mqtt5-disconnect.log`；既有断言未改。
  - `moon.mod` 版本更新为 0.7.26；只在显式 5.0 层承载，未接入 3.1.1 `client/`/`core/`/`browser/`/`async/` 高层默认路径，不改 `decode_packet` 与已发布 0.7.25 段落或历史证据。

## [0.7.25] - 2027-01-02

**M5.3 第十五段 MQTT 5.0 CONNACK 服务器能力/限制标志**：0.7.24 已发布快照与 3.1.1 默认路径/协议字节不变；在显式 5.0 层新增 CONNACK 五个能力/限制属性（Maximum QoS 0x24、Retain Available 0x25、Wildcard Subscription Available 0x28、Subscription Identifiers Available 0x29、Shared Subscription Available 0x2A）。

### 新增

- 新增 M5.3 第十五段 MQTT 5.0 CONNACK 服务器能力/限制标志（0.7.25）：
  - `protocol/connack_capabilities_v5.mbt`：按 §3.2.2.3.4 / §3.2.2.3.5 / §3.2.2.3.11 / §3.2.2.3.12 / §3.2.2.3.13 实现五个 Byte 属性（0x24/0x25/0x28/0x29/0x2A）的编解码与精确错误文本（Maximum QoS 只允许 0/1，重复/截断/越界/非 0-1/未知 id 拒绝）；`ConnackCapabilitiesV5Properties`、`encode_connack_capabilities_properties`（固定输出顺序 0x24→0x25→0x28→0x29→0x2A）、严格与混合属性段解码（混合段额外跳过既有 0x11/0x19/0x21/0x22/0x27 与 0x12/0x13，不猜其它 id）、整帧 `decode_connack_capabilities_frame`；`protocol/connack_assignment_v5.mbt` 与 `protocol/flow_control.mbt` 的混合跳过表同步加入五项（`protocol/flow_control_test.mbt` 的未知 id 断言改用真正未知的 0x30，语义未放宽）。
  - `session/connack_capabilities_v5.mbt`：`ConnackCapabilitiesV5` 把属性落成出站策略（默认 Maximum QoS 2、四个 Available=true；缺席按规范折算）；`from_properties` 拒绝非法值；`check_publish_qos` / `check_publish_retain` / `check_publish`、`check_wildcard_subscription`、`check_shared_subscription`、`check_subscription_identifier`、`check_subscribe` 给出精确拒绝原因；纯策略判定，调用方在发送前执行，不改编码器与 `decode_packet`。
  - 白盒 10 条（四后端）：`protocol/connack_capabilities_v5_test.mbt` 6 条 + `session/connack_capabilities_v5_test.mbt` 4 条；四后端测试数 native 522 / wasm 448 / wasm-gc 437 / js 439（0.7.24 已发布快照仍为 512/438/427/429）。
  - 真实链路：新增 `examples/live_mqtt5_connack_capabilities` 与 `scripts/check_mqtt5_connack_capabilities.py`（真实 **Mosquitto 2.1.4**，不使用桩）：`default`、`max_qos 1 + retain_available false`、`max_qos 0 + retain_available false` 三个 profile 解码 CONNACK 原始能力属性并输出策略判定（`MQTT5_CONNACK_CAPABILITIES executed=60 passed=57 skipped=3 failed=0`）；0x28/0x29/0x2A 的 0 值在 Mosquitto 2.1.4 无配置项（候选键均报 `Unknown configuration variable`），如实记 SKIP 并由白盒覆盖；证据 `docs/evidence/2027-01-01-mqtt5-connack-capabilities/`；CI `mqtt5-interop` 增加 build/run/grep step 与 failure artifact `/tmp/mqtt5-connack-capabilities.log`。

### 边界

- `moon.mod` 版本更新为 0.7.25；只在显式 5.0 层承载，未接入 3.1.1 `client/`/`core/`/`browser/`/`async/` 高层默认路径，不改 `decode_packet` 与已发布 0.7.24 段落。

## [0.7.24] - 2027-01-01

**季度收口与 M5.3 第十四段小切片（2027-01-01）**：0.7.23 已发布快照与 3.1.1 默认路径/协议字节不变；在季度收口文档、验收证据与 harness 跨平台兼容修复之外，新增 MQTT 5.0 CONNACK 服务端分配/下发连接参数（Assigned Client Identifier 0x12 / Server Keep Alive 0x13）垂直切片。

### 新增与修复

- 新增 M5.3 第十四段 MQTT 5.0 CONNACK 服务端分配/下发连接参数（0.7.24）：
  - `protocol/connack_assignment_v5.mbt`：按 §3.2.2.3.7 / §3.2.2.3.14 实现 Assigned Client Identifier（0x12，UTF-8 Encoded String，空串/重复/截断/非法 UTF-8/NUL 精确错误）与 Server Keep Alive（0x13，Two Byte Integer 0..65535，越界/重复/截断精确错误）编解码；`ConnackAssignmentV5Properties`、`encode_connack_assignment_properties` / `decode_connack_assignment_properties`（严格只认 0x12/0x13）、`decode_connack_assignment_mixed`（混合 CONNACK 属性段跳过本仓已实现的 0x11/0x19/0x21/0x22/0x27，不猜其它 id）、`decode_connack_assignment_frame`；`protocol/connect.mbt` 增加 `ConnectPacket::with_client_id` 增量方法（默认与旧输出逐字节不变）。
  - `session/connack_params_v5.mbt`：`ConnectParamsV5Session`（`AwaitingConnack` / `Ready` / `Rejected`）把 0x12/0x13 落成连接参数语义——空 ClientID 连接的接受 CONNACK 必须带非空 0x12 并采纳为当前 Client Identifier，`reconnect_packet` 构造的重连 CONNECT 使用分配值；Server Keep Alive 覆盖本次请求值并暴露 `effective_keep_alive` / `ping_due_ms`（与 `core/keep_alive.mbt` 半周期阈值一致），重连沿用生效值；缺失 0x12、非空 ClientID 收到 0x12、拒绝 CONNACK 携带 0x12/0x13、阶段错误与畸形帧精确拒绝且不污染状态。
  - 白盒 9 条（四后端）：`protocol/connack_assignment_v5_test.mbt` 5 条 + `session/connack_params_v5_test.mbt` 4 条；四后端测试数 native 512 / wasm 438 / wasm-gc 427 / js 429（0.7.23 已发布快照仍为 503/429/418/420）。
  - 真实链路：新增 `examples/live_mqtt5_connack_params` 与 `scripts/check_mqtt5_connack_params.py`（真实 **Mosquitto 2.1.4**，`max_keepalive 10`，不使用桩）：空 ClientID（Clean Start=1）+ Keep Alive=60 的 5.0 CONNECT 收到 Assigned Client Identifier（`auto-...`）与 Server Keep Alive=10；重连以分配 ClientID 与生效 Keep Alive=10 建立（broker `-v` 日志两次同一分配 ID，`k60`→`k10`），第二次 CONNACK 不再带 0x12/0x13；23 项检查 `MQTT5_CONNACK_PARAMS executed=23 passed=23 failed=0`，证据 `docs/evidence/2027-01-01-mqtt5-connack-params/`；CI `mqtt5-interop` 增加 build/run/grep step 与 failure artifact `/tmp/mqtt5-connack-params.log`。
- 新增季度最终验收证据 `docs/evidence/2027-01-quarter-final/`（`README.md`、`00-summary.txt`、`logs/01–36`）：2027-01-01 本机复跑 `moon fmt --check`、`moon check --target all --deny-warn`、四后端 `moon test`（503/429/418/420）、3.1.1 真实互操作（`MOSQUITTO_INTEROP executed=19 core=10 will=5 recovery=4 skipped=0`、`WEBSOCKET_INTEROP executed=1 ws=1`、CLI loopback、codec baseline）、15 个 MQTT 5.0 harness、async 两项、TLS/mTLS 探针与 Mosquitto mqtts 互操作、browser E2E、`check-release.ps1` 与干净目录 `moon add Duckweed/moon-mqtt@0.7.23` + `moon check`；Windows 上 `SIGNAL_GRACEFUL_EXIT` 与真实控制台 Ctrl+C 如实记为 SKIP/已知限制。
- `scripts/check_mosquitto_interop.py`：`current_user()` / `verify_writable()` / `_proc_uid_gid()` 改用 `_process_uid()` / `_process_gid()` 兼容回退（无 `os.getuid()` 的平台如 Windows 返回 0，POSIX 输出与行为不变），使 3.1.1 完整 19/19 场景可在 Windows 本地复跑（修复前前 18 个 PASS 后在 R2-C 持久化目录准备阶段因 `AttributeError: os.getuid` 退出）；断言未放宽。
- 文档校准：`docs/QUARTERLY-2026-11_2027-01.md` 以 git 实测刷新基线（`350f772`，58 提交；tag `v0.3.3`=`1520b577`，57 提交）与 0.7.23 已发布快照（`951b554`，333 提交，503/429/418/420，Release 505362091，CI run 52968329823 12/12），补齐季末验收结果、Proposal 逐项对照、建议快照与已知限制，并把 0.7.23 之后的0.7.24 改动单列；`README.md` / `README_EN.md` 补齐 0.7.23 AUTH 边界与 CI 矩阵口径；`ROADMAP.md`、`docs/ARCHITECTURE.md`、`docs/INTEROPERABILITY.md`、`DELIVERY.md` 同步过时版本/测试数/MQTT 5.0 与 CLI TLS 状态。已发布版本 CHANGELOG 段未改。

### 边界

- 本轮未改 `moon.mod` 版本（仍 0.7.23）；未执行 push / tag / publish / Release / 远端 CI。
- `moon publish` 未重跑（本轮外部动作约束）；以已发布 0.7.23 的干净目录消费者检查替代重新发布校验。
- Windows 上 POSIX 信号优雅退出（`SIGNAL_GRACEFUL_EXIT skipped=1 reason=windows-no-console-ctrlc`）与真实控制台 Ctrl+C（`WINDOWS_CONSOLE_CTRLC probe=0 cli=skipped`）未验证，不计 PASS。
- M5.3 第十四段只覆盖显式 5.0 层：`protocol/connack_assignment_v5.mbt` 编解码 + `session/connack_params_v5.mbt` 的 `ConnectParamsV5Session` 负责采纳 0x12 并在 `reconnect_packet` 使用分配 ClientID、把 0x13 落成 `effective_keep_alive` / `ping_due_ms` 与重连 Keep Alive；未接入 3.1.1 `client/` / `core/` / `browser/` / `async/` 高层默认路径；不假设 broker 分配 ID 的具体格式；真实 Mosquitto 2.1.4 验证接受路径，畸形/重复/拒绝/阶段错误由白盒覆盖；未扩展其余 5.0 属性。

## [0.7.23] - 2026-12-31

**为什么发这一版**：落地 **M5.3 第十三段 MQTT 5.0 AUTH（0xF0）与增强认证路径**：AUTH 报文编解码与按级别入口、CONNECT/CONNACK 的 Authentication Method 0x15 / Authentication Data 0x16、纯计算增强认证状态机 `AuthV5Session`；不改既有 3.1.1 默认路径、公开签名与协议字节。

### 新增与变更

- 新增 `protocol/auth_v5.mbt`：AUTH 报文（0xF0）编解码与按级别入口（`encode_auth_v5` / `decode_auth_v5` / `encode_auth_at_level` / `decode_auth_at_level`）。§3.15.2.1 表 3-11 Reason Code 仅 0x00 Success / 0x18 Continue authentication / 0x19 Re-authenticate，越界与非法值精确错误；§3.15.2.2 Properties 支持 0x15 Authentication Method（AUTH 报文必须出现且最多一次，omit/重复按 §3.15.2.2.2 拒绝）、0x16 Authentication Data（binary，最多一次）、0x1F Reason String（最多一次）、0x26 User Property（可重复保序）；RL=0 最小成功形态 `F0 00` 接受，RL=1 精确拒绝，截断/长度不匹配/未知 id/非法 UTF-8/NUL 都有精确错误文本。另提供 `encode_auth_properties` / `decode_auth_properties`、`decode_connection_authentication_properties`、`decode_connack_authentication_properties`、`decode_connect_authentication_properties`。
- 扩展 `protocol/connect.mbt`：`ConnectPacket` 新增增量字段 `authentication_method : String?` / `authentication_data : Array[Int32]?` 与 `with_authentication_method` / `with_authentication_data`（默认 None，既有 3.1.1/5.0 输出逐字节不变）；level 5 CONNECT 在既有属性之后按 0x15 → 0x16 顺序写入，level 4 带任一属性 abort，Authentication Data 缺 Authentication Method abort；CONNACK 通过 `decode_connack_at_level` 属性段 + `decode_connack_authentication_properties` 解码。
- 新增 `session/auth_v5.mbt`：`AuthV5Session` 增强认证纯计算状态机（`AwaitingConnack` / `ContinueRequired` / `AwaitingServer` / `Authenticated` / `Rejected`；`on_auth` / `on_auth_frame` 处理 AUTH 0x18 Continue、0x19 Re-authenticate、0x00 Success；`respond_continue` 发客户端 AUTH 0x18；`start_reauthentication` 发 AUTH 0x19；`on_connack` 处理成功/拒绝并进入正常流程；方法名不匹配、阶段错误、拒绝后冻结与畸形帧精确拒绝，按 §4.12.0-5 要求每个 AUTH 与成功 CONNACK 带同一 Authentication Method）。
- 白盒 11 条（四后端）：`protocol/auth_v5_test.mbt` 7 条（最小形态/Reason Code 表与错误文本/属性顺序与往返/重复、截断、未知 id、非法 UTF-8、NUL/RL 边界与 level 4 拒绝/CONNECT 5.0 0x15+0x16 字节与默认不变/CONNACK 认证属性解码）与 `session/auth_v5_test.mbt` 4 条（初始 0x18→0x18→CONNACK 成功、重新认证 0x19→0x18→0x00 成功、收到 0x19 与省略 method 拒绝、方法 mismatch/阶段错误/拒绝冻结/畸形帧）。四后端测试数 native 503 / wasm 429 / wasm-gc 418 / js 420。
- 真实链路与测试夹具：新增 `examples/live_mqtt5_auth`、`scripts/check_mqtt5_auth.py`，并扩展 `scripts/stub_broker_311.py --v5-auth`。真实 **Mosquitto 2.1.4** 默认配置对 CONNECT 0x15/0x16 返回 **CONNACK 0x8C Bad authentication method** 并断连（原始帧 `2003008c00`，broker 日志 `(0, 140)` / `bad AUTH method`），不伪造认证成功；AUTH 0x18/0x19/0x00 完整交换由测试桩夹具验证（**桩不是可互操作对端**），摘要 `MQTT5_AUTH executed=38 passed=38 failed=0`，证据 `docs/evidence/2026-12-31-mqtt5-auth/`。CI `mqtt5-interop` 增加构建/运行/grep step 与 failure artifact `/tmp/mqtt5-auth.log`。
- 文档同步：`moon.mod` 0.7.23；`CHANGELOG.md`；`README.md` / `README_EN.md`；`ROADMAP.md`；`docs/MQTT5_SCOPE.md`；`docs/MQTT5_COVERAGE.md`；`docs/QUARTERLY-2026-11_2027-01.md`；`DELIVERY.md`；`CONTRIBUTION.md`。

### 边界

- `decode_packet` 仍只做 3.1.1 入站分发，AUTH 没有接入 3.1.1/core 路径；5.0 AUTH 只走 `protocol/auth_v5.mbt` 与 `session/auth_v5.mbt` 的显式入口，高层客户端仍只发级别 4。
- 真实链路只验证 Mosquitto 2.1.4 默认拒绝行为；没有真实增强认证插件对端，完整 AUTH 0x18/0x19/0x00 往返仅由 `scripts/stub_broker_311.py --v5-auth` 测试夹具验证（不是可互操作对端）。认证算法语义（SCRAM/Kerberos 等）与 broker 认证插件不在本仓范围。
- 未改既有 3.1.1 默认路径、公开 API 签名（仅新增 `AuthV5Properties` / `AuthV5Session` / `ConnectPacket` 增量字段与函数）、协议编码字节、既有测试与 CI 断言；未改申报书 / 参赛材料与 `moon-mqtt-季度Proposal.md` 原文；不放宽断言、未用 `|| true`、未删旧证据。

## [0.7.22] - 2026-12-31

**为什么发这一版**：补齐 2026 年 1 月待办的两项重连 / 断线边界——重连期间订阅恢复与在途重放 / 重订的并发顺序、断线多次的计数语义；把 browser 的 `MAX_RECONNECT=3` 计数抽到四后端可测的纯计算 `core.ReconnectPolicy`，并修掉 async 胶水层在 `CONNACK(session_present=1)` 与入站 PUBLISH 同批到达时重放帧排在自动 PUBACK 之后的顺序问题。不改既有 3.1.1 默认路径、公开签名、协议字节与既有测试 / CI 断言。

### 新增与修复

- 新增 `core/reconnect_policy.mbt`：`ReconnectPolicy` 纯计算状态机（连续失败最多 `max_attempts()=3`；`on_connected()` 返回是否由自动重连恢复并把计数归零；`on_closed(manual_close)` 返回下一次重试序号 1..3 或 0，主动断开不扣配额；`on_manual_connect()` 重置完整配额）。`browser/browser.mbt` 的 JS 胶水层改为调用导出的 `browser_ws_opened()` / `browser_ws_closed(manual)`，不再在 JS 里另存 `reconnectAttempts` / `MAX_RECONNECT`；`docs/demo/browser-demo.js` 与 `.map` 同步重建。
- 新增边界测试：`core/reconnect_policy_test.mbt` 3 条（连续 3 次失败到上限后停止、成功连接归零、主动断开不扣配额且手动重新连接重置）；`core/reconnect_boundary_test.mbt` 4 条（`session_present=1` 在途按原序重放不重订且新控制报文 pid 不撞号、`session_present=0` 粘包时重订帧排在自动 PUBACK 之前且后续控制报文跳过重订 pid、断线期间 `unsubscribe` 被忽略并保留重订、未 SUBACK 的挂起订阅不参与 `session_present=1` 重放）；`async/reconnect_boundary_test.mbt` 5 条（`session_present=1` 重放排在新 subscribe / unsubscribe 之前、`session_present=0` 重订排在新 subscribe / publish 之前、同批 `CONNACK(session_present=1)` + 入站 PUBLISH 重放排在自动 PUBACK 之前、Connecting 窗口的 subscribe / publish / unsubscribe 被忽略、连续两次 `reconnect()` 在途只重放一次）；`browser/reconnect_wbtest.mbt` 2 条（js 后端，验证 `browser_ws_opened` / `browser_ws_closed` 接线与无活动连接时的惰性返回）。
- 修复 `async/async.mbt` 的 `feed_bytes` 顺序：先处理事件（含 `session_present=1` 在途重放）再追加 `core.feed` 的自动应答字节；同一次 feed 里 CONNACK 与入站 PUBLISH 粘包时，重放帧排在自动 PUBACK / PUBREC 之前，与 `browser/` 胶水层一致（回归测试 `async reconnect replay precedes auto puback from same feed`）。
- 四后端测试数：native 492 / wasm 418 / wasm-gc 407 / js 409（较 0.7.21 的 480/406/395/395，四后端各加 12 条 core + async 白盒，js 另加 2 条 browser 专属白盒）。
- 证据：`docs/evidence/2026-12-31-reconnect-boundary/`（`README.md` 与 `01-reconnect-boundary.log`：四后端 492/418/407/409、browser E2E PASS、check-release 一致）。
- 文档同步：`moon.mod` 0.7.22；`CHANGELOG.md`；`README.md` / `README_EN.md`（版本状态、近期版本要点、测试规模、浏览器重连计数与重连边界）；`ROADMAP.md`；`docs/ARCHITECTURE.md`（browser 重连计数在 `core.ReconnectPolicy`）；`docs/QUARTERLY-2026-11_2027-01.md`（§五第 1、2 项勾选完成，第 3–5 项保留待办）；`DELIVERY.md` / `CONTRIBUTION.md` / `docs/MQTT5_SCOPE.md` / `docs/MQTT5_COVERAGE.md` 版本锚点与测试数同步。

### 边界

- 重连 / 断线计数口径：连续失败最多 3 次（每次断线后 1 秒重试）、连接成功（WS onopen）归零、主动断开不扣配额、达到上限后的断线不再自动重试、手动重新 `connect` 重置配额。真实无头浏览器 E2E 仍只覆盖一次断开 / 重连（`#1` + 自动重订）；多次失败 / 上限 / 手动断开由 `core/reconnect_policy_test.mbt`（四后端）与 `browser/reconnect_wbtest.mbt`（js）覆盖。
- 重连会话边界：`session_present=1` 只重放未完成握手的 PUBLISH(DUP)/PUBREL（按原始发送序）而不重订；`session_present=0` 清空旧在途 / 入站 QoS2 去重 / 挂起订阅，并按本地订阅表自动重订（同批入站帧的自动 PUBACK 排在其后）；未收到 SUBACK 的挂起订阅不会在 `session_present=1` 时重放，也不进入本地订阅表；Connecting 状态下的 subscribe / publish / unsubscribe 被忽略且不产生字节（与既有文档口径一致）。
- 未改既有 3.1.1 默认路径、公开签名（仅新增 `ReconnectPolicy` 与 `browser_ws_opened` / `browser_ws_closed` 增量 API）、协议编码字节、既有测试与 CI 断言；未改申报书 / 参赛材料与 `moon-mqtt-季度Proposal.md` 原文；不放宽断言、未用 `|| true`、未删旧证据。

## [0.7.21] - 2026-12-31

**为什么发这一版**：补齐 async 真实 QoS 2 链路：新增 native `examples/async-qos2` 与真实 Mosquitto 2.1.4 验收脚本，覆盖出站/入站 QoS2 往返与 `session_present=1` 重连 `DUP=1` QoS2 PUBLISH 重放；不改既有同步 API、公开签名、协议编码、3.1.1 行为、既有测试与 CI 断言。

### 新增与变更

- 新增 `examples/async-qos2`（native）：用 `moonbitlang/core/async/socket` 的 `Tcp` 驱动 `async.AsyncClient`，连真实本机 Mosquitto 2.x：订阅方（`clean_session=true`）订阅 `moon/async/qos2/#` QoS2；发布方（`clean_session=false`）完成正常 QoS2 PUBLISH→PUBREC→PUBREL→PUBCOMP 与订阅方入站 QoS2 只派发一次并回 PUBREC→PUBREL→PUBCOMP；随后发布方发 QoS2 PUBLISH 后不等 PUBREC 直接断掉 TCP，用同一 client id（`clean_session=false`）重连，`CONNACK session_present=1` 时 `AsyncClient` 自动重放 `DUP=1` 的 QoS2 PUBLISH 并完成握手，订阅方在发布方 PUBREL 之后收到该 replay 消息并完成入站 QoS2。示例逐帧打印 `WIRE_READ`/`WIRE_WRITE`，末尾打印 `BOUNDARY broker_internal_qos2_state=not-observable`；不使用桩。
- 新增 `scripts/check_async_qos2.py`：起真实 Mosquitto 2.1.4（随机回环端口、不用桩）跑 `examples/async-qos2`，核对客户端输出、逐帧 WIRE 日志（含 `WIRE_WRITE role=publisher PUBLISH qos=2 dup=true packet_id=2`）与 broker 日志（`(d1, q2, ... 'moon/async/qos2/replay')`、CONNACK `(1, 0)`），43 项检查，摘要 `ASYNC_QOS2 executed=43 passed=43 failed=0`，证据 `docs/evidence/2026-12-31-async-qos2/`。
- CI `mqtt5-interop` 增加 `moon build examples/async-qos2 --target native`、运行脚本与 `grep -qF -- "ASYNC_QOS2 executed=43 passed=43 failed=0"` step，failure artifact 加入 `/tmp/async-qos2.log`；既有 12 个 job 断言未改。
- 无新增 `.mbt` 单测：既有 `async/async_qos2_test.mbt` 3 条继续覆盖离线状态推进，四后端测试数保持 native 480 / wasm 406 / wasm-gc 395 / js 395；本版新增真实链路检查 43 项。
- 文档同步：moon.mod 0.7.21、README/README_EN（版本、异步示例小节）、DELIVERY、CONTRIBUTION、ROADMAP、docs/MQTT5_SCOPE.md、docs/MQTT5_COVERAGE.md、docs/QUARTERLY-2026-11_2027-01.md（异步双外观残存边界更新为真实 QoS2 链路已覆盖；保留 broker 内部状态不可观测边界）。

### 边界

- 未改既有同步 API、公开签名、协议编码字节与 3.1.1 行为；未改既有测试与 CI 断言；未改申报书/参赛材料与 `moon-mqtt-季度Proposal.md` 原文；不放宽断言、未用 `|| true`、未删旧证据。
- broker 内部 QoS2 去重表、持久会话内部状态与重传定时器不可观测（示例 BOUNDARY 行），只按线上帧、broker `-v` 日志与客户端事件核对，不宣称覆盖；未验证真实 broker 对 QoS2 重传定时器/重复 PUBREL 的行为（5.0 QoS2 路径另见 `docs/evidence/2026-12-31-mqtt5-qos2/`）。
- M5.3 其余项（AUTH、共享订阅、认证类属性、其余属性/原因码等）仍未做。

## [0.7.20] - 2026-12-31

**为什么发这一版**：补齐季度 Proposal「同步/异步双外观」的最后两块——`examples/async-pubsub` 最小真实 TCP 示例与 async 侧 QoS 2 白盒测试；不改既有同步 API、公开签名与 3.1.1 行为，不改既有 CI 断言。

### 新增与变更

- 新增 `examples/async-pubsub`（native）：用 `moonbitlang/core/async/socket` 的 `Tcp` 驱动 `async.AsyncClient`（不持有 socket 的非阻塞外观），连真实本机 Mosquitto 2.x 走完 CONNECT → CONNACK → SUBSCRIBE（`moon/async/pubsub/#`, QoS1）→ SUBACK → PUBLISH（`moon/async/pubsub/data`, `async-pubsub-ok`, QoS1）→ 收回声并自动回 PUBACK → DISCONNECT；真实明文 TCP，不使用桩。示例只跑 QoS1 真实链路，不冒充 QoS2 真实链路已验证。
- 新增 `async/async_qos2_test.mbt` 3 条（四后端各 +3）：出站 QoS2 PUBLISH→PUBREC→待发 PUBREL→PUBCOMP 完成；入站 QoS2 首次只派发一次并自动回 PUBREC、PUBREL 前重复 PUBLISH 只重发 PUBREC、PUBREL→PUBCOMP；`session_present=1` 重连自动重放 `DUP=1` 的 QoS2 PUBLISH 并完成握手。
- 新增 `scripts/check_async_pubsub.py`：起真实 Mosquitto 2.1.4（随机回环端口、不用桩）跑 `examples/async-pubsub`，核对客户端输出与 broker 日志，摘要 `ASYNC_PUBSUB executed=17 passed=17 failed=0`，证据 `docs/evidence/2026-12-31-async-pubsub/`；CI `mqtt5-interop` 增加 `moon build examples/async-pubsub --target native`、运行脚本与 `grep -qF --` 摘要行 step，failure artifact 加入 `/tmp/async-pubsub.log`。
- 白盒测试数：四后端 native 480 / wasm 406 / wasm-gc 395 / js 395（原 477/403/392/392，各 +3）。
- 文档同步：moon.mod 0.7.20、README/README_EN（版本/示例/测试数）、DELIVERY、CONTRIBUTION、ROADMAP、docs/MQTT5_SCOPE.md、docs/MQTT5_COVERAGE.md、docs/QUARTERLY-2026-11_2027-01.md（「同步/异步双外观」改为已完成并记录残存真实链路边界）。

### 边界

- 未改既有同步 API、公开签名、协议编码字节与 3.1.1 行为；未改既有测试与 CI 断言；未改申报书/参赛材料与 `moon-mqtt-季度Proposal.md` 原文；不放宽断言、未用 `|| true`、未删旧证据。
- async QoS2 由白盒/集成状态推进测试覆盖；`examples/async-pubsub` 与 `scripts/check_async_pubsub.py` 的真实 Mosquitto 链路只验证 QoS1 回声，未单独构造真实 QoS2 链路。broker 内部状态不可观测。
- M5.3 其余项（AUTH、共享订阅、认证类属性、其余属性/原因码等）仍未做。

## [0.7.19] - 2026-12-31

**为什么发这一版**：纯文档整理版本，不改代码、协议、测试、脚本、CI 断言与证据。新增季度报告 `docs/QUARTERLY-2026-11_2027-01.md`，补充 0.7.17 提交日期误记说明，瘦身 README/README_EN 的版本状态首屏并同步 0.7.19 版本锚点；历史细节保留在 `CHANGELOG.md`。

### 文档

- 新增 `docs/QUARTERLY-2026-11_2027-01.md`：对照季度 Proposal（2026-11 – 2027-01，方向 2）逐条打勾，记录基线 0.3.3 / 58 提交 / native 107 / wasm-gc 82 与 0.7.18 时点 328 提交 / 477·403·392·392，三项必做状态、M5.1/M5.2/M5.3 第一至十二段版本与证据、不做项边界及 1 月待做清单。
- `CHANGELOG.md` [0.7.17] 段与 `PROVENANCE.md` 补充：发布提交 `c483f62` 的 author/committer 日期误记为 2026-01-05，实际发布日为 2026-12-31；tag/Release 内容不变，不改写历史提交。
- `README.md` / `README_EN.md` 版本状态段瘦身：只保留当前版本定位、最近 2–3 个版本要点与 `CHANGELOG.md` 链接；其余章节与边界声明未删未改。
- 版本锚点同步 0.7.19：`moon.mod`、`README.md` / `README_EN.md`、`DELIVERY.md`、`CONTRIBUTION.md`、`ROADMAP.md`、`docs/MQTT5_SCOPE.md`、`docs/MQTT5_COVERAGE.md`。

### 边界

- 未改任何 `.mbt`、脚本、CI 断言、测试与证据；未改申报书/参赛材料（含 `moon-mqtt-季度Proposal.md` 原文）；不放宽断言、未用 `|| true`、未删旧证据；未改 0.7.17/0.7.18 tag 与 Release。
- M5.3 其余项（AUTH、共享订阅、认证类属性、其余属性/原因码等）仍未做。

## [0.7.18] - 2026-12-31

**为什么发这一版**：落地 M5.3 第十二段 MQTT 5.0 UNSUBSCRIBE / UNSUBACK；同时更正 0.7.17 文档/证据目录的日期笔误——0.7.17 实际发布日是 2026-12-31，文中误写的日期一并改正为 2026-12-31（修正 CHANGELOG、README、README_EN、DELIVERY、CONTRIBUTION、ROADMAP、MQTT5_SCOPE、MQTT5_COVERAGE 与证据目录名 `docs/evidence/2026-12-31-mqtt5-qos2/`；0.7.17 已发布 tag/Release 不改，证据日志只更正 `collected_at` 元数据行，stdout/stderr 日志原文保持不变）。

### 新增与变更

- **MQTT 5.0 UNSUBSCRIBE / UNSUBACK 编解码（M5.3 第十二段）**：新增 `protocol/unsubscribe_v5.mbt`：
  - UNSUBSCRIBE（0xA2）按 §3.10 原文：Packet Identifier + Properties + 非空 Topic Filter 列表（[MQTT-3.10.3-2]），过滤器按 §4.7.1.2 `validate_topic_filter` 校验并精确报错；§3.10.2.1 与表 2-4 明确 UNSUBSCRIBE **只允许 0x26 User Property**（可重复保序），Subscription Identifier（0x0B）只属于 PUBLISH/SUBSCRIBE，不属于 UNSUBSCRIBE，解码遇到 0x0B（无论值合法/非法/重复）均按精确错误 `property 0x0b subscription identifier is not allowed in unsubscribe (only PUBLISH and SUBSCRIBE)` 拒绝，其它未知 id 同样精确报错；`UnsubscribePacket` 增加 `user_properties` 与 `with_user_property`，新增 `encode_unsubscribe_v5` / `encode_unsubscribe_at_level` / `decode_unsubscribe_v5` / `decode_unsubscribe_at_level` / `encode_unsubscribe_properties` / `decode_unsubscribe_properties`。
  - UNSUBACK（0xB0）按 §3.11 原文：Packet Identifier + Properties（0x1F Reason String 最多一次、重复是 Protocol Error；0x26 User Property 可重复保序）+ 至少一个 Reason Code；合法值按 §3.11.3 表 3-9：0x00/0x11/0x80/0x83/0x87/0x8F/0x91，越界/非法原因码/截断/错长/重复/未知 id 精确错误文本；5.0 无 RL 省略规则（最小 RL=4：pid 2 + Property Length 0 + 1 reason code），3.1.1 的 RL=2 仅在 level = 4 路径接受。新增 `UnsubackProperties` / `UnsubackPacket` / `encode_unsuback_v5` / `encode_unsuback_at_level` / `decode_unsuback_v5` / `decode_unsuback_at_level` / `encode_unsuback_properties` / `decode_unsuback_properties`。
  - 3.1.1 既有 `encode_unsubscribe` / `decode_unsuback` 公开签名与字节行为不变；`*_at_level(…,4)` 与旧路径逐字节一致并拒绝 5.0 字段（白盒断言）。
- 白盒：新增 `protocol/unsubscribe_v5_test.mbt` 9 条（往返、RL=2/3/属性形态、非法原因码、截断、重复、未知 id、0x0B 在 UNSUBSCRIBE 被拒绝、3.1.1 字节不变）；四后端测试数 native 477 / wasm 403 / wasm-gc 392 / js 392。
- 真实链路：新增 `examples/live_mqtt5_unsubscribe` + `scripts/check_mqtt5_unsubscribe.py`，真实 Mosquitto 2.1.4 上订阅 → 收一次 PUBLISH → 5.0 UNSUBSCRIBE（带 0x26 User Property）→ UNSUBACK 读回 Reason Code 0x00 → 再发布确认订阅方 500ms 内不再收到（broker 给发布方 PUBACK reason 0x10）；再对从未订阅的过滤器发 UNSUBSCRIBE，本机 Mosquitto 2.1.4 实测返回 Reason Code 0x11（`No subscription existed`，如实记录、未预设），`MQTT5_UNSUBSCRIBE executed=27 passed=27 failed=0`，证据 `docs/evidence/2026-12-31-mqtt5-unsubscribe/`；CI `mqtt5-interop` 增加构建示例、运行脚本与 `grep -qF --` 摘要行 step，failure artifact 加入日志。边界：只验证线上 UNSUBACK Reason Code/属性与退订后无投递；broker 内部订阅表状态不可观测（示例打印 `BOUNDARY broker_internal_subscription_state=not-observable`）；其它拒绝原因码（0x80/0x83/0x87/0x8F/0x91）与非空 Reason String/User Property 回读未在真实链路构造，由白盒覆盖。
- 文档同步：moon.mod 0.7.18、README/README_EN（版本、测试数、5.0 覆盖）、DELIVERY、CONTRIBUTION、ROADMAP、docs/MQTT5_SCOPE.md、docs/MQTT5_COVERAGE.md；0.7.17 日期统一改为 2026-12-31。

### 边界

- 未改 MQTT 3.1.1 默认行为与既有公开签名；未改既有 12 个 CI job 断言；未改旧证据日志原文（仅 0.7.17 证据目录改名与 collected_at 元数据日期更正）；未改 0.7.17 tag/Release；未推 M5.3 其余项（AUTH、共享订阅、认证类属性、其余属性/原因码）；未改 2026-10 申报书/参赛材料。
- UNSUBACK 的拒绝分支与非空 Reason String/User Property 真实链路未构造；broker 内部订阅状态不可观测，由 BOUNDARY 行与白盒如实记录，不宣称覆盖。

## [0.7.17] - 2026-12-31

> 注：该发布提交 c483f62 的 author/committer 日期误记为 2026-01-05，实际发布日为 2026-12-31；tag/Release 内容不变。

**为什么发这一版**：`docs/MQTT5_SCOPE.md` 与 `docs/MQTT5_COVERAGE.md` 里 5.0 路径 QoS 2 仍列为待补；本版补齐 5.0 QoS 2 握手报文 PUBREC/PUBREL/PUBCOMP 编解码与 5.0 出站/入站状态机，在真实 Mosquitto 2.1.4 上完成两次 QoS 2 往返（含重复 PUBREL 与 packet id 复用），不改 3.1.1 默认行为与既有公开签名。

### 新增与变更

- **5.0 QoS 2 握手报文编解码（M5.3 第十一段）**：新增 `protocol/qos2_v5.mbt`：`encode_pubrec_v5` / `encode_pubrel_v5` / `encode_pubcomp_v5` 与对应 `*_at_level`、`decode_pubrec_v5` / `decode_pubrel_v5` / `decode_pubcomp_v5` 与 `*_at_level`，含 Packet Identifier、可选 Reason Code、属性长度（走 `skip_properties` / `encode_properties` 框架）与 0x1F Reason String（最多一次）/ 0x26 User Property（可重复保序）；`Qos2AckProperties`、`encode_reason_string` / `decode_reason_string` / `encode_qos2_ack_properties` / `decode_qos2_ack_properties`。PUBREC Reason Code 合法值 0x00/0x10/0x80/0x83/0x87/0x90/0x91/0x97/0x99，PUBREL/PUBCOMP 0x00/0x92；越界/非法原因码/截断/重复/未知 id 返回精确错误文本。RL=2 省略 reason 与属性（默认输出与旧 `encode_pubrec` / `encode_pubrel` / `encode_pubcomp` 逐字节相同），RL=3 按空属性；`*_at_level(…, 4)` 走旧 4 字节路径且拒绝 5.0 字段，既有公开签名不变。
- **5.0 QoS 2 会话/客户端状态机**：新增 `session/qos2_v5.mbt` 的 `Qos2V5Session`：出站 `begin_publish` → `on_pubrec`（成功发 PUBREL，重复 PUBREC 幂等重发 PUBREL，0x87 Not Authorized / 0x91 Packet Identifier in use 等 >=0x80 不发 PUBREL 并释放 packet id）→ `on_pubcomp`（0x00 `Completed`、0x92 `Rejected` 且释放、重复确认 `Ignored`）；入站 `on_publish` 首次交付一次并回 PUBREC、重复 PUBLISH 只重发 PUBREC 不重复交付、`on_pubrel` 已知回 PUBCOMP 0x00、重复/未知回 PUBCOMP 0x92、`on_publish_with_reason` 支持非成功 PUBREC 拒绝（[MQTT-4.3.3-9]）；`retransmit_publish`（DUP=1，已发 PUBREL 后拒绝重发 PUBLISH）与 `retransmit_pubrel`；packet id 分配/在途冲突拒绝/完成或拒绝后复用。3.1.1 的 `Qos2Send`/`Qos2Recv`、`core/` 与 5.0 QoS 0/1 路径未改。
- 白盒：`protocol/qos2_v5_test.mbt` 9 条 + `session/qos2_v5_test.mbt` 8 条（四后端各 +17：native 468 / wasm 394 / wasm-gc 383 / js 383）。
- 真实链路：新增 `examples/live_mqtt5_qos2` + `scripts/check_mqtt5_qos2.py`，真实 Mosquitto 2.1.4 上订阅方以 QoS 2 订阅，发布方完成第 1 次 QoS 2 往返并在 PUBREL 后再发一帧重复 PUBREL（broker 回两帧 PUBCOMP，第二帧状态机幂等 `Ignored`），随后复用同一 packet_id=1 完成第 2 次 QoS 2 往返；`MQTT5_QOS2 executed=37 passed=37 failed=0`，证据 `docs/evidence/2026-12-31-mqtt5-qos2/`；CI `mqtt5-interop` 增加构建、运行与 `grep -qF --` 摘要行 step，failure artifact 加入日志。边界如实写明：只验证线上握手、重复 PUBREL 的 broker 响应、packet id 复用与客户端计数；broker 内部去重表、packet id 生命周期与重传策略不可观测（示例打印 `BOUNDARY broker_internal_qos2_dedup_and_packet_id_state=not-observable`）。
- 文档同步：ROADMAP、`docs/MQTT5_SCOPE.md`、`docs/MQTT5_COVERAGE.md`、`README.md` / `README_EN.md`、`DELIVERY.md`、`CONTRIBUTION.md` 更新到 0.7.17 与真实测试数。

### 边界

- 未改 MQTT 3.1.1 默认行为（`encode_pubrec` / `encode_pubrel` / `encode_pubcomp` 等逐字节不变）与既有公开签名；未改 3.1.1 既有 QoS 2 路径与 5.0 QoS 0/1 行为；未推 M5.3 其余项（AUTH、共享订阅、认证类属性、其余属性/原因码）；未改既有 CI 断言；申报书/参赛材料未动。
- broker 内部 QoS 2 去重/状态不可观测，仅按线上帧与 broker 日志核对，不宣称覆盖 broker 内部行为。

## [0.7.16] - 2026-12-31

**为什么发这一版**：CI 各 job 的 Python 依赖写死且不一致；M5.3 下一段 CONNECT 属性 Request Problem Information（0x17）待补。本版统一 CI 依赖安装到 `scripts/requirements-interop.txt`，落地 M5.3 第十段（白盒 + 真实 Mosquitto 2.1.4 CONNECT 0x17=0/1 接受与 QoS1 往返），不改 3.1.1 默认行为与既有公开签名，不改 12 个 CI job 既有断言。

### 新增与变更

- **CI 依赖统一**：`.github/workflows/ci.yml` 中 Mosquitto interop job 的 `python3 -m pip install paho-mqtt==2.1.0` 改为 `python3 -m pip install -r scripts/requirements-interop.txt`；三个 TLS/mTLS job 的 `python -m pip install cryptography` 也统一改为 `-r scripts/requirements-interop.txt`（文件内 `paho-mqtt==2.1.0` 与未固定版本的 `cryptography` 与原来安装口径一致；TLS job 多装纯 Python 的 paho-mqtt 不影响其 harness）。`scripts/requirements-interop.txt` 注释同步。
- **M5.3 第十段 Request Problem Information（CONNECT 0x17）**：新增 `protocol/request_problem_information.mbt`（按 §3.1.2.11.7：Byte 0/1，重复或非 0/1 Protocol Error，缺席默认 1；`encode_request_problem_information` / `decode_request_problem_information` / `decode_connect_request_problem_information` / `request_problem_information_default` / `request_problem_information_effective`）。0 值语义（Server 对 PUBLISH/CONNACK/DISCONNECT 之外报文 MUST NOT 发 Reason String/User Property，客户端收到按 0x82 断连）只写注释与文档口径，不改 3.1.1 路径。`ConnectPacket` 增加 `request_problem_information : Int32?` 与 `with_request_problem_information(value)`，`encode_connect_at_level(…,5)` 在既有属性之后可选写 `0x17 0x00/0x01`（默认 None 与 0.7.15 逐字节相同，level 4 带该属性 abort）。白盒 6 条（`protocol/request_problem_information_test.mbt`），四后端测试数 native 451 / wasm 377 / wasm-gc 366 / js 366。
  - 真实链路：新增 `examples/live_mqtt5_request_problem_information` + `scripts/check_mqtt5_request_problem_information.py`，真实 Mosquitto 2.1.4 上订阅方 5.0 CONNECT 带 0x17=0、发布方带 0x17=1，两边 CONNACK 接受并完成一次 QoS1 PUBLISH/PUBACK 往返，`MQTT5_REQUEST_PROBLEM_INFO executed=18 passed=18 failed=0`，证据 `docs/evidence/2026-12-31-request-problem-information/`；CI `mqtt5-interop` 增加对应 build 与 step（`grep -qF --` 精确摘要行）。边界如实写明：真实链路只证明 0x17=0/1 的 CONNECT 被 Mosquitto 2.1.4 接受并完成 QoS1 往返；broker 是否按 0 值抑制 Reason String/User Property 不可观测，未宣称已覆盖（示例打印 `BOUNDARY broker_problem_info_suppression=not-observable`）。
- 文档同步：ROADMAP（M5.3 第十段与台账/已完成）、`docs/MQTT5_SCOPE.md`、`docs/MQTT5_COVERAGE.md`、`README.md` / `README_EN.md`（版本、能力表、M5.3 边界）、`DELIVERY.md`、`CONTRIBUTION.md` 更新到 0.7.16 与真实测试数。

### 边界

- 未改 MQTT 3.1.1 默认行为与既有公开函数签名；未加 0x17 之外的属性语义；未推 M5.3 其余项；未改 12 个 CI job 既有断言；申报书/参赛材料未动。
- 0 值抑制 broker 行为的边界如上；不把白盒或 CONNECT 被接受写成 broker 已抑制。

## [0.7.15] - 2026-12-19

**为什么发这一版**：0.7.14 的同机 Paho 对照只有 QoS1 单档，QoS0/QoS2 与 MoonBit 的对应档位没有同机同算例并列；同时 0.7.13 及以前的吞吐数字仍容易被误引用。本版只扩对照脚本与文档、标注旧数字不可引用，不加协议属性、不推 M5.3、不改 12 个 CI job 断言，库代码与白盒测试数不变。

### 新增与变更

- **同机 Paho 对照扩到 QoS0/QoS1/QoS2**：`scripts/compare_paho_qos1.py` 增加 `--qos 0|1|2|all`（默认 1 保留 QoS1 单跑），同机同 broker Mosquitto 2.1.4、同算例 64 B × 10000、窗口 16；输出 schema `moon-mqtt-external-paho-qos-v2`，每档一条 case（吞吐、p50/p95/p99、completed、`acked`、`completion`）。QoS0 无 MQTT ack：完成判据为「发送循环全部返回 + 排空全部回声 PUBLISH」，`acked` 固定 `null`，不与 QoS1/2 的已确认条数混报；QoS1 为全部回声 + PUBACK，QoS2 为全部回声 + PUBCOMP。默认调用仍是 QoS1 单档，`--qos all` 跑三档。
  - 本机实测（Paho Python 2.1.0 / Python 3.13.5，一次 `--qos all`）：QoS0 7362.21 msg/s（p50 2.019 / p95 3.097 / p99 3.713 ms，completed 10000，acked null），QoS1 5296.67 msg/s（2.808 / 4.260 / 5.681 ms，acked 10000），QoS2 2424.60 msg/s（5.960 / 9.598 / 16.561 ms，acked 10000）。证据 `docs/evidence/2026-12-19-throughput/paho-qos-all.json` 与 `04-paho-qos-all.log`；旧 `paho-qos1.json` / `03-paho-qos1.log` 保留。
  - `docs/PERFORMANCE_BASELINE.md` 新增「同机 Paho 三档对照（2026-12-19，0.7.15）」小节：一张表并列 MoonBit debug/release × Paho 三档（同机对照，不同语言与运行时，不作优劣结论）。Paho 三档读数都低于同机 MoonBit 两档，如实登记；可能原因包括 Python 解释执行、Paho 纯 Python 报文编解码与回调/线程队列调度、GIL 切换等，未调参去凑结果。
- **旧数字引用警告**：README 与 README_EN 吞吐小节各加一句：0.7.13 及以前的吞吐数字受 Nagle 影响偏低，不要在对比或引用中取用；历史值仅作为 `baseline.json` 的对照保留。`baseline.json` 与旧日志不删除。
- 版本与文档同步到 0.7.15（README/README_EN/DELIVERY/ROADMAP/PERFORMANCE_BASELINE/证据 README）；库代码、协议属性、编码字节、白盒测试数与 0.7.14 相同（native 445 / wasm 371 / wasm-gc 360 / js 360），CI 12 个 job 的断言未改。

### 边界

- 没做：跨实现优劣结论（只列同机同算例数字）；不改测法参数（64 B × 10000、窗口 16 保持）；没有扩到更多载荷/连接数/高并发；没有删旧 `baseline.json` 或 `paho-qos1.json`。

## [0.7.14] - 2026-12-19

**为什么发这一版**：0.7.13 真实 broker 基线里 QoS 0（4661.96 msg/s）低于 QoS 1
（6088.81 msg/s）的倒挂需要坐实，缺同机外部对照与 release 构建基线，浏览器 demo
的手动 publish 输入框（ROADMAP 第 193 行）还未做。本版只改传输层一个 socket 选项、
基线脚本与文档、浏览器 demo 及其 E2E，不加新协议属性、不推 M5.3 第十段；0.7.13 的
旧基线数字原样保留。

### 修复与新增

- **T1 传输层关闭 Nagle（`transport/tcp_stub.c`）**：`mqtt_tcp_connect` 在 connect
  成功后对 socket 设置 `TCP_NODELAY`，不改 MQTT 协议语义、不改编码字节、不改公开
  API/`TcpClient` 接口签名。旧倒挂是测量伪影：旧基线逐条 PUBLISH 调一次
  `TcpClient::write` 小报文，未设 `TCP_NODELAY` 时 Nagle 把小写扣到 delayed ACK，
  Windows 回环上约 15 ms 停顿（旧 p95/p99：QoS 0 15.072/17.627 ms、QoS 1
  14.641/20.703 ms），时间落在 `pump` 读等待；QoS 1 的反向 PUBACK 改变 ACK 节奏，
  让单次运行里停顿次数少于纯 QoS 0，协议更重路径显得更快。修复后同一脚本 debug：
  QoS 0/1/2 = 38442.64 / 31356.73 / 20149.45 msg/s（p95 0.461/0.577/1.133 ms），
  release = 42519.68 / 30587.07 / 18039.77 msg/s；单次读数回到 QoS0 > QoS1 > QoS2。
  旧 `baseline.json` 保留，新 `baseline-v2.json` 并列对照；修复前同脚本重复跑
  `pre-fix-repro.json` 得 QoS0 21881.53 > QoS1 14413.72，倒挂不复现。逐条 write 开销
  仍在（约 13–15 µs/条），未做发送端聚合写（需新增批量写接口/改传输层公开接口，
  按约定留待后续决定）。
- **T2 同机 Paho 对照**：新增 `scripts/compare_paho_qos1.py`（自己起停真实 Mosquitto
  2.1.4、QoS1 64 B × 10000、窗口 16、Paho 侧同样 `TCP_NODELAY` 与
  `max_inflight_messages=16`，输出确定性 JSON）与 `scripts/requirements-interop.txt`
  （`paho-mqtt==2.1.0`、`cryptography`）。同机同算例读数写入
  `docs/PERFORMANCE_BASELINE.md` 与 `docs/evidence/2026-12-19-throughput/paho-qos1.json`：
  Paho Python 2.1.0 / Python 3.13.5 为 6887.80 msg/s（p50 2.212 / p95 2.963 /
  p99 4.149 ms）。固定措辞「同机对照，不同语言与运行时，不作优劣结论」，不写「快 X 倍」。
- **T3 release 构建基线**：`scripts/bench_mqtt_qos_throughput.py` 增加
  `--build-mode debug|release|both`（release 侧先 `moon build --release --target native`
  再用 `moon run --release`；`both` 为两模式各起一个全新 broker 进程）；schema 升为
  `moon-mqtt-real-broker-throughput-v2`，顶层 `build_modes`、每条 case 带 `build_mode`，
  debug/release 并列写入 `docs/evidence/2026-12-19-throughput/baseline-v2.json`，旧
  v1 `baseline.json` 原样保留；`--ci` 摘要行与断言不变。
- **T4 浏览器 demo 手动 publish 输入框**：`docs/demo/index.html` 增加 topic / payload /
  QoS 0/1/2 输入框与「发布」按钮/回车，经 `examples/browser-demo/main.mbt` 的
  `manual_publish` 与 `globalThis.moonDemoPublish` hook 走 `@browser.publish`；更新
  `docs/demo/browser-demo.js` 与 `.map`。同时修复真实浏览器链路：JS 胶水把
  `Array[Int32]` 按 MoonBit `{buf, len}` 表示包装（`browser_on_message` 入参、重连
  字节读取），修 `stopKeepAlive` 在 `let keepAliveTimer` 声明前的 TDZ；Mosquitto
  2.1.4 的 WS listener 不回 close frame 导致 `ws.close()` 停在 CLOSING，「强制断开」
  改为先发 MQTT DISCONNECT `[0xE0, 0x00]` 再 close。`scripts/check_browser_e2e.py`
  改为用真实时间延迟资源等待自检完成（不再被 `--virtual-time-budget` 快进截断），
  要求 DOM 结果块 `>AUTOTEST: PASS</div>` 与「手动发布输入」「收到手动发布回声」两个
  `[OK]` 步骤，支持 Windows 常见 Mosquitto 路径和可选
  `MOON_MQTT_E2E_DUMP_DOM`/`MOON_MQTT_E2E_SCREENSHOT`。真实无头 Chrome 证据
  `docs/evidence/2026-12-19-browser-manual-publish/`（screenshot.png、
  autotest-dom.html、01-browser-e2e.log），ROADMAP 第 193 行已勾。
- `docs/PERFORMANCE_BASELINE.md` 新增「真实 broker 吞吐与端到端时延（2026-12-19）」：
  改了什么/旧数字为什么低、debug/release 并列、同机 Paho 对照小节；证据目录 README、
  `README.md` / `README_EN.md` / `DELIVERY.md` 同步版本与读数。

### 边界

- 未加新协议属性、未推 M5.3 第十段；3.1.1 编码字节不变；未放宽既有 CI 作业断言
  （浏览器 E2E 收紧为真实结果块与手动发布步骤）；白盒测试数不变（native 445 /
  wasm 371 / wasm-gc 360 / js 360）。
- 没做：没有跨实现优劣结论（Paho 只列同机同算例数字）；未做发送端聚合写（公开接口
  决策留给后续）；未做大连接数/高并发；大载荷 QoS 2 与超过 broker 上限的报文未发给
  真实 broker；重连后的浏览器 demo 状态栏「重连 x/3」计数仍沿用既有显示。

## [0.7.13] - 2026-12-19

### 新增

- **真实 broker 上的 QoS 吞吐与端到端时延基线（只补数字，不加新协议属性）**：
  - `scripts/bench_mqtt_qos_throughput.py`：起真实 Mosquitto（`MOON_MQTT_MOSQUITTO` >
    PATH > 常见安装路径，回环随机端口，`allow_anonymous true` / `persistence false`，
    **不使用桩 broker**），跑 `examples/bench_mqtt_qos` 并汇总确定性 schema 的 JSON。
    默认覆盖：QoS 0/1/2 各 10000 条 64 B 小载荷（在途窗口 16）；QoS 1 大载荷
    256 KiB × 100 与 1 MiB × 50（窗口 8）；另做 2 MiB 超限探针。支持 `--output`
    写文件与 `--ci` 轻量模式（2000 条 QoS 1，只断言退出码 0 且吞吐 > 0）。
  - `examples/bench_mqtt_qos/`（native）：`bench` 模式用 `@core.ClientCore` +
    `@transport.TcpClient`（3.1.1，与高层客户端同一路径）订阅同一主题并发布 N 条
    （载荷前 4 字节大端序号），收到 broker 回声记录端到端时延与吞吐，按库内
    `SessionStore` 未确认出站在途数记录 `max_unacked`；`probe` 模式用 MQTT 5.0
    CONNECT 读 CONNACK 0x21/0x27 并用 `FlowControlState` 判断载荷是否超过对端
    Maximum Packet Size。附带独立单调时钟 C stub（纳秒精度）。
  - `docs/evidence/2026-12-19-throughput/`：`baseline.json`（schema
    `moon-mqtt-real-broker-throughput-v1`，固定字段与顺序，无时间戳/随机 id/主机路径）、
    `01-baseline-run.log`、`README.md`（环境、命令、读法、窗口与 `max_unacked` 口径、
    以及「本机数字不代表上限」的说明）。
  - 本机 Mosquitto 2.1.4 实测（Windows 11 回环、debug native）：QoS 0 4661.96 msg/s
    （p50 0.495 / p95 15.072 / p99 17.627 ms，max_unacked 0），QoS 1 6088.81 msg/s
    （0.633 / 14.641 / 20.703 ms，max_unacked 17），QoS 2 3717.12 msg/s
    （1.099 / 16.875 / 30.444 ms，max_unacked 17）；256 KiB QoS 1 40.38 msg/s
    （196.266 / 229.788 / 244.951 ms，max_unacked 8），1 MiB QoS 1 11.15 msg/s
    （700.129 / 767.696 / 781.751 ms，max_unacked 8）；CONNACK 探针 0x27=2000000，
    256 KiB（帧 262167 B）与 1 MiB（帧 1048599 B）未触发拒绝，2 MiB 探针
    （帧 2097176 B）`peer_size_rejected=true`。
  - CI `mosquitto-interop` job 增加 `Run real-broker QoS throughput smoke (2000 QoS1)`
    step：运行 `bench_mqtt_qos_throughput.py --ci`，用
    `grep -qF -- "MQTT_QOS_BENCH ci=1 qos=1 count=2000 completed=2000 throughput_positive=true"`
    断言退出码 0 且吞吐 > 0，不做绝对门槛比较，无 `|| true`。

### 变更

- `README.md` / `README_EN.md` 增加「真实 broker 吞吐基线」/「Real-broker throughput
  baseline」一节，并在测试/CI 描述里提到 2000 条 QoS1 冒烟；`DELIVERY.md` 增加对应
  验证小节；`ROADMAP.md` 版本与台账行同步到 0.7.13。
- 边界不变：未加新协议属性、未推 M5.3 第十段；未改 3.1.1 编码字节与高层路径行为；
  未放宽既有 CI 作业断言；flow control 的 SKIP 语义保持 0.7.12 原样。库代码与白盒
  测试未改，四后端仍为 native 445 / wasm 371 / wasm-gc 360 / js 360。
- **没做**：不写「性能优于 X」的结论性对比（没有对照数据）；未做 release 构建、
  多连接/高并发或多实现横向对照；大载荷只测 QoS 1，超限报文在客户端 5.0
  `FlowControlState` 侧即被拒发、未真正发给 broker。

## [0.7.12] - 2026-12-18

**为什么发这一版**：0.7.11 的 `mqtt5-interop` 作业在 GitHub runner 上变红。原因不是库代码，
而是 runner 用 apt 装的 Mosquitto 是 2.0.x，CONNACK 只回 `0x21` Receive Maximum、不回
`0x27` Maximum Packet Size；harness 原来的两项断言把「对端没宣告 0x27」判成失败。0.7.11
本机 Mosquitto 2.1.4 的 28/28 仍然成立，本轮只把「对端能力不足」与「实现出错」分开。

### 变更（仅 harness、CI 与文档，库代码未改）

- `scripts/check_mqtt5_flow_control.py`：`Checker` 新增 `skipped` 计数与 `skip()`，摘要行变为
  `MQTT5_FLOW_CONTROL executed=… passed=… skipped=… failed=…`；`SKIP` 既不算 PASS 也不算 FAIL。
- 新增硬检查 `connack-receive-maximum-observed`：`0x21` 必须真被对端宣告（后续配额与节流测量
  的对象），缺席照旧 FAIL。
- `connack-flow-control-observed`：对端不宣告 `0x27` 时记 SKIP 并打印
  `peer omits 0x27 Maximum Packet Size …; absence means no peer limit`（缺席即不限制是规范语义，
  不能算通过）。
- 超尺寸分支：对端无 `0x27` 时改为核 `OVERSIZE_SKIPPED broker_maximum_packet_size=absent`
  （示例确实没尝试发送），`oversize-publish-rejected` 记 SKIP 并注明
  `peer sends no 0x27, so no peer packet-size limit exists to exceed`；有 `0x27` 时仍按原
  `OVERSIZE_REJECT limit=… size=… rejected=true error=…` 严格核对。
- `.github/workflows/ci.yml`：flow control step 的断言从固定 `28 passed=28` 改为只接受两种精确形状
  ——`executed=29 passed=29 skipped=0`（对端回 0x27，本机 Mosquitto 2.1.4）或
  `executed=30 passed=28 skipped=2`（对端不回 0x27，Ubuntu 24.04 apt 的 Mosquitto 2.0.18），
  且 `skipped=2` 时必须存在两条带原因的 `SKIP` 行，并打一条 notice 指向本机 2.1.4 的超尺寸证据。

### 实测

- 本机 Mosquitto 2.1.4：`MQTT5_FLOW_CONTROL executed=29 passed=29 skipped=0 failed=0`，退出码 0
  （新增的 `connack-receive-maximum-observed` 通过，`0x27=2000000` 仍在）。
- 库代码、白盒测试与示例均未改动，四后端仍是 native 445 / wasm 371 / js 360 / wasm-gc 360。
- 0.7.11 证据目录 `docs/evidence/2026-12-18-flow-control/` 保留原 28 项日志，并在 README 追加
  一节说明 0.7.12 的 SKIP 语义与 CI broker 版本差异。

## [0.7.11] - 2026-12-18

### 新增

- **MQTT 5.0 M5.3 第九段：Receive Maximum（CONNECT/CONNACK 0x21）与 Maximum Packet Size（CONNECT/CONNACK 0x27）**：
  - 规范条款按 MQTT 5.0 OASIS Standard 原文核对（2026-12-18 取回
    `https://docs.oasis-open.org/mqtt/mqtt/v5.0/os/mqtt-v5.0-os.html`）：
    §3.1.2.11.3 CONNECT 0x21（Two Byte Integer，重复或 0 为 Protocol Error，
    缺席默认 65,535，仅当前 Network Connection 有效，不限制 QoS 0）；
    §3.1.2.11.4 CONNECT 0x27（Four Byte Integer，重复或 0 为 Protocol Error，
    缺席不限制；报文大小是整个控制报文字节数 §2.1.4；`[MQTT-3.1.2-24]` Server 不得
    发送超限报文、`[MQTT-3.1.2-25]` 过大报文 MUST 丢弃不发、超限用 DISCONNECT 0x95
    Packet too large）；§3.2.2.3.3 / §3.2.2.3.6 CONNACK 同名属性（`[MQTT-3.2.2-15]`
    Client 不得发送超限报文）；§3.3.4（`[MQTT-3.3.4-7]` / `[MQTT-3.3.4-9]` 未确认
    QoS 1/2 不超过 Receive Maximum，`[MQTT-3.3.4-8]` / `[MQTT-3.3.4-10]` 不得因配额
    延迟其它报文，超限用 DISCONNECT 0x93 Receive Maximum exceeded）；§4.9 Flow Control
    （`[MQTT-4.9.0-1]` 初始配额为不超过 Receive Maximum 的非零值、`[MQTT-4.9.0-2]`
    配额归零不得再发 QoS > 0、`[MQTT-4.9.0-3]` 继续处理其它报文；PUBACK / PUBCOMP
    不论原因码与原因码 >= 0x80 的 PUBREC 加 1，不超过初始配额；不跨连接保留）。
  - `protocol/flow_control.mbt`：`RECEIVE_MAXIMUM_ID = 0x21`、
    `MAXIMUM_PACKET_SIZE_ID = 0x27`、`DEFAULT_RECEIVE_MAXIMUM = 65535`；
    `encode_receive_maximum` / `decode_receive_maximum`（1..65535，0 非法：
    `receive maximum out of range: 0 (expected 1..65535)`，重复/截断/未知 id 精确
    错误文本）；`encode_maximum_packet_size` / `decode_maximum_packet_size`
    （1..4294967295，0 非法：`maximum packet size out of range: 0 (expected 1..4294967295)`）；
    `decode_flow_control_properties` / `decode_connect_flow_control` /
    `decode_connack_flow_control`（混合属性段只跳过本仓已实现固定长度的
    0x11/0x19/0x22/0x27，不猜其它 id）与四个单属性取回函数；
    `FlowControlState`（本端 Receive Maximum / Maximum Packet Size 与对端两项分开）：
    `plan_outgoing_publish` 按对端 Receive Maximum 限制在途 QoS 1/2 PUBLISH（超限
    进入 FIFO 队列返回 `Queued`，不静默丢弃；QoS 0 不占配额；重复 packet id 拒绝；
    报文超过对端 Maximum Packet Size 返回
    `outgoing packet size N exceeds peer maximum packet size M` 且不发送、不占配额
    不入队），`on_puback` / `on_pubcomp` / `on_pubrec_error` 释放配额后
    `drain_ready` 按原顺序继续发送，`set_peer_limits` 更新对端上限后重新计算；
    入站 `note_incoming_publish` 超本端 Receive Maximum 返回含 `0x93` 的明确错误，
    `check_incoming_packet_size` 超本端 Maximum Packet Size 返回含
    `0x95 packet too large` 的明确错误。
  - `ConnectPacket` 增加 `receive_maximum : Int32?` 与 `maximum_packet_size : UInt32?`
    及 `with_receive_maximum(value)` / `with_maximum_packet_size(value)`；
    `encode_connect_at_level(…,5)` 在 0x22 之后依次写 0x21、0x27（与 0x11/0x19/0x22
    同帧顺序 0x11→0x19→0x22→0x21→0x27），默认 None 仍 0x00 与 0.7.10 逐字节相同；
    level 4 带该属性 abort。
  - 白盒 9 条（`protocol/flow_control_test.mbt`）：0 值/越界/截断/重复/未知 id 精确
    错误文本、CONNECT/CONNACK 5.0 字节与混合段解码、缺省语义、配额上限 2 时第 3 条
    排队、QoS 0 不占配额、重复 packet id 拒绝、PUBACK/PUBCOMP/PUBREC>=0x80 释放后
    `drain_ready` 继续、对端上限更新后重算、出站超尺寸精确边界（等于上限允许、超
    1 字节拒绝且不入队不占状态）、入站 0x93/0x95 检查；四后端各 +9
    （native 436→445、wasm 362→371、wasm-gc 351→360、js 351→360）。
  - 真实 **Mosquitto 2.1.4**（`examples/live_mqtt5_flow_control` +
    `scripts/check_mqtt5_flow_control.py`，**不使用桩 broker**）：①双方 5.0 CONNECT
    带 0x21/0x27，CONNACK 属性段 11 字节 `22000a27001e8480210014` 解析出 0x21=20、
    0x27=2000000，harness 独立解析 `props_hex` 与客户端打印一致；②订阅方本端
    Receive Maximum=1 时 broker 只向订阅方发第 1 条 QoS1，第 2/3 条等 PUBACK 才发
    （`INFLIGHT_WINDOW timeout_ms=500 frames_before_ack=1 server_exceeded=false`、
    `SERVER_INFLIGHT observed_max_unacked=1 limit=1`，本地守卫
    `INBOUND_GUARD ... second_rejected=true reason_has_0x93=true`）；③构造
    `size=2000138` > `limit=2000000` 的 PUBLISH 被 `plan_outgoing_publish` 拒发，
    broker 日志没有 `moon/mqtt5/flowcontrol/oversize` 主题，随后小 QoS0 仍可发；
    本机摘要 `MQTT5_FLOW_CONTROL executed=28 passed=28 failed=0`，退出码 0；证据
    `docs/evidence/2026-12-18-flow-control/`。未向真实 broker 构造超发 0x93 或超限
    0x95 断连（合规 broker 未超发、客户端侧已拒发），已如实写明。
  - CI `mqtt5-interop` job 增加 `Run MQTT 5.0 flow control harness against Mosquitto`
    step，日志 `/tmp/mqtt5-flow-control.log` 进同一 artifact，断言用 `grep -qF --`，
    无 `|| true`。

### 变更

- 文档：`docs/MQTT5_SCOPE.md` / `docs/MQTT5_COVERAGE.md` 把 Receive Maximum 与
  Maximum Packet Size 从「未支持」改为已支持（0.7.11 第九段），`Reason String` 等
  其余 M5.3 继续列待补；ROADMAP 台账补一行、待补清单更新；README / README_EN /
  DELIVERY 版本锚点与测试数同步到 0.7.11。
- 边界不变：未改 `protocol/*_at_level` 既有 3.1.1 行为；未铺 5.0 全量属性；高层
  `client/` `core/` `browser/` `async/` 仍只走 3.1.1；不做 AUTH、共享订阅、
  Reason String；未删证据目录。
- **没做清单（本轮未覆盖）**：Reason String、Request Problem Information、Assigned
  Client Identifier、Server Keep Alive、Authentication Method / Data、AUTH 报文、
  共享订阅、5.0 路径 QoS2（3.1.1 既有 QoS2 不变）、认证类属性；全量 reason code /
  全量属性一次性铺开永久不做。

## [0.7.10] - 2026-12-18

### 新增

- **MQTT 5.0 M5.3 第八段：Topic Alias Maximum（CONNECT/CONNACK 0x22）与 Topic Alias（PUBLISH 0x23）**：
  - 规范条款按 MQTT 5.0 OASIS Standard 原文核对（2026-12-18 取回）：
    §3.1.2.11.5 CONNECT 0x22（Two Byte Integer；重复是 Protocol Error；缺席默认 0；
    `[MQTT-3.1.2-26]` Server MUST NOT 发送大于该值的别名；缺席或 0 时
    `[MQTT-3.1.2-27]` Server MUST NOT 发送任何别名）、§3.2.2.3.8 CONNACK 0x22
    （同样语法/重复/缺省；`[MQTT-3.2.2-17]` Client MUST NOT 发送大于该值的别名；
    缺席或 0 时 `[MQTT-3.2.2-18]` Client MUST NOT 发送任何别名）、§3.3.2.3.4
    PUBLISH 0x23（重复是 Protocol Error；非零主题名 + 别名建立映射、零长度主题名 +
    已建立别名复用、同一别名 + 不同非零主题名覆盖；`[MQTT-3.3.2-7]` 仅连接内有效；
    `[MQTT-3.3.2-8]` 别名 0 不允许；`[MQTT-3.3.2-9]`..`[MQTT-3.3.2-12]` 双侧上限
    与接受规则；两方向映射独立）与 §3.3.2.1（零长度主题名且无 Topic Alias 是
    Protocol Error）。
  - `protocol/topic_alias.mbt`：`TOPIC_ALIAS_MAXIMUM_ID = 0x22`、
    `TOPIC_ALIAS_ID = 0x23`；`encode_topic_alias_maximum` /
    `decode_topic_alias_maximum`（0..65535，0 合法；重复/截断/未知 id 精确错误文本）；
    `decode_leading_topic_alias_maximum`（只读混合属性段首位 0x22，不猜后续未知属性
    长度）；`decode_connect_topic_alias_maximum` / `decode_connack_topic_alias_maximum`
    （单属性帧整帧取回）；`encode_topic_alias` / `decode_topic_alias`（1..65535，0 非法：
    `topic alias out of range: 0 (expected 1..65535)`，重复/截断/未知 id）；
    `TopicAliasTable` 单方向映射表（`new(maximum)`、`plan_outgoing` 命中省略主题名 /
    未命中带全名建立 / 超上限循环覆盖、`apply_incoming` 校验上限、首帧带名建立、后续
    仅别名还原、新主题名覆盖旧映射、未映射与空主题无别名报错）；`TopicAliasState`
    分开维护 `client_to_server` 与 `server_to_client` 两张表；
    `encode_publish_with_topic_alias` / `decode_publish_with_topic_alias` 5.0 发送/接收
    完整入口。
  - `ConnectPacket` 增加 `topic_alias_maximum : Int32?` 与
    `with_topic_alias_maximum(value)`；`encode_connect_at_level(…,5)` 写 0x22（与
    0x11/0x19 同帧时顺序 0x11→0x19→0x22），默认 None 仍 0x00 与 0.7.9 逐字节相同；
    level 4 带该属性 abort。
  - `PublishPacket` 增加 `topic_alias : Int32?` 与 `with_topic_alias(alias_id)`，
    `with_packet_id` / `with_dup` 保留；`encode_publish_at_level(…,5)` 按
    0x01→0x02→0x03→0x08→0x09→0x23→0x26 写属性，5.0 带别名时允许零长度 topic name
    （无别名仍按空主题拒绝），默认 None 仍 0x00 与 0.7.9 逐字节相同；level 4 带 0x23
    abort、3.1.1 空主题拒绝路径不变；`decode_publish_at_level(…,5)` 属性子集扩展为
    0x01/0x02/0x03/0x08/0x09/0x0B/0x23/0x26，暴露 `topic_alias`，零长度主题名必须
    带 0x23。
  - 白盒 13 条（`protocol/topic_alias_test.mbt`）：0x22/0x23 编码边界与错误文本、
    CONNECT/CONNACK 字节与整帧解码、0 别名拒绝、超上限拒绝、首帧带名建立、后续仅
    别名、映射覆盖、未映射别名报错、Topic Alias Maximum=0 禁止发送别名、零长度主题名
    别名帧、双向映射表独立、stateful 编码/解码、with_packet_id/with_dup 保留；四后端
    各 +13（native 423→436、wasm 349→362、wasm-gc 338→351、js 338→351）。
  - 真实 **Mosquitto 2.1.4**（`examples/live_mqtt5_topic_alias` +
    `scripts/check_mqtt5_topic_alias.py`，**不使用桩 broker**）：订阅方 CONNECT 带
    0x22=5、发布方带 0x22=3，CONNACK 11 字节 `22000a27001e8480210014` 首位 0x22=10；
    发布方按 client→server 映射表发送 4 条（A 带全名+alias1 → A 零长度主题名+alias1 →
    B 带全名+alias2 → A 零长度主题名+alias1），broker 转发给订阅端时主题名还原为
    request/request/other/request；订阅方公布 0x22=5 后 Mosquitto 2.1.4 实际在
    server→client 方向也下发别名（`wire_alias=1/1/2/1`、
    `wire_topic_omitted=false/true/false/true`、`props_bytes=3`），订阅端映射表还原
    正确，`SERVER_TO_CLIENT_ALIAS observed=true`——本机双向都有真实别名收发；本机摘要
    `MQTT5_TOPIC_ALIAS executed=20 passed=20 failed=0`，退出码 0；证据
    `docs/evidence/2026-12-18-topic-alias/`。未向真实 broker 发送非法场景观察断连
    （白盒覆盖）、未用 `max_topic_alias 0` broker 实例验证真实拒绝，已如实写明。
  - CI `mqtt5-interop` job 增加 `Run MQTT 5.0 topic alias harness against Mosquitto`
    step，日志 `/tmp/mqtt5-topic-alias.log` 进同一 artifact，无 `|| true`。

### 变更

- 文档：`docs/MQTT5_SCOPE.md` / `docs/MQTT5_COVERAGE.md` 把 Topic Alias Maximum 与
  Topic Alias 从「未支持」改为已支持（0.7.10 第八段），`Receive Maximum` 等其余
  M5.3 继续列待补；ROADMAP 台账补一行、待补清单更新；README / README_EN / DELIVERY
  版本锚点与测试数同步到 0.7.10。
- 边界不变：未改 `protocol/*_at_level` 既有 3.1.1 行为；未铺 5.0 全量属性；高层
  `client/` `core/` `browser/` `async/` 仍只走 3.1.1；不做 AUTH、共享订阅、
  Receive Maximum；未删证据目录。
- **没做清单（本轮未覆盖）**：Receive Maximum、Maximum Packet Size、Request Problem
  Information、Reason String、Assigned Client Identifier、Server Keep Alive、
  Authentication Method / Data、AUTH 报文、共享订阅、5.0 路径 QoS2（3.1.1 既有 QoS2
  不变）、认证类属性；全量 reason code / 全量属性一次性铺开永久不做。

## [0.7.9] - 2026-12-18

### 新增

- **MQTT 5.0 M5.3 第七段：PUBLISH 侧 Payload Format Indicator（0x01）/ Content Type（0x03）/ User Property（0x26）**：
  - 规范条款按 MQTT 5.0 OASIS Standard 原文核对（2026-12-18 取回）：§3.3.2.3.2
    Payload Format Indicator（1 字节 0/1；0=未指定字节，1=UTF-8 编码字符数据；
    `[MQTT-3.3.2-4]` 服务端转发 MUST 原样带出；接收端 MAY 校验载荷并可用 0x99）、
    §3.3.2.3.9 Content Type（UTF-8 Encoded String 符合 §1.5.4 `[MQTT-3.3.2-19]`；
    重复出现是 Protocol Error；`[MQTT-3.3.2-20]` 服务端 MUST 原样转发）、
    §3.3.2.3.7 User Property（UTF-8 String Pair，可重复且同名可重复；
    `[MQTT-3.3.2-17]` 全部原样转发、`[MQTT-3.3.2-18]` 保持顺序）。
  - `protocol/publish_properties.mbt`：`encode_payload_format_indicator` /
    `decode_payload_format_indicator`（0/1 之外拒绝：
    `payload format indicator out of range: N (expected 0..1)`；截断
    `payload format indicator truncated: need 1 value byte, got 0`；重复
    `duplicate payload format indicator property`；未知 id 精确文本）；
    `encode_content_type` / `decode_content_type`（截断、非法 UTF-8/NUL、重复
    `duplicate content type property`、未知 id）；`encode_user_property` /
    `decode_user_properties`（多条重复保序，截断、非法 UTF-8/NUL、未知 id）。
    单属性解析器只认自身 id，不猜未知属性长度（不是 5.0 全量属性表）。
  - `PublishPacket` 增加 `payload_format_indicator : Int32?`、`content_type : String?`、
    `user_properties : Array[(String, String)]` 与 `with_payload_format_indicator` /
    `with_content_type` / `with_user_property`（追加保序），`with_packet_id` / `with_dup`
    保留三字段；默认 None/None/[] 与旧输出逐字节相同，3.1.1（level 4）带任一新属性
    编码时 abort。
  - `encode_publish_at_level(…,5)` 按固定顺序写 0x01 → 0x02 → 0x03 → 0x08 → 0x09 →
    0x26（可多条保序）；`decode_publish_at_level(…,5)` 的 PUBLISH 属性子集扩展为
    0x01/0x02/0x03/0x08/0x09/0x0B/0x26，任意同帧（白盒构造七项同帧含交错顺序与两条
    同名 User Property），重复 0x01/0x03 按协议拒绝，0x26 允许重复且保序，属性段首位
    未知仍按 M5.2 原样透传。
  - 白盒 13 条（`protocol/publish_properties_test.mbt`）：三项编码边界/往返/精确错误
    文本、0x26 重复与 40 条顺序保持、PUBLISH 5.0 带三项属性字节与往返、七项同帧、
    重复/非法帧拒绝、默认 3.1.1/5.0 字节不变、with_packet_id/with_dup 保留；四后端
    各 +13（native 410→423、wasm 336→349、wasm-gc 325→338、js 325→338）。
  - 真实 **Mosquitto 2.1.4**（`examples/live_mqtt5_publish_properties` +
    `scripts/check_mqtt5_publish_properties.py`，**不使用桩 broker**）：5.0 PUBLISH 带
    `0x01=1`、`0x03=application/json;charset=utf-8`、5 条 `0x26`
    （`trace-id=abc-123`、`seq=1`、`color=red`、`seq=2`、`color=blue`，含同名重复），
    并与 `0x08`/`0x09` 同帧；订阅端读回
    `payload_format_indicator=1 content_type=application/json;charset=utf-8
    user_properties=5 props_bytes=137`，User Property 顺序
    `trace-id=abc-123|seq=1|color=red|seq=2|color=blue` 原样；无属性 PUBLISH
    `props_bytes=0`；broker 对三项属性未丢弃/改写；本机摘要
    `MQTT5_PUBLISH_PROPS executed=14 passed=14 failed=0`，退出码 0；证据
    `docs/evidence/2026-12-18-publish-properties/`。真实链路只验证转发原样到达与顺序；
    `0x01=1` 非法载荷的 broker 校验、向 broker 发非法属性观察断连未构造（白盒覆盖），
    已如实写明。
  - CI `mqtt5-interop` job 增加 `Run MQTT 5.0 publish properties harness against
    Mosquitto` step，日志 `/tmp/mqtt5-publish-properties.log` 进同一 artifact，无 `|| true`。

### 变更

- 文档：`docs/MQTT5_SCOPE.md` / `docs/MQTT5_COVERAGE.md` 把 Payload Format Indicator /
  Content Type / User Property 从「仅 Will 侧」扩为「PUBLISH 与 Will 双侧」（0.7.9
  第七段）；`Request Problem Information` 与其余 M5.3 继续列待补；ROADMAP 台账补一行、
  待补清单更新；README / README_EN / DELIVERY 版本锚点与测试数同步到 0.7.9。
- 边界不变：未改 `protocol/*_at_level` 既有 3.1.1 行为；未铺 5.0 全量属性；高层
  `client/` `core/` `browser/` `async/` 仍只走 3.1.1；不做 AUTH 报文与共享订阅；未删
  证据目录。
- **没做清单（本轮未覆盖）**：Request Problem Information、AUTH 报文、共享订阅、其余
  5.0 属性语义（Receive Maximum / Maximum Packet Size / Topic Alias / Reason String /
  Assigned Client Identifier / Server Keep Alive / Authentication Method / Data）、
  5.0 路径 QoS2（3.1.1 既有 QoS2 不变）、认证类属性；全量 reason code / 全量属性一次性
  铺开永久不做。

## [0.7.8] - 2026-12-17

### 新增

- **MQTT 5.0 M5.3 第六段：请求/响应属性（CONNECT 0x19 / CONNACK 0x1A / PUBLISH 0x08、0x09）**：
  - `protocol/request_response.mbt`：
    * `REQUEST_RESPONSE_INFORMATION_ID = 0x19`（CONNECT，1 字节 0/1）：
      `encode_request_response_information` / `decode_request_response_information`（拒绝越界
      `request response information out of range: N (expected 0..1)`、截断、重复、未知 id），
      以及 `decode_connect_request_response_information(frame)` 从完整 5.0 CONNECT 帧取回；
    * `RESPONSE_INFORMATION_ID = 0x1A`（CONNACK，UTF-8 string）：
      `encode_response_information` / `decode_response_information`（拒绝截断、重复、非法
      UTF-8/NUL、未知 id）；
    * `encode_response_topic` / `decode_response_topic`（复用 `RESPONSE_TOPIC_ID = 0x08`，
      UTF-8 string，必须是合法 topic name、拒绝通配符 `+`/`#` 与 NUL）；
    * `encode_correlation_data` / `decode_correlation_data`（复用 `CORRELATION_DATA_ID = 0x09`，
      binary data，拒绝超长/截断/重复/未知 id）；
    * 错误文本精确到字节数与原因；每个属性解析器只认自己的 id、不猜未知属性长度，
      **不是 5.0 全量属性表**。
  - `ConnectPacket` 增加 `request_response_information : Int32?` 与
    `with_request_response_information(value)`；`encode_connect_at_level(…, 5)` 在 CONNECT
    Properties 写 0x19，与 `encode_connect_v5_with_session_expiry` 的 0x11 可同帧共存
    （0x11 在前、0x19 在后）；默认 None 仍写空属性 `0x00`（与 0.7.7 逐字节相同），3.1.1
    （level 4）带该属性编码时 abort。
  - `PublishPacket` 增加 `response_topic : String?`、`correlation_data : Array[Int32]?` 与
    `with_response_topic` / `with_correlation_data`；`with_packet_id` / `with_dup` 保留两字段。
    `encode_publish_at_level(…, 5)` 按 0x02 → 0x08 → 0x09 固定顺序写属性，默认全空仍 0x00
    （与 0.7.7 逐字节相同），level 4 带任一新属性 abort；`decode_publish_at_level(…, 5)` 的
    PUBLISH 属性子集扩展为 0x02/0x0B/0x08/0x09（支持同帧如 0x02+0x08+0x09+0x0B），属性段
    首位仍是未知 id 时保持 M5.2 原样透传。
  - 白盒 18 条（`protocol/request_response_test.mbt`）：四个属性的编码边界、往返与
    截断/重复/越界/非法 UTF-8/NUL/通配符/未知 id 精确错误文本；CONNECT 5.0 带 0x19 的完整
    字节、默认不变与 0x11 同帧；CONNACK 属性段 0x1A 解码；PUBLISH 5.0 带 0x08/0x09 字节与
    往返、0x02+0x08+0x09+0x0B 同帧、默认 3.1.1/5.0 字节不变、with_packet_id/with_dup 保留；
    四后端各 +18（native 392→410、wasm 318→336、wasm-gc 307→325、js 307→325）。
  - 真实 **Mosquitto 2.1.4**（`examples/live_mqtt5_request_response` +
    `scripts/check_mqtt5_request_response.py`，**不使用桩 broker**）：订阅方 5.0 CONNECT 带
    `0x19=1` 被 broker 接受（p5）；broker 的 CONNACK 属性段 11 字节
    `22000a27001e8480210014`（0x22 Topic Alias Maximum=10、0x27 Maximum Packet Size=2000000、
    0x21 Receive Maximum=20）**不含 0x1A Response Information**，单个属性解析器按设计拒绝
    未知首 id 0x22 并如实打印 `status=unparsed` 与原始 `props_hex`（不伪造；0x1A 编解码由
    白盒覆盖）；发布方发带 0x08 Response Topic `moon/mqtt5/reqresp/reply/1` 与 0x09
    Correlation Data `CA FE 01 02` 的 PUBLISH 经 broker 转发，订阅端原样读回
    （`props_bytes=36`），无属性 PUBLISH 两项缺失（`props_bytes=0`）；本机摘要
    `MQTT5_REQUEST_RESPONSE executed=17 passed=17 failed=0`，退出码 0；证据
    `docs/evidence/2026-12-17-request-response/`。**Mosquitto 2.1.4 不支持下发 0x1A 已如实
    记录；未构造订阅端按 Response Topic 回发响应的完整应用层往返**。
  - CI `mqtt5-interop` job 增加 `Run MQTT 5.0 request/response harness against Mosquitto`
    step，日志 `/tmp/mqtt5-request-response.log` 进同一 artifact，无 `|| true`。

### 变更

- 文档：`docs/MQTT5_SCOPE.md` / `docs/MQTT5_COVERAGE.md` 把 Request Response Information（0x19）、
  Response Information（0x1A）、PUBLISH 侧 Response Topic（0x08）与 Correlation Data（0x09）
  标为已支持（0.7.8 第六段），`Request Problem Information` 与其余 M5.3 继续列待补；ROADMAP
  台账补一行、待补清单更新；README / README_EN / DELIVERY 版本锚点与测试数同步到 0.7.8。
- 边界不变：未改 `protocol/*_at_level` 既有 3.1.1 行为；未铺 5.0 全量属性；高层 `client/`
  `core/` `browser/` `async/` 仍只走 3.1.1。
- **没做清单（本轮未覆盖）**：Request Problem Information、AUTH 报文、共享订阅、其它 5.0
  属性语义（Receive Maximum / Maximum Packet Size / Topic Alias / Reason String / Assigned
  Client Identifier / Server Keep Alive / Authentication Method / Data / PUBLISH 侧 Payload
  Format Indicator 与 Content Type / PUBLISH 侧 User Property）、5.0 路径 QoS2（3.1.1 既有
  QoS2 不变）、认证类属性；全量 reason code / 全量属性一次性铺开永久不做。

## [0.7.7] - 2026-12-17

### 新增

- **MQTT 5.0 M5.3 第五段：Message Expiry Interval（Property 0x02，PUBLISH 侧）**：
  - `protocol/message_expiry.mbt`：`MESSAGE_EXPIRY_INTERVAL_ID = 0x02`；
    `encode_message_expiry_interval(seconds : UInt32)` 编 `0x02 + 4 字节大端秒数`；
    `decode_message_expiry_interval(props)` 返回 `Result[UInt32?, String]`，拒绝截断
    （`message expiry interval truncated: need 4 value bytes, got N`）、重复
    （`duplicate message expiry interval property`）与未知 id
    （`unsupported property id 0xNN in message expiry parser`）并给精确错误文本。
    API 约定 `message_expiry_interval` 为 `UInt32`，**0 表示不过期**（编码时不写属性；
    缺失/0 均不过期）；非零才是剩余寿命。
  - `PublishPacket` 增加 `message_expiry_interval : UInt32`（默认 0）与
    `with_message_expiry_interval(seconds)`，`with_packet_id` / `with_dup` 保留该值。
    `encode_publish_at_level(…, 5)` 在非零时写 `0x02 + 4 字节`，默认 0 仍写空属性
    `0x00`（与 0.7.6 逐字节相同）；3.1.1（level 4）带非零值编码时 abort。
    `decode_publish_at_level(…, 5)` 暴露 `PublishPacket.message_expiry_interval`；
    属性段支持 0x02 与 0x0B 子集（含同帧），首位未知时保持 M5.2 原样透传。
  - 过期判定与本地行为：§3.3.2.4 无专用 reason code；提供
    `message_expiry_expired(seconds, elapsed_seconds)`、`PublishPacket::is_expired(elapsed_seconds)`
    与 `PublishPacket::message_expiry_drop_reason(elapsed_seconds)`（到期返回
    `Some("message expiry interval elapsed")`）。本仓当前没有 5.0 消息本地缓存队列，
    `client/` / `core/` / `browser/` / `async/` 仍只走 3.1.1；调用方持有消息达到剩余寿命时
    应不投递并把该原因写入日志，示例 `examples/live_mqtt5_message_expiry` 演示了
    elapsed=0/119 投递与 elapsed=120 丢弃的判定。
  - 真实 **Mosquitto 2.1.4** 互操作（`examples/live_mqtt5_message_expiry` +
    `scripts/check_mqtt5_message_expiry.py`，**不使用桩 broker**）：5.0 发布带
    `0x02=120` 与不带 `0x02` 的两条 PUBLISH，订阅端回读
    `message_expiry_interval=120`（`props_bytes=5`）与缺失时的 `0`（`props_bytes=0`），
    broker `-v` 日志记录两条 `Received/Sending PUBLISH`；本机摘要
    `MQTT5_MESSAGE_EXPIRY executed=15 passed=15 failed=0`，退出码 0；证据
    `docs/evidence/2026-12-17-message-expiry/`。**只验证属性写入与回读链路**；
    broker 端过期丢弃（持久会话离线排队超时）未构造，本地过期丢弃由白盒与示例覆盖。
  - 白盒 11 条（`protocol/message_expiry_test.mbt`）：0x02 编码边界（0/1/120/0x01020304/
    0xFFFFFFFF）、缺席与往返、截断/重复/未知 id 精确错误文本、PUBLISH 5.0 字节与默认不变、
    接收暴露属性值、0x02+0x0B 同帧、过期/未过期/缺失三条本地投递判定、
    `with_packet_id`/`with_dup` 保留；四后端各 +11
    （native 381→392、wasm 307→318、wasm-gc 296→307、js 296→307）。
  - CI `mqtt5-interop` job 增加 `Run MQTT 5.0 message expiry harness against Mosquitto`
    step，日志 `/tmp/mqtt5-message-expiry.log` 进同一 artifact，无 `|| true`。

### 变更

- **日期纠正**：0.7.4/0.7.5/0.7.6 的 CHANGELOG 日期与三个证据目录前缀按对应 tag/提交日
  `git log -1 --format=%cs`（均为 `2026-12-16`）回写；三个未来目录用 `git mv` 改为
  `docs/evidence/2026-12-16-mqtt5-subscribe-options/`、
  `docs/evidence/2026-12-16-mqtt5-subscription-identifier/`、
  `docs/evidence/2026-12-16-mqtt5-will-delay/`，历史文档中的未来日期引用统一回写为
  `2026-12-16`。
- 文档：`docs/MQTT5_SCOPE.md` / `docs/MQTT5_COVERAGE.md` 把 Message Expiry Interval
  （PUBLISH 侧 0x02）标为已支持（0.7.7 第五段），其余 M5.3 继续列待补；ROADMAP 台账补一行、
  待补清单更新；README / README_EN / DELIVERY 版本锚点与测试数同步到 0.7.7。
- 边界不变：未改 `protocol/*_at_level` 既有 3.1.1 行为；未铺 5.0 全量属性。
- **没做清单（本轮未覆盖）**：AUTH 报文、共享订阅、Message Expiry 之外的属性语义
  （Receive Maximum / Maximum Packet Size / Topic Alias / Reason String / Request Response
  Information / Request Problem Information / Assigned Client Identifier / Server Keep Alive /
  Authentication Method / Data / PUBLISH 侧 Payload Format Indicator、Content Type、Response
  Topic、Correlation Data）、Request/Response 其余属性、5.0 路径的 QoS2（3.1.1 既有 QoS2
  不变）、认证类属性（Authentication Method / Data）。

## [0.7.6] - 2026-12-16

### 新增

- **MQTT 5.0 M5.3 第四段：Will Properties 白名单（CONNECT Will Properties 0x18 / 0x01 / 0x03 / 0x08 / 0x09 / 0x26）**：
  - `protocol/will_properties.mbt`：`WillProperties` 与 `encode_will_properties` /
    `decode_will_properties`。六项白名单：`0x18 Will Delay Interval`（4 字节大端秒数
    0..4294967295）、`0x01 Payload Format Indicator`（0/1）、`0x03 Content Type`（UTF-8
    string）、`0x08 Response Topic`（UTF-8 string，校验合法 topic name、不得含通配符）、
    `0x09 Correlation Data`（binary）、`0x26 User Property`（UTF-8 string pair，可重复保序）。
    白名单外属性**原样不猜**：解码遇到未知 id 就停止解析，把它起始的剩余字节原样收进
    `unknown_raw`，重编码逐字节写回；截断/非法 UTF-8/非法值/重复单值属性给精确错误文本。
    **不是 5.0 全量属性表**。
  - `ConnectPacket` 增加 `will_properties : WillProperties` 与 `with_will_properties`；
    `encode_connect_at_level(…, 5)` 在 will topic 前写完整 Will Properties（默认空仍 `0x00`，
    与 0.7.5 逐字节一致）；`encode_connect_v5_with_session_expiry` 同时写 0x11 与 Will
    Properties；新增 `decode_connect_will_properties(frame)` 从完整 5.0 CONNECT 取回并解码；
    3.1.1（level 4）带非空 Will Properties 编码时 abort。
  - 真实 Mosquitto 2.1.4 两段实测（`examples/live_mqtt5_will_delay` +
    `scripts/check_mqtt5_will_delay.py`，**不使用桩 broker，桩不实现遗嘱**）：① Will Delay=3s、
    Session Expiry=60、非干净断开后订阅方收到遗嘱，实测 `elapsed_ms=3025`（直接跑）/
    `3030`（harness），日志保留精确 `closed_at_ms` / `received_at_ms`；② 断开后约 1s 同
    clientId 以 Clean Start=0 重连，`session_present=true`，随后 5000ms 超时窗口内收到 0 帧
    （`waited_ms=5007/5002 frames=0`）。Mosquitto 2.1.4 的 Will Delay 计时按整秒量化：
    不对齐秒边界时本机实测 2169/2615ms（提前 <1s）；示例只把关闭动作对齐到秒边界后测得
    3025/3030ms，harness 下界 2950ms（规范 3000ms 减 50ms 调度/测量容差，不是放宽到接受
    立即投递），实测现象与数据见 `docs/evidence/2026-12-16-mqtt5-will-delay/`。
  - 白盒 16 条（`protocol/will_properties_test.mbt`）：六项属性字节编码、往返解码、User
    Property 多条保序、未知属性原样保留不猜、非法输入精确错误文本、CONNECT 5.0 字节与
    `decode_connect_will_properties`、默认遗嘱属性仍 0x00；四后端各 +16
    （native 365→381、wasm 291→307、wasm-gc 280→296、js 280→296）。
  - CI `mqtt5-interop` job 增加 `Run MQTT 5.0 will delay harness against Mosquitto` step，
    日志 `/tmp/mqtt5-will-delay.log` 进同一 artifact，无 `|| true`。

### 变更

- 文档：`docs/MQTT5_SCOPE.md` / `docs/MQTT5_COVERAGE.md` 把 Will Properties 六项白名单与
  Will Delay 从「未做」改为已做（0.7.6 第四段），`5.0 全量属性一次性铺开` 与「5.0 全量
  reason code 一次性铺开」仍为永久不做；ROADMAP 台账补一行、待补清单更新；
  README / README_EN / DELIVERY 版本锚点与测试数同步到 0.7.6。
- 边界不变：未改 `protocol/*_at_level` 既有 3.1.1 行为；未铺 5.0 全量属性。
- **没做清单（本轮未覆盖）**：AUTH 报文、共享订阅、Message Expiry Interval、
  Request/Response 其余属性（Request Response Information / Request Problem Information 与
  PUBLISH 侧 Response Topic / Correlation Data）、5.0 路径的 QoS2（3.1.1 既有 QoS2 不变）、
  认证类属性（Authentication Method / Data）。

## [0.7.5] - 2026-12-16

### 新增

- **MQTT 5.0 M5.3 第三段 A：Subscription Identifier（Property 0x0B）**：
  - `protocol/subscription_identifier.mbt`：`encode_subscription_identifier` /
    `decode_subscription_identifier`（SUBSCRIBE 最多一次）/`decode_subscription_identifiers`
    （PUBLISH 多条按线上顺序保留）。值是最小 Variable Byte Integer，合法范围
    1..268435455；拒绝 0（`subscription identifier out of range: 0 (expected 1..268435455)`）、
    超界（`… 268435456 (expected 1..268435455)`）、非最小 varint（`subscription identifier
    varint not minimal: value 1 encoded in 2 bytes`）、截断（`subscription identifier varint
    truncated`）、超过 4 字节（`subscription identifier varint exceeds 4 bytes`）、
    SUBSCRIBE 重复 0x0B（`duplicate subscription identifier property`）与未知属性 id。
  - `SubscribePacket` 增加 `subscription_identifier : Int32?` 与
    `with_subscription_identifier(id)`；`encode_subscribe_at_level(…,5)` 写入 `0x0B + varint`
    属性块，不传时仍是空的 Properties Length `0x00`（与 0.7.4 逐字节一致）；3.1.1 路径不变。
  - `PublishPacket` 增加 `subscription_identifiers : Array[Int32]`（默认 `[]`，带 `with_*`
    副本保留）；`decode_publish_at_level(…,5)` 在属性段以 0x0B 开头时严格解析并填入，
    其它不透明属性段保持 M5.2 原样透传（ids 为空，旧行为不变）。上层通过
    `SubscribePacket.subscription_identifier` 与 `PublishPacket.subscription_identifiers`
    读取 id；示例同时断言 No Local / RAP / Retain Handling 三个选项与 0x0B 同帧字节布局。
  - 同 id 合并语义声明支持到哪一层：一个 SUBSCRIBE 最多一个 0x0B、作用于本帧全部 filter；
    不同 id 需拆多个 SUBSCRIBE。规范允许服务端对命中多个同 id 订阅的发布「合并为 1 份」
    或「按订阅各发 1 份且每份都带该 id」；本仓协议层按线上顺序保留所有 0x0B 不去重，
    桩选择合并（同 id 只发 1 份），Mosquitto 2.1.4 选择发 2 份（每份带 id=21），
    示例对两种都接受并写进 SCOPE/COVERAGE/证据 README。
  - 桩 `scripts/stub_broker_311.py --v5-subscription-identifier`（默认行为不变）：解析
    SUBSCRIBE 的 0x0B、回 SUBACK，按 id 分组投递并在 PUBLISH 回传同一 id，未带 id 的订阅
    转发不带该属性。桩仍是测试夹具、**不是可互操作对端**。
  - `examples/live_mqtt5_subscription_identifier` + `scripts/check_mqtt5_subscription_identifier.py`：
    单订阅带 id=7、多订阅不同 id（11/12）、多订阅同 id（21，重叠过滤器）、不传 id、
    DISCONNECT 0x00 分类；本机 `MQTT5_SUBSCRIPTION_IDENTIFIER executed=28 passed=28 failed=0`，
    证据 `docs/evidence/2026-12-16-mqtt5-subscription-identifier/`（含 Mosquitto 2.1.4
    最小往返退出码 0，同 id 重叠在真实 broker 上为 2 份各带 id=21）。已接进 CI
    `mqtt5-interop` job（新 step，失败日志进同一 artifact）。
- **M5.3 第三段 B：reason code 增量白名单**：`protocol/reason_codes.mbt` 按实际链路
  增长，共 **14 条**（不是 5.0 全量表）：SUBACK 0x00/0x01/0x02；PUBACK/PUBREC
  0x10/0x80/0x83/0x87/0x97；DISCONNECT 0x00/0x8B/0x8D/0x93/0x9C/0x9D。`classify_reason_code`
  按语境映射，未知码保留 `raw` 原始数值、`known() = None`、`is_unknown() = true`、
  `name() = None`，不猜名字、不塞进已知枚举；真实 Mosquitto 最小往返命中 DISCONNECT 0x00
  （Normal disconnection）。全量 reason code 一次性铺开仍是永久不做项，SCOPE 原文不动。
- 白盒 12 条（`protocol/subscription_identifier_test.mbt`）：0x0B varint 边界与五类非法输入、
  PUBLISH 多 id 顺序、SUBSCRIBE 带 id 字节与默认不变、选项+标识同帧字节、PUBLISH 解码
  暴露 id、reason code 14 条白名单与未知码保留。
- 四后端 `moon test`：native 353→365、wasm 279→291、wasm-gc 268→280、js 268→280（各 +12）。

### 变更

- 文档：`docs/MQTT5_SCOPE.md` / `docs/MQTT5_COVERAGE.md` 把 Subscription Identifier（0x0B）
  与 14 条 reason code 白名单标为已支持（0.7.5 第三段），其余 M5.3 继续列未支持并写分期
  判据；ROADMAP 台账补一行；README / README_EN / DELIVERY 版本锚点与测试数同步到 0.7.5。
- 边界不变：不铺全量 reason code（永久不做）；未碰 QoS2/遗嘱/持久会话/共享订阅；未改
  `protocol/*_at_level` 既有语义；高层 `client/` `core/` `browser/` `async/` 默认行为不变。

## [0.7.4] - 2026-12-16

### 新增

- **MQTT 5.0 M5.3 第二段：SUBSCRIBE 订阅选项（No Local / Retain As Published /
  Retain Handling）**：`protocol/subscribe_options.mbt`
  - 按 MQTT 5.0 §3.8.3.1，三种选项在 SUBSCRIBE 载荷的 1 字节 Subscription Options
    里（No Local 位 `0x04`、Retain As Published 位 `0x08`、Retain Handling 位 4-5
    取值 0/1/2）；`decode_subscription_options` 校验保留位、QoS=3 与 Retain
    Handling=3，并分别给出精确错误文本 `subscribe options reserved bits must be zero`
    / `subscribe options bad qos` / `retain handling out of range: 3 (expected 0..2)`。
  - 同时提供任务口径的三个选项 id 属性式编解码：
    `encode_subscribe_option_property` / `decode_subscribe_option_properties`
    （id `0x04` / `0x08` / `0x09`），拒绝长度不是 1（`subscribe option 0xNN value
    must be 1 byte, got N`）、重复 id（`duplicate subscribe option 0xNN`）、未知 id
    （`unsupported property id 0xNN in subscribe options parser`）与 0..2 之外的值。
  - `Subscription` 增加 `no_local` / `retain_as_published` / `retain_handling`
    字段与 `new_with_options` / `with_*` 构造器；`encode_subscribe_at_level(…, 5)`
    写入选项字节，**默认选项的输出与 0.7.3 逐字节相同**（白盒断言）；3.1.1 帧布局
    与 `encode_subscribe` 默认入口不变，非默认选项走 level 4 会显式 abort。
  - 客户端侧行为辅助：`retain_handling_allows_retained`（RH 0 总是接收、1 仅新订阅
    接收、2 不接收）与 `retain_flag_on_forward`（RAP=1 保留 RETAIN、0 清掉）；
    `examples/live_mqtt5_subscribe_options` 用这两个函数处理保留/转发消息。
    **No Local 只在编码/解码侧支持，语义由对端处理**（SCOPE 写明）。
  - 白盒 13 条（`protocol/subscribe_options_test.mbt`）：选项字节往返、三条非法
    输入精确错误、属性式长度/重复/未知/越界、带选项的 5.0 帧字节、不传选项与
    0.7.3 逐字节一致、RH 0/1/2 与 RAP 判定矩阵。
- **桩侧开关**：`scripts/stub_broker_311.py --v5-subscribe-options`（默认行为
  不变，仍只认级别 4 / 回 0x84）：解析 5.0 SUBSCRIBE 选项并回 SUBACK，按 RH 0/1/2
  投递保留消息（RH1 仅新订阅发），对订阅后的转发 PUBLISH 按 RAP 决定 RETAIN 标志。
  桩仍明确是测试夹具、**不是可互操作对端**。
- `examples/live_mqtt5_subscribe_options` + `scripts/check_mqtt5_subscribe_options.py`：
  对桩跑 RH 0/1/2 + 重订 RH1 + RAP 0/1 转发，客户端退出码 0；本机
  `MQTT5_SUBSCRIBE_OPTIONS executed=30 passed=30 failed=0`，证据
  `docs/evidence/2026-12-16-mqtt5-subscribe-options/`。已接进 CI `mqtt5-interop`
  job（新 step，失败日志进同一 artifact）。本机 Mosquitto 2.1.4 上同一示例最小
  往返退出码 0（`04-mosquitto-minimal.log`，单独记一份）。
- 四后端 `moon test`：native 340→353、wasm 266→279、wasm-gc 255→268、js 255→268（各 +13）。

### 变更

- 文档：`docs/MQTT5_SCOPE.md` / `docs/MQTT5_COVERAGE.md` 把 Subscription Options
  （No Local / RAP / Retain Handling）标为已支持（0.7.4 第二段）并更新核对入口；
  ROADMAP 台账补一行；README / README_EN / DELIVERY 版本锚点与测试数同步到 0.7.4。
- 边界不变：未铺全量 reason code（永久不做）；未碰 QoS2/遗嘱/持久会话；未改
  `protocol/*_at_level` 既有语义；高层 `client/` `core/` `browser/` `async/` 默认
  行为不变（不传选项时帧字节逐字节一致）。

## [0.7.3] - 2026-12-16

### 修正

- **CI `mqtt5-interop` 从红到绿（#170 → #173）**：run #170（`2027c3b`，job `MQTT 5.0
  M5.1/M5.2 negotiation, properties and 3.1.1 fallback`，失败 step `Run MQTT 3.1.1 / 5.0
  interop harness against Mosquitto`）首条错误为
  `FAIL broker-started :: port=18830 log=…: Error: Unable to open config file
  /tmp/moon-mqtt5-9o33d6hx/mosquitto.conf.`；`572a5a7` 给 harness 的临时目录/配置显式
  `chmod 755/644` 并在 broker 起不来时打印 mosquitto 最后 10 行，但 run #171 仍因
  Ubuntu AppArmor 策略不放行 `/tmp` 配置而报同一错误；`fc59f01` 移植仓内另两个
  Mosquitto harness 的 AppArmor 探测与 `/etc/mosquitto` 配置回退并落 `::error::`
  注解，run #172 的 broker 已起来（`broker config path: policy dirs`），只剩
  `FAIL broker-log-level4`——artifact 显示 Mosquitto 2.0.x 把 MQTT 3.1.1 记作
  `(p2, c1, k60)` 而 2.1.4 记作 `(p4, …)`；`028035e` 改为按客户端 id 行接受 p2/p4、
  5.0 必须 p5，run #173 全绿（12 个 job 全部 success）。三次失败与修复的 artifact
  原文见 `docs/evidence/2026-12-16-mqtt5-interop-ci-fix/`。
- **`.gitignore` 的 `*.mbti` 与跟踪文件矛盾**：`transport/mtls/pkg.generated.mbti`
  由 `moon check` 生成且自 0.4.0 起被 force-add，`.gitignore` 又列了 `*.mbti`。
  本轮 `git rm --cached` 取消入仓；删掉本地副本后 `moon check --target all --deny-warn`
  通过并重新生成该文件，四后端 `moon test` 全过，构建不依赖入库副本。

### 新增

- **MQTT 5.0 M5.3 第一段：Session Expiry Interval（属性 0x11）**：`protocol/session_expiry.mbt`
  解释这一个属性——4 字节大端无符号秒数（0..4294967295）；`encode_session_expiry_interval`
  / `decode_session_expiry_interval`（缺席返回 `None`；截断、重复、0x11 之外的属性 id
  分别返回精确错误文本 `session expiry interval truncated: …` / `duplicate session expiry
  interval property` / `unsupported property id 0xNN in session expiry parser`）；接入三个
  报文：`encode_connect_v5_with_session_expiry`（CONNECT 5.0 可变头 Properties）、
  `decode_connack_at_level(…, 5)` + 属性解码（CONNACK）、
  `encode_disconnect_v5_with_session_expiry` / `decode_disconnect_v5_session_expiry`
  （5.0 DISCONNECT，reason 0x00）。旧的 `encode_connect_at_level`、`encode_disconnect()` 与
  3.1.1 帧布局一字节不变（`protocol/connect.mbt` 抽出内部 `encode_connect_impl`，空属性
  输出仍是 `0x00`）。
- **白盒 10 条**（`protocol/session_expiry_test.mbt`）：0 / 60 / 0x01020304 / 0xFFFFFFFF
  编码边界；负数与 >0xFFFFFFFF 拒绝且断言精确错误文本；缺席返回 None 与往返；截断
  （got 3 / got 0）；重复；未知 id 0x21；CONNECT 5.0 注入属性并核对 3.1.1 与空属性
  入口不变；CONNACK 5.0 属性解码；DISCONNECT 5.0 编解码与旧 `0xE0 0x00` 不变。
- **桩侧场景**：`scripts/stub_broker_311.py` 新增 `--v5-session-expiry`（默认行为不变，
  仍只认级别 4 / 回 0x84）：解析 CONNECT 里的 0x11 并在 5.0 CONNACK 回显
  `20 08 00 00 05 11 00 00 00 3c`，按 5.0 布局处理 SUBSCRIBE/PUBLISH/回声/DISCONNECT。
  桩仍明确是测试夹具、**不是可互操作对端**。
- `examples/live_mqtt5_session_expiry` + `scripts/check_mqtt5_session_expiry.py`：对桩跑
  5.0 CONNECT(0x11=60) → CONNACK 回显 60 → SUBSCRIBE/PUBLISH(QoS1)/回 PUBACK → 带 0x11 的
  DISCONNECT，客户端退出码 0；本机实测 `MQTT5_SESSION_EXPIRY executed=17 passed=17 failed=0`，
  证据 `docs/evidence/2026-12-16-mqtt5-session-expiry/`（桩日志、客户端 stdout+退出码、
  harness 输出、README）。已接进 CI `mqtt5-interop` job（新 step，失败时与其他日志一起
  上传 artifact）。

### 变更

- 四后端 `moon test`：native 330→340、wasm 256→266、wasm-gc 245→255、js 245→255（各 +10）。
- 文档：`docs/MQTT5_SCOPE.md` / `docs/MQTT5_COVERAGE.md` 把 Session Expiry Interval 标为
  已支持（0.7.3 第一段），其余属性与原因码继续列未支持（待补，M5.3）；`docs/evidence/2026-12-16-mqtt5-fallback/README.md`
  与 ROADMAP 把 `mqtt5-interop` 的 runner 结果从「待观察」改为 run #173 success；
  README / README_EN / DELIVERY 版本锚点与测试数同步到 0.7.3。
- 边界不变：M5.3 其余项（原因码表、其它属性、AUTH、共享订阅、Will Delay 等）未做；高层
  `client/` `core/` `browser/` `async/` 仍只发级别 4；对外受支持协议版本仍只报 3.1.1。

## [0.7.2] - 2026-12-16

### 新增

- `scripts/stub_broker_311.py`：只认协议级别 4 的极简 MQTT broker 桩（Python 标准库）。收到级别 5 的
  CONNECT 回 5.0 布局的 CONNACK `0x84`（Unsupported Protocol Version：ack flags 0、reason 0x84、
  空 Properties Length）；级别 4 回 `0x00` 并可走一次 QoS1 往返（SUBSCRIBE/SUBACK、PUBLISH/PUBACK、
  按订阅回声、PINGREQ/PINGRESP、DISCONNECT）；每帧打日志并写明协议级别。**是测试夹具，不是可互操作对端**：
  不含 QoS2 / 遗嘱 / 保留消息 / 持久会话 / 认证。
- `examples/live_mqtt5_fallback` + `scripts/check_mqtt5_fallback.py`：5.0 → 3.1.1 降级真链路。
  先以级别 5 发 CONNECT 收 0x84，`decode_connack_at_level(…, 5)` 落到被拒分支、
  `negotiate_protocol_level(5, …)` 返回 4，再以级别 4 重连走完 CONNECT→CONNACK→SUBSCRIBE/SUBACK→
  PUBLISH(QoS1)/PUBACK→收回声→回 PUBACK→DISCONNECT，进程退出码 0。本机实测
  `MQTT5_FALLBACK executed=19 passed=19 failed=0`，证据 `docs/evidence/2026-12-16-mqtt5-fallback/`
  （桩日志、客户端日志与退出码、harness 输出、Mosquitto 复跑；README 写明桩不是互操作对端）。
- CI 新增 `mqtt5-interop` job：ubuntu-latest 上用 apt 装 Mosquitto 并以固定端口 18830 真跑
  `scripts/check_mqtt5_interop.py`，再跑 `scripts/check_mqtt5_fallback.py`（桩由 python 直接起）；
  装不上或找不到 binary 时**显式打印 `::error::SKIP …` 并 exit 1**，不用 `|| true` 伪装。
  `scripts/check_mqtt5_interop.py` 支持 `MOON_MQTT5_PORT` 固定端口。
- 白盒 +2（`protocol/mqtt5_test.mbt`）：0x84 CONNACK 经 `decode_connack_at_level(…, 5)` 后被拒、
  `negotiate_protocol_level(5, …)` 返回 4；发 4 收到 0x84 则返回 Err。

### 变更

- 四后端 `moon test`：native 328→330、wasm 254→256、wasm-gc 243→245、js 243→245（各 +2）。
- 文档：`docs/MQTT5_SCOPE.md` 把降级写成「真链路（桩 broker）+ 白盒」并写清桩的边界；
  `docs/MQTT5_COVERAGE.md` 对应行与核对入口同步；ROADMAP 台账补一行；README / README_EN / DELIVERY
  版本锚点同步到 0.7.2。
- 行为不变：未改 `protocol/*_at_level` 语义与 3.1.1 帧布局，未做 M5.3；高层 `client/` `core/`
  `browser/` `async/` 仍只发级别 4。

## [0.7.1] - 2026-12-15

### 修正

- `README.md` / `README_EN.md` 的「实现清单」与「已知边界」两处仍写着「本仓不解析 5.0 报文」「5.0 报文与属性语义
  全部未实现（待补，M5.1 → M5.3）」，与同一文档能力表里的「M5.1 / M5.2 已支持（0.7.0）」自相矛盾。改为：
  M5.1 / M5.2 已随 0.7.0 落地，M5.2 只读长度、跳过并原样透传属性字节、不解释属性；M5.3 的原因码表、属性语义、
  AUTH 与共享订阅待补；默认入口与高层客户端仍只发级别 4。
- `moon.mod` 的 `description` 仍写「5.0 为后续路线」，与 0.7.0 已发布内容不符（该字段随包进入注册表），
  改为「MQTT 5.0 的 M5.1 版本协商与 M5.2 Properties 框架已落地，M5.3 待补」。
- 安装锚点同步到 `0.7.1`（`README.md`、`README_EN.md`、`DELIVERY.md`）。
- 实现与公开 API 与 `0.7.0` 相同，本版只校订文档与包描述。

## [0.7.0] - 2026-12-15

### 新增

- **MQTT 5.0 M5.1 版本协商**：`protocol/connect.mbt` 新增 `encode_connect_at_level(pkt, level)`
  （level 4 = 3.1.1，字节与 `encode_connect` 相同；level 5 只多写级别字节 5 与 keep_alive 后的空
  Properties Length）与 `decode_connack_at_level(data, level)`（5.0 CONNACK 解 ack flags + reason +
  Properties，属性只跳过并透传）；`protocol/version.mbt` 新增 `MQTT_5_LEVEL`、
  `is_mqtt_5_level`、`is_negotiable_level`、`negotiate_protocol_level(sent, connack)`（发 5 被接受 → 5，
  收到 0x84 → 退回 4），`protocol_level_name(5)` 返回 `Some("MQTT 5.0")`。默认入口与高层客户端仍只发 3.1.1。
- **MQTT 5.0 M5.2 Properties 框架**：`protocol/properties.mbt` 提供属性长度的变长读取
  （`read_properties_length`，拒绝截断与超过 4 字节）、整段跳过并原样透传（`skip_properties`）与
  编码回写（`encode_properties_length` / `encode_properties`），**不解释任何属性标识符与值**。
  `protocol/publish.mbt`、`protocol/subscribe.mbt` 新增按级别入口
  （`encode_publish_at_level` / `decode_publish_at_level` / `decode_puback_at_level` /
  `encode_subscribe_at_level` / `decode_suback_at_level`）：level 4 委托回原 3.1.1 路径，level 5 在
  对应位置插入空属性占位或跳过并透传属性段。既有公开 API 签名与 3.1.1 帧布局不变。
- `examples/live_mqtt5` + `scripts/check_mqtt5_interop.py`：对真实 Mosquitto 2.1.4 跑 3.1.1 与 5.0
  各一次 `CONNECT → CONNACK → SUBSCRIBE/SUBACK → PUBLISH(QoS1)/PUBACK → 收回声 → 回 PUBACK →
  DISCONNECT`，两个进程退出码 0；5.0 侧把每帧跳过的属性字节数与原始帧十六进制打印出来，由 harness
  里**独立的 Python 解析器**按 MQTT 5.0 规则重解并核对一致（CONNACK 实发 11 字节属性，SUBACK/PUBLISH/
  PUBACK 各 0 字节），broker 日志认到 `(p4, …)` 与 `(p5, …)` 两种客户端。本机实测
  `MQTT5_INTEROP executed=23 passed=23 failed=0`，日志
  `docs/evidence/2026-12-15-mqtt5-properties/01-mqtt5-interop.log`。
- 白盒 13 条（`protocol/mqtt5_test.mbt`）：Properties Length 边界 0 / 127 / 128 / 四字节 / 超长（5 字节）/
  截断；跳过与透传字节原样；`encode_*_at_level(…, 4)` 与旧入口逐字节相同；5.0 CONNACK/SUBACK/PUBLISH/
  PUBACK 的解码与未映射原因码拒绝；`negotiate_protocol_level` 四种输入。
- `protocol/version_test.mbt`：`protocol_level_name(5)` 由 `None` 改为 `Some("MQTT 5.0")`，并断言
  `is_mqtt_311_level(5)` 仍为 false（对外受支持版本只 3.1.1）。

### 变更

- 四后端 `moon test`：native 315→328、wasm 241→254、wasm-gc 230→243、js 230→243（各 +13，均为上述白盒）。
- 文档三态口径：README / README_EN 能力表拆出 M5.1、M5.2 两行（已支持，0.7.0）与 M5.3 一行（待补）；
  `docs/MQTT5_SCOPE.md` 改为「M5.1/M5.2 已落地、M5.3 待补」；`docs/MQTT5_COVERAGE.md` 更新逐项状态与
  核对入口；ROADMAP 里程碑编号里 M5.1 / M5.2 标完成并记台账。

### 未做

- **M5.3 全部未做**：5.0 原因码表（只映射 CONNACK 0 与 132）、属性语义（Topic Alias / Session Expiry /
  User Property 等）、AUTH 与 DISCONNECT 原因码、共享订阅与 Subscription Identifier。
- 5.0 降级真链路未执行（`negotiate_protocol_level` 只有白盒；本机没有只支持 3.1.1 的 broker）。
- `scripts/check_mqtt5_interop.py` 未串进 CI，runner 上未跑过。

## [0.6.0] - 2026-12-14

### 新增

- CLI `--tls` / `--mtls`（ROADMAP 的 M6）：`cmd/moon-mqtt` 的 `pub` / `sub` / `will` 三个子命令都能走 TLS。
  `--tls` 配 `--ca CA.pem`（缺省用系统信任库）与可选 `--sni NAME`，走 `transport/tls`；`--mtls` 强制
  `--cert` + `--key`（再可加 `--ca` / `--sni`），走 `transport/mtls`。参数在连网之前校验：文件不存在、
  只给证书不给私钥、`--tls` 与 `--mtls` 同时给，三种都在这里报错；TLS 分支与明文分支在调用图上互不可达，
  没有「握手失败退回明文」的边。
- `scripts/tls/run_cli_tls.py`：CLI 层 TLS 验收。起 `scripts/tls/tls_broker.py`，跑单向与双向两次完整往返
  （CONNECT→CONNACK→SUBSCRIBE/SUBACK→PUBLISH(QoS1)/PUBACK→收回声→DISCONNECT，两个进程退出码 0），
  三条拒绝路径，再用一个只记首字节的监听断言「不回落明文」（对端收到 0x16 而不是 0x10）。本机 Windows 实测
  `CLI_TLS executed=8 passed=8 failed=0`，协商 `TLSv1.3 / TLS_AES_256_GCM_SHA384`，mTLS 侧 broker 看到客户端证书
  `CN=moon-mqtt-client`；日志 `docs/evidence/2026-12-14-cli-tls/01-cli-tls.log`。

### 变更

- `cmd/moon-mqtt` 的 TLS 参数解析单独成 `tls_options.mbt`，并补 15 条白盒：默认明文、两组开关的正常解析、
  互斥 / 成对 / 缺文件三类拒绝，以及「TLS 连接失败只返回 `tls: ...` 的 Err、不回落明文」。
- README / README_EN 补 CLI 的 TLS 用法与限制（`--snapshot` 与 TLS 互斥），能力表与「TLS 的三层说法」
  从「待补（M6）」改为「已支持」；ROADMAP 的 M6 行与 TLS 收尾项标记完成。
- 会话保存 / 恢复 / 重放的延迟与内存基线：新增 `examples/bench-session`（单进程、无 broker、无网络，
  纳秒级进程内时钟 + 进程自身峰值 RSS），测 `save_atomic`（含 `sync=Full` + rename）、`load_client`
  （读 + JSON 解码 + MQTT 语义校验）与 64 条在途帧重放。本机 5 轮（debug 构建）中位区间：写入
  1.84～2.19 ms、读取+校验 1.37～1.41 ms、重放 109～170 µs（每帧 1.7～2.7 µs）、峰值 RSS
  6996～7192 KiB；文档 `docs/SESSION_BASELINE.md`，原始输出
  `docs/evidence/2026-12-14-session-baseline/01-bench-session.log`。对等实现对照未做成：MQTT.js 自带的
  `mqtt.Store()` 是内存实现、Paho Python 明说不落盘、Paho C 的落盘路径本机未构建也未核实，故只给本库
  绝对值，不写跨实现比较（「无对等实现」这句写在文档里）。

## [0.5.0] - 2026-12-14

### 新增

- `transport/mtls`：MQTT over 双向 TLS。`MtlsConfig` 提供 `with_ca` 与 `with_client_identity`；`ClientIdentity::from_pem` / `load` 在发出任何字节之前校验私钥是不是叶子证书对应的那把（`@x509.Cert::spki.holds`），只配证书或只配私钥、链为空、PEM 坏掉都返回 `Err`；`connect_mtls` 完成 TCP 连接、TLS 握手与 broker 证书校验并出示客户端证书；`MtlsConn` 的 `write` / `read_some` / `tls_version` / `close` 沿用全仓 `Array[Int32]` 字节接缝。工具链 `moonbitlang/core/async/tls` 的客户端入口没有注入客户端证书的参数（`Tls::client` 只有 `host` / `sni` / `require_shutdown` / `trust`），这条路径改由纯 MoonBit 的 `moonbitstack/moontls` 驱动；`moon.mod` 因此新增 `moonbitstack/moontls@0.10.5`、`moonbitstack/mooncred@0.8.2`、`moonbitstack/moonseed@0.2.2`。
- `examples/mtls-probe` + `scripts/tls/run_mtls_probe.py`：五个场景的 mTLS 验收（受信客户端证书的完整 MQTT 往返、客户端证书缺失、私钥与证书不匹配、对端拒绝不受信客户端证书、客户端不受信服务端 CA）。harness 现场生成自签 CA、受信客户端证书与不受信 CA 链，起一个 `--client-ca` 的本地 broker，再从 broker 日志核对对端看到的拒绝原因（`PEER_DID_NOT_RETURN_A_CERTIFICATE` / `CERTIFICATE_VERIFY_FAILED`）与成功握手携带的客户端证书。本机 Windows 实测 `mtls-probe: 5/5 scenarios passed`，协商 `TLSv1.3 / TLS_AES_256_GCM_SHA384`。
- CI 新增 `mtls-handshake` job（ubuntu-latest / windows-latest 双矩阵）；`tls-handshake` job 补「记录 TLS 后端」步骤，Linux 上打印 `uname -srm` 与 `openssl version -a`，让 OpenSSL 那条路径在日志里可指认。
- `examples/perf-baseline`：编解码吞吐（32 / 256 / 1024 B × QoS 0 / 1）、mTLS 记录层开销与进程峰值 RSS 的基线程序。读数与测量条件写进 `docs/PERFORMANCE_BASELINE.md`。
- `docs/API_STABILITY.md`：稳定 / 实验 / 非 API 三级划分、破坏性变更清单、0.y.z 阶段的版本号规则与弃用流程。
- `examples/downstream-app`：只使用公开 API 的独立包，走完 CONNECT → CONNACK → SUBSCRIBE → SUBACK → PUBLISH(QoS1) → PUBACK → 下发 PUBLISH → DISCONNECT，作为「下游程序需要的公开面够用」的集成形状证据。`docs/ADOPTION.md` 同时写明它是**示例，非外部采用**、也不证明注册表消费链路；外部采用证据实测为「暂无」（stars / forks / watchers / issue 均 0，mooncakes 下载 326 次，含 CI 与本机拉取）。
- `docs/RELEASES.md`：tag ↔ Release 对照、缺口定位与补齐用的标题与正文。
- CI 工具链安装兼底：`Setup MoonBit`（`hustcer/setup-moonbit@v1`）失败后不再重试同一个 action，而改用官方安装脚本直装（`powershell.ps1` / `unix.sh`），四轮退避重试（20/40/60 秒），每轮结果打 `::notice::` / `::warning::`，最终失败打 `::error::`。四个用到工具链的 job 都挂了这层兜底。
- `scripts/check_windows_console_ctrlc.py` + `examples/ctrlc-probe`：Windows 真实控制台 Ctrl+C 的判定工具。脚本用 `CREATE_NEW_CONSOLE` 起被测进程，父进程无条件 `FreeConsole` 后 `AttachConsole`，再用 `GenerateConsoleCtrlEvent(CTRL_C_EVENT, 0)` 投给该控制台（`CTRL_C_EVENT` 带非零进程组 id 会被系统忽略，这是之前一直失败的原因）；探针只等 `@async.is_being_cancelled()`，用来把「运行时未映射」和「CLI 卡在阻塞读」分开。
- `scripts/check_mosquitto_tls_interop.py` + `examples/mtls-interop`：与**真实 broker**（Mosquitto 2.1.4 的 `mqtts` 监听 + `require_certificate true`）的双向 TLS 互操作，共 4 个用例：**3 个是真实服务端互操作**（受信客户端证书成功握手、缺证书被拒 `certificate_required`、不受信客户端证书被拒 `unknown_ca`），**1 个（私钥不匹配）在客户端本地即拒、不计入互操作**。断言同时看客户端退出码与 broker 日志（协商 TLSv1.3 / `peer did not return a certificate` / `certificate verify failed`）。本机实测 `MOSQUITTO_TLS_INTEROP executed=4 ok=1 missing=1 mismatch=1 untrusted=1`，日志存 `docs/evidence/mosquitto-tls-interop.md`。
- CI 新增 `tls-mosquitto-interop` job（ubuntu-latest，装 mosquitto 后跑同一条 harness，证书现场生成）。
- `examples/quickstart`：`moon add` 之后 15 行内连上 broker、订阅、发 QoS1、收回声；README「快速开始」改为直接贴这段代码。本机对 Mosquitto 2.1.4 实测输出 `收到回声: demo/hello -> 2 字节`。
- `docs/MQTT5_COVERAGE.md`：MQTT 5.0 逐属性覆盖度盘点（协议版本、Properties 框架、原因码、AUTH 报文、Session Expiry / Receive Maximum / Maximum Packet Size / Topic Alias / User Property / Reason String / Subscription Identifier / Will Delay / Payload Format Indicator / Message Expiry / Content Type / Response Topic / Correlation Data / Subscription Options / Shared Subscription 等），每条写明「未支持」可核对的位置；ROADMAP 对应新增「MQTT 5.0：分阶段 M5.1 → M5.3」分组。

### 变更

- 四后端 `moon test`：native 293→300、wasm 234→241（`transport/mtls` 的 7 条白盒在两个后端各跑一遍），wasm-gc 与 js 仍 230，失败 0。
- 测试凭据：`transport/mtls/testdata/` 新增一次性自签的客户端/服务端证书与私钥，只供 `moon test` 与基线程序使用；`scripts/tls/generated/` 仍然不入库。
- README / README_EN / CHANGELOG 对 TLS 的表述统一为「`transport/tls` 只做服务端认证，`transport/mtls` 做双向认证」，三处一致。
- `docs/ADOPTION.md` 复测：2026-12-12 重取 stars / forks / watchers / issue（仍均 0）与 mooncakes 下载（326 → 329），结论仍为「暂无外部采用」。
- `docs/PERFORMANCE_BASELINE.md` 增「复测（2026-12-12）」一节与五次测量的合并区间：同一条命令的编解码读数在不同负载下能差 1.7 倍，记录层块相对稳；文档从「单一数字」改为「量级 + 区间」，并写清什么不该拿来判回归。
- `docs/ARCHITECTURE.md` / `ROADMAP.md`：`async/` 不再是「只挂骨架未接运行时」——两条 TLS 路径已经用 `@socket.Tcp` + `@async.with_timeout_opt` 把它接到真实异步 IO 上（证据：`examples/tls-probe`、`examples/mtls-probe`）；明文 native 路径仍走阻塞 `transport/`，属有意保留。
- `docs/PERFORMANCE_BASELINE.md` 第三次复测（2026-12-13 三轮）：改成八次测量的区间（如 codec QoS0/32B 80645 ～ 139860 消息/秒，mtls_record 15552 ～ 19380，峰值内存 8772 ～ 9424 KiB），并写清命令与机器。
- 文档口径同步：与 Mosquitto 的 `mqtts://` 双向 TLS 互操作从「未做」改为「已跑通（4 用例中 3 个为服务端互操作；私钥不匹配那支是本地拒绝）」，README / README_EN / DELIVERY / docs/INTEROPERABILITY.md / docs/TLS_SCOPE.md 同一说法；CLI `--tls` / `--mtls` 仍写未做。

### 未做

- 仓库 About 补 TLS 能力、`v0.3.3` 的 Release 补齐：两步都是 GitHub 元数据写入，本机没有 `gh`、也没有 `GITHUB_TOKEN`，**未执行**；命令与正文见 `docs/RELEASES.md`。
- `v0.3.5` / `v0.3.15` / `v0.3.16` 三个 tag 只存在于本地（`git ls-remote --tags origin` 里没有），要补 Release 得先把 tag 推到 origin，而那属于发版动作，本轮不做；四个 tag 的核实结论与命令在 `docs/RELEASES.md`。
- Windows 真实控制台 Ctrl+C：已用正确路径复测（投递成功），但最小探针 15 秒内未观察到运行时取消标记，**运行时未把控制台事件映射到 `is_being_cancelled()`**；状态记为「已知限制（环境依赖）」，判定脚本与探针已入库，运行时改好后自动变成真断言。
- Linux / macOS 的 OpenSSL 后端本机未跑，以 CI 为准；本机只跑过 Windows。
- CLI 的 `--tls` / `--mtls` 开关（**待补，M6，不是永久不做**）与带口令的加密私钥加载仍未做；与 Mosquitto 的 `mqtts://` 互操作已在上「新增」段记为跑通（4 用例中 3 个为服务端互操作），不在此列。

## [0.4.0] - 2026-12-09

### 从 0.3.20 升级必读（破坏性）

- 删除 `transport` 包里的同步 TLS 占位骨架：`transport.TlsConfig`、`transport.TlsClient`、`transport.connect_tls` 及其 `write` / `read_some` / `wait_read` / `close` 全部移除。这些入口从未工作过，一律返回 `Err("TLS transport skeleton: ... not implemented")`，删除它们不会让任何原本能跑的程序跑不起来，但引用过这些类型的代码需要改指到新的 `transport/tls` 子包。
- 原骨架预留的 `cert_file` / `key_file`（双向 TLS）字段一并删除，不留假装支持的配置项。双向 TLS 在 0.4.0 时仍未实现（`main` 上的 `transport/mtls` 要等下一版，见后续发布记录）。
- 明文 TCP 路径（`transport.TcpClient`、`client/`、`cmd/moon-mqtt`）的公开签名与行为完全不变。

### 新增

- `transport/tls` 子包：MQTT over TLS 的真实传输，支持 `native` 与 `wasm`。`TlsConfig::new(host, port)` 加 `with_ca` / `with_sni` / `without_verification` 三个 builder；`connect_tls` 完成 TCP 连接 + TLS 握手 + 证书链与主机名/SNI 校验，失败返回 `Err` 且不回落明文；`TlsConn::write` / `read_some` / `close` 沿用全仓 `Array[Int32]` 字节接缝，`read_some` 按 max 截断并把多读到的字节留在本地缓冲，对端关闭返回空数组。
- TLS 后端复用工具链 `moonbitlang/core/async/tls`（Apache-2.0，Windows Schannel / POSIX OpenSSL），不自写 Schannel/OpenSSL 的 C 存根。原设计稿打算自写 FFI，落地时改路线：本仓的自研价值在 MQTT 协议与会话状态机，自写密码学代码只会增加未经审计的攻击面，且本机没有 C 工具链、写了也无法编译验证。依赖边界在 `docs/TLS_SCOPE.md` 写明。
- `protocol/`、`session/`、`core/` 零改动：TLS 路径直接驱动本来就传输无关的 `async.AsyncClient`，加密只存在于 socket 边界。
- `examples/tls-probe`：七场景验收探针（指定 CA 成功往返、关闭校验成功往返、系统信任库拒绝、自签名拒绝、主机名不匹配拒绝、SNI 不符拒绝、过期证书拒绝），逐条打印 PASS/FAIL，有失败则退出码 1。每轮读套 3 秒超时，broker 不回包时收敛而不是挂死；负路径只有拿到 `tls: handshake failed` 前缀才算通过，连不上 broker 不会被伪造成「证书校验拒绝」。
- `scripts/tls/`：`make_certs.py` 生成测试 CA 与 good/self/mismatch/expired 四套服务端证书；`tls_broker.py` 是最小 MQTT 3.1.1 over TLS broker（CONNECT/CONNACK、SUBSCRIBE/SUBACK、QoS0 转发与 QoS1 PUBACK、PINGREQ/PINGRESP、DISCONNECT）；`run_tls_probe.py` 是 harness，拉起四个 broker、跑探针、再从 broker 日志核对真实协商出的 TLS 版本与密码套件。生成的证书与私钥进 `.gitignore`，不入库。
- CI 新增 `tls-handshake` job，ubuntu-latest 与 windows-latest 双矩阵，对应 OpenSSL 与 Schannel 两个后端，同一套断言两边都跑。

### 实测

- 本机 Windows / Schannel：`python scripts/tls/run_tls_probe.py` 输出 `tls-probe: 7/7 scenarios passed`，broker 侧协商 `version=TLSv1.3 cipher=TLS_AES_256_GCM_SHA384`。正路径完整走完 CONNECT → CONNACK(rc=0) → SUBSCRIBE → SUBACK → PUBLISH(QoS1) → PUBACK → 收到订阅回声 → 客户端 PUBACK → DISCONNECT，broker 日志逐条可见。
- 四后端 `moon test`：native 292→293、wasm 230→234、wasm-gc 230、js 230，失败 0。native 净 +1 是删掉 3 条骨架白盒、补 4 条新包配置语义白盒；wasm 因为新包声明支持 wasm 而多出这 4 条。
- Linux / macOS 的 OpenSSL 后端未在本机跑过，结果以 CI 为准。

### 未做

- CLI `--tls` 开关未加，`cmd/moon-mqtt` 仍只有明文 TCP，TLS 目前只能从 async API 用。
- 与 Mosquitto 的 `mqtts://` 互操作未做（本机无 Mosquitto 与 Docker），当前对端是自写的最小 Python TLS broker，不是通用 broker。原验收标准第 2 条因此只算等价替代，未原样达成。
- 双向 TLS、OCSP、吊销检查、会话复用、密码套件白名单均未做。

## [0.3.20] - 2026-12-09

- 修复 GitHub runner 上 Mosquitto 持久化互操作的 AppArmor 路径拒绝：run `48055739632` 已证明 runner 临时目录对 uid 1001 的 DAC 探针可写，但 broker 处于 `mosquitto (enforce)` profile，策略只放行 `/var/lib/mosquitto/mosquitto.db{,.new}`，因此仍在写 `db.new` 时 EACCES。受限环境现在只让 R2-C 使用策略精确放行的标准数据目录，并以 `mosquitto` 账号启动该独立 broker；普通环境仍使用隔离临时目录。进入场景前拒绝覆盖已有数据库，期间只临时补 runner 的只读诊断权限，结束后仅删除本场景的两个数据库文件并恢复目录 mode，绝不递归删除包管理目录。配置、QoS/会话断言与失败诊断保持不变。

- CLI 优雅退出：长驻 `sub --hold` 与 `will --hold` 收到 SIGTERM / SIGINT 后走完快照落盘与 `DISCONNECT` 再以 0 退出，不再裸断 TCP。退出判定抽成纯计算函数 `core.serve_continue(hold, once, received, signaled)`（`core/signal_exit.mbt`），服务循环每轮读 `@async.is_being_cancelled()` 并 `@async.pause()` 让出，事件循环才能把取消标记置上；清理段用 `@async.handle_cancellation` 包住，避免取消在挂起点 unwind 掉断开流程，清理完显式 `@env.exit(0)` 跳过运行时的 `KilledBySignal` 重抛。补 7 条 `serve_continue` 纯计算用例，四后端 285/223→292/230。
- 新增 `scripts/check_signal_graceful_exit.py` 真链路验收：起本地 Mosquitto，分别投递 POSIX `SIGTERM` 与 `SIGINT`（两个独立用例、各自独立 broker），断言 broker `-v` 日志出现 `Received DISCONNECT from moon-sig-graceful`（裸断开只记 `closed its connection`）且进程退出码 0；Ubuntu 22.04.5 实测 `SIGNAL_GRACEFUL_EXIT executed=2 sigterm=1 sigint=1`，两类信号退出码与断连路径一致。非 POSIX 平台（含 Windows）跳过并标 `skipped`，Windows Ctrl+C 控制台路径仍未验证。
- Harness 语义隔离：持久会话恢复场景 R2-A 的异常掉线改为显式 `SIGKILL`（POSIX）/ `TerminateProcess`（Windows）。该场景语义就是进程被无条件杀死，不能让客户端收到 SIGTERM 后发 DISCONNECT，否则 broker 清掉持久会话、重投对照失效；`finish()` 超时补 SIGKILL 的兜底保留。
- WebSocket harness 接入 CI：单列 `websocket-interop` job，与主 Mosquitto 19 场景契约分开，只断言 `WEBSOCKET_INTEROP executed=1 ws=1`。本机 Windows（Mosquitto 2.1.4）与云主机 Ubuntu 22.04（mosquitto 2.0.11）均实测通过；runner 上首次运行待推送后确认。
- 新增 `CONTRIBUTION.md`：接手基线、本轮新增能力、Linux 与 Windows 两侧实测数字、未覆盖边界。
- 修复互操作 Harness 在两处平台差异上误判：POSIX 的 `terminate()` 发 SIGTERM，而 MoonBit native 运行时不处理该信号，长驻 CLI 不会因此退出，`finish()` 等到超时就把场景判成失败（Windows 的 `terminate()` 是 TerminateProcess，所以本机一直绿）；持久化场景的落盘目录含非 ASCII 字符时，Windows 版 Mosquitto 打不开 `persistence_location`，持久化静默失效、重启后 `session_present=false`。现在 `finish()` 超时后补一次 SIGKILL，落盘目录统一走系统临时目录并强制 ASCII（`MOON_MQTT_INTEROP_TMP` 可覆盖），broker 日志流按 UTF-8 容错解码。Ubuntu 22.04 复跑 19 场景全过，摘要行不变。
- 新增独立本机 WebSocket 互操作脚本 `scripts/check_websocket_interop.py`：独立临时目录与随机端口起 Mosquitto `protocol websockets` listener，MQTT.js 双对端经 `ws://` 走完 CONNECT → SUBSCRIBE → PUBLISH → 收包 → 断开，摘要行 `WEBSOCKET_INTEROP executed=1 ws=1`。脚本不并入主 Mosquitto 19 场景计数契约；MQTT.js 对端经 `MOON_MQTT_URL_SCHEME` 选 scheme（默认 `mqtt`，WS 脚本用 `ws`），原生 TCP 路径不变。本机实跑 PASS；未接入 CI，Ubuntu runner 的 mosquitto websocket 构建待确认。
- TLS 设计稿 `docs/TLS_SCOPE.md` 与最小骨架 `transport/tls.mbt`：固定 `TlsConfig` / `TlsClient` 配置结构与 `write` / `read_some` / `wait_read` / `close` 字节接缝形状，对齐现有 `client.Conn` 接缝；握手与加解密后端未接入，所有入口返回未实现错误，不声明新的 extern C 符号，native 链接仍只走现有 TCP 存根。补 3 条骨架白盒回归（连接入口返回未实现、默认配置语义、字节接缝返回未实现），Native 282→285，其余三后端仍 223。真实握手未在本机跑通验证；证书链校验、SNI/主机名校验、OCSP、双向 TLS 均未做。
- 阻塞式 `MqttClient` 接通会话快照跨进程恢复：新增 `session_snapshot()` / `restore_session_snapshot(snapshot)` / `attach_handler_local(filter, qos, handler)`，复用 core 同一套 packet-id、在途报文、过滤器与 QoS 校验；`persistence/native` 新增 `load_if_exists(path)`（文件不存在返回 `None`，坏文件仍 `Err`）。CLI `sub` 增加 `--snapshot <path>`：启动时加载恢复快照、不重发 SUBSCRIBE，服务循环每轮与退出前原子落盘。Harness 新增 R3-A 真实 broker 场景：同 client id、`clean_session=false`，收到入站 QoS2 PUBLISH 回 PUBREC 后退出，重启加载快照后 broker 重发 DUP PUBLISH，断言不二次投递、握手收敛且去重集清空。补 3 条快照往返白盒回归，Native 279→282，其余三后端仍 223。
- Mosquitto `persistence true` 落盘恢复 Harness：独立临时目录与随机端口起带持久化配置的 broker（`autosave_on_changes true`、`autosave_interval 1`，覆盖 Windows 硬终止不走优雅退出落盘的情形），持久客户端离线后发 QoS1/QoS2，重启 broker，同 id 重连断言 `session_present=1` 且排队消息送达；与 R2-B（无持久化、`session_present=0` 降级重订）并存并明确区分。
- Harness 新增 QoS2 Will 端到端场景：异常断链的 QoS2 Will 由 QoS2 订阅者收到，QoS 端到端保持。场景计数基线同步为 19（core 10 / will 5 / recovery 4），CI grep 摘要行改为 `MOSQUITTO_INTEROP executed=19 core=10 will=5 recovery=4`，脚本与 workflow 同提交改动。本机实跑 19 场景全过。
- 修复本地互操作 Harness 在管道下的缓冲问题：native CLI 的连接、订阅、收包标记行改为输出后立即 flush stdout（新增 `transport.flush_stdout`），Harness 的 `wait_line` 接管子进程 stdout 后统一用 `finish()` 回收，不再混用 `communicate()` 读已被抽走的管道；broker 的 `-v` 日志交给常驻 reader 线程消费，避免日志填满管道后 broker 阻塞在 write 上、后续客户端报 keepalive exceeded。retained Will 场景按 3.1.1 §3.3.1.3 拆成两步判定：已建立订阅收到 retain=0 的实时投递，另起新订阅时 broker 重放 retain=1。本机实跑输出 `MOSQUITTO_INTEROP executed=16 core=10 will=4 recovery=2`，16 个场景全过。
- 新增 CLI `will` 子命令：携带 Will 建立连接，支持 `--will-qos`、`--will-retain`、`--no-clean`、`--hold` 与固定 `--client-id`。本地 Mosquitto 互操作 Harness 新增 4 组 Will 场景：异常断链按配置投递 Will（主题/QoS/载荷/retain 一致）、retained Will 被 broker 留存并在新订阅时以 retain=1 重放、正常 DISCONNECT 不触发 Will、未配置 Will 的客户端不产生遗嘱。
- 协议层补齐 Will 编码边界回归：主题与消息字节进入 CONNECT 载荷、QoS/Retain 位落到连接标志、空遗嘱消息为零长度载荷、未配置 Will 清除 Will 位；遗嘱主题复用 topic name 校验拒绝通配符与 NUL。四后端新增 4 条协议回归（native 275→279，其余三后端 219→223）。
- 持久会话真实 broker 恢复 Harness：在线 broker 上异常掉线后以同一 client-id 重连，`session_present=1` 并收到排队的 QoS1/QoS2；broker 未开磁盘持久化重启后按 `session_present=0` 降级重订并收到新探针。CLI `sub` 增加 `--no-clean`、`--hold`、`--client-id`。如实记录 Mosquitto 未配置 `persistence true` 时会话只存内存、不跨重启保留；磁盘持久化开启下的 broker 重启恢复已由本轮 R2-C 覆盖。
- Mosquitto 互操作 Harness 增加场景计数器：每个场景登记一次，重复登记或总数/分类基线漂移直接非零退出；结尾输出可 grep 的摘要行 `MOSQUITTO_INTEROP executed=16 core=10 will=4 recovery=2`，CI job 断言该行存在。broker 端点改为环境变量可配（`MOON_MQTT_BROKER_HOST` 默认 `127.0.0.1`，`MOON_MQTT_BROKER_PORT` 默认随机端口），MQTT.js 对端读取同一 host 变量；Harness 不使用本机绝对路径。
- 浏览器 demo 的 WS 端点支持 URL 参数覆盖：`?host=&port=` 优先，默认仍为公共 EMQX `broker.emqx.io:8084`；回环地址自动改走明文 `ws://`。浏览器 E2E 脚本可用 `MOON_MQTT_WS_HOST`/`MOON_MQTT_WS_PORT` 注入本地端点。完全本地 WebSocket broker harness 尚未完成，本机未实跑浏览器链路。
- 入站 QoS2 去重集合已纳入会话快照：快照结构、版本化 JSON 与 Native 原子文件存储均保存 `inbound_qos2`，并有编解码往返与坏数据（越界/重复 id）校验回归。阻塞式 CLI 的快照保存与跨进程重载已由本轮 `--snapshot` 接通，真实 broker + 跨进程去重链路见 R3-A。

## [0.3.19] - 2026-12-07

- 会话恢复摘要新增无标签、无载荷的 Prometheus exposition，便于接入生产监控而不泄露主题、过滤器或客户端标识。
- 会话恢复摘要新增稳定的无载荷 JSON，可直接进入监控、支持包和 CI 产物。
- 会话恢复摘要新增 `recovery_records` 与 `requires_recovery`，监控系统无需读取主题或载荷即可判断是否存在待恢复状态。
- 新增不泄露主题、过滤器和载荷的会话快照摘要，可用于进程重启恢复日志与监控；四后端新增回归测试。
- 会话恢复指标补齐稳定的 HELP/TYPE：摘要 gauge 逐条带 HELP 行；新增 `RecoveryMetrics` 累加器，按结果统计恢复成功/失败次数，并把失败归入快照解码、出站在途、入站 QoS2、订阅、其它五类；标签只使用固定枚举 token，不含 client id、主题、过滤器或消息载荷。配套分类器把解码与恢复错误的稳定前缀映射到上述类别，四后端新增 3 条格式与隐私断言回归。
- 故障注入与长时间边界回归：覆盖 packet-id 在 65535 处回绕及控制报文同游标分配；重复 PUBACK/PUBREC/PUBREL/PUBCOMP 的幂等落点；错阶段 PUBACK 不误清 QoS2 在途；WaitPubcomp 阶段断线重放 PUBREL；握手完成前断线不留旧在途；`session_present=1` 保留在途与入站去重、`session_present=0` 一并作废。四后端新增 11 条纯计算回归。
- MQTT 3.1.1 合规性加固：PUBLISH 解码改为严格帧长校验，帧尾多余字节按坏帧拒绝；UTF-8 字符串解码拒绝 U+0000 与非字符 U+FDD0–U+FDEF、U+FFFE、U+FFFF。新增畸形剩余长度、非法固定头 flags、保留报文类型、QoS3、主题名/过滤器 65535/65536 字节边界等字节流回归，四后端共 14 条。
- 固化 MQTT 版本锚点：`protocol/version.mbt` 提供 3.1.1 级别常量与级别探测接口，未实现级别（含 MQTT 5.0 = 5）返回 `None`，不对外宣称支持；CONNECT 编码改用该常量。新增 5.0 扩展边界设计稿 `docs/MQTT5_SCOPE.md`，明确本周期不解析 5.0 Properties 与专属报文，四后端新增 2 条版本锚点回归。

## [0.3.18] - 2026-12-05

- 新增可插拔的完整客户端会话快照：除已有出站 QoS 1/2 在途报文外，现可同时保存入站 QoS 2 去重集合、已确认订阅和 packet-id 游标；恢复路径对损坏、越界和重复数据执行原子校验，且不绑定文件系统，四后端共享同一 API。
- 新增四后端通用的版本化 JSON 快照适配器，严格拒绝重复键、错误字段类型和未知格式版本，并保留后续存储迁移空间。
- 新增 Native 原子文件适配器：临时文件 Full-sync 后 rename 覆盖正式快照；故障注入覆盖 rename 前崩溃、重复保存替换和已提交坏文件报告。
- 新增本地 Mosquitto 双向互操作 Harness 与兼容性矩阵：自动覆盖 QoS 1、UTF-8、主题通配符和 retained PUBLISH，并在独立 CI job 中使用临时本机 broker 复现。
- 新增 20,000 次、1 KiB QoS 1 PUBLISH 编解码回归基线；CI 先构建再计时，以宽松阈值拦截意外的复杂度退化，并明确不把机器相关数字包装成跨语言性能结论。
- 修复 Ubuntu 的 Mosquitto/AppArmor 阻止守护进程读取 `/tmp` 配置的问题：Harness 不再使用临时配置文件，直接以随机端口启动 Mosquitto 2.x 的本机模式，并在 broker 提前退出时输出完整启动日志。

### Fixed

- `examples/reconnect_sub` 在读取端口参数前检查命令行长度与端口范围，直接运行示例时给出用法，不再因数组越界崩溃。
- `poll_once` 与 `poll_loop` 在进入 socket 等待前拒绝负超时，避免把非法 `timeval` 交给原生 `select`，并保证心跳累计值不被负数倒扣；`poll_loop` 同时拒绝负轮数。零超时仍表示立即轮询，零轮数仍是合法的空操作。
- 原生 TCP 每次读取都通过本次 FFI 调用返回状态码，区分数据、对端 EOF、读取错误和内存不足。并发连接无需共享状态表。回环测试核对超过 16 KiB 的 UTF-8 消息，并验证对端正常关闭后的 CLI 退出结果。
- `browser` 与 `async` 在 CONNACK `session_present=0` 后重复调用 `reset_session`：`core.feed` 已经清过会话并按重订帧分配了 packet_id，再清一次会把 `next_id` 退回去，紧随其后的 QoS1/2 PUBLISH 复用同一个 id，与尚未 SUBACK 的 SUBSCRIBE 撞号。删掉两处重复调用，补一条 async 回归（native 230 → 231，其余三后端 181 → 182）。

## [0.3.17] - 2026-11-22

### Fixed

- `browser` 重新 connect 时清掉旧心跳定时器：旧 socket 的回调被逐个摘掉后，它的 `onclose` 不会再执行，那份 `setInterval` 也就没人关。连过几次之后多个定时器一起 `tick` 新会话，PINGREQ 会被提前催出来，keepalive 计数与超时判断跟着失真。定时器句柄改挂 `globalThis`，新连接建立前和每次启动/停止心跳都先关旧的。仅 JS 胶水层改动，测试计数不变。
- `TcpClient::write` 先逐字节校验入参落在 0-255，越界返回带下标与取值的 `Err`：此前直接把 `Int32` 转成 `Char` 交给 C，C 侧按 UTF-16 单元取低 8 位，`300` 会被静默写成 `44`，帧内容错了却照常返回成功。补 2 条白盒回归（0-255 通过、负数与超界各自报出位置）。native 测试 222 → 224，其余三后端仍为 179。
- `ByteWriter::push_byte` 只接受 0-255，越界直接 abort；新增 `validate_byte_array` 返回带下标与原值的错误，供上层在编码前给出可读提示。`browser` 的 `publish` 先查 payload，命中即 `report_error` 并返回，不再把越界值交给 JS 的 `Uint8Array` 取模成别的数字。补 1 条用例，四后端 224/179 → 225/180。
- `TcpClient::read_some` 的 `max` 在进 C 之前先判正：C 侧对 `max <= 0` 会静默换成 4096，调用方写 0 时拿回一批字节而不是空数组，语义完全走样。`TcpClient::wait_read` 把 C 侧的 -2 单独报成 `select error (-2)`，其余未约定返回码带上原值，不再笼统写 `wait_read failed`。补 2 条白盒回归（max = 0 / -3 被拒、坏 fd 走 select 错误分支），native 225 → 227，其余三后端仍为 180。

## [0.3.16] - 2026-11-19

### Fixed

- `MqttClient::subscribe_with_handler` 新过滤器改为先登记回调再发 SUBSCRIBE：此前 SUBACK 到达前收到的首条 PUBLISH 会被丢掉。订阅失败时撤销登记；更新已有过滤器时，确认前继续用原回调，失败则保留原注册。回归覆盖两件事：SUBACK 拒绝后旧回调仍在，确认前到达的 QoS1 PUBLISH 能被交付。
- `MqttClient::poll_once` 与 `read_packet` 把 `desynced` 判定放到 `closed` 之前，并在读到半帧时直接关闭连接：此前失步连接先报 `connection closed`，调用方看不到帧边界已乱这个真实原因，还能继续 `publish` 往一条废连接写包。回归断言失步后 `publish` 返回 `connection closed`、`replay_frames()` 为空、`disconnect()` 幂等。
- `SessionStore::restore` 校验快照里的发送阶段与 publish 的 QoS 是否配套：QoS1 配 `WaitingPubcomp`、QoS2 配 `WaitingPuback`、QoS1 配 0 此前都能过，重放时会按错误握手发确认。补三种错配的回归。
- `SessionStore::restore` 的在途去重由数组线性扫描改为 `Map`，同一快照恢复从 O(n²) 降到 O(n)。补 4096 条、packet id 跨 65535 回绕的快照保序回归，重复项照旧拒绝。

### Changed

- `examples/resume` 校验重放帧数与首帧 PUBREL 字节；`scripts/check_cli_loopback.py` 纳入 CI，实跑一次命令行回环收发。
- README 与 DELIVERY 的测试计数同步为本轮实测：native 222，js、wasm-gc、wasm 各 179。

## [0.3.15] - 2026-11-19

### Added

- `examples/reject_demo`：把拒绝路径打印出来——QoS1/2 `packet_id=0`、topic 带通配符、QoS0 置 DUP、PINGRESP flags 非零、broker 发来客户端方向的报文、以及畸形帧在状态机里的落点（`MalformedFrame` → `Fatal`）。
- `Framer::new_limited(limit)` / `Framer::limit()` 与 `ClientCore::new_with_frame_limit(opts, limit)`：帧长上限从写死的协议上限（约 256 MB）改成可收紧。旧实现只在缓冲已经超过上限时返回 `framer buffer overflow`，对端只要发一帧 `30 FF FF FF 7F`（声明 268 MB 载荷）然后不再发送，本端就会一直往缓冲里攒字节，直到攒满 256 MB 才报错。新实现在解析出固定头后先比 `total > limit`，超了立刻返回 `framer: frame exceeds limit N` 并清缓冲，不攒载荷；`Framer::new()` 的默认上限仍是协议上限，已有调用方行为不变。补 3 条回归（超限立刻拒且缓冲清空、限内照常切两帧、`ClientCore` 把它落成 `FramerError` 事件）。
- `cmd/moon-mqtt`：native 可执行命令行客户端，`pub` 与 `sub` 各一条命令。参数个数、端口范围（1..65535）、发布主题与订阅过滤器都在连接前校验，失败打印原因并以 1 退出。没有单元测试，参数与拒绝路径是 2026-11-18 实跑的。
- `DELIVERY.md`：各模块的功能与测试覆盖情况，并明确区分三层验证强度——纯计算层四后端有自动化测试，`browser/` 与 `transport/`、`client/` 只有手工/示例级验证。
- `core/CoreEvent::MalformedFrame(类型号, 原因)`：已知入站报文的解码失败单独上报，`plan_event` 映射到 `Fatal`（§4.8 要求关闭连接）。此前所有 `Err` 都被压成 `UnknownPacketType` 且丢掉原因文本，一条因 topic 非法被拒的 QoS1 PUBLISH 与「不认识的报文类型」在日志里无法区分。

### Changed

- `core/plan_event` 不再把 `SubackReceived` 一律映射成 `Subacked`：返回码里有 0x80 时映射到新变体 `SubackRejected(Array[SubAckCode])`，把「哪几项被拒」原样交给胶水层。旧实现丢掉了返回码，于是 `browser` 在 broker 拒绝时照样打 `[browser] suback`、照样回调 `on_suback`——使用者以为订阅成功，之后收不到消息也查不出原因。**这是对外行为变更**：订阅被拒时 `on_suback` 不再触发，改为 `report_error("suback rejected: broker refused N of M item(s)")`；`SubackHandler` 的类型签名不变。`protocol/Suback` 补两个只读访问器 `codes()` / `rejected_count()`，`DispatchAction` 多一个变体（`match` 的地方编译器会强制补分支）。补 2 条回归：`protocol/` 锁混合返回码的顺序与拒绝计数，`core/` 锁单项 0x80 与混合返回码的映射（native 208 → 210）。
- 全部枚举的派生写法从 `} derive(...)` 迁到 `#derive(...)` 前缀（8 处、7 个文件）。旧写法在新工具链上是 `deprecated_syntax`，`--deny-warn` 会直接判红；新写法需要 moon 0.1.20261104 及以上，因此**最低工具链版本随之提高**。
- CI 的 `moon fmt --check` 从 advisory 恢复为阻断式，`check --target js` 恢复 `--deny-warn`。官方只对外提供 `binaries/latest`（按版本号取产物一律 403），CI 无法钉版本，只能与本地同步到同一工具链；恢复严格检查的前提正是这一点。

### Fixed

- `core/ClientCore::feed` 在 Framer 报致命错误（畸形固定头、缓冲超限）后仍把状态留在 `Connected`：帧边界已经错位，后续 `publish` 与保活照样往这条连接写包，而 socket 那头早已不可用。现在该分支上报 `FramerError` 的同时把状态退回 `Disconnected`，socket 关闭仍由调用方做（核心层不持 fd）。补 1 条回归：握手到 `Connected` 后喂五字节剩余长度编码，断言事件、状态与 `publish` 返回空；`async` 的冻结用例同步改断言 `Disconnected`。计数 173/213 → 174/214。
- `client/handshake` 等待 CONNACK 此前仍用默认 5 秒超时，忽略 `connect_opts_with_timeout` 传入并归一后的超时；握手读现在也用该超时，与「读超时贯穿握手」的声明一致。回归由 `FakeConn` 记录每次 `wait_read` 收到的超时值，覆盖显式 1234 与非正回退 5000 两条分支。
- `core` 在 CONNACK `session_present=0` 时不清会话状态：入站 QoS2 去重表残留，新会话里 packet_id 被复用时那条消息只回 PUBREC 不派发（只判「重复投递」），消息永久丢失且零错误；出站在途清单也会被重放给已经丢会话的 broker。现在按 §4.4 一并作废。`browser` / `async` / `client` 三层本来就各自调了 `reset_session()`，出问题的是直接使用 `@core.ClientCore` 的路径（仓库自带的 `examples/ws-spike` 就是这种用法）。
- `session/on_puback` / `on_pubcomp` 不校验握手阶段：一条 QoS2 在 `WaitPubrec` 阶段收到 PUBACK 也会被删掉，PUBREL 永远不发，QoS2 静默降级成至多一次。现在只清阶段匹配的条目（`on_pubrec` 本来就是这么做的）。
- `protocol/decode_unsuback` 不校验剩余长度、packet_id 与帧尾：`data[1]` 完全不看、`pid=0` 放过。截断的 UNSUBACK 被当成功，`pid=0` 的变体到调用方变成 "UNSUBACK id mismatch"（把协议错误报成业务错误）。现在与 `decode_suback` 同一套严格度。
- `protocol/encode_publish` / `encode_packet_id` / `encode_connect` 不校验编码侧约束：可以产出 `packet_id=0` 的 QoS1/2 PUBLISH、`packet_id=0` 的 PUBACK 家族，以及「client_id 为空 + clean_session=false」的 CONNECT（§3.1.3.1 要求 broker 必须拒绝）。解码侧对这些一丝不苟，编码侧一条没查；现在越界直接 `abort`，与 `push_u16` 的口径一致。
- `protocol/encode_subscribe` / `encode_unsubscribe` 不校验 packet id 范围：pid=0 会被写成合法两字节帧，守卫口径与 PUBLISH、QoS 控制包不一致（§2.3.1 要求 SUBSCRIBE/UNSUBSCRIBE 标识在 1..65535）。现在越界直接 `abort`；补两条上界 65535 编码用例，native 204 → 206、wasm-gc 164 → 166。
- `client/read_frame` 的两个软上限出口（剩余长度溢出、超过 16MB）不置 `poison`：固定头已经吃掉、帧边界必定丢失，但连接没有被标 `desynced`，后续读会把载荷当报文头解出垃圾帧。现在两处都作废连接，测试补了 `desynced` 断言（原来只断言错误文案）。
- `browser` 的断开与重连两条竞态：掉线后 1 秒重连窗口内调 `disconnect()` 会被 `open()` 清掉手动断开标记重新连上（现在 `close_ws_ffi` 取消待重连定时器）；重复 `connect()` 会覆盖全局 core 但不关旧 socket，旧连接的字节灌进新 core（现在先摘掉旧 socket 的四个回调再关闭）。
- `core/reset_session` 不摘挂起的 SUBSCRIBE：会话丢失后这些 pid 属于旧会话，新会话里同一个 id 可能被别的请求占用，迟到的 SUBACK 会把一条早已作废的订阅补进本地订阅表，之后每次重连都替它重订。现在连同在途一起清。
- `async/reconnect` 不解冻：`fatal` 的语义是「这条连接不可再用」，reconnect 的语义正是换一条新连接，但旧实现只把新 CONNECT 塞进队列、`feed_bytes` 仍然早退——客户端看起来活着，实际再也不会推进。现在 reconnect 顺手清掉 `fatal`（framer 缓冲本来就由 `core.reconnect_bytes()` 重置）。
- `async/reconnect` 此前不清待发字节队列：漏调 `on_transport_close` 直接重连时，尚未交给旧连接的出站字节残留下来，与新 CONNECT 混排重复出站。现在入队新 CONNECT 前先清空队列；在途 QoS1/2 仍由 SessionStore 按 `session_present` 重放，不丢失。回归覆盖「未先 close 直接 reconnect」路径。
- `client/read_frame` 按剩余长度一次性 `read_some(need)`，而 native transport 会先按请求长度分配缓冲，报文体越大临时缓冲越大；改为单次读不超过 16 KB，分多轮凑齐一帧。回归用 `FakeConn` 记录每次读请求的长度，锁住大帧不会被一次性索要。
- `client` 重复关闭与关闭后访问：连续两次 `close` 会重复释放 TCP 句柄，关闭之后再 `poll_once` / `publish` 会碰到已释放的连接。现在关闭幂等、只释放一次，`closed` 之后的 `publish` / `subscribe` / `unsubscribe` / `poll_once` 直接返回 `connection closed`，不再触网。
- `client` 写帧失败后连接状态不更新：`publish`、PUBACK/PUBREC/PUBCOMP 回包等路径直接调 `tcp.write`，失败只把错误返回给调用方，客户端仍标着 `Connected`，在途 QoS1/2 记录留在 `SessionStore` 等下一次重发。现在统一走 `write_frame`，写失败即关闭连接；在途记录保留，交给 `session_present=1` 的重连重放。

## [0.3.14] - 2026-11-11

### Added

- `client/connect_opts_with_timeout` 与 `connect_with_conn_timeout`：读超时从写死 5 秒改为可配置（`<= 0` 回退默认）。跨公网、大报文体、broker 回包慢时，5 秒会把连接误判成超时并标成 `desynced`（帧边界已丢、只能重连）。`MqttClient::read_timeout()` 返回当前值便于核对。

### Changed

- 读超时字段贯穿握手与后续读：`handshake` 多一个超时参数，`read_packet` 用实例字段而不是全局常量。测试数 192 → 193。

### Fixed

- `protocol/decode_suback` 处理跨字节的剩余长度：一次订阅很多 topic 时 RL > 127 会占两个字节，旧实现固定按「RL 占 1 字节」读 packet id，这类帧会被解成错的 id（连带着 SUBACK 无法匹配挂起的订阅）。现在用 `decode_remaining_length` 定位可变头，并校验 RL ≥ 3、`header_end + rlen == data.length()`、packet id ≠ 0（§2.3.1）。
- `protocol/decode_connack` 校验保留位与 session present 一致性：acknowledge flags 的 bit 7-1 必须为 0（§3.2.2.1），连接被拒时 `session_present` 必须为 0（§3.2.2.1.2）；旧实现只读 bit0。

### Changed

- 测试数 187 → 192（多字节 RL 的 SUBACK、零 pid、长度不匹配、CONNACK 保留位、拒绝时的 session flag）。

### Added

- `protocol/match_test.mbt`：`topic_matches` 的性质测试。固定种子生成 200 组「层级 + 通配符」过滤器，断言四条与取值无关的性质：合法过滤器必匹配其展开出的字面主题、非法过滤器永不匹配、`#` 匹配任意深度但不匹配 `$` 主题、精确过滤器只匹配自己（含空层 `a/` 与 `a` 的区别）。

### Added

- `client/connect_with_conn` + `pub(open) trait Conn`：允许调用方自带传输层（QUIC / 串口 / 进程内回环 / 测试夹具）。生产路径仍是 `connect_opts` 的真实 TCP，握手语义完全一致。trait 以前是只读的，外部包无法实现，`pub(open)` 把这条接缝打开。
- `examples/scripted-broker`：进程内脚本化 broker，按 MQTT 3.1.1 应答，端到端跑完 CONNECT/CONNACK → SUBSCRIBE/SUBACK → PUBLISH QoS1/PUBACK → PUBLISH QoS2/PUBREC-PUBREL-PUBCOMP → PINGREQ/PINGRESP → UNSUBSCRIBE/UNSUBACK → DISCONNECT。不需要 broker 进程与网络，CI 会跑它。

### Added

- `protocol/roundtrip_test.mbt`：PUBLISH 编解码的随机往返测试。固定种子 LCG 生成 200 组 topic / payload / QoS / retain / dup 组合，逐字段比对 decode(encode(x)) == x；另测中文 topic 的字节长度前缀、以及 QoS0+DUP 必须被拒。失败可复现（种子写死）。

## [0.3.13] - 2026-11-11

### Fixed

- `session/SessionStore::restore` 校验在途快照：重复 packet_id 与 QoS0 条目现在都按坏数据拒绝。重复 pid 会让后续 PUBACK/PUBCOMP 一次清掉两条，重放也会用同一个 id 发两份不同内容；QoS0 没有握手，本就不该出现在在途表里。

### Changed

- 测试数 139/178 → 141/180（重复 pid、QoS0 在途）。

### Added

- `scripts/check-release.ps1` + CI 的 `release-meta` job：校验 `moon.mod` 的 version、CHANGELOG 最新版本段标题、README 里所有 `<模块>@x.y.z` 与 `Latest x.y.z` 三处一致，并拒绝重复的版本段。发布时漏改任何一处都不会报错，只会让文档慢慢变成谎话；现在它们对不上就红。

## [0.3.12] - 2026-11-11

### Added

- `client/MqttClient::unsubscribe`：native 阻塞式客户端此前只能订阅、没有退订（`browser` 与 `async` 都有）。现在发 UNSUBSCRIBE 并等匹配的 UNSUBACK，确认后才删本地 handler——先删的话 UNSUBACK 失败会让本地少 handler、broker 那头还在推，两边状态不一致且本地看不出来。UNSUBACK 的 packet id 不匹配时报错且保留 handler。

### Changed

- 测试数 139/175 → 139/178（退订写帧 + 删 handler、UNSUBACK 不匹配保留 handler、非法过滤器不发帧）。


## [0.3.11] - 2026-11-11

### Fixed

- 退订时的竞态：`subscribe` 发出后、SUBACK 还没回来就 `unsubscribe`，`forget_subscription` 只清了已落库的订阅表，挂起的 SUBSCRIBE 仍在；SUBACK 一到 `commit_pending_subscribe` 就把刚退订的 topic 补记回来，之后重连还会替它重订。现在退订同时把该 topic 从 `pending_subscribes` 里摘掉（同帧的其它订阅保留）。

### Changed

- 测试数 134/173 → 139/175（退订竞态、同帧兄弟订阅）。

## [0.3.10] - 2026-11-11

### Added

- `browser/unsubscribe`：浏览器层此前只能订阅不能退订（native 与 async 都有）。退订会同步删掉本地订阅表——不删的话重连时的自动重订会把已经退订的 topic 订回来。
- `core/ClientCore::unsubscribe`：把「分配控制报文 id → 校验过滤器 → 编 UNSUBSCRIBE → 忘掉本地订阅」收进 core，browser / async 只负责把字节送出去。此前这段组帧逻辑只写在 async 里，browser 没有。

### Changed

- `async/unsubscribe` 改为调用 `core.unsubscribe`，删掉重复的组帧代码。
- 计数 134/170 → 137/173（退订编帧、未知 topic 仍发帧、未连接 / 非法过滤器拒绝）。

## [0.3.9] - 2026-11-11

### Fixed

- `client/` 读到半帧失败后连接不再继续使用：`read_frame` 没有跨次残留缓冲，超时那一刻已吃掉的字节找不回来，帧边界丢失；继续读会把载荷字节当报文头解出垃圾。现在读帧失败（已消费 ≥1 字节）会把客户端标记成 `desynced`，`read_packet` 与 `poll_once` 立刻报「reconnect required」，而不是假装空闲。
- `client/poll_loop` 心跳计时只累计**真正空等**的轮次：此前有数据的轮次也按 `timeout_ms` 累加，busy 连接上 PINGREQ 会提前几倍发出。

### Changed

- 测试数 134/168 → 134/170（半帧污染连接、心跳只计空等）。

## [0.3.8] - 2026-11-10

### Fixed

- `core/` SUBACK 失败时挂起条目不再泄漏：旧实现只在 `all_accepted()` 时摘 `pending_subscribes`，被拒那次永久挂着；之后同一个 pid 再来一个成功 SUBACK 会把这条被拒的订阅补记进本地订阅表，于是每次重连都替它重订、broker 每次都拒绝。
- `core/ClientCore::subscriptions()` 返回拷贝：文档写着「只读副本」，实现却直接返回内部数组（`Array` 是引用语义）。
- `protocol/ByteWriter::push_u16` 越界不再静默截断（16 位字段写入 >65535 直接失败）：它是 `push_string` / `push_binary` 的长度前缀，截断后 broker 按错长度解析，整条报文错位。
- `protocol/encode_remaining_length` 越界不再静默丢高位（>268435455 直接失败）。

### Changed

- 测试数 132/166 → 134/168（SUBACK 失败不泄漏、订阅表访问器返回拷贝）。

## [0.3.7] - 2026-11-10

### Fixed

- `browser/publish` 与 `async/publish` 遇到非法 topic 不再静默丢帧：core 会挡下并返回空字节，此前调用方看到「没报错」就以为发出去了。现在编码前先校验，拒绝原因分别走上报回调（`browser.on_error`）与控制台。
- `browser` 收到拒绝 CONNACK 后标记主动关闭：拒绝码是终局错误，重连配额留着没用；此前 JS 侧还会再重试 3 次。

### Changed

- 测试数 131/165 → 132/166。
## [0.3.6] - 2026-11-10

### Added

- `protocol/validate_topic_name` / `validate_topic_filter` / `is_valid_topic_name` / `is_valid_topic_filter`：主题规则统一到 protocol 层，四后端共用。topic name 拒绝空串、>65535 UTF-8 字节、U+0000 与通配符（§3.3.2.1）；过滤器按 §4.7.1.2 校验（`'#'` 必须独占且收尾、`'+'` 必须独占一层）。`topic_matches` 改为复用同一份过滤器规则，删掉第二套判断。
- 入站 `decode_publish` 同样校验 topic：broker 发来带通配符或 NUL 的 PUBLISH 按坏帧拒绝（§4.7.3），不再原样交给应用层。
- `encode_subscribe` 剔除非法过滤器，全部非法时返回空帧；`browser/` 与 `async/` 的 `subscribe` 在编码前先校验并打印/上报原因。此前 `a/#/b` 会被原样编进 SUBSCRIBE，broker 当协议错误断连，调用方看不到任何线索。
- `core/` 新增 `plan_event`：事件 → 胶水层动作的纯决策表（`DispatchAction`：`Connected(session_present)` / `Refused(code)` / `Fatal(msg)` / `Deliver` / `Subacked` / `Unknown` / `Ignore`），配套 `DispatchAction::needs_close`、`return_code_name`、`return_code_byte`。`browser/` 与 `async/` 共用这一张表，不再各写一份 `match`。补 7 条单测（`core/dispatch_wbtest.mbt`），CONNACK 事件由真实字节走 `decode_packet` 产出。
- `browser/on_error`：连接级错误回调（CONNACK 拒绝 / 畸形帧），注册一次对后续重连同样生效。未注册时错误仍打到 console，不再静默。
- `async/AsyncClient::fatal()`：不可恢复错误原因（`None` 表示连接仍可用）。

### Fixed

- `client/` 的 `subscribe` 此前用 `validate_publish_topic` 校验：订阅的是过滤器，`sensors/#` 这种合法过滤器会被误拒。改用 `validate_topic_filter`，同时把 `validate_publish_topic` 收敛成 `@protocol.validate_topic_name` 的别名（公共 API 名不变），于是 native 侧也开始拒绝带通配符的 publish topic。
- `browser/` 吞掉致命事件：`browser_on_message` 的 `_ => ()` 会把 `FramerError` 与拒绝 CONNACK 一并忽略，连接留在「开着但收不到正确报文」的状态，与 README「收到 FramerError 应断开」的约定相反。现在两条路径都会关 WebSocket 并上报。
- `async/` 畸形帧后继续吃字节：`feed_bytes` 在 `FramerError` 之后仍继续解析（帧边界已丢，后续字节会被解成垃圾帧）。现在落成 `fatal` 并冻结实例。
- `browser_tick` 首帧多发 PINGREQ：`g_last_ping_ms` 初值 0 会让连接建立后的第一次 tick 立刻判成「早该发」，白白多发一记 PINGREQ；现在以首次 tick 为基准，断开时归零。

### Changed

- 测试数 118/151 → 131/165；js 后端本机缺 node 未跑，交给 CI。
- `core/` 新增 `next_action`：保活决策（禁用 / 等待 / 发 PINGREQ / 判定死链）抽成纯函数，`browser_tick` 改为调用它；补 5 条单测，覆盖禁用、未到点、到点、连续未应答。
- `client/` 新增 `plan_resume`：重连的会话语义（清空 / 重放 / 重订）抽成纯函数，`reconnect` 改为按计划执行；补 2 条单测。

## [0.3.5] - 2026-11-10

### Fixed

- `async/AsyncClient::on_transport_close` 清空尚未交给 socket 的待发字节队列：此前断线时未落网的出站字节会被保留，重连后可能夹带到新连接，并与会话重连 `session_present=1` 时由 `replay_bytes()` 产出的 DUP 在途帧重复出站。SessionStore 保留，权威重发仍由 `replay_bytes()` 负责；已收到的入站事件队列不受影响。补 2 条 `async/` 回归用例（Connected 出站 QoS1 排队；断线清空待发队列、重连只发新 CONNECT）。
- `client/` 重连保留入站 QoS2 去重表：`session_present=1` 时沿用旧客户端的 `inbound_qos2`，broker 重发「已派发、PUBREL 未完成」的 PUBLISH 不再被重复派发；`session_present=0` 时清空。
- `client/` 会话丢失自动重订阅：`SubscriptionReg` 记录订阅 QoS，`session_present=0` 时重连会重发 SUBSCRIBE，调用方不再需要手动重订。
- `protocol/` UTF-8 解码严格化：拒绝非法续字节、过长编码（overlong）、代理区码点与超出 U+10FFFF 的值；此前只检查截断。
- `protocol/` packet-id 应答帧校验：Remaining Length 必须为 2、总长必须为 4、packet identifier 不得为 0，多余字节按坏帧拒绝。
- `core/Framer` 畸形头处理：保留报文类型、剩余长度超 4 字节或缓冲超过协议最大帧时清空缓冲并返回 `Err`，`ClientCore::feed` 转为 `FramerError` 事件；此前这类帧会永久卡在缓冲里，后续帧出不来。

### Changed

- `core/Framer::feed` 改用游标读缓冲、最后只裁剪一次：一轮喂进 N 帧时从 O(n²) 降到 O(n)。补「一次 feed 多帧」与「整帧 + 半帧混合」两条用例。
- 测试数 105/131 → 105/135；`client/` 补 2 条 QoS2 握手插帧回归用例（等 PUBREC 期间消化入站 QoS1 PUBLISH 并回 PUBACK；等 PUBCOMP 期间消化入站 PUBREL 并回 PUBCOMP），`client_wbtest.mbt` 共 28 条。未改动公开 API 与生产逻辑。
- 测试数 105/135 → 113/144；`async/` 补 2 条回归用例并收敛 `on_transport_close` 待发队列语义；`client/` 补重订阅 QoS 用例，`protocol/` 补严格 UTF-8 与 packet-id 校验用例，`core/` 补 Framer 畸形帧与多帧切分用例；公开 API 签名不变。

## [0.3.4] - 2026-11-07

### Added

- `core/` 会话恢复纯计算层：本地订阅表记录 topic filter 与 QoS；CONNACK 带 `session_present=0` 时自动把已记录订阅打包成 SUBSCRIBE 帧重发，`session_present=1` 信任 broker 侧保留。`browser/` 胶水层在 subscribe 时把待确认订阅登记进 Core，SUBACK 通过后由 Core 自动落库；浏览器 demo 用 `clean_session=true` 实测重连后自动重订 1 个 topic 并收到 SUBACK。
- `async/` 非阻塞外观骨架：`AsyncClient` 持有 `ClientCore`，提供 `feed_bytes` / `drain_pending` / `drain_events` 非阻塞接口，以及 `subscribe` / `unsubscribe` / `publish` / `pingreq` / `disconnect` / `reconnect` 方法。收 SUBACK accepted 时 Core 自动落库订阅，退订时从本地表删除。
- `browser/` MQTT 保活：新增 `browser_tick(now_ms)`，由 JS 每秒驱动，`Connected` 状态下每 `keep_alive/2` 秒发一次 PINGREQ；连续 3 个 PINGREQ 没有 PINGRESP 判定链路已死，主动关闭 WebSocket 走正常重连。此前浏览器长连会被 broker 的 keep-alive 静默踢掉（WebSocket 还开着，MQTT 会话已经死了）。

### Fixed

- `transport/moon.pkg` 登记 `native-stub`，`tcp_stub.c` 用 MSVC `#pragma comment(lib, "ws2_32.lib")` 带上 Winsock 库：真实 native 消费者（`examples`、外部 `connect_opts` 调用）不再报 LNK2019 `unresolved external symbol mqtt_tcp_connect`。
- `async/` 会话语义：CONNACK 之前调用 `subscribe` / `unsubscribe` 不再产生报文；收到 `session_present=1` 的成功 CONNACK 后自动重发在途 QoS1/2 报文（此前待发队列为空，断线前未确认的消息永久丢失）；`session_present=0` 时清空本地在途。
- `tcp_stub.c`：Winsock 初始化提前到域名解析之前（此前 `getaddrinfo` 早于 `WSAStartup`）；POSIX 分支 `FD_SET` 改用 `int`（此前套用 Windows 的 `SOCKET` 类型，POSIX 下编译不过）。
- `client/` 同步握手期间不再丢入站 PUBLISH：`publish`（等 PUBACK/PUBREC/PUBCOMP）、`subscribe`（等 SUBACK）、`ping`（等 PINGRESP）统一走 `read_control`，途中到达的业务 PUBLISH 照常按订阅表派发、入站 PUBREL 照常回 PUBCOMP。此前这些等待把非目标帧当 `"expected XXX"` 错误返回，消息被读出 socket 后丢弃，`poll` 也补不回来。
- `protocol/` PUBLISH 解码收紧：拒绝 QoS0 报文带 DUP=1（QoS0 无重传语义，§3.3.2.3），拒绝 QoS1/2 报文 packet_id=0（§2.3.1）；QoS 大于 0 的合法 DUP 重传不受影响，并补对应回归测试。

### Changed

- 测试数 100/125 → 102/128；`async/` 两条审查反例与 `client/` 一条插帧派发用例转成正式回归测试（CONNACK 前订阅不产帧、重连后重发在途 QoS1、等 PUBACK 时插 PUBLISH 不丢）。
- 测试数 102/128 → 105/131；`protocol/` 补 3 条畸形 PUBLISH 帧回归测试（QoS0 置 DUP、QoS1 零 packet_id 应拒绝，QoS1 带非零 id 的 DUP 应放行）。
- `moon.mod` keywords：`blocking` → `websocket` / `browser` / `wasm`，与浏览器事件驱动的现定位一致。
- 版本 0.3.3 → 0.3.4；发布到 mooncakes `Duckweed/moon-mqtt@0.3.4`。

## [0.3.3] - 2026-10-26

### Added

- `client/` 层引入 `Conn` 接缝（`impl Conn for @transport.TcpClient` 转发原实现）与脚本化假连接，补 22 条主路径单测：CONNECT/CONNACK 各分支、QoS0/1/2 发布握手、SUBACK、poll 派发与 QoS2 去重、自动心跳、断开、分帧上下限；`client_wbtest.mbt` 共 25 条。对外签名不变。

### Fixed

- `browser/` 自动重连成功后没有归零失败计数，`MAX_RECONNECT=3` 实际退化为「整个页面生命周期总共 3 次」；`onopen` 先记录是否重连再归零，语义改为「连续失败最多 3 次」，`docs/demo/browser-demo.js` 同步重建。

### Changed

- 测试数 82/85 → 82/107；README / ROADMAP / `docs/ARCHITECTURE.md` 同步口径。
- 版本 0.3.2 → 0.3.3。

## [0.3.2] - 2026-10-22

### Fixed

- `client.poll_once` 处理入站 QoS2 不再嵌套阻塞等 PUBREL：PUBREC 后立即返回并派发，PUBREL 由后续 poll 回 PUBCOMP，避免插帧丢消息和 broker 无限重传。
- 入站 QoS2 按 packet_id 去重（`core/` 与 `client/`），重复 PUBLISH 不再重复派发。
- CONNACK 拒绝码不再切 Connected；`browser/` 的 `on_connect` 只在 Accepted 时触发。
- `reconnect` 在 `session_present=false` 时清空本地在途；重连前关闭旧 socket，修掉 fd 泄漏。
- 单次 socket 读加 5 秒超时，CONNACK/PUBACK/PINGRESP 不再永久挂起。
- PUBLISH topic 按 UTF-8 字节长度校验；`decode_publish` 对越界长度返回 Err，不再 panic。
- SUBACK 0x80 返回 Err，不再注册永远不会触发的 handler。
- `UnknownPacketType` 上报真实报文类型；topic 过滤器拒绝非法写法，通配符不匹配 `$SYS`。
- browser `disconnect` 不再触发自动重连；发送前检查 `readyState`；subscribe packet_id 与 `core/session` 共享。

### Changed

- 测试数 77/80 → 82/85。
- 版本 0.3.1 → 0.3.2。

## [0.3.1] - 2026-10-22

### Changed

- 文档与版本号同步：安装命令、README 状态、CHANGELOG 更新到 0.3.1。0.3.0 发布包内的 README 仍写着 0.2.1，本次修正。
- 版本 0.3.0 → 0.3.1。

## [0.3.0] - 2026-10-22

### Added

- `browser/` 包补齐高层 API：`connect` / `connect_opts` / `connect_persistent`，`on_connect` / `on_suback` / `on_message` 三个回调，`subscribe` / `publish` / `disconnect`。
- `browser/publish` 出站 QoS1/2 交给 `core.publish`：packet_id 自动分配并记入在途，PUBACK / PUBREC→PUBREL→PUBCOMP 由 `core.feed()` 自动推进，应用层不碰握手包。
- `browser/connect_persistent`：clean_session=false，CONNACK 带 `session_present=1` 时把在途帧 replay 出去。回调顺序按 CONNACK → SUBACK → PUBLISH 触发。
- `docs/demo/` 静态页面与 `scripts/build-demo.ps1`：浏览器 demo 从 `docs/` 直接打开，不再依赖 `_build` 路径。

### Changed

- 版本 0.2.0 → 0.3.0。
- 测试数随 `core/` 新增用例增至 wasm-gc 77/77、native 80/80（74→77 / 77→80）。
- `browser/` 的 JS FFI 边界改用 `FixedArray[Int]` 传字节，`moon check --target js --deny-warn` 通过，0 警告。
- README 改成浏览器优先叙述：开头讲 WebSocket 宿主与 QoS0/1/2，新增「在线 demo」小节和无头 Chrome 实测日志；Node 运行降到「命令行验证」一节。安装版本同步 0.3.0。
- 浏览器测试记录采用无头 Chrome 日志，测试数改为 wasm-gc 77/77、native 80/80。

## [0.2.0] - 2026-10-20

### Added

- `core/` 新包：`ClientCore` 连接状态机（纯计算，四后端可测），`start()` 生成 CONNECT 帧字节，`feed(bytes)` 返回 `(Array[CoreEvent], Array[Int] 出站字节)`。
- `core/` 自动处理 QoS1/2 入站握手：收到 QoS1 PUBLISH 自动回 PUBACK，QoS2 PUBLISH 自动回 PUBREC，收到 PUBREL 自动回 PUBCOMP；`SessionStore` 接入 `ClientCore` 字段，`on_puback/on_pubrec/on_pubcomp` 推进在途状态；新增 `with_session(opts, store)` 构造器供断线重连恢复。
- `examples/ws-spike/`：端到端打通 MQTT over WebSocket（js 后端 + Node 22 内置 WebSocket），连公共 EMQX broker `wss://broker.emqx.io:8084/mqtt`，收 CONNACK → 自动 SUBSCRIBE → 收 SUBACK → 渲染 PUBLISH topic + payload hex。
- `core/ClientCore` 断线重连：`on_transport_close()` 切 Disconnected 状态（SessionStore 保留），`reconnect_bytes()` 重置状态、清 framer 残留缓冲、重新编码 CONNECT；`Framer::reset()` 清半包字节。
- `examples/ws-spike/` JS 胶水层：WebSocket close 事件后延迟 1s 自动重连（最多 3 次），重连后自动重发 CONNECT + SUBSCRIBE。
- `core/` 新增 8 个单测（wasm-gc 66 → 74，native 69 → 77）。

### Changed

- 版本 0.1.2 → 0.2.0。
- README 新增"浏览器 / Node WebSocket 连接"章节，补 B 方案架构说明与端到端实测输出。
- 架构图补 `core/` 层；已知限制更新为"transport/ client/ 仅 native，core/ 四后端可测，浏览器场景经 WebSocket 胶水层已验证"。

## [0.1.2] - 2026-10-18

### Added

- `client/` 新增 `poll_loop(rounds, timeout_ms)`：连调 `poll_once`，累计等待时长到 `keep_alive` 自动发 PINGREQ，用户无需手动调 `ping()`。
- `client/` 新增 `reconnect()`：重连 CONNECT + 带旧 `SessionStore` + `session_present=true` 时自动 replay 在途 QoS1/2 帧。
- `client/` `MqttClient` 保存 host/port/opts，新增 `last_ping_ms` 字段用于自动心跳累计。
- `protocol/ConnectPacket` 新增链式 builder：`with_keep_alive` / `with_clean_session` / `with_auth` / `with_will`。
- `protocol/QoS` 新增 `qos0()` / `qos1()` / `qos2()` helper，绕开 native 后端 executable 包跨包构造 enum variant 的限制。

### Changed

- 版本 0.1.1 → 0.1.2，`moon.mod` description 同步新特性。
- README 快速上手示例改成 `poll_loop + reconnect + with_will` 链式调用。
- README 已知限制删掉已解决的两条：读帧无超时、重连需应用层接管。

## [0.1.1] - 2026-10-17

### Added

- `client/` `poll_once(timeout_ms)`：阻塞读一帧并派发 PUBLISH 到注册回调，带超时（`wait_read`）。
- `client/` `subscribe_with_handler`：注册 PUBLISH 回调，poll 时按 topic filter 匹配派发。
- `client/` 入参校验：`validate_publish_topic`（非空 / ≤65535 / 无 NUL）；帧大小软上限 16MB。
- `session/` `SessionStore` 字节级可落盘快照闭环：`snapshot()` 导出 `(next_id, Array[InflightWire])`，`restore()` 还原；新增 5 个单测（wasm-gc 53 → 58）。
- `session/` `record_outbound` 按 MQTT §2.3.1 跳过 inflight 中已占用的 packet_id。

### Fixed

- `transport/transport.mbt:90` 弃用警告：`@string.from_iter` → `String::from_array`。
- socket fd 在错误路径泄漏 + partial write 处理。
- native 后端编译错（CI 红）。

### Changed

- 全仓库移除"MQTT 5.0"声明，统一为"3.1.1 全量；5.0 为后续路线"。
- 移除"异步客户端"宣传语，统一为"阻塞式"。
- CI 在 check 之后加四后端 `moon build` 矩阵。

## [0.1.0] - 2026-10-15

### Added

- 项目骨架（`moon.mod` / `moon.pkg` / CI / LICENSE / README）。
- `protocol/` 包：MQTT 3.1.1 报文编解码（纯计算，四后端），包括：
  - QoS 类型与固定头、剩余长度变长编解码
  - CONNECT 编码 / CONNACK 解码（返回码、session present）
  - PUBLISH 编解码 + QoS1/2 握手控制包（PUBACK/PUBREC/PUBREL/PUBCOMP）
  - SUBSCRIBE/SUBACK、UNSUBSCRIBE/UNSUBACK
  - PINGREQ/PINGRESP/DISCONNECT
  - Topic 过滤器匹配（`+` 单层、`#` 多层）
  - 统一入站分发 `decode_packet`
- `session/` 包：QoS2 exactly-once 会话状态机（纯计算，四后端）：
  - 报文标识分配器（1..65535 循环）
  - 发布侧 / 接收侧 QoS2 握手（PUBREC/PUBREL/PUBCOMP）
  - 重复 PUBREC 重发 PUBREL、乱序 PUBREL 忽略等边界
- `transport/` 包（`native` only）：C FFI 原生 TCP socket，跨平台：
  - `connect(host, port)`（IP 或域名，getaddrinfo 解析）
  - 读/写原始字节 `read_some` / `write`、关闭 `close`
  - 字节经 MoonBit `String` 的 UTF-16 单元承载
- `client/` 包（`native` only）：阻塞式 MQTT 客户端：
  - `connect` / `connect_opts`（校验 CONNACK 返回码）
  - `publish`（QoS0 直发 / QoS1 等 PUBACK / QoS2 三段握手）、`subscribe` / `ping` / `disconnect`
  - 读帧（固定头 + 剩余长度变长）、报文标识分配器
- `protocol/` 补充跨包构造函数：`PublishPacket::new` / `Subscription::new` / `SubscribePacket::new`

### Published

- 发布至 mooncakes.io：`Duckweed/moon-mqtt@0.1.0`。
