# moon-mqtt

[English](./README_EN.md) | 中文

用 MoonBit 实现的 MQTT 3.1.1 客户端库。它不只负责报文编解码：项目同时提供协议层、会话状态机、原生 TCP 客户端、浏览器 WebSocket 客户端和命令行工具，并覆盖 QoS 0/1/2、持久会话、断线重连与在途消息恢复。

## 版本状态

当前版本 **0.7.23**，Mooncakes 注册表与 git tag `v0.7.23` 指向同一提交，本文描述的就是这一版。0.7.23 落地 **M5.3 第十三段 MQTT 5.0 AUTH（0xF0）与增强认证路径**：新增 `protocol/auth_v5.mbt`（AUTH 编解码、Reason Code 合法表 0x00/0x18/0x19、Properties 0x15/0x16/0x1F/0x26、最小 RL 与精确错误文本）、`protocol/connect.mbt` 的 `ConnectPacket` 增量认证字段与 5.0 CONNECT 0x15→0x16 写入/解码、`session/auth_v5.mbt` 的 `AuthV5Session` 增强认证状态机与 11 条白盒；真实 Mosquitto 2.1.4 默认对 CONNECT 0x15/0x16 返回 CONNACK 0x8C Bad authentication method 并断连（不伪造成功），完整 AUTH 0x18/0x19/0x00 往返由 `scripts/stub_broker_311.py --v5-auth` 测试夹具验证（桩不是可互操作对端），`MQTT5_AUTH executed=38 passed=38 failed=0`，证据 `docs/evidence/2026-12-31-mqtt5-auth/`；四后端测试数 503/429/418/420；不改既有 3.1.1 默认路径、公开签名与协议字节。

近期版本要点：

- **0.7.23**：落地 **M5.3 第十三段 MQTT 5.0 AUTH 与增强认证**：新增 `protocol/auth_v5.mbt` 与 `session/auth_v5.mbt`（AUTH 0xF0 编解码、0x15/0x16/0x1F/0x26 属性、Reason Code 0x00/0x18/0x19、`AuthV5Session` 状态机），CONNECT/CONNACK 认证属性增量接入，白盒 11 条（protocol 7 + session 4）；真实 Mosquitto 2.1.4 实测拒绝 CONNACK 0x8C 并断连，完整交换由 `--v5-auth` 测试夹具验证（桩不是可互操作对端），`MQTT5_AUTH executed=38 passed=38 failed=0`（证据 `docs/evidence/2026-12-31-mqtt5-auth/`）；四后端测试数 503/429/418/420。
- **0.7.22**：补齐**重连 / 断线边界验收**：新增四后端可测的 `core.ReconnectPolicy`（连续失败最多 3 次、连接成功归零、主动断开不扣配额、达到上限后停止、手动重新连接重置）与 14 条边界测试（core 7 条 + async 5 条 + browser js 2 条）；修复 async 同批 `CONNACK(session_present=1)` + 入站 PUBLISH 时重放帧排在自动 PUBACK 之后的顺序问题；四后端测试数 492/418/407/409（js 含 2 条 browser 专属白盒）；不改既有 3.1.1 路径、公开签名与协议字节。
- **0.7.21**：补齐 **async 真实 QoS 2 链路**：新增 `examples/async-qos2`（真实 Mosquitto 2.1.4 出站/入站 QoS2 往返与重连 `session_present=1` 的 `DUP=1` 重放，逐帧 WIRE 日志）与 `scripts/check_async_qos2.py`，43 项检查 `ASYNC_QOS2 executed=43 passed=43 failed=0`（证据 `docs/evidence/2026-12-31-async-qos2/`）；四后端测试数不变 480/406/395/395。
- **0.7.20**：补齐**同步/异步双外观**：新增 `examples/async-pubsub` 真实 Mosquitto 明文 TCP QoS1 回声、`async/async_qos2_test.mbt` 3 条 QoS2 白盒与 `scripts/check_async_pubsub.py`（`ASYNC_PUBSUB executed=17 passed=17 failed=0`，证据 `docs/evidence/2026-12-31-async-pubsub/`）；四后端测试数 480/406/395/395。

> **0.7.24**：在 0.7.23 之上新增 **M5.3 第十四段 MQTT 5.0 CONNACK 服务端分配/下发连接参数**（Assigned Client Identifier 0x12 / Server Keep Alive 0x13）：`protocol/connack_assignment_v5.mbt`、`session/connack_params_v5.mbt`、`ConnectPacket::with_client_id`；白盒 9 条（四后端 512/438/427/429）；真实 Mosquitto 2.1.4 `max_keepalive 10` 链路 `MQTT5_CONNACK_PARAMS executed=23 passed=23 failed=0`（证据 `docs/evidence/2027-01-01-mqtt5-connack-params/`）。0.7.24 起包含此段，详见 `CHANGELOG.md` `[0.7.24]`。

> **0.7.25**：新增 **M5.3 第十五段 MQTT 5.0 CONNACK 服务器能力/限制标志**（Maximum QoS 0x24 / Retain Available 0x25 / Wildcard Subscription Available 0x28 / Subscription Identifiers Available 0x29 / Shared Subscription Available 0x2A）：`protocol/connack_capabilities_v5.mbt`、`session/connack_capabilities_v5.mbt`；白盒 10 条（protocol 6 + session 4，四后端 522/448/437/439）；真实 Mosquitto 2.1.4 三个 profile 构造 0x24/0x25 与缺席默认（0x28/0x29/0x2A 零值 broker 无配置项记 SKIP），`MQTT5_CONNACK_CAPABILITIES executed=60 passed=57 skipped=3 failed=0`（证据 `docs/evidence/2027-01-01-mqtt5-connack-capabilities/`）。详见 `CHANGELOG.md` `[0.7.25]`。

> **0.7.26**：新增 **M5.3 第十六段 MQTT 5.0 DISCONNECT 完整语义**（0xE0；表 3-10 全部 29 个 Reason Code、RL=0/1/≥2 形态与属性长度省略、0x11 Session Expiry Interval / 0x1C Server Reference / 0x1F Reason String / 0x26 User Property 可重复保序、发送方方向与原因码适用限制）：`protocol/disconnect_v5.mbt`；白盒 7 条（四后端 529/455/444/446）；真实 Mosquitto 2.1.4 四个 profile + 本地 TCP 抓包逐字节断言 `MQTT5_DISCONNECT executed=65 passed=65 skipped=0 failed=0`（证据 `docs/evidence/2027-01-02-mqtt5-disconnect/`）。详见 `CHANGELOG.md` `[0.7.26]`。

> **0.7.27**：**0.7.26 的 CI harness 兼容性修复版**。`scripts/check_mqtt5_disconnect.py` 的正常断开日志匹配改为兼容 Mosquitto 2.1.4（`Client <id> [addr] disconnected.`）与 Ubuntu runner 的 Mosquitto 2.0.22（`Client <id> disconnected.`），仍精确锚定 client_id 且不放宽其它断言；新增 `--self-test-log-format` 合成日志自检并打印 `mosquitto version`。协议实现、公开 API、MoonBit 源文件与白盒测试期望与 0.7.26 完全一致（四后端仍 529/455/444/446）；不改写 `[0.7.26]` 历史段。证据 `docs/evidence/2027-01-02-mqtt5-disconnect-ci-fix/`。

当前测试规模：已发布 0.7.23 为 Native `503/503`，Wasm `429/429`，JS `420/420`，Wasm-GC `418/418`；0.7.24（含 M5.3 第十四段 9 条白盒）为 Native `512/512`，Wasm `438/438`，JS `429/429`，Wasm-GC `427/427`；0.7.25（含 M5.3 第十五段 10 条白盒）为 Native `522/522`，Wasm `448/448`，JS `439/439`，Wasm-GC `437/437`；0.7.26（含 M5.3 第十六段 7 条白盒）为 Native `529/529`，Wasm `455/455`，JS `446/446`，Wasm-GC `444/444`；0.7.27 为 0.7.26 的 CI harness 兼容性修复版，协议/API/MoonBit 测试与 0.7.26 相同，四后端仍 Native `529/529`，Wasm `455/455`，JS `446/446`，Wasm-GC `444/444`。完整逐版变更、历史细节、各版本测试数与证据索引见 [`CHANGELOG.md`](./CHANGELOG.md)；MQTT 5.0 与 TLS 的边界声明见下文对应小节。

## 能力概览

状态只有三种：**已支持** / **待补**（必须带里程碑编号）/ **永久不做**。

| 场景 | 能力 | 运行目标 | 状态 |
|---|---|---|---|
| 原生应用 | TCP、域名解析、心跳、重连、发布与订阅 | Native | 已支持 |
| 加密传输（库 API） | MQTT over TLS，校验 broker 证书 | Native / Wasm | 已支持（0.4.0 起） |
| 双向 TLS（库 API） | 客户端证书认证、mTLS 验收与真实 broker 互操作 | Native / Wasm | 已支持（0.5.0 起） |
| 命令行 TLS | `cmd/moon-mqtt` 的 `--tls` / `--mtls` 开关 | Native | 已支持（0.6.0） |
| 浏览器应用 | WebSocket、自动重连、事件回调、在线演示 | JS | 已支持 |
| 自定义传输 | MQTT 编解码、会话状态机、QoS 状态推进 | Native / JS / Wasm / Wasm-GC | 已支持 |
| 异步外观 | `async/AsyncClient` 非阻塞事件接口（不持有 socket），四后端测试、`examples/async-pubsub` QoS1 示例与 `examples/async-qos2` 真实 QoS2 链路（含重连 DUP 重放） | Native / JS / Wasm / Wasm-GC | 已支持（0.7.21 起含真实 QoS2） |
| 工程集成 | CLI、四后端测试、浏览器 E2E、Mosquitto 互操作 | CI | 已支持 |
| MQTT 5.0 版本协商（M5.1） | CONNECT 级别可配 4/5，按 CONNACK 判版，`protocol_level_name(5)` = "MQTT 5.0" | Native / JS / Wasm / Wasm-GC | 已支持（0.7.0） |
| MQTT 5.0 Properties 框架（M5.2） | 属性长度的变长读取 / 跳过 / 透传，不解释任何属性 | Native / JS / Wasm / Wasm-GC | 已支持（0.7.0） |
| MQTT 5.0 Session Expiry Interval（M5.3 第一段） | CONNECT/CONNACK/DISCONNECT 的 0x11 属性编解码；拒绝截断、重复与未知 id | Native / JS / Wasm / Wasm-GC | 已支持（0.7.3） |
| MQTT 5.0 SUBSCRIBE 订阅选项（M5.3 第二段） | No Local / Retain As Published / Retain Handling 选项字节与属性式编解码；RH 0/1/2 与 RAP 客户端判定（No Local 仅编码，语义由对端处理） | Native / JS / Wasm / Wasm-GC | 已支持（0.7.4） |
| MQTT 5.0 Subscription Identifier + reason code 白名单（M5.3 第三段） | 0x0B 最小 varint（1..268435455）编码/解码与 PUBLISH 回传；14 条 reason code 增量白名单，未知码保留原值并分类 Unknown（不是全量表） | Native / JS / Wasm / Wasm-GC | 已支持（0.7.5） |
| MQTT 5.0 Will Properties 白名单 + Will Delay（M5.3 第四段） | 0x18/0x01/0x03/0x08/0x09/0x26 六项白名单编解码（白名单外原样进 `unknown_raw` 不猜）；CONNECT 5.0 接线与 `decode_connect_will_properties`；真实 Mosquitto 2.1.4 验证 Will Delay=3s 延迟投递与 3s 内同 clientId 重连取消 | Native / JS / Wasm / Wasm-GC | 已支持（0.7.6） |
| MQTT 5.0 Message Expiry Interval（M5.3 第五段） | PUBLISH 属性 0x02（UInt32 秒，0 表示不过期）；发送写入/接收暴露值；本地等待 ≥ 剩余寿命时不投递并记原因；真实 Mosquitto 2.1.4 属性读写 | Native / JS / Wasm / Wasm-GC | 已支持（0.7.7） |
| MQTT 5.0 请求/响应属性（M5.3 第六段） | CONNECT 0x19 / CONNACK 0x1A / PUBLISH 0x08 Response Topic（拒绝通配符）与 0x09 Correlation Data 编解码与接入；真实 Mosquitto 2.1.4 转发 0x08/0x09 原样到达（broker 不下发 0x1A 已如实记录） | Native / JS / Wasm / Wasm-GC | 已支持（0.7.8） |
| MQTT 5.0 PUBLISH 属性 0x01/0x03/0x26（M5.3 第七段） | PUBLISH 侧 Payload Format Indicator（0/1，其它值协议错误）、Content Type（UTF-8）、User Property（UTF-8 键值对，可重复且保序）编解码与接入；与既有 0x02/0x08/0x09/0x0B 任意同帧；真实 Mosquitto 2.1.4 转发三项原样到达且 5 条 User Property 顺序保持 | Native / JS / Wasm / Wasm-GC | 已支持（0.7.9） |
| MQTT 5.0 Topic Alias Maximum / Topic Alias（M5.3 第八段） | CONNECT/CONNACK 0x22（0..65535，重复 Protocol Error，缺席默认 0）与 PUBLISH 0x23（1..65535，0 非法）；映射表 `TopicAliasTable`/`TopicAliasState` 双向独立，命中省略主题名、带全名建立、到上限循环覆盖；零长度主题名必须带别名；真实 Mosquitto 2.1.4 双向都有别名收发（客户端→服务端 4 帧还原、服务端→客户端 `wire_alias=1/1/2/1`） | Native / JS / Wasm / Wasm-GC | 已支持（0.7.10） |
| MQTT 5.0 Receive Maximum / Maximum Packet Size（M5.3 第九段） | CONNECT/CONNACK 0x21（1..65535，重复/0 Protocol Error，缺席默认 65535）与 0x27（1..4294967295，重复/0 Protocol Error，缺席不限制）；发送侧按对端 Receive Maximum 限制在途 QoS 1/2（超限 FIFO 排队不丢弃、确认释放后继续），超对端 Maximum Packet Size 拒发并返回明确错误；真实 Mosquitto 2.1.4 CONNACK 两项解析一致、小上限节流与超尺寸拒发 | Native / JS / Wasm / Wasm-GC | 已支持（0.7.11） |
| MQTT 5.0 Request Problem Information（M5.3 第十段） | CONNECT 0x17（Byte 0/1，重复或非 0/1 Protocol Error，缺席默认 1）编解码；`ConnectPacket.request_problem_information` 与 `with_request_problem_information`，5.0 CONNECT 可选写入（默认 None 字节不变，level 4 带属性 abort）；0 值抑制 Reason String/User Property 语义仅注释/文档口径；真实 Mosquitto 2.1.4 接受 0x17=0/1 并完成 QoS1 往返（抑制行为不可观测，如实记录） | Native / JS / Wasm / Wasm-GC | 已支持（0.7.16） |
| MQTT 5.0 QoS 2 端到端（M5.3 第十一段） | PUBREC（0x50）/ PUBREL（0x62）/ PUBCOMP（0x70）编解码（Reason Code 合法值表、RL=2/3/属性、0x1F Reason String / 0x26 User Property、精确错误文本）；`session/qos2_v5.mbt` 的 `Qos2V5Session` 出站/入站状态机（重复 PUBREC/PUBREL 幂等、PUBREC 0x87/0x91 与 PUBCOMP 0x92 释放 packet id、入站只交付一次、DUP 重发与 packet id 复用）；真实 Mosquitto 2.1.4 两次 QoS 2 往返（含重复 PUBREL） | Native / JS / Wasm / Wasm-GC | 已支持（0.7.17） |
| MQTT 5.0 UNSUBSCRIBE / UNSUBACK（M5.3 第十二段） | UNSUBSCRIBE 0xA2（Packet Identifier + Properties + 非空 Topic Filter 列表，按 §3.10.2.1/表 2-4 只允许 0x26 User Property；0x0B Subscription Identifier 不属于 UNSUBSCRIBE，按规范精确拒绝；Topic Filter 校验）；UNSUBACK 0xB0（Packet Identifier + 0x1F Reason String 最多一次 / 0x26 User Property 可重复保序 + 至少一个 Reason Code：0x00/0x11/0x80/0x83/0x87/0x8F/0x91；5.0 无 RL 省略规则、最小 RL=4）；3.1.1 默认路径与既有签名不变；真实 Mosquitto 2.1.4 已订阅退订 0x00 且退订后不再收到、从未订阅过滤器退订实测 0x11 | Native / JS / Wasm / Wasm-GC | 已支持（0.7.18） |
| MQTT 5.0 AUTH 增强认证（M5.3 第十三段） | AUTH 报文 0xF0 编解码与按级别入口；Reason Code 表 3-11（0x00/0x18/0x19）与精确错误文本；Properties 0x15 Authentication Method（AUTH 必须出现一次）/ 0x16 Authentication Data / 0x1F Reason String / 0x26 User Property；CONNECT/CONNACK 0x15/0x16 增量字段与解码（默认字节不变）；`session/auth_v5.mbt` 的 `AuthV5Session` 状态机（0x18 继续、0x19 重新认证、0x00 成功、CONNACK 成功/拒绝）；真实 Mosquitto 2.1.4 默认对 CONNECT 0x15/0x16 回 CONNACK 0x8C 并断连，完整交换由 `--v5-auth` 测试夹具验证（桩不是可互操作对端） | Native / JS / Wasm / Wasm-GC | 已支持（0.7.23） |
| MQTT 5.0 Assigned Client Identifier / Server Keep Alive（M5.3 第十四段，0.7.24） | CONNACK 0x12（UTF-8 string，空 ClientID 连接必须带非空分配值、重复/空/截断等非法值精确错误）与 0x13（Two Byte Integer 0..65535，重复/截断精确错误）；严格与混合属性段解码；`session/connack_params_v5.mbt` 的 `ConnectParamsV5Session` 采纳分配 ClientID 并构造使用分配值/生效 Keep Alive 的重连 CONNECT，Server Keep Alive 覆盖请求值；真实 Mosquitto 2.1.4 `max_keepalive 10` 验证空 ClientID→0x12/0x13=10→重连（broker 日志同 ID、k60→k10，第二次 CONNACK 无 0x12/0x13） | Native / JS / Wasm / Wasm-GC | 已支持（0.7.24） |
| MQTT 5.0 CONNACK 服务器能力/限制标志（M5.3 第十五段，0.7.25） | CONNACK 0x24 Maximum QoS（Byte 0/1，缺席默认 2，拒绝 2/其它值）、0x25 Retain Available、0x28 Wildcard Subscription Available、0x29 Subscription Identifiers Available、0x2A Shared Subscription Available（Byte 0/1，缺席默认支持，重复/非 0-1 精确错误）；严格与混合属性段解码（跳过既有 0x11/0x12/0x13/0x19/0x21/0x22/0x27）；`session/connack_capabilities_v5.mbt` 的 `ConnackCapabilitiesV5` 出站策略判定（QoS 上限、retain、通配符/共享订阅、订阅标识符）；真实 Mosquitto 2.1.4 `max_qos 1/0 + retain_available false` 构造 0x24/0x25 与默认缺席，0x28/0x29/0x2A 零值无配置项记 SKIP（白盒覆盖） | Native / JS / Wasm / Wasm-GC | 已支持（0.7.25） |
| MQTT 5.0 DISCONNECT 完整语义（M5.3 第十六段，0.7.26） | 0xE0 编解码：RL=0 最小形态 `E0 00`、RL=1 仅原因码、RL≥2 带属性长度；表 3-10 全部 29 个 Reason Code 与发送方方向（Client only 0x04；Server only 0x87/0x89/0x8B/0x8D/0x8E/0x8F/0x9A/0x9B/0x9C/0x9D/0x9E/0x9F/0xA0/0xA1/0xA2）；DISCONNECT 属性只允许 0x11 Session Expiry Interval（Server 不得发送、CONNECT 为 0 时 Client 不得设非零）、0x1C Server Reference（仅 Server 在 0x9C/0x9D 时）、0x1F Reason String、0x26 User Property（可重复保序）；`encode_disconnect_at_level` / `decode_disconnect_at_level` level 4 只接受 `E0 00` 并拒绝 5.0 属性/非默认原因码，默认 `encode_disconnect()` 仍 `E0 00`；真实 Mosquitto 2.1.4 四个 profile + 本地 TCP 抓包逐字节断言 | Native / JS / Wasm / Wasm-GC | 已支持（0.7.26） |
| MQTT 5.0 其余属性语义与原因码（M5.3） | **没做清单**：共享订阅、其余属性语义（Reason String / 其它报文的 User Property / Server Reference 等）；以及 0x11/订阅选项/0x0B/0x02/Will Properties/请求响应属性/PUBLISH 0x01/0x03/0x26/0x22/0x23/0x21/0x27/0x17/CONNACK 0x12/0x13/CONNACK 0x24/0x25/0x28/0x29/0x2A/DISCONNECT 0x11/0x1C/0x1F/0x26/5.0 QoS2（PUBREC/PUBREL/PUBCOMP）/5.0 UNSUBSCRIBE/UNSUBACK/AUTH（0xF0 与 CONNECT/CONNACK 0x15/0x16）之外的逐项清单见 [`docs/MQTT5_COVERAGE.md`](./docs/MQTT5_COVERAGE.md) | — | 待补（M5.3） |
| MQTT 5.0 全量 reason code / 全量属性 | 一次性铺开全部 5.0 原因码或全部 5.0 属性 | — | 永久不做 |

### TLS 的三层说法（本仓唯一出处）

> 库 API 层支持 TLS 与双向 TLS（mTLS）：`transport/tls` 与 `transport/mtls` 完成真实握手与证书校验，示例程序 `examples/tls-probe`、`examples/mtls-probe`、`examples/mtls-interop` 可跑，证据见 [`docs/TLS_SCOPE.md`](./docs/TLS_SCOPE.md) 与 `docs/evidence/`；
> 命令行工具的 `--tls` / `--mtls` 开关已支持（**M6 完成**）：`--tls --ca CA.pem` 走单向、`--mtls --cert --key --ca` 走双向，握手失败只报错、不回落明文；2026-12-14 本机真链路 `CLI_TLS executed=8 passed=8 failed=0`（`TLSv1.3 / TLS_AES_256_GCM_SHA384`），证据 [`docs/evidence/2026-12-14-cli-tls/`](./docs/evidence/2026-12-14-cli-tls/)。`--snapshot` 与 TLS 互斥，TLS 会话没有快照接缝。

### MQTT 5.0 的边界（本仓唯一出处）

> 核心实现仍是 MQTT 3.1.1（CONNECT 协议级别 4），**对外受支持的协议版本也只有 3.1.1**。0.7.0 起已落地 **M5.1 版本协商**（CONNECT 级别可配 4/5、按 CONNACK 判版、`protocol_level_name(5)` = "MQTT 5.0"）与 **M5.2 Properties 框架**（属性长度的变长读取 / 跳过 / 透传，不解释任何属性），并有 Mosquitto 2.1.4 真链路证据：3.1.1 与 5.0 各一次 CONNECT→CONNACK→SUBSCRIBE/SUBACK→PUBLISH(QoS1)/PUBACK→收回声→DISCONNECT，5.0 的 CONNACK 实发 11 字节属性被跳过并逐字节核对（`docs/evidence/2026-12-15-mqtt5-properties/`）。0.7.3 起 **M5.3 第一段 Session Expiry Interval（属性 0x11）** 已支持：`protocol/session_expiry.mbt` 解释这一个 4 字节大端秒数属性并接入 CONNECT/CONNACK/DISCONNECT，白盒 10 条 + 桩真链路 `MQTT5_SESSION_EXPIRY executed=17 passed=17 failed=0`（`docs/evidence/2026-12-16-mqtt5-session-expiry/`，桩不是可互操作对端）。0.7.4 起 **M5.3 第二段 SUBSCRIBE 订阅选项** 已支持：No Local / Retain As Published / Retain Handling 进入 5.0 选项字节，属性式 id `0x04`/`0x08`/`0x09` 编解码与 RH 0/1/2 / RAP 客户端判定已落地，白盒 13 条 + 桩真链路 `MQTT5_SUBSCRIBE_OPTIONS executed=30 passed=30 failed=0`，并有 Mosquitto 2.1.4 最小往返退出码 0（`docs/evidence/2026-12-16-mqtt5-subscribe-options/`）；**No Local 仅编码侧支持，语义由对端处理**。0.7.5 起 **M5.3 第三段**：Subscription Identifier（Property 0x0B）编解码与 PUBLISH 回传（`protocol/subscription_identifier.mbt`，白盒 12 条 + 桩真链路 + Mosquitto 2.1.4 最小往返，`docs/evidence/2026-12-16-mqtt5-subscription-identifier/`），以及 `protocol/reason_codes.mbt` 的 14 条 reason code 增量白名单（未知码保留原始数值并分类 Unknown，不猜名字；**不是 5.0 全量表**）。0.7.6 起 **M5.3 第四段**：CONNECT 的 Will Properties 六项白名单（0x18/0x01/0x03/0x08/0x09/0x26，白名单外原样进 `unknown_raw` 不猜）与 `decode_connect_will_properties(frame)`，真实 Mosquitto 2.1.4 两段实测（延迟投递 `elapsed_ms=3025/3030`、断开后约 1s 同 clientId 重连取消且 5000ms 窗口 `frames=0`，Mosquitto 整秒量化现象如实记录；证据 `docs/evidence/2026-12-16-mqtt5-will-delay/`）。0.7.7 起 **M5.3 第五段**：PUBLISH 的 Message Expiry Interval（0x02，UInt32，0 表示不过期）编解码与 `PublishPacket.message_expiry_interval` 暴露，本地等待判定辅助（到期不投递并记 `message expiry interval elapsed`），真实 Mosquitto 2.1.4 属性读写（120/缺失 0；只验证属性写入与回读，broker 端过期丢弃未构造；证据 `docs/evidence/2026-12-17-message-expiry/`）。0.7.8 起 **M5.3 第六段**：请求/响应属性——CONNECT 0x19 Request Response Information、CONNACK 0x1A Response Information、PUBLISH 0x08 Response Topic 与 0x09 Correlation Data 编解码与接入（白盒 18 条；真实 Mosquitto 2.1.4 转发 0x08/0x09 原样到达，CONNACK 实发 0x22/0x27/0x21 不含 0x1A，如实记录；证据 `docs/evidence/2026-12-17-request-response/`）。0.7.9 起 **M5.3 第七段**：PUBLISH 侧 Payload Format Indicator（0x01）、Content Type（0x03）与 User Property（0x26，可重复保序）编解码与接入（白盒 13 条；真实 Mosquitto 2.1.4 转发三项原样到达与 5 条 User Property 顺序保持，`props_bytes=137`，证据 `docs/evidence/2026-12-18-publish-properties/`）。0.7.10 起 **M5.3 第八段**：Topic Alias Maximum（CONNECT/CONNACK 0x22）与 Topic Alias（PUBLISH 0x23）编解码、映射表 `TopicAliasTable`/`TopicAliasState` 与 5.0 发布/接收状态化入口（白盒 13 条；真实 Mosquitto 2.1.4 双向都有别名收发：客户端→服务端 4 帧还原 request/request/other/request，服务端→客户端 `wire_alias=1/1/2/1`，`MQTT5_TOPIC_ALIAS executed=20 passed=20 failed=0`，证据 `docs/evidence/2026-12-18-topic-alias/`；非法别名与 max=0 的真实 broker 拒绝未构造，白盒覆盖）。0.7.11 起 **M5.3 第九段**：Receive Maximum（CONNECT/CONNACK 0x21）与 Maximum Packet Size（CONNECT/CONNACK 0x27）编解码、`FlowControlState` 发送配额/排队与超尺寸拒发（白盒 9 条；真实 Mosquitto 2.1.4 CONNACK 解析 0x21=20/0x27=2000000 与客户端一致，本端 Receive Maximum=1 时 broker 只发第 1 条 QoS1 等 PUBACK 再发，超尺寸 size=2000138 > 2000000 被拒发且 broker 日志无该主题，`MQTT5_FLOW_CONTROL executed=28 passed=28 failed=0`，证据 `docs/evidence/2026-12-18-flow-control/`；0x93/0x95 真实断连未构造，白盒覆盖）。0.7.16 起 **M5.3 第十段**：Request Problem Information（CONNECT 0x17，Byte 0/1，重复或非 0/1 Protocol Error，缺席默认 1）编解码与 `ConnectPacket.with_request_problem_information`，`encode_connect_at_level(…,5)` 可选写入（默认 None 字节不变，level 4 带属性 abort）；0 值抑制 Reason String/User Property 的语义只写注释与文档口径；白盒 6 条 + 真实 Mosquitto 2.1.4 接受 0x17=0/1 并完成 QoS1 往返（`MQTT5_REQUEST_PROBLEM_INFO executed=18 passed=18 failed=0`，证据 `docs/evidence/2026-12-31-request-problem-information/`；broker 抑制行为不可观测，如实记录）。0.7.17 起 **M5.3 第十一段**：MQTT 5.0 路径 QoS 2 端到端——`protocol/qos2_v5.mbt` 的 PUBREC/PUBREL/PUBCOMP 编解码（Reason Code 合法值表、RL=2/3 与属性、0x1F Reason String / 0x26 User Property、精确错误文本，3.1.1 编码默认路径与既有签名不变）与 `session/qos2_v5.mbt` 的 `Qos2V5Session` 出站/入站状态机（PUBLISH→PUBREC→PUBREL→PUBCOMP，重复 PUBREC/PUBREL 幂等，PUBREC 0x87/0x91 与 PUBCOMP 0x92 处理，入站只交付一次，DUP 重发与 packet id 复用）；白盒 9+8 条，真实 Mosquitto 2.1.4 两次 QoS 2 往返（含重复 PUBREL，第 2 次复用 packet_id=1），`MQTT5_QOS2 executed=37 passed=37 failed=0`，证据 `docs/evidence/2026-12-31-mqtt5-qos2/`；边界：broker 内部去重/状态不可观测，示例打印 BOUNDARY 行。0.7.18 起 **M5.3 第十二段**：MQTT 5.0 UNSUBSCRIBE / UNSUBACK 编解码——UNSUBSCRIBE 0xA2（Packet Identifier + Properties + 非空 Topic Filter 列表；按 §3.10.2.1 与表 2-4 只允许 0x26 User Property，0x0B Subscription Identifier 不属于 UNSUBSCRIBE，解码遇到按规范精确拒绝；Topic Filter 按 §4.7.1.2 校验）；UNSUBACK 0xB0（Packet Identifier + 0x1F Reason String 最多一次 / 0x26 User Property 可重复保序 + 至少一个 Reason Code，合法值 0x00/0x11/0x80/0x83/0x87/0x8F/0x91；5.0 无 RL 省略规则、最小 RL=4，3.1.1 的 RL=2 只在 level 4 接受；非法原因码/截断/重复/未知 id 精确错误文本）；3.1.1 既有公开签名与字节不变。白盒 9 条，真实 Mosquitto 2.1.4 两条路径：订阅退订 0x00 且退订后不再收到、从未订阅过滤器退订实测 0x11（未预设），`MQTT5_UNSUBSCRIBE executed=27 passed=27 failed=0`，证据 `docs/evidence/2026-12-31-mqtt5-unsubscribe/`；边界：broker 内部订阅表状态不可观测（示例打印 BOUNDARY 行），其它拒绝原因码与非空 Reason String/User Property 真实链路未构造，由白盒覆盖。0.7.23 起 **M5.3 第十三段**：MQTT 5.0 AUTH（0xF0）与增强认证——`protocol/auth_v5.mbt` 实现 AUTH 编解码与按级别入口（Reason Code 0x00/0x18/0x19，Properties 0x15/0x16/0x1F/0x26，RL=0 最小形态 `F0 00`、RL=1 拒绝与精确错误文本）；`protocol/connect.mbt` 的 `ConnectPacket` 增量认证字段与 5.0 CONNECT 0x15→0x16 写入、CONNACK 认证属性解码（默认字节不变）；`session/auth_v5.mbt` 的 `AuthV5Session` 处理 AUTH 0x18 继续认证、0x19 重新认证、0x00 成功与 CONNACK 成功/拒绝（方法名不匹配/阶段错误/拒绝冻结精确拒绝）；白盒 11 条，真实 Mosquitto 2.1.4 默认对 CONNECT 0x15/0x16 回 CONNACK 0x8C Bad authentication method 并断连，完整交换由 `scripts/stub_broker_311.py --v5-auth` 测试夹具验证（桩不是可互操作对端），`MQTT5_AUTH executed=38 passed=38 failed=0`，证据 `docs/evidence/2026-12-31-mqtt5-auth/`。0.7.24 起 **M5.3 第十四段**：MQTT 5.0 CONNACK 服务端分配/下发连接参数——`protocol/connack_assignment_v5.mbt`（0x12 Assigned Client Identifier / 0x13 Server Keep Alive 编解码、严格与混合属性段解析、精确错误文本）、`session/connack_params_v5.mbt` 的 `ConnectParamsV5Session`（空 ClientID 采纳 0x12 并在重连 CONNECT 使用分配值；0x13 覆盖 Keep Alive 为 `effective_keep_alive`/`ping_due_ms` 并在重连沿用生效值；拒绝/阶段/畸形帧精确拒绝）与 `ConnectPacket::with_client_id`；白盒 9 条（protocol 5 + session 4），真实 Mosquitto 2.1.4 `max_keepalive 10` 链路 `MQTT5_CONNACK_PARAMS executed=23 passed=23 failed=0`，证据 `docs/evidence/2027-01-01-mqtt5-connack-params/`；只在显式 5.0 层承载，未接入 3.1.1/core/高层。0.7.25 起 **M5.3 第十五段**：MQTT 5.0 CONNACK 服务器能力/限制标志——`protocol/connack_capabilities_v5.mbt`（0x24 Maximum QoS、0x25 Retain Available、0x28 Wildcard Subscription Available、0x29 Subscription Identifiers Available、0x2A Shared Subscription Available 编解码、严格与混合属性段解析、精确错误文本）与 `session/connack_capabilities_v5.mbt` 的 `ConnackCapabilitiesV5` 出站策略判定（Maximum QoS 上限、retain、通配符/共享订阅、订阅标识符；纯策略，调用方在发送前执行）；白盒 10 条（protocol 6 + session 4），真实 Mosquitto 2.1.4 三个 profile 构造 0x24/0x25 与缺席默认（`MQTT5_CONNACK_CAPABILITIES executed=60 passed=57 skipped=3 failed=0`，0x28/0x29/0x2A 零值因 broker 无配置项记 SKIP、白盒覆盖），证据 `docs/evidence/2027-01-01-mqtt5-connack-capabilities/`；只在显式 5.0 层承载，未接入 3.1.1/core/高层。0.7.26 起 **M5.3 第十六段**：MQTT 5.0 DISCONNECT 完整语义——`protocol/disconnect_v5.mbt`（0xE0 编解码，RL=0 最小形态 `E0 00`、RL=1 仅原因码、RL≥2 带属性长度；表 3-10 全部 29 个 Reason Code 的名字/发送方分类与精确错误；0x11 Session Expiry Interval、0x1C Server Reference、0x1F Reason String、0x26 User Property 可重复保序；按发送方角色校验原因码方向与属性适用限制，Server 不发 0x11、0x1C 仅 Server 在 0x9C/0x9D 时携带、CONNECT SEI=0 时 Client 不得设非零；`encode_disconnect_at_level` / `decode_disconnect_at_level` 的 level 4 只接受 `E0 00` 并拒绝 5.0 属性/非默认原因码，默认 `encode_disconnect()` 仍 `E0 00`）；白盒 7 条，真实 Mosquitto 2.1.4 四个 profile（`E0 00`、`E0 01 04`、`E0 07 00 05 11 0000001E`、`E0 1B 00 19 ...`）+ 本地 TCP 抓包逐字节断言 `MQTT5_DISCONNECT executed=65 passed=65 skipped=0 failed=0`，证据 `docs/evidence/2027-01-02-mqtt5-disconnect/`；只在显式 5.0 层承载，未接入 3.1.1/core/高层。**M5.3 其余项待补 / 没做清单**：共享订阅、其余属性语义（其余报文的 Reason String/User Property、CONNACK Server Reference 等）、全量原因码表与全量属性未支持；默认入口与高层客户端（`client/` `core/` `browser/` `async/`）仍只发级别 4。逐项状态见 [`docs/MQTT5_COVERAGE.md`](./docs/MQTT5_COVERAGE.md)。永久不做项是「5.0 全量 reason code 一次性铺开」与「5.0 全量属性一次性铺开」。

## 安装

```sh
moon add Duckweed/moon-mqtt@0.7.27
```

## 快速开始

三种接入方式，按你要跑的地方选：

| 场景 | 入口 | 依赖 | 说明 |
|---|---|---|---|
| 原生程序 | `@client.connect` + `poll_loop` | `client`、`protocol` | 自带 TCP、心跳、重连、会话恢复；**回调不会自己触发，必须由 `poll_loop`（或等效的轮询）泵** |
| 浏览器 | `@client`（JS 目标） | 同左 | 走 WebSocket，共用同一套协议与会话实现，另有延迟 1 秒的自动重连 |
| 命令行 | `moon run cmd/moon-mqtt` | 无 | `sub` / `pub` 子命令，支持 IPv4、IPv6、域名与 TLS/mTLS |

对外受支持的协议版本是 **3.1.1**；5.0 只在协议层按里程碑分段开放（见下文「协议与会话范围」）。

`moon add Duckweed/moon-mqtt@0.7.27` 之后，一个能跑的文件只要十几行：连上 broker、
订阅 `demo/hello`、发一条 QoS1、收自己的回声。先起一个本地 broker
（`mosquitto -p 1883`），然后：

```moonbit
fn main {
  let hits : Array[String] = []
  let client = match @client.connect("127.0.0.1", 1883, "moon-quickstart") {
    Ok(c) => c
    Err(e) => { println("connect failed: " + e); return }
  }
  let _ = client.subscribe_with_handler("demo/hello", @protocol.qos1(), fn(topic, payload) {
    hits.push(topic + " -> " + payload.length().to_string() + " 字节")
  })
  let _ = client.publish("demo/hello", [104, 105], @protocol.qos1()) // "hi"
  let _ = client.poll_loop(20, 200)
  println(if hits.length() > 0 { "收到回声: " + hits[0] } else { "未收到回声" })
  let _ = client.disconnect()
}
```

完整文件在 [`examples/quickstart`](./examples/quickstart)（包声明里 `import` 上文用到的
`Duckweed/moon-mqtt/client` 与 `Duckweed/moon-mqtt/protocol`）。本机 2026-12-13 对 Mosquitto
2.1.4 实跑输出：`收到回声: demo/hello -> 2 字节`。

想要命令行：

```sh
moon run cmd/moon-mqtt --target native -- sub 127.0.0.1 1883 "demo/#" --once
moon run cmd/moon-mqtt --target native -- pub 127.0.0.1 1883 demo/topic "hello"
```

CLI 支持 IPv4、IPv6 与 ASCII 域名；域名解析出多个地址时会依次尝试连接。

### 命令行的 TLS（M6）

三个子命令都接受两组 TLS 开关，任选一组，不给就是明文 TCP：

```sh
# 单向 TLS：校验 broker 证书
moon run cmd/moon-mqtt --target native -- sub localhost 8883 "demo/#" --once \
  --tls --ca scripts/tls/generated/ca.pem

# 双向 TLS：再出示客户端证书
moon run cmd/moon-mqtt --target native -- pub localhost 8883 demo/topic "hello" \
  --mtls --cert client.pem --key client-key.pem --ca scripts/tls/generated/ca.pem
```

- `--tls`：`--ca CA.pem`（不给则用系统信任库）、可选 `--sni NAME`；
- `--mtls`：必须同时给 `--cert` 与 `--key`，其余同上；
- 参数在连网之前校验：文件不存在、只给证书不给私钥、`--tls` 与 `--mtls` 同时给，都在这里报错；
- **握手失败只报错，不回落明文**（`scripts/tls/run_cli_tls.py` 用一个只记首字节的监听断言：对端收到的第一个字节是 TLS 握手记录 `0x16`，不是 MQTT CONNECT `0x10`）；
- `--snapshot` 与 TLS 互斥：TLS 会话没有快照接缝，CLI 显式拒绝而不是静默忽略。

本机实测（Windows，`TLSv1.3 / TLS_AES_256_GCM_SHA384`，mTLS 侧 broker 看到客户端证书 `CN=moon-mqtt-client`）：
`CLI_TLS executed=8 passed=8 failed=0`，日志 [`docs/evidence/2026-12-14-cli-tls/`](./docs/evidence/2026-12-14-cli-tls/)。

## 客户端与示例

原生客户端负责 TCP 连接、MQTT 握手、心跳与会话恢复。无需外部网络的完整握手示例位于 [`examples/scripted-broker`](./examples/scripted-broker)：

```sh
moon run examples/scripted-broker --target native
```

浏览器端通过 WebSocket 直连 broker，共用同一套协议与会话实现：

```sh
pwsh scripts/build-demo.ps1
python -m http.server 8765
```

打开 `http://127.0.0.1:8765/docs/demo/`。浏览器 API 提供连接、订阅、发布、断开以及消息和状态回调；断线后默认延迟 1 秒重连，连续失败最多 3 次、连接成功归零，主动断开不扣配额，手动重新连接重置计数（由 `core.ReconnectPolicy` 统一管理）。

在线演示：<https://duckweed-yhb.github.io/moon-mqtt/docs/demo/>

## 分层设计

| 包 | 职责 |
|---|---|
| `protocol/` | MQTT 3.1.1 报文模型、编码与增量解码 |
| `session/` | QoS 0/1/2、包标识符、持久会话与在途消息状态 |
| `core/` | 与 I/O 无关的客户端状态机 |
| `persistence/` | 版本化 JSON 会话快照编解码（四后端） |
| `persistence/native/` | Full-sync 临时文件 + rename 的 Native 原子存储 |
| `client/` | Native TCP、解析、超时、心跳与重连 |
| `browser/` | JS WebSocket 适配与浏览器事件接口 |
| `transport/tls` | MQTT over TLS，只做服务端认证（工具链后端） |
| `transport/mtls` | MQTT over 双向 TLS，客户端证书认证 |
| `cmd/moon_mqtt/` | 发布、订阅和互操作验证 CLI |

核心协议可以脱离具体网络 API 测试，也便于后续接入新的传输层。

## 协议与会话范围

- MQTT 3.1.1 全部控制报文的编码与解码；
- QoS 0、1、2 的发送与接收状态推进；
- Clean Session 与持久会话；
- 断线后的在途消息重放；
- 可插拔的完整会话快照：出站 QoS、入站 QoS 2 去重、订阅表和 packet-id 游标；
- Keep Alive、PINGREQ / PINGRESP 与连接超时；
- 订阅、取消订阅、遗嘱、保留消息等协议字段；
- 分片输入、粘包、畸形剩余长度、非法固定头标志、UTF-8 禁止字符（NUL、代理区、非字符）与主题名/过滤器边界检查；帧尾多余字节按坏帧拒绝。
- MQTT 5.0 的边界以上面「MQTT 5.0 的边界」一段为准：逐属性状态与证据位置在 [`docs/MQTT5_COVERAGE.md`](./docs/MQTT5_COVERAGE.md)，分期判据在 [`docs/MQTT5_SCOPE.md`](./docs/MQTT5_SCOPE.md)；本仓不解释 5.0 属性语义——M5.2 只读长度、跳过并原样透传属性字节，5.0 帧只在 `protocol/*_at_level` 的显式入口解析；已按白名单逐项解释的属性见边界段与 `docs/MQTT5_COVERAGE.md`。
- TLS / mTLS 的三层说法以上面「TLS 的三层说法」一段为准，细节与证据见 [`docs/TLS_SCOPE.md`](./docs/TLS_SCOPE.md)。提到「用例数」时按 4 个用例中 3 个为真实服务端互操作（受信证书成功握手 / 缺证书被拒 `certificate_required` / 不受信 CA 被拒 `unknown_ca`）、1 个（私钥不匹配）在客户端本地即拒的口径，不把后者算进互操作。

### MQTT over TLS

`transport/tls` 是独立的 async 子包（`native` / `wasm`），握手与加解密由工具链 `moonbitlang/core/async/tls` 承担，本仓不自写密码学代码。上层 `protocol/`、`session/`、`core/` 不感知加密。

```moonbit
let config = @tls.TlsConfig::new("broker.example.com", 8883)
// 不调 with_ca 就用系统信任库；with_sni 覆盖 SNI；without_verification 仅供本地自测
let conn = @tls.connect_tls(config) // Err 表示握手或校验失败，不会回落明文
```

拿到 `TlsConn` 后用 `write` / `read_some` 喂给 `async.AsyncClient`，与明文路径同一套状态机。完整可运行示例见 `examples/tls-probe`，本机验收跑 `python scripts/tls/run_tls_probe.py`。

### MQTT over 双向 TLS（mTLS）

`transport/mtls` 在同一个字节接缝上加了客户端证书：握手由纯 MoonBit 的 `moonbitstack/moontls` 驱动（工具链 `moonbitlang/core/async/tls` 的客户端入口没有注入客户端证书的参数，这一取舍写在 [`docs/TLS_SCOPE.md`](./docs/TLS_SCOPE.md)）。

```moonbit
let config = @mtls.MtlsConfig::new("broker.example.com", 8883)
  .with_ca("ca.pem")                                    // 校验 broker 的受信根
  .with_client_identity("client.pem", "client-key.pem") // 出示给 broker 的证书链与私钥
let conn = @mtls.connect_mtls(config) // 私钥与证书不是一对时，加载阶段就报错
```

TLS 1.3 下客户端的握手先结束，broker 对客户端证书的判决晚一步以 alert 到达，因此「第一次读写」才是判决点：`connect_mtls` 返回 `Ok`、首读返回 `Err("mtls: 读取失败: certificate_required")` 表示 broker 要证书而没拿到。五个场景（含三条失败路径）见 `examples/mtls-probe`，验收跑 `python scripts/tls/run_mtls_probe.py`，证书由脚本现场生成，clone 即可复现。

### 进程重启后的会话恢复

`core.ClientCore::snapshot_session()` 会导出不依赖平台 I/O 的完整快照；应用可把它写入 JSON、SQLite、KV 或设备 NVRAM。重启后用 `ClientCore::restore_session(opts, snapshot)` 恢复。恢复过程会校验出站报文、packet-id、主题过滤器、QoS 与重复项，任一条损坏都会整体失败，避免半恢复状态破坏 QoS 语义。

快照包含出站 QoS 1/2 握手阶段、入站 QoS 2 尚待 PUBREL 的去重集合、已确认订阅和 packet-id 游标。存储介质由应用选择，因此同一套 API 可用于 Native、JavaScript、Wasm 和 Wasm-GC。

字段说明、保存时机和恢复分支见 [`docs/SESSION_PERSISTENCE.md`](./docs/SESSION_PERSISTENCE.md)。

`persistence.encode_json(snapshot)` 生成带格式版本号的 JSON；`decode_json(text)` 会拒绝语法错误、重复键、字段类型错误和未知未来版本。解码后的快照仍须交给 `ClientCore::restore_session` 做 MQTT 语义校验。

恢复过程的可观测性不依赖日志抓取：`SnapshotSummary` 以无标签、无载荷的 Prometheus exposition 导出在途、入站 QoS2 与订阅计数；`RecoveryMetrics` 进一步累计恢复成功/失败次数，并按失败类别（快照解码、出站在途、入站 QoS2、订阅、其它）分组。指标标签只使用固定枚举 token，不包含 client id、主题、过滤器或消息载荷。

Native 应用可直接调用异步的 `persistence/native.save_atomic(path, snapshot)` 与 `load(path)`。保存先完整同步 `<path>.tmp`，再 rename 覆盖正式文件；若进程在 rename 前崩溃，旧正式快照仍可恢复。

需要在进程重启后直接恢复客户端时，可使用 `persistence/native.load_client(path, connect)`；它会把文件解码和完整 MQTT 会话语义校验合并为一次操作，只有快照整体有效时才返回可重连、可重放在途 QoS 报文的 `ClientCore`。

进程启动入口可进一步使用 `persistence/native.load_or_new(path, connect)`：文件不存在时创建新客户端，存在时严格恢复，并通过返回的布尔值区分首次启动和会话恢复。损坏文件不会被当成“首次启动”静默跳过，从而避免未完成的 QoS 1/2 消息被意外丢弃。

阻塞式 `MqttClient` 提供同一套快照接缝：`session_snapshot()` 导出在途表、入站 QoS2 去重集与本地订阅过滤器；`restore_session_snapshot(snapshot)` 复用同一套 packet-id / 报文 / 过滤器 / QoS 校验恢复；`attach_handler_local(filter, qos, handler)` 只在本地注册表挂回调、不重发 SUBSCRIBE，供持久会话重启后把 broker 已保留的过滤器接回。文件读取侧新增 `persistence/native.load_if_exists(path)`：文件不存在返回 `None`，坏文件仍以 `Err` 报告，不会被静默当成新会话。

## 可复现验证

### 本地 Mosquitto 双向互操作

CI 会安装并启动 Mosquitto，并以 Mosquitto CLI、MQTT.js 5.16.1 和 Eclipse Paho 2.1.0 为独立对端，验证 `moon-mqtt` 的双向发布和订阅；MQTT.js 与 Paho 路径同时覆盖 QoS 2 四段握手：

```sh
python scripts/check_mosquitto_interop.py
```

Harness 使用临时端口与独立 broker 进程，覆盖 19 个场景：5 组 Will（异常断链投递、retained Will 被 broker 留存并在新订阅时以 retain=1 重放、正常 DISCONNECT 不触发、未配置 Will 不产生遗嘱、QoS2 Will 端到端投递）与 4 组持久会话恢复（在线 broker 上异常掉线后重连，`session_present=1` 并收到排队的 QoS1/QoS2；broker 未开磁盘持久化重启后，按 `session_present=0` 降级重订并收到新探针；客户端进程在 QoS2 回 PUBREC 之后崩溃、重启加载快照，对 broker 重发的 DUP PUBLISH 不二次投递并收敛握手；独立 `persistence true` broker 重启后从落盘会话恢复 `session_present=1` 并送达排队消息）。注意：未开持久化的 broker 会话只存内存，重启不保留，对应场景只验证降级重连路径，不宣称 broker 侧跨重启恢复；落盘持久化恢复由 `persistence true` 场景单独覆盖。失败时输出 broker 日志，不依赖外部公共服务。CLI 默认 QoS 1；`sub` / `will` 支持 `--no-clean`、`--hold`、`--client-id`，`sub` 另支持 `--snapshot PATH` 在启动时加载、退出时保存会话快照，`pub` / `sub` 末尾可用 `--qos 0|1|2`。完整矩阵见 [`docs/INTEROPERABILITY.md`](./docs/INTEROPERABILITY.md)。

### 本机 WebSocket 互操作

除浏览器 demo 直连公共 EMQX 外，另有一条完全本地的 WebSocket 链路：在独立临时目录、随机端口起一个带 `protocol websockets` listener 的 Mosquitto，MQTT.js 对端经 `ws://` 走完 CONNECT → SUBSCRIBE → PUBLISH → 收包 → 断开：

```sh
python scripts/check_websocket_interop.py
```

脚本输出摘要 `WEBSOCKET_INTEROP executed=1 ws=1`。它是独立 harness，不并入主 Mosquitto 的 19 场景计数契约。CI 里单列 `websocket-interop` job 跑这条链路；本机 Windows（Mosquitto 2.1.4）与云主机 Ubuntu 22.04（mosquitto 2.0.11）两个环境均实测 PASS。脚本覆盖本地 broker 的 ws 路由往返；无头浏览器页面走本地 WS 的证据由下一节的 E2E 脚本给出。

### CLI 优雅退出（SIGTERM / SIGINT）

```sh
python scripts/check_signal_graceful_exit.py
```

长驻 `sub --hold` / `will --hold` 进程收到退出信号后不再裸断 TCP：服务循环每轮读取消标记，退出前走完快照落盘与 `DISCONNECT`，退出码 0。脚本起本地 Mosquitto，分别对 SIGTERM、SIGINT 跑两个独立用例（各自独立 broker），断言依据是 broker `-v` 日志里的 `Received DISCONNECT from moon-sig-graceful`（裸断开只会记 `closed its connection`），并核对退出码；Linux 实测摘要 `SIGNAL_GRACEFUL_EXIT executed=2 sigterm=1 sigint=1`，两类信号退出码均为 0、断连路径一致。非 POSIX 平台（含 Windows）该脚本跳过并标 `skipped`：Windows 的 `terminate()` / `taskkill /F` 是 TerminateProcess，不投递信号；本机代理与 CI 环境的 stdin/stdout 被重定向、进程没有附加真实控制台，无法稳定向子进程进程组投递 `CTRL_C_EVENT`；Windows 真实控制台 Ctrl+C 的结论与触发条件见「已知边界」，判定脚本为 `scripts/check_windows_console_ctrlc.py`，不在此冒充通过。


### 异步外观真实示例

```sh
python scripts/check_async_pubsub.py
python scripts/check_async_qos2.py
```

两条脚本都起真实 Mosquitto 2.1.4（不用桩），用 `moonbitlang/core/async/socket` 的 `Tcp` 驱动 `async.AsyncClient`：
`check_async_pubsub.py` 跑 `examples/async-pubsub`（明文 TCP QoS1 回声与 PUBACK，`ASYNC_PUBSUB executed=17 passed=17 failed=0`，证据 `docs/evidence/2026-12-31-async-pubsub/`）；`check_async_qos2.py` 跑 `examples/async-qos2`（出站/入站 QoS2 往返与 `session_present=1` 重连 `DUP=1` 重放，`ASYNC_QOS2 executed=43 passed=43 failed=0`，证据 `docs/evidence/2026-12-31-async-qos2/`）。既有 `async/async_qos2_test.mbt` 3 条白盒继续覆盖离线 QoS2 状态推进；broker 内部 QoS2 状态不可观测（示例打印 BOUNDARY 行）。

### 浏览器 WebSocket E2E

```sh
python scripts/check_browser_e2e.py
```

测试会在本地起演示页面、无头浏览器和一个独立的本地 Mosquitto WebSocket listener，页面经 `ws://127.0.0.1:<随机端口>` 连本地 broker，自动验证连接、订阅、发布、消息接收、断开与重连；本机 Windows（Mosquitto 2.1.4）实测 PASS，日志端点形如 `local 127.0.0.1:<port>`。端点选择：默认本地；`MOON_MQTT_E2E_BROKER=public` 改连公共 EMQX `broker.emqx.io:8084`（无本地 broker 环境的兜底）；`MOON_MQTT_WS_HOST`/`MOON_MQTT_WS_PORT` 可直接注入外部 broker。人工打开的演示页面仍默认公共 EMQX，仅 E2E harness 走本地端点。页面新增「手动 publish」输入框（topic / payload / QoS 0/1/2，点「发布」或回车经 `@browser.publish` 发出），E2E 还会实际点击发布按钮并断言回投消息出现在 DOM 与结果块里；本机证据见 `docs/evidence/2026-12-19-browser-manual-publish/`。

### 编解码性能基线

```sh
python scripts/check_codec_baseline.py
```

脚本记录固定报文集的编解码吞吐，用于发现回归；它是同版本纵向基线，不替代跨语言的完整性能评测。

### 真实 broker 吞吐基线

```sh
python scripts/bench_mqtt_qos_throughput.py --build-mode both --output docs/evidence/2026-12-19-throughput/baseline-v2.json
python scripts/compare_paho_qos1.py --qos all --output docs/evidence/2026-12-19-throughput/paho-qos-all.json
```

脚本起真实 **Mosquitto 2.1.4**（不用桩），跑 `examples/bench_mqtt_qos`（native，`@core.ClientCore` + `@transport.TcpClient`，3.1.1）：QoS 0/1/2 各 10000 条 64 B 小载荷（窗口 16），QoS 1 256 KiB × 100 与 1 MiB × 50（窗口 8），另有 5.0 CONNECT 探针核对 `0x27` 上限与 2 MiB 超限探针。0.7.14 在 `transport/tcp_stub.c` 给 native socket 设 `TCP_NODELAY`，修掉旧基线的 Nagle/延迟 ACK 倒挂；旧 `baseline.json`（QoS0 4661.96 < QoS1 6088.81）保留，新 schema v2 `baseline-v2.json` 并列 debug/release：debug 38442.64 / 31356.73 / 20149.45 msg/s（p95 0.461/0.577/1.133 ms），release 42519.68 / 30587.07 / 18039.77 msg/s，大载荷 debug 62.38/17.24、release 121.54/31.49 msg/s，max_unacked 0/17/17 与 8/8，2 MiB 探针帧 2,097,176 B > 2,000,000 触发 `peer_size_rejected=true`。同机同算例另用 `python scripts/compare_paho_qos1.py --qos all` 对 Paho Python 2.1.0 跑 QoS 0/1/2 64 B × 10000：7362.21 / 5296.67 / 2424.60 msg/s（p95 3.097 / 4.260 / 9.598 ms）；同机对照，不同语言与运行时，不作优劣结论。**0.7.13 及以前的吞吐数字受 Nagle 影响偏低，不要在对比或引用中取用；历史值仅作为 `baseline.json` 的对照保留**。**本机数字不代表上限**，只作同机同版本纵向基线；CI 只跑 2000 条 QoS 1 冒烟（断言退出码 0 且吞吐 > 0，不做绝对门槛比较）。详见 `docs/PERFORMANCE_BASELINE.md` 与 `docs/evidence/2026-12-19-throughput/`。

## 构建与测试

```sh
moon update
moon fmt --check
moon check --target native --deny-warn
moon test --target native
moon test --target js
moon test --target wasm-gc
moon test --target wasm
pwsh scripts/check-release.ps1
```

当前测试规模：Native `503/503`，Wasm `429/429`，JS `420/420`，Wasm-GC `418/418`（0.4.0 发布时是 293/234/230/230；0.5.0 加 `transport/mtls` 白盒，0.6.0 加 15 条只在 native 跑的 CLI TLS 参数白盒，0.7.0 四后端各加 13 条 M5.1/M5.2 白盒，0.7.2 四后端各加 2 条降级白盒，0.7.3 四后端各加 10 条 Session Expiry 白盒，0.7.4 四后端各加 13 条订阅选项白盒，0.7.5 四后端各加 12 条 0x0B/reason code 白盒，0.7.6 四后端各加 16 条 Will Properties 白盒，0.7.7 四后端各加 11 条 Message Expiry 白盒，0.7.8 四后端各加 18 条请求/响应属性白盒，0.7.9 四后端各加 13 条 PUBLISH 属性白盒，0.7.10 四后端各加 13 条 Topic Alias 白盒，0.7.11 四后端各加 9 条流控白盒；0.7.16 四后端各加 6 条 Request Problem Information 白盒；0.7.17 四后端各加 17 条 QoS2 编解码与状态机白盒；0.7.18 四后端各加 9 条 UNSUBSCRIBE/UNSUBACK 白盒；0.7.19 为纯文档版本未改测试数；0.7.20 四后端各加 3 条 async QoS2 白盒；0.7.21 无新增白盒（新增 async 真实 QoS2 链路示例与 43 项检查）；0.7.22 四后端各加 12 条重连边界与重连计数白盒（core 7 条 + async 5 条），js 另加 2 条 browser 重连计数白盒，共 492/418/407/409（js 因 browser 专属白盒多 2 条）；0.7.23 四后端各加 11 条 AUTH 白盒（protocol 7 条 + session 4 条），共 503/429/418/420；0.7.24 四后端各加 9 条 M5.3 第十四段白盒（protocol 5 + session 4），共 512/438/427/429；0.7.25 四后端各加 10 条 M5.3 第十五段白盒（protocol 6 + session 4），共 522/448/437/439；0.7.26 四后端各加 7 条 M5.3 第十六段白盒（`protocol/disconnect_v5_test.mbt`），共 529/455/444/446；0.7.27 为 CI harness 兼容性修复版，不改 MoonBit 源文件/测试，四后端保持 529/455/444/446。CI 还会运行浏览器 E2E、本地 Mosquitto 互操作、本机 WebSocket 互操作、MQTT 5.0 互操作/降级/Session Expiry/订阅选项/Subscription Identifier/Will Delay/Message Expiry/请求响应/PUBLISH 属性/Topic Alias/流控与尺寸/Request Problem Information/QoS2/UNSUBSCRIBE/AUTH/CONNACK 参数/CONNACK 能力标志/DISCONNECT（ubuntu）、真实 broker QoS 吞吐冒烟（2000 条 QoS1）、TLS 握手验收（Ubuntu/Windows 双后端）、双向 TLS 验收（双后端）、真实 broker 的 mqtts 互操作（ubuntu）和发布元数据检查。TLS 真实握手另有 `python scripts/tls/run_tls_probe.py`，mTLS 另有 `python scripts/tls/run_mtls_probe.py`，本机实测 7/7 与 5/5。

首次在干净环境（或 CI）里构建前先跑 `moon update` 同步注册表索引：本仓自 `0.4.0` 起有注册表依赖（`moonbitstack/moontls` 等），索引是旧快照时 `moon check` / `moon run` 会在依赖解析阶段失败。

性能与稳定性另有三份可查文档：吞吐与峰值内存基线见 [`docs/PERFORMANCE_BASELINE.md`](./docs/PERFORMANCE_BASELINE.md)（`moon run examples/perf-baseline --target native` 可重跑），会话保存 / 恢复 / 重放的延迟与内存基线见 [`docs/SESSION_BASELINE.md`](./docs/SESSION_BASELINE.md)（`moon run examples/bench-session --target native` 可重跑），API 稳定性与版本兼容政策见 [`docs/API_STABILITY.md`](./docs/API_STABILITY.md)。

集成形状另有一个只使用公开 API 的示例：`examples/downstream-app` 用 `protocol/` 与 `core/` 的公开面跑完一条六步时序（`moon run examples/downstream-app --target native`）。它是本模块里的独立包、**不是外部采用案例**，也不证明注册表消费链路；外部采用证据与 mooncakes 下载数核实见 [`docs/ADOPTION.md`](./docs/ADOPTION.md)。

## 已知边界

- MQTT 5.0：核心实现为 3.1.1。M5.1 版本协商与 M5.2 Properties 框架已随 0.7.0 落地（只读长度、跳过、透传，不解释属性）；0.7.3 落地 M5.3 第一段 Session Expiry Interval（仅 0x11），0.7.4 落地第二段 SUBSCRIBE 订阅选项（No Local / RAP / Retain Handling；No Local 仅编码，语义由对端处理），0.7.5 落地第三段 Subscription Identifier（0x0B）与 14 条 reason code 增量白名单（未知码保留原值并分类 Unknown，不是全量表），0.7.6 落地第四段 Will Properties 六项白名单（0x18/0x01/0x03/0x08/0x09/0x26，白名单外原样不猜）与真实 Mosquitto 2.1.4 的 Will Delay 延迟投递/重连取消验证（整秒量化现象如实记录），0.7.7 落地第五段 Message Expiry Interval（0x02，PUBLISH 侧，0 表示不过期；真实 Mosquitto 2.1.4 只验证属性写入与回读，broker 端过期丢弃未构造；本地过期判定辅助与示例/白盒覆盖），0.7.8 落地第六段请求/响应属性（CONNECT 0x19 / CONNACK 0x1A / PUBLISH 0x08 Response Topic 与 0x09 Correlation Data；真实 Mosquitto 2.1.4 转发 0x08/0x09 原样到达，broker 不下发 0x1A 已如实记录），0.7.9 落地第七段 PUBLISH 侧 Payload Format Indicator（0x01）、Content Type（0x03）与 User Property（0x26，可重复保序；真实 Mosquitto 2.1.4 转发三项原样到达与 5 条 User Property 顺序保持，`props_bytes=137`），0.7.10 落地第八段 Topic Alias Maximum（CONNECT/CONNACK 0x22）与 Topic Alias（PUBLISH 0x23，映射表双向独立、零长度主题名必须带别名；真实 Mosquitto 2.1.4 双向都有别名收发，客户端→服务端 4 帧还原、服务端→客户端 `wire_alias=1/1/2/1`；非法别名与 max=0 的真实 broker 拒绝未构造，白盒覆盖），0.7.11 落地第九段 Receive Maximum（CONNECT/CONNACK 0x21，重复/0 Protocol Error，缺席默认 65535）与 Maximum Packet Size（CONNECT/CONNACK 0x27，重复/0 Protocol Error，缺席不限制），`FlowControlState` 按对端 Receive Maximum 限制在途 QoS 1/2（超限 FIFO 排队不丢弃、确认释放后继续），超对端 Maximum Packet Size 拒发；真实 Mosquitto 2.1.4 CONNACK 两项解析一致、本端 Receive Maximum=1 时 broker 只发 1 条等 PUBACK 再发、超尺寸 size=2000138 > 2000000 拒发且 broker 日志无该主题（0x93/0x95 真实断连未构造，白盒覆盖）；0.7.16 落地第十段 Request Problem Information（CONNECT 0x17，Byte 0/1，缺席默认 1；0 值抑制语义仅注释/文档口径，broker 行为不可观测）；0.7.17 落地第十一段 5.0 路径 QoS 2：`protocol/qos2_v5.mbt` 的 PUBREC/PUBREL/PUBCOMP 编解码（Reason Code、属性长度、0x1F Reason String、0x26 User Property、精确错误文本）与 `session/qos2_v5.mbt` 的 `Qos2V5Session` 出站/入站状态机（重复 PUBREC/PUBREL 幂等、0x87/0x91/0x92 处理、只交付一次、packet id 复用与 DUP 重发），真实 Mosquitto 2.1.4 两次 QoS 2 往返（含重复 PUBREL，`MQTT5_QOS2 executed=37 passed=37 failed=0`，证据 `docs/evidence/2026-12-31-mqtt5-qos2/`；broker 内部去重/状态不可观测，不宣称覆盖）；0.7.18 落地第十二段 MQTT 5.0 UNSUBSCRIBE / UNSUBACK：`protocol/unsubscribe_v5.mbt`（UNSUBSCRIBE 0xA2 只允许 0x26 User Property（§3.10.2.1/表 2-4；0x0B Subscription Identifier 不属于 UNSUBSCRIBE，解码遇到精确拒绝）+ 非空 Topic Filter 校验；UNSUBACK 0xB0 的 Reason Code 合法值表 0x00/0x11/0x80/0x83/0x87/0x8F/0x91、0x1F Reason String 最多一次 / 0x26 User Property 可重复保序、5.0 最小 RL=4 无省略规则），3.1.1 默认路径不变；真实 Mosquitto 2.1.4 上已订阅退订 0x00 且退订后不再收到、从未订阅过滤器退订实测 0x11（`MQTT5_UNSUBSCRIBE executed=27 passed=27 failed=0`，证据 `docs/evidence/2026-12-31-mqtt5-unsubscribe/`；broker 内部订阅状态不可观测）；**没做清单**：共享订阅、其余属性语义（Reason String、其余报文的 User Property、Server Reference 等），以及 0x11/订阅选项/0x0B/0x02/Will Properties/请求响应属性/PUBLISH 0x01/0x03/0x26/0x22/0x23/0x21/0x27/0x17/CONNACK 0x12/0x13/CONNACK 0x24/0x25/0x28/0x29/0x2A/DISCONNECT 0x11/0x1C/0x1F/0x26/5.0 QoS2（PUBREC/PUBREL/PUBCOMP）/5.0 UNSUBSCRIBE/UNSUBACK/AUTH（0xF0 与 CONNECT/CONNACK 0x15/0x16）之外的属性与原因码仍待补，默认入口与高层客户端仍只发级别 4；“5.0 全量 reason code 一次性铺开”与“5.0 全量属性一次性铺开”为永久不做。见上面「MQTT 5.0 的边界」；
- MQTT 5.0 AUTH 增强认证（0.7.23）：AUTH 报文只在显式 5.0 编解码与状态机入口（`protocol/auth_v5.mbt`、`session/auth_v5.mbt`），`decode_packet` 仍只做 3.1.1 入站分发，未接入 3.1.1/core/高层路径；真实 Mosquitto 2.1.4 默认配置对 CONNECT 0x15/0x16 返回 CONNACK 0x8C Bad authentication method 并断连（原始帧 `2003008c00`），完整 AUTH 0x18/0x19/0x00 往返仅由 `scripts/stub_broker_311.py --v5-auth` 测试夹具验证（桩不是可互操作对端）；没有真实增强认证插件对端，认证算法（SCRAM/Kerberos 等）与 broker 认证插件不在本仓范围。
- MQTT 5.0 Assigned Client Identifier / Server Keep Alive（M5.3 第十四段，0.7.24）：只在显式 5.0 路径（`protocol/connack_assignment_v5.mbt`、`session/connack_params_v5.mbt`）承载，空 ClientID 的分配值由 `ConnectParamsV5Session` 采纳并用于重连 CONNECT，Server Keep Alive 通过 `effective_keep_alive`/`ping_due_ms` 与重连包生效；未接入 3.1.1 `client/`/`core/`/`browser/`/`async/` 高层默认路径；broker 分配 ID 格式不假设；真实 Mosquitto 2.1.4 只验证接受路径，非法/重复/拒绝/阶段错误由白盒覆盖；未扩展其余 5.0 属性。
- MQTT 5.0 CONNACK 服务器能力/限制标志（M5.3 第十五段，0.7.25）：只在显式 5.0 层（`protocol/connack_capabilities_v5.mbt`、`session/connack_capabilities_v5.mbt`）承载，策略判定为纯函数、需调用方在发送 PUBLISH/SUBSCRIBE 前调用；未接入 3.1.1 `client/`/`core/`/`browser/`/`async/` 高层默认路径，不改 `decode_packet`；真实 Mosquitto 2.1.4 只能构造 0x24/0x25 的出现与 0/1 值及缺席默认语义，0x28/0x29/0x2A 的 0 值无配置项可构造（harness 记为 SKIP），重复/截断/越界/非 0-1/未知 id 与策略拒绝分支由白盒覆盖。
- MQTT 5.0 DISCONNECT 完整语义（M5.3 第十六段，0.7.26）：只在显式 5.0 层（`protocol/disconnect_v5.mbt`）承载，`encode_disconnect_at_level` / `decode_disconnect_at_level` 的 level 4 只接受 `E0 00` 并拒绝 5.0 属性/非默认原因码，默认 `encode_disconnect()` 与 3.1.1 既有字节/签名不变；未接入 3.1.1 `client/`/`core/`/`browser/`/`async/` 高层默认路径，不改 `decode_packet`；真实 Mosquitto 2.1.4 四个 profile 验证 `E0 00`、`E0 01 04`、`E0 07 00 05 11 0000001E`、`E0 1B 00 19 ...` 被接受并正常关闭连接（本地 TCP 抓包逐字节断言），broker 内部是否记录/执行原因码或属性不可观测（示例打印 BOUNDARY 行，未宣称覆盖）；Server Reference（0x1C）只由 Server 在 0x9C/0x9D 时发送，Client 探针不向真实 broker 发送该帧，方向/适用限制与 `E0 08 9C 06 1C 00 03 62 61 6B` 由白盒与本机编码断言覆盖。0.7.27 仅修复该 harness 对 Mosquitto 2.0.22 日志格式的兼容性（协议/API/白盒不变）。
- 命令行默认明文 TCP；需要加密时加 `--tls` / `--mtls`（M6 已支持，见上面「TLS 的三层说法」）。`--snapshot` 与 TLS 互斥（TLS 会话无快照接缝），OCSP、吊销检查、会话复用与带口令的加密私钥加载仍未做；
- 浏览器受安全模型限制，只能使用 WebSocket，不能直接建立 TCP；
- 库提供版本化 JSON 编解码和 Native 原子文件存储；SQLite、KV、浏览器存储及设备 NVRAM 仍由应用按部署环境适配；
- 本机独立 WebSocket broker harness 已进 CI（单列 `websocket-interop` job）；浏览器 E2E harness 默认走本地 Mosquitto WS 端点，公共 EMQX 仅保留为 `MOON_MQTT_E2E_BROKER=public` 兜底开关；人工打开的演示页面默认仍连公共 EMQX；
- Windows 真实控制台 Ctrl+C 属**已知限制（环境依赖）**：2026-12-13 复测（首次 2026-12-12）用 `CREATE_NEW_CONSOLE` + `FreeConsole`/`AttachConsole` + `GenerateConsoleCtrlEvent(CTRL_C_EVENT, 0)` 在真实控制台上投递成功，但最小探针 `examples/ctrlc-probe` 15 秒内没有观察到运行时取消标记，`cmd/moon-mqtt` 因此不会自己退出（判定脚本 `scripts/check_windows_console_ctrlc.py`，摘要行 `WINDOWS_CONSOLE_CTRLC probe=0 cli=skipped reason=runtime-no-cancellation-in-15s`）。触发条件：Windows + native + 真实控制台；POSIX 的 SIGTERM / SIGINT 双用例不受影响。运行时若把控制台事件接入取消掩码，该脚本会自动变成真断言；
- 重连与断线计数边界：自动重连配额由 `core.ReconnectPolicy` 统一管理——连续失败最多 3 次、连接成功归零、主动断开不扣配额、达到上限后不再自动重试、手动重新连接重置；真实无头浏览器 E2E 仍只覆盖一次重连（`#1` + 自动重订），多次失败 / 上限 / 手动断开由 `core/reconnect_policy_test.mbt`（四后端）与 `browser/reconnect_wbtest.mbt`（js）验证。`session_present=1` 重连只重放未完成握手的 PUBLISH / PUBREL（按原始发送序）且不重订；未收到 SUBACK 的挂起订阅不会在 `session_present=1` 时重放，也不进入本地订阅表；`session_present=0` 清空旧在途 / 入站 QoS2 去重 / 挂起订阅并按本地订阅表自动重订（同批入站帧的自动 PUBACK 排在其后）；Connecting 窗口（CONNACK 前）的 subscribe / publish / unsubscribe 被忽略且不产生字节。
- 性能基线主要用于回归检查；同机 Paho QoS1 对照只列同机同算例数字、不作优劣结论，尚未形成与 MQTT.js、Paho 的系统性能报告。

## 开源与来源

项目为 MoonBit 原生实现，不包含 MQTT.js、Paho 或 Mosquitto 的移植代码。Mosquitto 仅作为独立互操作测试端使用。来源和验证记录见仓库文档与提交历史。

## 许可证

MIT，见 [`LICENSE`](./LICENSE)。


