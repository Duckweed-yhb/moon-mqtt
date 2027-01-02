# MQTT 5.0 扩展边界（M5.1 / M5.2 已落地，M5.3 第一至第十六段已落地（第十四段为 0.7.24，第十五段随 0.7.25，第十六段为 0.7.26）、其余待补）

`moon-mqtt` 默认的协议版本仍是 MQTT 3.1.1（CONNECT 协议级别 4，`protocol/version.mbt`
的 `MQTT_311_LEVEL`），**对外报为受支持的协议版本也只有 3.1.1**。0.7.0 起按本文件的
顺序落地了前两段：**M5.1 版本协商**与**M5.2 Properties 框架**；0.7.3 起落地 **M5.3
第一段 Session Expiry Interval（0x11）**；0.7.4 起落地 **M5.3 第二段 SUBSCRIBE 订阅选项**
（No Local / Retain As Published / Retain Handling）；0.7.5 起落地 **M5.3 第三段
Subscription Identifier（0x0B）与 reason code 增量白名单（14 条）**；0.7.6 起落地 **M5.3
第四段 Will Properties 白名单（0x18 / 0x01 / 0x03 / 0x08 / 0x09 / 0x26）与 Will Delay
真实 Mosquitto 2.1.4 验证**；0.7.7 起落地 **M5.3 第五段 Message Expiry Interval
（0x02，PUBLISH 侧）与真实 Mosquitto 2.1.4 属性读写验证**；0.7.8 起落地 **M5.3 第六段
请求/响应属性（CONNECT 0x19 / CONNACK 0x1A / PUBLISH 0x08、0x09）与真实 Mosquitto 2.1.4
转发验证（broker 不下发 0x1A 已如实记录）**；0.7.9 起落地 **M5.3 第七段 PUBLISH 侧
Payload Format Indicator（0x01）/ Content Type（0x03）/ User Property（0x26）与真实
Mosquitto 2.1.4 转发与顺序保持验证**；0.7.10 起落地 **M5.3 第八段 Topic Alias Maximum
（0x22）与 Topic Alias（0x23）与真实 Mosquitto 2.1.4 双向别名与主题名还原验证**；
0.7.11 起落地 **M5.3 第九段 Receive Maximum（0x21）与 Maximum Packet Size（0x27）与
真实 Mosquitto 2.1.4 CONNACK 解析、小上限节流与超尺寸拒发验证**；
0.7.16 起落地 **M5.3 第十段 Request Problem Information（CONNECT 0x17）白盒与
真实 Mosquitto 2.1.4 CONNECT 0x17=0/1 接受与 QoS1 往返验证**（0 值抑制语义仅注释/文档口径，
broker 抑制行为不可观测如实记录）；0.7.17 起落地 **M5.3 第十一段 5.0 路径 QoS 2：PUBREC/PUBREL/PUBCOMP
编解码与 Qos2V5Session 出站/入站状态机**（白盒 9+8 条 + 真实 Mosquitto 2.1.4 两次 QoS 2 往返，含
重复 PUBREL 与 packet_id 复用，broker 内部去重/状态不可观测如实记录）；0.7.18 起落地 **M5.3 第十二段 MQTT 5.0 UNSUBSCRIBE / UNSUBACK**（UNSUBSCRIBE 属性只允许 0x26 User Property、0x0B 明确拒绝；UNSUBACK 原因码表 3-9、0x1F Reason String / 0x26 User Property；白盒 9 条 + 真实 Mosquitto 2.1.4 链路，未订阅主题 UNSUBACK 实测 0x11，broker 内部订阅状态不可观测如实记录）；
0.7.23 起落地 **M5.3 第十三段 MQTT 5.0 AUTH 与增强认证**（`protocol/auth_v5.mbt`、`session/auth_v5.mbt` 的 `AuthV5Session`、CONNECT/CONNACK 0x15/0x16 增量字段；白盒 11 条，真实 Mosquitto 2.1.4 默认拒绝 CONNACK 0x8C 已记录，完整 0x18/0x19/0x00 交换由 `--v5-auth` 测试夹具验证，桩不是可互操作对端）；0.7.24 起落地 **M5.3 第十四段 CONNACK 服务端分配/下发连接参数**（Assigned Client Identifier 0x12 / Server Keep Alive 0x13，`protocol/connack_assignment_v5.mbt` + `session/connack_params_v5.mbt` 的 `ConnectParamsV5Session`：空 ClientID 采纳分配值用于重连 CONNECT，Server Keep Alive 覆盖请求 Keep Alive 并进入 `effective_keep_alive`/`ping_due_ms` 与重连包；白盒 9 条，真实 Mosquitto 2.1.4 `max_keepalive 10` 链路 `MQTT5_CONNACK_PARAMS executed=23 passed=23 failed=0`，证据 `docs/evidence/2027-01-01-mqtt5-connack-params/`；只在显式 5.0 层，未接入高层）。0.7.25 起落地 **M5.3 第十五段 CONNACK 服务器能力/限制标志**（Maximum QoS 0x24 / Retain Available 0x25 / Wildcard Subscription Available 0x28 / Subscription Identifiers Available 0x29 / Shared Subscription Available 0x2A，`protocol/connack_capabilities_v5.mbt` + `session/connack_capabilities_v5.mbt` 的 `ConnackCapabilitiesV5` 出站策略判定；白盒 10 条，真实 Mosquitto 2.1.4 三个 profile `MQTT5_CONNACK_CAPABILITIES executed=60 passed=57 skipped=3 failed=0`，0x28/0x29/0x2A 零值无配置项记 SKIP，证据 `docs/evidence/2027-01-01-mqtt5-connack-capabilities/`；只在显式 5.0 层，未接入高层）。0.7.26 起落地 **M5.3 第十六段 MQTT 5.0 DISCONNECT 完整语义**（0xE0；表 3-10 全部 29 个 Reason Code、RL=0/1/≥2 形态与属性长度省略、0x11 Session Expiry Interval / 0x1C Server Reference / 0x1F Reason String / 0x26 User Property、发送方方向与原因码适用限制，`protocol/disconnect_v5.mbt`；白盒 7 条，真实 Mosquitto 2.1.4 四个 profile + 本地 TCP 抓包逐字节断言 `MQTT5_DISCONNECT executed=65 passed=65 skipped=0 failed=0`，证据 `docs/evidence/2027-01-02-mqtt5-disconnect/`；只在显式 5.0 层，未接入高层）。
**M5.3 其余未做**（白名单之外
的原因码/属性、其它报文的 Reason String 等属性、共享订阅路由语义等；CONNACK 0x2A Shared Subscription Available 能力标志已随 0.7.25 落地；DISCONNECT 5.0 完整语义已随 0.7.26 第十六段落地）。

对外状态只有三态（已支持 / 待补（带 M 号）/ 永久不做）：M5.1 与 M5.2 已落地并有真实
对端证据（Mosquitto 2.1.4，见 `docs/evidence/2026-12-15-mqtt5-properties/`），M5.3 的
Session Expiry Interval、SUBSCRIBE 订阅选项、Subscription Identifier 与 reason code
增量白名单已有白盒 + 桩真链路证据（桩是测试夹具，不是可互操作对端；订阅选项与
Subscription Identifier 另有 Mosquitto 2.1.4 最小往返），Will Properties 与 Will Delay
有白盒 + 真实 Mosquitto 2.1.4 两段实测（`docs/evidence/2026-12-16-mqtt5-will-delay/`），
Message Expiry Interval 有白盒 + 真实 Mosquitto 2.1.4 属性读写证据
（`docs/evidence/2026-12-17-message-expiry/`），请求/响应属性有白盒 + 真实 Mosquitto 2.1.4
转发与 CONNACK 回读证据（`docs/evidence/2026-12-17-request-response/`，broker 不下发 0x1A
如实记录），PUBLISH 侧 Payload Format Indicator / Content Type / User Property 有白盒 +
真实 Mosquitto 2.1.4 转发与顺序保持证据（`docs/evidence/2026-12-18-publish-properties/`），
Topic Alias Maximum / Topic Alias 有白盒 + 真实 Mosquitto 2.1.4 双向别名证据
（`docs/evidence/2026-12-18-topic-alias/`），Receive Maximum / Maximum Packet Size
有白盒 + 真实 Mosquitto 2.1.4 CONNACK 解析、小上限节流与超尺寸拒发证据
（`docs/evidence/2026-12-18-flow-control/`），Request Problem Information（0x17）有白盒 +
真实 Mosquitto 2.1.4 CONNECT 0x17=0/1 接受与 QoS1 往返证据
（`docs/evidence/2026-12-31-request-problem-information/`，抑制行为不可观测已如实记录），
5.0 路径 QoS 2 有白盒 + 真实 Mosquitto 2.1.4 证据（`docs/evidence/2026-12-31-mqtt5-qos2/`，
broker 内部去重/状态不可观测已如实记录），5.0 UNSUBSCRIBE / UNSUBACK 有白盒 + 真实 Mosquitto 2.1.4 证据（`docs/evidence/2026-12-31-mqtt5-unsubscribe/`，broker 内部订阅状态不可观测已如实记录），5.0 AUTH 增强认证有白盒 + 真实 Mosquitto 2.1.4 默认拒绝 CONNACK 0x8C 证据 + `--v5-auth` 测试夹具往返证据（`docs/evidence/2026-12-31-mqtt5-auth/`，桩不是可互操作对端），CONNACK 服务器能力/限制标志（0x24/0x25/0x28/0x29/0x2A）有白盒 + 真实 Mosquitto 2.1.4 证据（`docs/evidence/2027-01-01-mqtt5-connack-capabilities/`，0x28/0x29/0x2A 零值记为 SKIP 并由白盒覆盖），M5.3 其余项是**待补**；永久不做项是
「5.0 全量 reason code 一次性铺开」与「5.0 全量属性一次性铺开」。
M5.1 / M5.2 / M5.3 的编号定义在 [`ROADMAP.md`](../ROADMAP.md) 的「里程碑编号」节。

## 当前状态（2027-01-01，0.7.23 已发布快照 + 0.7.24；0.7.23 落地 M5.3 第十三段 MQTT 5.0 AUTH（0xF0）与增强认证（protocol/auth_v5.mbt、session/auth_v5.mbt、CONNECT/CONNACK 0x15/0x16，白盒 11 条；真实 Mosquitto 2.1.4 默认拒绝 CONNACK 0x8C，完整交换由 --v5-auth 测试夹具验证），四后端测试数 503/429/418/420；0.7.22 补齐重连 / 断线边界（core.ReconnectPolicy、14 条边界测试、async 重放顺序修复），四后端 492/418/407/409；0.7.21 新增 async 真实 QoS2 链路 examples/async-qos2 与 scripts/check_async_qos2.py（真实 Mosquitto 2.1.4 出站/入站 QoS2 与重连 DUP 重放，ASYNC_QOS2 executed=43 passed=43 failed=0，证据 docs/evidence/2026-12-31-async-qos2/）；0.7.20 补齐 async 最小示例 examples/async-pubsub 与 async QoS2 白盒 3 条；0.7.19 为纯文档版本；0.7.23 之后 0.7.24 补 M5.3 第十四段 Assigned Client Identifier 0x12 / Server Keep Alive 0x13：`protocol/connack_assignment_v5.mbt` 白盒 5 条 + `session/connack_params_v5.mbt` 白盒 4 条，四后端 512/438/427/429（已发布 0.7.23 仍 503/429/418/420），真实 Mosquitto 2.1.4 `max_keepalive 10` 链路 `MQTT5_CONNACK_PARAMS executed=23 passed=23 failed=0`，证据 `docs/evidence/2027-01-01-mqtt5-connack-params/`；只在显式 5.0 层承载，未接入 3.1.1/core/高层；0.7.25在其上补 M5.3 第十五段 CONNACK 服务器能力/限制标志（Maximum QoS 0x24 / Retain Available 0x25 / Wildcard Subscription Available 0x28 / Subscription Identifiers Available 0x29 / Shared Subscription Available 0x2A）：`protocol/connack_capabilities_v5.mbt` 白盒 6 条 + `session/connack_capabilities_v5.mbt` 白盒 4 条，四后端 522/448/437/439，真实 Mosquitto 2.1.4 三个 profile `MQTT5_CONNACK_CAPABILITIES executed=60 passed=57 skipped=3 failed=0`（0x28/0x29/0x2A 零值 SKIP），证据 `docs/evidence/2027-01-01-mqtt5-connack-capabilities/`；只在显式 5.0 层承载，未接入高层；0.7.26 在其上补 M5.3 第十六段 MQTT 5.0 DISCONNECT 完整语义：`protocol/disconnect_v5.mbt` 白盒 7 条，四后端 529/455/444/446，真实 Mosquitto 2.1.4 四个 profile + 本地 TCP 抓包逐字节断言 `MQTT5_DISCONNECT executed=65 passed=65 skipped=0 failed=0`，证据 `docs/evidence/2027-01-02-mqtt5-disconnect/`；只在显式 5.0 层承载，未接入高层）

- **协议级别可配（M5.1）**：`protocol/connect.mbt` 有 `encode_connect_at_level(pkt, level)`，
  level 取 4（3.1.1）或 5（5.0）；`encode_connect(pkt)` 仍是 level 4 的同义入口，字节不变。
  `decode_connack_at_level(data, level)` 返回 `(Connack, properties 原始字节)`；
  `negotiate_protocol_level(sent_level, connack)` 按 CONNACK 判版——发 5 被接受 → 5，
  收到 0x84（映射为 `UnacceptableProtocolVersion`）→ 退回 4。`protocol_level_name(5)`
  现在返回 `Some("MQTT 5.0")`；`is_mqtt_311_level` 仍只认 4。
- **Properties 框架（M5.2）**：`protocol/properties.mbt` 只做变长「属性长度」的读/写
  （`read_properties_length` / `encode_properties_length`）与整段跳过/透传
  （`skip_properties` / `encode_properties`）。**不解释任何属性标识符与值**，调用方拿到
  的是一段不透明字节。5.0 报文的按级别编解码（PUBLISH/SUBSCRIBE/SUBACK/PUBACK）只在这些
  位置插入长度为 0 的占位或跳过 broker 下发的属性段。
- **5.0 帧覆盖面**：CONNECT、CONNACK、SUBSCRIBE、SUBACK、PUBLISH（QoS1）、PUBACK 有按级别
  入口；DISCONNECT 仍有 3.1.1 的 `0xE0 0x00`（5.0 里合法的「正常断开、无原因码无属性」），
  0.7.3 另加带 Session Expiry Interval 的 5.0 DISCONNECT 入口；0.7.4 起 5.0 SUBSCRIBE
  载荷的选项字节支持 No Local / Retain As Published / Retain Handling；0.7.5 起 SUBSCRIBE
  可带 Subscription Identifier（0x0B）、PUBLISH 可解出回传的 0x0B，14 条 reason code 有
  按语境分类的白名单映射；0.7.6 起 5.0 CONNECT 的 Will Properties 可编解码白名单六项，
  `decode_connect_will_properties` 可从整帧取回，Will Delay 在真实 Mosquitto 2.1.4 上验证；
  0.7.7 起 5.0 PUBLISH 可写/读 Message Expiry Interval（0x02），提供本地过期判定辅助；
  0.7.8 起 CONNECT 可写/读 Request Response Information（0x19）、CONNACK 属性段可解码
  Response Information（0x1A）、PUBLISH 可写/读 Response Topic（0x08）与 Correlation Data（0x09）；
  0.7.9 起 PUBLISH 可写/读 Payload Format Indicator（0x01）、Content Type（0x03）与
  User Property（0x26，可重复且保序）；0.7.10 起 CONNECT/CONNACK 可写/读 Topic Alias
  Maximum（0x22），PUBLISH 可写/读 Topic Alias（0x23，配合映射表省略/还原主题名）；
  0.7.11 起 CONNECT/CONNACK 可写/读 Receive Maximum（0x21）与 Maximum Packet Size
  （0x27），并提供发送配额/排队与出站超尺寸拒发的状态；0.7.17 起新增 PUBREC/PUBREL/PUBCOMP 5.0 编解码（Reason Code、属性长度、0x1F Reason String / 0x26 User Property）与 `session/qos2_v5.mbt` 的 5.0 QoS 2 状态机；0.7.18 起新增 UNSUBSCRIBE（0xA2）与 UNSUBACK（0xB0）5.0 编解码：UNSUBSCRIBE 属性只允许 0x26 User Property（0x0B 明确拒绝）、载荷至少一个 Topic Filter；UNSUBACK 原因码按表 3-9 逐个校验且与过滤器一一对应、属性只允许 0x1F（最多一次）与 0x26、无 RL 省略规则（最小 RL=4）。
- **Session Expiry Interval（M5.3 第一段，0.7.3）**：`protocol/session_expiry.mbt` 只解释属性
  0x11（4 字节大端无符号秒数，0..4294967295）。`encode_session_expiry_interval` /
  `decode_session_expiry_interval` 拒绝截断、重复与其它属性 id，错误文本分别精确到
  `session expiry interval truncated: …` / `duplicate session expiry interval property` /
  `unsupported property id 0xNN in session expiry parser`。接入：CONNECT 5.0 可变头
  Properties（`encode_connect_v5_with_session_expiry`）、CONNACK 原始属性段（`decode_connack_at_level(…,5)`
  + `decode_session_expiry_interval`）、DISCONNECT（`encode_disconnect_v5_with_session_expiry`
  / `decode_disconnect_v5_session_expiry`，reason 0x00）。旧的 `encode_connect_at_level`、
  `encode_disconnect()` 与 3.1.1 帧布局不变。白盒 10 条（`protocol/session_expiry_test.mbt`），
  桩真链路 `MQTT5_SESSION_EXPIRY executed=17 passed=17 failed=0`，证据
  `docs/evidence/2026-12-16-mqtt5-session-expiry/`（桩不是可互操作对端）。
- **SUBSCRIBE 订阅选项（M5.3 第二段，0.7.4）**：按 MQTT 5.0 §3.8.3.1，No Local（位
  `0x04`）、Retain As Published（位 `0x08`）、Retain Handling（位 4-5，值 0/1/2）进入
  SUBSCRIBE 载荷的 1 字节 Subscription Options。`protocol/subscribe_options.mbt` 提供
  `subscription_options_byte` / `decode_subscription_options`（拒绝保留位、QoS=3、
  Retain Handling=3，精确错误文本 `subscribe options reserved bits must be zero` /
  `subscribe options bad qos` / `retain handling out of range: 3 (expected 0..2)`），
  以及属性式 id `0x04` / `0x08` / `0x09` 的
  `encode_subscribe_option_property` / `decode_subscribe_option_properties`（值长度不是 1、
  重复 id、未知 id、0..2 之外的值都有精确错误文本）。`Subscription` 增加三个选项字段与
  `new_with_options` / `with_*`；`encode_subscribe_at_level(…, 5)` 写选项字节，**默认选项
  与 0.7.3 逐字节相同**；3.1.1 帧布局与 `encode_subscribe` 不变。客户端侧行为辅助：
  `retain_handling_allows_retained`（0 总是收、1 仅新订阅收、2 不收）与
  `retain_flag_on_forward`（RAP=1 保留 RETAIN、0 清掉）。**No Local 仅编码/解码侧支持，
  语义由对端处理**。白盒 13 条（`protocol/subscribe_options_test.mbt`），桩真链路
  `MQTT5_SUBSCRIBE_OPTIONS executed=30 passed=30 failed=0`，证据
  `docs/evidence/2026-12-16-mqtt5-subscribe-options/`（含 Mosquitto 2.1.4 最小往返退出码 0；
  桩不是可互操作对端）。
- **Subscription Identifier（M5.3 第三段 A，0.7.5）**：`protocol/subscription_identifier.mbt`
  解释属性 0x0B（Variable Byte Integer，合法 1..268435455，最小 varint）。
  `encode_subscription_identifier` / `decode_subscription_identifier`（SUBSCRIBE 最多一次）/
  `decode_subscription_identifiers`（PUBLISH 可多条，按线上顺序保留）；拒绝 0、超界、
  非最小 varint、截断、超过 4 字节、重复 0x0B 与未知 id，错误文本精确到值/字节数。
  `SubscribePacket` 增加 `subscription_identifier : Int32?` 与
  `with_subscription_identifier`，`encode_subscribe_at_level(…, 5)` 写 `0x0B + varint`，
  不传时仍为 `0x00`（与 0.7.4 逐字节一致）；`PublishPacket` 增加
  `subscription_identifiers : Array[Int32]`，`decode_publish_at_level(…, 5)` 在属性段以
  0x0B 开头时严格解析，其它不透明属性段保持 M5.2 透传（ids 为空）。同 id 合并语义：
  一个 SUBSCRIBE 最多一个 0x0B、作用于本帧全部 filter；规范允许服务端对命中多个同 id
  订阅的发布合并为 1 份或按订阅各发 1 份且每份带该 id，本仓协议层只按线上顺序保留所有
  0x0B、不去重（支持到这一层）；桩选择合并（1 份）、Mosquitto 2.1.4 发 2 份各带 id=21，
  示例对两者都接受。白盒 12 条（`protocol/subscription_identifier_test.mbt`，含选项+0x0B
  同帧字节），桩真链路 `MQTT5_SUBSCRIPTION_IDENTIFIER executed=28 passed=28 failed=0`，
  证据 `docs/evidence/2026-12-16-mqtt5-subscription-identifier/`（含 Mosquitto 2.1.4
  最小往返退出码 0；桩不是可互操作对端）。
- **reason code 增量白名单（M5.3 第三段 B，0.7.5）**：`protocol/reason_codes.mbt` 按实际
  链路增长，共 14 条（SUBACK 0x00/0x01/0x02；PUBACK/PUBREC 0x10/0x80/0x83/0x87/0x97；
  DISCONNECT 0x00/0x8B/0x8D/0x93/0x9C/0x9D），按 `ReasonCodeContext` 分类；未知码保留
  `raw` 原始数值、`known() = None`、`is_unknown() = true`、`name() = None`，不猜名字。
  **这是按实际链路增长的白名单，不是 5.0 全量表**；全量铺开仍是永久不做项。
- **Will Properties 白名单（M5.3 第四段，0.7.6）**：`protocol/will_properties.mbt` 解释
  CONNECT 遗嘱属性的六项白名单：0x18 Will Delay Interval（4 字节大端秒数
  0..4294967295）、0x01 Payload Format Indicator（0/1）、0x03 Content Type（UTF-8
  string）、0x08 Response Topic（UTF-8 string，校验合法 topic name）、0x09 Correlation
  Data（binary）、0x26 User Property（UTF-8 string pair，可重复保序）。白名单外属性
  **原样不猜**：解码遇到未知 id 就停止解析，把从该 id 起的剩余字节收进 `unknown_raw`，
  重编码逐字节写回；截断/非法 UTF-8/非法值/重复单值属性给精确错误文本。`ConnectPacket`
  增加 `will_properties` 与 `with_will_properties`；`encode_connect_at_level(…, 5)` 在
  will topic 前写完整 Will Properties（默认空仍输出 0x00，与 0.7.5 逐字节一致）；
  `encode_connect_v5_with_session_expiry` 同时写 0x11 与 Will Properties；
  `decode_connect_will_properties(frame)` 从完整 5.0 CONNECT 取回；3.1.1（level 4）带
  非空 Will Properties 会 abort。白盒 16 条（`protocol/will_properties_test.mbt`）。
  真实 Mosquitto 2.1.4 两段实测（`examples/live_mqtt5_will_delay` +
  `scripts/check_mqtt5_will_delay.py`，**不使用桩 broker**）：Will Delay=3s、Session
  Expiry=60、非干净断开后收到遗嘱 `elapsed_ms=3025`（直接跑）/`3030`（harness）；
  断开后约 1s 同 clientId 以 Clean Start=0 重连，`session_present=true`，5000ms
  超时窗口内 `frames=0`（`waited_ms=5007/5002`）；证据
  `docs/evidence/2026-12-16-mqtt5-will-delay/`。Mosquitto 2.1.4 的 Will Delay 计时
  按整秒量化：不对齐秒边界时实测 2169/2615ms（提前 <1s），对齐后 3025/3030ms；
  harness 下界 2950ms（规范 3000ms 减 50ms 调度/测量容差，不是放宽到接受立即投递），
  精确 elapsed_ms 原样打印。
- **Message Expiry Interval（M5.3 第五段，0.7.7）**：`protocol/message_expiry.mbt` 解释
  PUBLISH 属性 0x02：`encode_message_expiry_interval(seconds : UInt32)` 写 0x02 + 4 字节
  大端；`decode_message_expiry_interval(props)` 返回 `UInt32?`，拒绝截断/重复/未知 id 并
  给精确错误文本。`PublishPacket` 增加 `message_expiry_interval : UInt32`（默认 0 表示
  不过期，0 不写属性）与 `with_message_expiry_interval(seconds)`；
  `encode_publish_at_level(…, 5)` 非零时写 0x02 属性（默认 0 仍写空属性 0x00，与 0.7.6
  逐字节相同），3.1.1 level 4 带非零值 abort；`decode_publish_at_level(…, 5)` 暴露属性值，
  支持 0x02 与 0x0B 同帧，首位未知属性保持 M5.2 原样透传。§3.3.2.4 无专用 reason code，
  提供 `message_expiry_expired(seconds, elapsed_seconds)`、`PublishPacket::is_expired`、
  `PublishPacket::message_expiry_drop_reason`（返回 `Some("message expiry interval elapsed")`）
  给调用方在本地持有消息达到剩余寿命时不投递并记日志；`client/` `core/` `browser/` `async/`
  仍只走 3.1.1，本仓无 5.0 本地缓存队列。白盒 11 条（`protocol/message_expiry_test.mbt`）。
  真实 Mosquitto 2.1.4（`examples/live_mqtt5_message_expiry` +
  `scripts/check_mqtt5_message_expiry.py`，**不使用桩 broker**）：订阅端回读 0x02=120
  与缺失时的 0，`MQTT5_MESSAGE_EXPIRY executed=15 passed=15 failed=0`，证据
  `docs/evidence/2026-12-17-message-expiry/`；只验证属性写入与回读链路，broker 端过期丢弃
  未构造，本地过期/未过期/缺失判定由白盒与示例覆盖。
- **请求/响应属性（M5.3 第六段，0.7.8）**：`protocol/request_response.mbt` 解释四个属性：
  CONNECT 0x19 Request Response Information（1 字节 0/1）、CONNACK 0x1A Response Information
  （UTF-8 string）、PUBLISH 0x08 Response Topic（UTF-8 string，必须是合法 topic name、拒绝
  通配符 `+`/`#`）与 0x09 Correlation Data（binary）；0x08/0x09 常量复用 Will Properties 侧
  已有定义。`encode_*` / `decode_*` 拒绝截断、重复、越界值、非法 UTF-8/NUL、通配符与未知 id
  并给精确错误文本；每个属性解析器只认自身 id、不猜未知属性长度（不是 5.0 全量属性表）。
  `ConnectPacket` 增加 `request_response_information : Int32?` 与
  `with_request_response_information(value)`，`encode_connect_at_level(…, 5)` 写 0x19，与
  `encode_connect_v5_with_session_expiry` 的 0x11 可同帧（0x11 在前、0x19 在后；默认 None
  仍 0x00 与 0.7.7 逐字节相同，level 4 带该属性 abort），`decode_connect_request_response_information(frame)`
  从整帧取回。`PublishPacket` 增加 `response_topic : String?`、`correlation_data : Array[Int32]?`
  与 `with_response_topic` / `with_correlation_data`（`with_packet_id` / `with_dup` 保留）；
  `encode_publish_at_level(…, 5)` 按 0x02→0x08→0x09 写属性（默认全空仍 0x00，level 4 带任一
  新属性 abort），`decode_publish_at_level(…, 5)` 的属性子集扩展为 0x02/0x0B/0x08/0x09
  （支持 0x02+0x08+0x09+0x0B 同帧，首位未知仍按 M5.2 原样透传）。白盒 18 条
  （`protocol/request_response_test.mbt`）。真实 Mosquitto 2.1.4
  （`examples/live_mqtt5_request_response` + `scripts/check_mqtt5_request_response.py`，
  **不使用桩 broker**）：订阅方 CONNECT 带 0x19=1 被接受（p5）；broker 的 CONNACK 属性段
  11 字节 `22000a27001e8480210014`（0x22/0x27/0x21）**不含 0x1A**，Mosquitto 2.1.4 不下发
  Response Information 已如实记录，单属性解析器按设计拒绝未知首 id 0x22 并报 `status=unparsed`
  与原始 `props_hex`（不伪造；0x1A 编解码由白盒覆盖）；带 0x08/0x09 的 PUBLISH 经 broker
  转发后订阅端原样读回（`props_bytes=36`），无属性消息两项缺失（`props_bytes=0`），
  `MQTT5_REQUEST_RESPONSE executed=17 passed=17 failed=0`，证据
  `docs/evidence/2026-12-17-request-response/`。未构造订阅端按 Response Topic 回发响应的完整
  应用层往返；高层 `client/` `core/` `browser/` `async/` 仍只走 3.1.1。
- **PUBLISH 属性 0x01 / 0x03 / 0x26（M5.3 第七段，0.7.9）**：`protocol/publish_properties.mbt`
  按 MQTT 5.0 §3.3.2.3.2 / §3.3.2.3.9 / §3.3.2.3.7 原文实现：
  * 0x01 Payload Format Indicator：1 字节 0/1，其它值按协议错误拒绝
    （`payload format indicator out of range: N (expected 0..1)`），截断/重复/未知 id 精确报错；
    §3.3.2.3.2 `[MQTT-3.3.2-4]` 服务端转发 MUST 原样带出；
  * 0x03 Content Type：UTF-8 Encoded String（§1.5.4 `[MQTT-3.3.2-19]`），截断/非法
    UTF-8/NUL/重复（`duplicate content type property`）/未知 id 精确报错，§3.3.2.3.9
    `[MQTT-3.3.2-20]` 服务端 MUST 原样转发；
  * 0x26 User Property：UTF-8 String Pair，可重复且同名可重复、按线上顺序保序，
    §3.3.2.3.7 `[MQTT-3.3.2-17]`/`[MQTT-3.3.2-18]` 服务端 MUST 原样转发且保持顺序，
    截断/非法 UTF-8/NUL/未知 id 精确报错。
  `PublishPacket` 增加 `payload_format_indicator : Int32?`、`content_type : String?`、
  `user_properties : Array[(String, String)]` 与 `with_payload_format_indicator` /
  `with_content_type` / `with_user_property`（追加保序），`with_packet_id`/`with_dup` 保留；
  `encode_publish_at_level(…, 5)` 按固定顺序写 0x01→0x02→0x03→0x08→0x09→0x26（默认
  None/None/[] 仍 0x00 与 0.7.8 逐字节相同，level 4 带任一新属性 abort）；
  `decode_publish_at_level(…, 5)` 属性子集扩展为 0x01/0x02/0x03/0x08/0x09/0x0B/0x26，任意
  同帧（重复 0x01/0x03 拒绝、0x26 允许重复且保序，首位未知仍按 M5.2 透传）。白盒 13 条
  （`protocol/publish_properties_test.mbt`，含 40 条 User Property 顺序保持与七项同帧）。
  真实 Mosquitto 2.1.4（`examples/live_mqtt5_publish_properties` +
  `scripts/check_mqtt5_publish_properties.py`，**不使用桩 broker**）：发布 0x01=1、
  0x03=`application/json;charset=utf-8`、5 条 0x26（含同名重复固定顺序）并与 0x08/0x09
  同帧，订阅端读回 `payload_format_indicator=1`、Content Type 原值、`user_properties=5`
  且顺序 `trace-id=abc-123|seq=1|color=red|seq=2|color=blue` 原样（`props_bytes=137`），
  无属性 PUBLISH `props_bytes=0`；mosquitto 2.1.4 对三项属性未丢弃/改写，
  `MQTT5_PUBLISH_PROPS executed=14 passed=14 failed=0`，证据
  `docs/evidence/2026-12-18-publish-properties/`。真实链路只验证转发原样到达与顺序；
  `0x01=1` 非法载荷的 broker 校验与向 broker 发非法属性观察断连未构造（白盒覆盖）；高层
  `client/` `core/` `browser/` `async/` 仍只走 3.1.1。
- **Topic Alias Maximum / Topic Alias（M5.3 第八段，0.7.10）**：`protocol/topic_alias.mbt`
  按 MQTT 5.0 §3.1.2.11.5 / §3.2.2.3.8 / §3.3.2.3.4 / §3.3.2.1 原文实现：
  * 0x22 Topic Alias Maximum（CONNECT/CONNACK）：Two Byte Integer 0..65535，重复是
    Protocol Error、缺席默认 0；`[MQTT-3.1.2-26]`/`[MQTT-3.1.2-27]`（Server 不得发送
    大于该值的别名，缺席或 0 不得发送任何别名）与 `[MQTT-3.2.2-17]`/`[MQTT-3.2.2-18]`
    （Client 侧对称）；`encode_topic_alias_maximum` / `decode_topic_alias_maximum`
    （重复/截断/未知 id 精确错误文本）、`decode_leading_topic_alias_maximum(props)`
    （只读混合属性段首位 0x22，不猜后续未知属性长度）、
    `decode_connect_topic_alias_maximum(frame)` / `decode_connack_topic_alias_maximum(frame)`
    （单属性帧整帧取回，3.1.1 报 `connect topic alias maximum requires MQTT 5.0 (level 5), got 4`）；
  * 0x23 Topic Alias（PUBLISH）：Two Byte Integer 1..65535，0 非法
    （`topic alias out of range: 0 (expected 1..65535)`），重复是 Protocol Error；非零主题名 +
    别名建立映射、零长度主题名 + 已建立别名复用、同一别名 + 不同非零主题名覆盖、仅连接内有效
    `[MQTT-3.3.2-7]`、别名 0 不允许 `[MQTT-3.3.2-8]`、双侧上限与接受规则
    `[MQTT-3.3.2-9]`..`[MQTT-3.3.2-12]`；零长度主题名且无 Topic Alias 是 Protocol Error
    （§3.3.2.1，`publish: empty topic`）；`encode_topic_alias` / `decode_topic_alias`；
  * `TopicAliasTable` 单方向映射表（`new(maximum)`、`plan_outgoing` 命中省略主题名 /
    未命中带全名建立 / 到上限循环覆盖、`apply_incoming` 校验上限/首帧带名建立/仅别名还原/
    新主题名覆盖/未映射与空主题无别名报错）与 `TopicAliasState`（`client_to_server` 与
    `server_to_client` 两张表独立）；
  `ConnectPacket` 增加 `topic_alias_maximum : Int32?` 与 `with_topic_alias_maximum(value)`，
  `encode_connect_at_level(…, 5)` 写 0x22（与 0x11/0x19 同帧时顺序 0x11→0x19→0x22；默认
  None 仍 0x00 与 0.7.9 逐字节相同，level 4 带该属性 abort）；`PublishPacket` 增加
  `topic_alias : Int32?` 与 `with_topic_alias(alias_id)`，`encode_publish_at_level(…, 5)`
  按 0x01→0x02→0x03→0x08→0x09→0x23→0x26 写属性，5.0 带别名时允许零长度主题名（否则
  `publish: empty topic`；level 4 带别名 abort），`decode_publish_at_level(…, 5)` 属性子集
  扩展为 0x01/0x02/0x03/0x08/0x09/0x0B/0x23/0x26；`encode_publish_with_topic_alias` /
  `decode_publish_with_topic_alias` 提供 5.0 状态化发送/接收入口。白盒 13 条
  （`protocol/topic_alias_test.mbt`）。真实 Mosquitto 2.1.4（`examples/live_mqtt5_topic_alias` +
  `scripts/check_mqtt5_topic_alias.py`，**不使用桩 broker**）：双方 5.0 CONNECT 带 0x22
  （订阅方 5、发布方 3），CONNACK 首位 0x22=10；客户端→服务端按映射表发送 4 帧
  （建立 alias 1 → 仅别名 → 建立 alias 2 → 复用 alias 1）并还原主题
  `restored_topics_exact=true`；**服务端→客户端 Mosquitto 2.1.4 实际下发别名**
  （`wire_alias=1/1/2/1`、`wire_topic_omitted=false/true/false/true`、`props_bytes=3`，
  `SERVER_TO_CLIENT_ALIAS observed=true`），即本机双向都有真实别名收发；
  `MQTT5_TOPIC_ALIAS executed=20 passed=20 failed=0`，证据
  `docs/evidence/2026-12-18-topic-alias/`。非法别名/超上限/重复属性/max=0 与向真实 broker
  构造非法帧观察断连未做（白盒覆盖）；高层 `client/` `core/` `browser/` `async/` 仍只走 3.1.1。
- **Receive Maximum / Maximum Packet Size（M5.3 第九段，0.7.11）**：`protocol/flow_control.mbt`
  按 MQTT 5.0 §3.1.2.11.3 / §3.1.2.11.4 / §3.2.2.3.3 / §3.2.2.3.6 / §3.3.4 / §4.9 原文实现：
  * 0x21 Receive Maximum（CONNECT/CONNACK）：Two Byte Integer 1..65535，重复或 0 是
    Protocol Error，缺席默认 65,535，仅当前连接有效，不限制 QoS 0；`encode_receive_maximum` /
    `decode_receive_maximum` 精确错误文本；对端上限限制在途 QoS 1/2 PUBLISH；
  * 0x27 Maximum Packet Size（CONNECT/CONNACK）：Four Byte Integer 1..4294967295，重复
    或 0 是 Protocol Error，缺席不限制，报文大小是整个控制报文字节数（§2.1.4）；
    `[MQTT-3.1.2-24]`/`[MQTT-3.1.2-25]`（0x95 Packet too large）、`[MQTT-3.2.2-15]`；
    `encode_maximum_packet_size` / `decode_maximum_packet_size`；
  * `decode_flow_control_properties` / `decode_connect_flow_control` /
    `decode_connack_flow_control`（混合属性段只跳过已实现固定长度 0x11/0x19/0x22/0x27，
    不猜其它 id）与四个单属性取回函数；
  * `FlowControlState`（本端/对端两个值分开）：`plan_outgoing_publish` 按对端 Receive
    Maximum 限制在途 QoS 1/2（超限进入 FIFO 队列 `Queued` 不静默丢弃，QoS 0 不占配额，
    重复 packet id 拒绝）、`on_puback` / `on_pubcomp` / `on_pubrec_error` 释放、
    `drain_ready` 按原顺序继续发送、`set_peer_limits` 更新后重新计算；出站超尺寸
    `check_outgoing_packet_size` 拒绝且不发送；入站 `note_incoming_publish` 超 Receive
    Maximum 返回含 0x93 的错误，`check_incoming_packet_size` 超本端 Maximum Packet Size
    返回含 0x95 的错误；
  `ConnectPacket` 增加 `receive_maximum : Int32?` / `maximum_packet_size : UInt32?` 与
  `with_receive_maximum(value)` / `with_maximum_packet_size(value)`，`encode_connect_at_level(…, 5)`
  在 0x22 之后依次写 0x21、0x27（与 0x11/0x19/0x22 同帧顺序 0x11→0x19→0x22→0x21→0x27；
  默认 None 仍 0x00 与 0.7.10 逐字节相同，level 4 带该属性 abort）。白盒 9 条
  （`protocol/flow_control_test.mbt`）。真实 Mosquitto 2.1.4（`examples/live_mqtt5_flow_control` +
  `scripts/check_mqtt5_flow_control.py`，**不使用桩 broker**）：双方 5.0 CONNECT 带
  0x21/0x27，CONNACK 11 字节 `22000a27001e8480210014` 解析出 0x21=20、0x27=2000000，
  harness 独立解析 `props_hex` 与客户端打印一致；订阅方本端 Receive Maximum=1 时
  broker 只发第 1 条 QoS1，第 2/3 条等 PUBACK 才发（`INFLIGHT_WINDOW timeout_ms=500
  frames_before_ack=1 server_exceeded=false`、`SERVER_INFLIGHT observed_max_unacked=1
  limit=1`）；超尺寸 PUBLISH（`size=2000138` > `limit=2000000`）被
  `plan_outgoing_publish` 拒发且 broker 日志无该主题，随后小 QoS0 仍可发；
  `MQTT5_FLOW_CONTROL executed=28 passed=28 failed=0`，证据
  `docs/evidence/2026-12-18-flow-control/`。向真实 broker 构造超发 0x93 或超限 0x95 断连
  未做（合规 broker 未超发、客户端侧已拒发），由白盒与示例覆盖；高层 `client/` `core/`
  `browser/` `async/` 仍只走 3.1.1。
- **Request Problem Information（M5.3 第十段，0.7.16）**：`protocol/request_problem_information.mbt`
  按 MQTT 5.0 §3.1.2.11.7 原文实现 CONNECT 属性 0x17（Byte 0/1；重复或非 0/1 是
  Protocol Error；缺席默认 1）：`encode_request_problem_information` /
  `decode_request_problem_information` / `decode_connect_request_problem_information` /
  `request_problem_information_default` / `request_problem_information_effective`，错误文本
  精确到值/字节数/未知 id；`ConnectPacket` 增加 `request_problem_information : Int32?` 与
  `with_request_problem_information(value)`，`encode_connect_at_level(…, 5)` 在既有属性之后
  可选写 `0x17 0x00/0x01`（默认 None 与 0.7.15 逐字节相同，level 4 带该属性 abort）。
  0 值语义（Server MAY 在 CONNACK/DISCONNECT 返回 Reason String/User Property，但对
  PUBLISH/CONNACK/DISCONNECT 之外的报文 MUST NOT 发送 [MQTT-3.1.2-29]，客户端收到按
  §4.13 以 0x82 Protocol Error 断连）只写注释与文档口径，不改 3.1.1 路径。白盒 6 条
  （`protocol/request_problem_information_test.mbt`）。真实 Mosquitto 2.1.4
  （`examples/live_mqtt5_request_problem_information` + `scripts/check_mqtt5_request_problem_information.py`，
  **不使用桩 broker**）：订阅方 CONNECT 带 0x17=0、发布方带 0x17=1，双方 CONNACK 被接受
  并协商 level 5，完成一次 QoS1 PUBLISH/PUBACK 往返，`MQTT5_REQUEST_PROBLEM_INFO executed=18
  passed=18 failed=0`，证据 `docs/evidence/2026-12-31-request-problem-information/`；边界：
  只证明 broker 接受 0x17=0/1 的 CONNECT 与 QoS1 往返，broker 是否按 0 值抑制 Reason
  String/User Property 不可观测，未宣称已覆盖（示例打印 `BOUNDARY broker_problem_info_suppression=not-observable`）。
- **QoS 2 端到端（M5.3 第十一段，0.7.17）**：`protocol/qos2_v5.mbt` 按 §3.5/§3.6/§3.7 与 §4.3.3
  实现 PUBREC（0x50）/PUBREL（0x62）/PUBCOMP（0x70）编解码（Packet Identifier、可选 Reason Code、
  属性长度走 `skip_properties`/`encode_properties` 并解释 0x1F Reason String 最多一次与 0x26
  User Property 可重复保序；RL=2 省略 reason 与属性、RL=3 按空属性；Reason Code 合法值表 PUBREC
  0x00/0x10/0x80/0x83/0x87/0x90/0x91/0x97/0x99、PUBREL/PUBCOMP 0x00/0x92，越界/非法/截断/重复/未知
  id 精确错误文本；`encode_pubrec_at_level` 等 level 4 只接受默认值且与旧 3.1.1 编码逐字节相同，
  既有公开签名不变）。`session/qos2_v5.mbt` 的 `Qos2V5Session` 实现 5.0 出站/入站状态机：
  出站 PUBLISH→PUBREC→PUBREL→PUBCOMP（重复 PUBREC 重发 PUBREL、重复 PUBCOMP 幂等 Ignored、
  PUBREC 0x87/0x91 不发 PUBREL 并释放 packet id、PUBCOMP 0x92 终结并释放、已发 PUBREL 后拒绝
  重发 PUBLISH、DUP=1 重发）；入站首次交付一次并回 PUBREC、重复 PUBLISH 只重发 PUBREC、
  重复/未知 PUBREL 回 PUBCOMP 0x92、非成功 PUBREC 拒绝后按新消息处理；packet id 分配/在途冲突
  拒绝/完成或拒绝后复用。白盒 `protocol/qos2_v5_test.mbt` 9 条 + `session/qos2_v5_test.mbt`
  8 条（四后端各 +17：native 468 / wasm 394 / wasm-gc 383 / js 383）。真实 Mosquitto 2.1.4
  （`examples/live_mqtt5_qos2` + `scripts/check_mqtt5_qos2.py`，**不使用桩 broker**）：订阅方以
  QoS 2 订阅，发布方第 1 次往返后线上重发一帧 PUBREL（broker 回两帧 PUBCOMP，第二帧状态机
  幂等 Ignored），第 2 次复用 packet_id=1 再走四步握手，`MQTT5_QOS2 executed=37 passed=37 failed=0`，
  证据 `docs/evidence/2026-12-31-mqtt5-qos2/`；边界：broker 内部去重表/packet id 生命周期/
  重传策略不可观测（示例打印 `BOUNDARY broker_internal_qos2_dedup_and_packet_id_state=not-observable`），
  未宣称覆盖。
- **UNSUBSCRIBE / UNSUBACK（M5.3 第十二段，0.7.18）**：`protocol/unsubscribe_v5.mbt` 按 MQTT 5.0 §3.10 / §3.11 原文实现 UNSUBSCRIBE（0xA2）与 UNSUBACK（0xB0）5.0 编解码：
  * UNSUBSCRIBE：固定头 flags 必须 0xA2（[MQTT-3.10.1-1]），Packet Identifier 1..65535，Properties 按 §3.10.2.1 **只允许 0x26 User Property**（UTF-8 string pair，可重复保序；表 2-4 中 0x0B Subscription Identifier 只属于 PUBLISH/SUBSCRIBE，不在 UNSUBSCRIBE 属性表内，无论值合法、非法或重复都按精确错误 `property 0x0b subscription identifier is not allowed in unsubscribe (only PUBLISH and SUBSCRIBE)` 拒绝），载荷按 §3.10.3 至少一个 Topic Filter（[MQTT-3.10.3-2]，`unsubscribe must contain at least one topic filter`）且每个按 §4.7.1.2 `validate_topic_filter` 校验；`encode_unsubscribe_properties` / `decode_unsubscribe_properties`、`encode_unsubscribe_v5` / `encode_unsubscribe_at_level`、`decode_unsubscribe_v5` / `decode_unsubscribe_at_level`；`UnsubscribePacket` 增加增量字段 `user_properties : Array[(String, String)]` 与 `with_user_property(name, value)`（默认空，3.1.1 `encode_unsubscribe` 字节不变，非空时 abort `mqtt: unsubscribe user property requires MQTT 5.0 (level 5)`）。
  * UNSUBACK：原因码按 §3.11.3 表 3-9 逐个校验（`0x00` Success / `0x11` No subscription existed / `0x80` Unspecified error / `0x83` Implementation specific error / `0x87` Not authorized / `0x8F` Topic Filter invalid / `0x91` Packet Identifier in use），每个 Topic Filter 一个且顺序相同、至少一个（`unsuback reason code invalid: 0xNN (expected 0x00, 0x11, 0x80, 0x83, 0x87, 0x8F or 0x91)` / `unsuback has no reason codes`）；Properties 按 §3.11.2.2 只允许 0x1F Reason String（UTF-8 string，最多一次，重复是 Protocol Error）与 0x26 User Property（可重复保序），`encode_unsuback_properties` / `decode_unsuback_properties`、`UnsubackProperties`（`new` / `with_reason_string` / `with_user_property`）、`UnsubackPacket`（`packet_id` / `reason_codes` / `properties`）、`encode_unsuback_v5` / `encode_unsuback_at_level`、`decode_unsuback_v5` / `decode_unsuback_at_level`；5.0 UNSUBACK 没有 RL 省略规则，最小 RL=4（pid 2 + Property Length 0 + 1 个 reason code，`unsuback remaining length too small`），3.1.1 的 RL=2 只在 level 4 接受；`*_at_level(…,4)` 走旧布局且与 0.7.17 逐字节相同，level 4 带 0x26 或 5.0 UNSUBACK 原因码/属性拒绝（`unsubscribe user property requires MQTT 5.0 level 5` / `unsuback reason code or properties require MQTT 5.0 level 5`）。
  * 白盒 `protocol/unsubscribe_v5_test.mbt` 9 条（level 5 字节与 0x26 往返、level 4 identity、多过滤器与重复属性、空列表/非法过滤器/bad id、decode 畸形精确文本、0x0B 拒绝含帧内、UNSUBACK reason 表与编码、UNSUBACK 属性往返与解析错误、level 4 不变且 level 5 拒绝 RL=2/RL=3 与截断属性），四后端各 +9（native 477 / wasm 403 / wasm-gc 392 / js 392）。
  * 真实 Mosquitto 2.1.4（`examples/live_mqtt5_unsubscribe` + `scripts/check_mqtt5_unsubscribe.py`，**不使用桩 broker**）：订阅方 5.0 CONNECT → 订阅 `moon/mqtt5/unsubscribe/#` → 收一次 QoS1 PUBLISH → 带 0x26 User Property `trace=unsub-2` 的 UNSUBSCRIBE（packet_id=2）→ UNSUBACK `0x00` → 发布方再发一帧后订阅方 500ms 内未收到（`NO_DELIVERY_AFTER_UNSUBSCRIBE timeout_ms=500 received=false`，发布方 PUBACK reason `0x10`）→ 对从未订阅的 `moon/mqtt5/unsubscribe/never-subscribed` 发 UNSUBSCRIBE（packet_id=3）→ UNSUBACK 实测 `0x11`（示例与 harness 均不预设该值，只校验属于表 3-9 并把实测值写入 detail）→ DISCONNECT，`MQTT5_UNSUBSCRIBE executed=27 passed=27 failed=0`，证据 `docs/evidence/2026-12-31-mqtt5-unsubscribe/`。**边界**：只验证线上 UNSUBSCRIBE/UNSUBACK 帧、退订后不再投递与未订阅主题原因码；broker 内部订阅状态表不可观测（示例打印 `BOUNDARY broker_internal_subscription_state=not-observable`），未宣称覆盖。
- **AUTH / 增强认证（M5.3 第十三段，0.7.23）**：`protocol/auth_v5.mbt` 按 MQTT 5.0 §3.15 与 §4.12 原文实现 AUTH（0xF0）编解码与按级别入口：固定头 flags 必须 0；§3.15.2.1 表 3-11 Reason Code 只允许 0x00 Success / 0x18 Continue authentication / 0x19 Re-authenticate（越界与非法值精确错误文本）；RL=0 的最小 Success `F0 00` 接受（规范允许省略 reason 与 property length），RL=1 精确拒绝，截断/尾随字节/长度不匹配/未知属性 id 报精确错误；Properties 只解释 0x15 Authentication Method（UTF-8 string；AUTH 报文必须出现且最多一次，omit/重复按 §3.15.2.2.2 拒绝）、0x16 Authentication Data（binary data，最多一次）、0x1F Reason String（最多一次）、0x26 User Property（可重复保序）；`encode_auth_v5` / `decode_auth_v5` / `encode_auth_at_level` / `decode_auth_at_level`，level 4 直接拒绝 AUTH。`protocol/connect.mbt` 的 `ConnectPacket` 增加增量字段 `authentication_method : String?` / `authentication_data : Array[Int32]?` 与 `with_authentication_method` / `with_authentication_data`（默认 None，既有 3.1.1/5.0 字节不变；level 5 CONNECT 按既有属性之后 0x15 → 0x16 写入，level 4 带任一属性 abort，data 缺 method abort；`decode_connack_at_level` 属性段配合 `decode_connack_authentication_properties` / `decode_connect_authentication_properties` 解码）。`session/auth_v5.mbt` 的 `AuthV5Session` 是增强认证纯计算状态机（`AwaitingConnack` / `ContinueRequired` / `AwaitingServer` / `Authenticated` / `Rejected`；`on_auth` / `on_auth_frame` 识别 0x18 Continue / 0x19 Re-authenticate / 0x00 Success，`respond_continue` 发客户端 AUTH 0x18，`start_reauthentication` 发 AUTH 0x19，`on_connack` 处理成功/拒绝；方法名不匹配、阶段错误、拒绝后冻结、畸形帧均精确拒绝；按 §4.12.0-5 要求每个 AUTH 与成功 CONNACK 带同一 Authentication Method）。白盒 `protocol/auth_v5_test.mbt` 7 条 + `session/auth_v5_test.mbt` 4 条（四后端各 +11）；真实 **Mosquitto 2.1.4** 默认配置对 CONNECT 0x15/0x16 返回 CONNACK 0x8C Bad authentication method 并断连（原始帧 `2003008c00`，broker 日志 `(0, 140)` / `bad AUTH method`），不伪造成功；完整 AUTH 0x18/0x19/0x00 往返由 `examples/live_mqtt5_auth` + `scripts/check_mqtt5_auth.py` + `scripts/stub_broker_311.py --v5-auth` 测试夹具验证（**桩不是可互操作对端**），`MQTT5_AUTH executed=38 passed=38 failed=0`，证据 `docs/evidence/2026-12-31-mqtt5-auth/`。边界：`decode_packet` 仍只做 3.1.1 入站分发，AUTH 只走显式 5.0 入口；没有真实增强认证插件对端，认证算法（SCRAM/Kerberos 等）与 broker 认证插件不在本仓范围。
- **CONNACK 服务器能力/限制标志（M5.3 第十五段，0.7.25）**：`protocol/connack_capabilities_v5.mbt` 按 §3.2.2.3.4 / §3.2.2.3.5 / §3.2.2.3.11 / §3.2.2.3.12 / §3.2.2.3.13 实现五个 Byte 属性：Maximum QoS（0x24，只允许 0/1，缺席默认 2，[MQTT-3.2.2-9]/[MQTT-3.2.2-11]）、Retain Available（0x25，[MQTT-3.2.2-14]）、Wildcard Subscription Available（0x28）、Subscription Identifiers Available（0x29）、Shared Subscription Available（0x2A，重复或非 0/1 为 Protocol Error，缺席默认支持）；`ConnackCapabilitiesV5Properties`、`encode_connack_capabilities_properties`（固定顺序 0x24→0x25→0x28→0x29→0x2A）、严格解析 `decode_connack_capabilities_properties`、混合段 `decode_connack_capabilities_mixed`（额外跳过既有 0x11/0x19/0x21/0x22/0x27 与 0x12/0x13，不猜其它 id）与整帧 `decode_connack_capabilities_frame`；`protocol/connack_assignment_v5.mbt` 与 `protocol/flow_control.mbt` 的混合跳过表同步加入五项。`session/connack_capabilities_v5.mbt` 的 `ConnackCapabilitiesV5` 把属性落成出站策略（默认 Maximum QoS 2、四个 Available=true；`from_properties` 拒绝非法值；`check_publish_qos` / `check_publish_retain` / `check_publish`、`check_wildcard_subscription`、`check_shared_subscription`、`check_subscription_identifier`、`check_subscribe` 返回精确拒绝原因），是纯策略判定，需调用方在发送前调用。白盒 `protocol/connack_capabilities_v5_test.mbt` 6 条 + `session/connack_capabilities_v5_test.mbt` 4 条（四后端 522/448/437/439）；真实 **Mosquitto 2.1.4**（`examples/live_mqtt5_connack_capabilities` + `scripts/check_mqtt5_connack_capabilities.py`，不使用桩）三个 profile：默认 CONNACK `22000a27001e8480210014`（能力属性缺席）、`max_qos 1 + retain_available false` 得 `22000a250027001e84802100142401`、`max_qos 0 + retain_available false` 得 `22000a250027001e84802100142400`，`MQTT5_CONNACK_CAPABILITIES executed=60 passed=57 skipped=3 failed=0`，证据 `docs/evidence/2027-01-01-mqtt5-connack-capabilities/`；0x28/0x29/0x2A 零值在 Mosquitto 2.1.4 无配置项（候选键均报 `Unknown configuration variable`），如实记 SKIP 并由白盒覆盖。边界：只在显式 5.0 层，未接入 3.1.1/core/高层，不改 `decode_packet` 与既有编码器。
- **DISCONNECT 完整语义（M5.3 第十六段，0.7.26）**：`protocol/disconnect_v5.mbt` 按 §3.14 / §3.14.2.1 表 3-10 / §3.14.2.2 / §4.11 实现 0xE0 5.0 编解码：RL=0 最小形态 `E0 00`、RL=1 仅原因码（无属性长度）、RL≥2 带 Property Length + Properties；全部 29 个合法 Reason Code 的名字与发送方分类（Client only 0x04；Server only 0x87/0x89/0x8B/0x8D/0x8E/0x8F/0x9A/0x9B/0x9C/0x9D/0x9E/0x9F/0xA0/0xA1/0xA2），越界/非法值、截断、长度不匹配、重复属性、未知属性、非法 UTF-8/NUL 均给精确错误文本；属性只允许 0x11 Session Expiry Interval（最多一次）、0x1C Server Reference（最多一次）、0x1F Reason String（最多一次）、0x26 User Property（可重复保序）；`encode_disconnect_at_level` / `decode_disconnect_at_level` 的 level 4 只接受 `E0 00` 并拒绝 5.0 属性/非默认原因码，默认 `encode_disconnect()` 仍 `E0 00`；`validate_disconnect_reason_for_sender` / `validate_disconnect_properties_for_sender` / `encode_disconnect_v5_for` / `decode_disconnect_v5_for` 校验表 3-10 发送方方向、Server MUST NOT 发 0x11 [MQTT-3.14.2-2]、0x1C 仅 Server 在 0x9C/0x9D 时携带 [§4.11]、CONNECT SEI=0 时 Client 不得设非零 [§3.14.2.2.2]。白盒 7 条（`protocol/disconnect_v5_test.mbt`，四后端 529/455/444/446）；真实 **Mosquitto 2.1.4**（`examples/live_mqtt5_disconnect` + `scripts/check_mqtt5_disconnect.py`，不使用桩）四个 profile：`E0 00`、`E0 01 04`、`E0 07 00 05 11 0000001E`、`E0 1B 00 19 ...`（0x11=30 + 0x1F="bye" + 两条 0x26），并在客户端与 broker 间插入本地 TCP 透明抓包转发器逐帧逐字节断言，`MQTT5_DISCONNECT executed=65 passed=65 skipped=0 failed=0`，证据 `docs/evidence/2027-01-02-mqtt5-disconnect/`；broker 内部是否记录/执行原因码或属性不可观测（示例打印 BOUNDARY），0x1C 帧 `E0 08 9C 06 1C 00 03 62 61 6B` 不向真实 broker 发送，由白盒与本机编码断言覆盖。边界：只在显式 5.0 层，未接入 3.1.1/core/高层，不改 `decode_packet` 与既有编码器。
- **其余尚未做（M5.3）**：5.0 原因码在 CONNACK 0/132 判版之外只有上面 14 条白名单，其余码
  未知即 Unknown；SUBACK 里 ≥0x80 的原因仍只统一当作「被拒」；PUBACK 的 reason 未命中
  白名单时原样返回不猜名字；0x11 / 0x0B / 订阅选项 / Will Properties /
  Message Expiry / 请求响应属性 / PUBLISH 0x01/0x03/0x26 / 0x22 / 0x23 / 0x21 / 0x27 / 0x17 /
  UNSUBSCRIBE 0x26 / UNSUBACK 0x1F 与 0x26 / AUTH 与 CONNECT-CONNACK 0x15/0x16 /
  CONNACK 0x12 与 0x13（0.7.24）/ CONNACK 0x24/0x25/0x28/0x29/0x2A（M5.3 第十五段，0.7.25）/ DISCONNECT 的 0x11/0x1C/0x1F/0x26（M5.3 第十六段，0.7.26）
  之外的属性语义（其它报文的 Reason String、其它报文的 User Property、CONNACK Server Reference 等）与共享订阅路由语义等全部未做（CONNACK 0x2A 只提供能力标志，不实现共享订阅）。
- **高层路径未切换**：`client/`、`core/`、`browser/`、`async/` 仍只按 3.1.1（级别 4）发
  CONNECT，也不会自动探测 5.0。5.0 目前可从按级别编解码入口与 `examples/live_mqtt5` 使用。
- **真链路证据**：Mosquitto 2.1.4 上 3.1.1 与 5.0 各一次
  CONNECT→CONNACK→SUBSCRIBE/SUBACK→PUBLISH(QoS1)/PUBACK→收回声→DISCONNECT，两级别退出码 0；
  5.0 的 CONNACK 实发 11 字节属性被跳过并逐字节核对，broker 日志认到 `p4`/`p5` 两种客户端。
  日志 `docs/evidence/2026-12-15-mqtt5-properties/01-mqtt5-interop.log`。
- **降级是「真链路（桩 broker）+ 白盒」**（0.7.2）：白盒在 `protocol/mqtt5_test.mbt`——0x84 的
  CONNACK 经 `decode_connack_at_level(…, 5)` 落到被拒分支后 `negotiate_protocol_level(5, …)`
  返回 4，而发 4 却收到 0x84 是 Err；真链路在 `examples/live_mqtt5_fallback` 对
  `scripts/stub_broker_311.py`——先以级别 5 发 CONNECT 收到 5.0 布局的 `0x84`，再以级别 4
  重连走完一次 QoS1 往返，进程退出码 0，桩日志逐帧记下两段连接的协议级别，证据
  `docs/evidence/2026-12-16-mqtt5-fallback/`。**这个桩只认级别 4，是测试夹具不是可互操作
  对端**：不实现 QoS2 / 遗嘱 / 保留消息 / 持久会话 / 认证，也不被任何互操作结论引用；
  真实 broker 的两级别往返仍由 `scripts/check_mqtt5_interop.py` 对 Mosquitto 2.1.4 跑。

## 5.0 相对 3.1.1 的结构差异（接入点与已落地区域）

### 1. Properties（属性长度 + 属性列表）—— 框架已落地（M5.2），0x11 / 0x0B / Will Properties / 0x02 / 0x19 / 0x1A / 0x08 / 0x09 / 0x01 / 0x03 / 0x22 / 0x23 / 0x26 / 0x21 / 0x27 / 0x17 语义已落地，UNSUBSCRIBE 0x26 / UNSUBACK 0x1F 与 0x26 / AUTH 与 CONNECT-CONNACK 的 0x15/0x16/0x1F/0x26、CONNACK 的 0x24/0x25/0x28/0x29/0x2A、DISCONNECT 的 0x11/0x1C/0x1F/0x26 亦已落地（M5.3 第一、三、四、五、六、七、八、九、十、十二、十三、十五、十六段；第十五段随 0.7.25，第十六段为 0.7.26）

5.0 在 CONNECT、PUBLISH、SUBSCRIBE、SUBACK、UNSUBSCRIBE、UNSUBACK、DISCONNECT、AUTH 等
报文的可变头之后插入 2 字节（变长）Properties Length 与属性列表。

M5.2 只做「长度读取 / 跳过 / 透传」的通用框架，并把它接进了上面列出的几种报文的按级别
编解码；0.7.3 起 M5.3 第一段解释 Session Expiry Interval（0x11），0.7.5 起 M5.3 第三段
解释 Subscription Identifier（0x0B，见 `protocol/subscription_identifier.mbt`），0.7.6 起
M5.3 第四段解释 Will Properties 六项白名单（见 `protocol/will_properties.mbt`），0.7.7 起
M5.3 第五段解释 PUBLISH 的 Message Expiry Interval（0x02，见 `protocol/message_expiry.mbt`），
0.7.8 起 M5.3 第六段解释请求/响应属性 0x19 / 0x1A / 0x08 / 0x09（见
`protocol/request_response.mbt`），0.7.9 起 M5.3 第七段解释 PUBLISH 的
Payload Format Indicator 0x01、Content Type 0x03 与 User Property 0x26（见
`protocol/publish_properties.mbt`），0.7.10 起 M5.3 第八段解释 Topic Alias Maximum
0x22 与 Topic Alias 0x23（见 `protocol/topic_alias.mbt`），0.7.11 起 M5.3 第九段解释
Receive Maximum 0x21 与 Maximum Packet Size 0x27（见 `protocol/flow_control.mbt`），0.7.16 起
M5.3 第十段解释 Request Problem Information（CONNECT 0x17，见
`protocol/request_problem_information.mbt`），0.7.17 起 M5.3 第十一段在 PUBREC/PUBREL/PUBCOMP 里解释 0x1F Reason String 与 0x26 User Property（见 `protocol/qos2_v5.mbt`），0.7.23 起 M5.3 第十三段在 AUTH 与 CONNECT/CONNACK 解释 0x15 Authentication Method / 0x16 Authentication Data（见 `protocol/auth_v5.mbt`），0.7.24 起 M5.3 第十四段解释 CONNACK 的 0x12 Assigned Client Identifier 与 0x13 Server Keep Alive（见 `protocol/connack_assignment_v5.mbt`；严格解析只认 0x12/0x13，混合解析只额外跳过本仓已实现的 0x11/0x19/0x21/0x22/0x27，遇其它 id 报错）；0.7.25 起 M5.3 第十五段解释 CONNACK 的 0x24 Maximum QoS / 0x25 Retain Available / 0x28 Wildcard Subscription Available / 0x29 Subscription Identifiers Available / 0x2A Shared Subscription Available（见 `protocol/connack_capabilities_v5.mbt`；严格解析只认这五个 id，混合解析额外跳过既有 0x11/0x19/0x21/0x22/0x27 与 0x12/0x13，遇其它 id 报错）；0.7.26 起 M5.3 第十六段在 DISCONNECT 里解释 0x11 Session Expiry Interval / 0x1C Server Reference / 0x1F Reason String / 0x26 User Property（见 `protocol/disconnect_v5.mbt`；属性解析器只认这四个 id，遇其它 id 报错，重复/截断/非法 UTF-8/NUL 精确拒绝），其余逐个属性的解释仍待 M5.3。`decode_session_expiry_interval`
与 `decode_subscription_identifier` 都只接受自己的 id，遇到其它 id 明确报错，不猜长度；
Will Properties 解析器则按白名单解析六项，白名单外**原样不猜**地放进 `unknown_raw`，
重编码逐字节写回；PUBLISH 解码器解释 0x01 / 0x02 / 0x03 / 0x08 / 0x09 / 0x0B / 0x23 / 0x26
子集，属性段首位是其它不透明 id 时保持 M5.2 原样透传；请求/响应四个单属性解析器与
Request Problem Information（0x17）单属性解析器，以及 PUBLISH 侧单属性解析器（0x01/0x03/0x26 与 0x23）同样只认自身 id；`decode_qos2_ack_properties` 只认 0x1F/0x26；0.7.18 起 M5.3 第十二段在 UNSUBSCRIBE 里只接受 0x26 User Property（0x0B 明确拒绝）、在 UNSUBACK 里解释 0x1F Reason String（最多一次）与 0x26 User Property（见 `protocol/unsubscribe_v5.mbt`），`decode_unsubscribe_properties` 只认 0x26、`decode_unsuback_properties` 只认 0x1F/0x26。

### 2. Reason Code 扩展 —— CONNACK 判版两个码 + 14 条增量白名单（M5.3 第三段）

PUBACK、PUBREC、PUBREL、PUBCOMP、SUBACK、UNSUBACK、CONNACK 的返回码从 3.1.1 的单字节
结果扩展为带原因码的结构，5.0 新增大量可恢复/不可恢复原因码。现有 `ConnectReturnCode` 与
SUBACK 码表保留 3.1.1 子集；5.0 侧 CONNACK 判版仍有 0x00 与 0x84 两个映射；0.7.5 起
`protocol/reason_codes.mbt` 按实际链路增长 14 条白名单（SUBACK 0x00/0x01/0x02；
PUBACK/PUBREC 0x10/0x80/0x83/0x87/0x97；DISCONNECT 0x00/0x8B/0x8D/0x93/0x9C/0x9D），
未知码保留原始数值并分类 Unknown、不猜名字。0.7.17 起 PUBREC/PUBREL/PUBCOMP 编解码按各自合法值表校验 Reason Code（PUBREC 9 个值、PUBREL/PUBCOMP 0x00/0x92），越界/非法值返回精确错误文本（`protocol/qos2_v5.mbt`）；0.7.18 起 UNSUBACK 编解码按 §3.11.3 表 3-9 逐项校验原因码（0x00/0x11/0x80/0x83/0x87/0x8F/0x91）且与 Topic Filter 一一对应（`protocol/unsubscribe_v5.mbt`）。**这是增量白名单，不是 5.0 全量表**；
全量铺开仍是永久不做项。

### 3. 报文与订阅语义变化 —— 除 Session Expiry、订阅选项、Subscription Identifier、Will Properties、Message Expiry、请求/响应属性、PUBLISH 属性 0x01/0x03/0x26、Topic Alias、流控/尺寸（0x21/0x27）、Request Problem Information（0x17）、5.0 QoS 2、UNSUBSCRIBE/UNSUBACK 与 CONNACK 0x12/0x13（0.7.24）外未做（M5.3）

- Session Expiry Interval（0x11）：**已做（0.7.3 第一段）**，见上面当前状态；
- SUBSCRIBE 订阅选项（No Local / Retain As Published / Retain Handling）：**已做（0.7.4
  第二段）**，见上面当前状态（No Local 仅编码，语义由对端处理）；
- Subscription Identifier（0x0B）：**已做（0.7.5 第三段）**，SUBSCRIBE 携带、PUBLISH 回传
  解码并按线上顺序保留；同 id 合并只支持到「协议层按字节保留、示例接受服务端 1 份或
  2 份」这一层；
- Will Properties（M5.3 第四段，0.7.6）：**已做**——六项白名单（Will Delay Interval 0x18、
  Payload Format Indicator 0x01、Content Type 0x03、Response Topic 0x08、Correlation Data
  0x09、User Property 0x26）编码/解码与真实 Mosquitto 2.1.4 的 Will Delay 投递/取消验证；
  白名单外属性原样不猜；
- Message Expiry Interval（M5.3 第五段，0.7.7）：**已做**——PUBLISH 0x02 编解码、
  `PublishPacket.message_expiry_interval`、真实 Mosquitto 2.1.4 属性读写证据；本地过期
  判定辅助（§3.3.2.4，无专用 reason code，日志原因 `message expiry interval elapsed`）；
- 请求/响应属性（M5.3 第六段，0.7.8）：**已做**——CONNECT 0x19 Request Response Information、
  CONNACK 0x1A Response Information、PUBLISH 0x08 Response Topic（拒绝通配符）与 0x09
  Correlation Data 编解码与接入；真实 Mosquitto 2.1.4 转发 0x08/0x09 原样到达，broker 不
  下发 0x1A 已如实记录；
- PUBLISH 属性（M5.3 第七段，0.7.9）：**已做**——0x01 Payload Format Indicator（0/1）、
  0x03 Content Type（UTF-8）、0x26 User Property（UTF-8 键值对，可重复且保序）编解码与
  接入；真实 Mosquitto 2.1.4 转发三项原样到达、5 条 User Property 顺序保持；
- Topic Alias Maximum（0x22）与 Topic Alias（0x23）（M5.3 第八段，0.7.10）：**已做**——
  `protocol/topic_alias.mbt` 编解码 0x22（0..65535，重复 Protocol Error，缺席默认 0）与
  0x23（1..65535，0 非法，重复 Protocol Error），映射表 `TopicAliasTable`/`TopicAliasState`
  分开维护两个方向，PUBLISH 5.0 可省略/还原主题名，零长度主题且无别名拒绝；真实
  Mosquitto 2.1.4 双向都有别名收发（证据 `docs/evidence/2026-12-18-topic-alias/`）；
- Receive Maximum（0x21）与 Maximum Packet Size（0x27）（M5.3 第九段，0.7.11）：**已做**——
  `protocol/flow_control.mbt` 编解码两项（0x21 1..65535 重复/0 非法，缺席默认 65535；
  0x27 1..4294967295 重复/0 非法，缺席不限制），`FlowControlState` 按对端 Receive
  Maximum 限制在途 QoS 1/2（超限 FIFO 排队不丢弃，确认释放后继续）、超对端 Maximum
  Packet Size 拒发，CONNECT 5.0 可写两项；真实 Mosquitto 2.1.4 的 CONNACK 两项解析、
  小上限节流与超尺寸拒发（证据 `docs/evidence/2026-12-18-flow-control/`）；
- 5.0 路径 QoS 2（M5.3 第十一段，0.7.17）：**已做**——PUBREC/PUBREL/PUBCOMP 编解码、5.0 出站/入站状态机、真实 Mosquitto 2.1.4 两次 QoS 2 往返（含重复 PUBREL）；3.1.1 既有 QoS 2 不变；
- UNSUBSCRIBE / UNSUBACK（M5.3 第十二段，0.7.18）：**已做**——UNSUBSCRIBE（0xA2，flags 0xA2、至少一个 Topic Filter、属性只允许 0x26，0x0B 明确拒绝）与 UNSUBACK（0xB0，原因码表 3-9 逐个校验且与过滤器一一对应、属性 0x1F/0x26、最小 RL=4）5.0 编解码与按级别入口、`UnsubscribePacket.user_properties`；真实 Mosquitto 2.1.4 带 0x26 退订、退订后不再投递与未订阅主题 UNSUBACK 实测 `0x11`；3.1.1 既有 UNSUBSCRIBE/UNSUBACK 不变；
- 共享订阅：`$share/<group>/<topic>` 过滤器；
- 其它报文的 Reason String（QoS 2 握手的 0x1F 已于 0.7.17、UNSUBACK 的 0x1F 已于 0.7.18 落地；Server Keep Alive 与 Assigned Client Identifier 已于0.7.24 第十四段完成）；
- Assigned Client Identifier / Server Keep Alive（M5.3 第十四段，0.7.24，0.7.24）：**已做**——`protocol/connack_assignment_v5.mbt` 编解码与严格/混合属性段解析、`session/connack_params_v5.mbt` 的 `ConnectParamsV5Session` 采纳 0x12 并提供重连 CONNECT 使用分配值、0x13 覆盖请求 Keep Alive 为 `effective_keep_alive`/`ping_due_ms` 并在重连沿用；真实 Mosquitto 2.1.4 `max_keepalive 10` 证据 `docs/evidence/2027-01-01-mqtt5-connack-params/`；只在显式 5.0 层承载，未接入高层；
- CONNACK 服务器能力/限制标志（M5.3 第十五段，0.7.25）：**已做**——`protocol/connack_capabilities_v5.mbt` 的 0x24 Maximum QoS / 0x25 Retain Available / 0x28 Wildcard Subscription Available / 0x29 Subscription Identifiers Available / 0x2A Shared Subscription Available 编解码与严格/混合属性段解析、`session/connack_capabilities_v5.mbt` 的 `ConnackCapabilitiesV5` 出站策略判定（Maximum QoS 上限、retain、通配符/共享订阅、订阅标识符）；白盒 10 条；真实 Mosquitto 2.1.4 三个 profile（默认缺席、`max_qos 1 + retain_available false`、`max_qos 0 + retain_available false`）证据 `docs/evidence/2027-01-01-mqtt5-connack-capabilities/`，0x28/0x29/0x2A 零值无配置项记 SKIP 并由白盒覆盖；只在显式 5.0 层承载，未接入高层（共享订阅本身仍未实现）；
- 新增 AUTH 报文（5.0 把类型 15 从保留位启用）与增强认证：已随 0.7.23 M5.3 第十三段完成（见上）；
- DISCONNECT 携带原因码与属性（M5.3 第十六段，0.7.26）：**已做**——`protocol/disconnect_v5.mbt` 实现 0xE0 5.0 编解码（RL=0/1/≥2、属性长度省略）、表 3-10 全部 29 个合法 Reason Code 与发送方方向/适用限制校验、0x11/0x1C/0x1F/0x26 属性（0x26 可重复保序）、level 4 只接受默认 `E0 00`；0.7.3 的 0x00+0x11 入口与 0.7.5 的 6 条原因码白名单分类保留不变；白盒 7 条；真实 Mosquitto 2.1.4 四个 profile + 本地 TCP 抓包逐字节断言证据 `docs/evidence/2027-01-02-mqtt5-disconnect/`；只在显式 5.0 层承载，未接入高层。

## 向后兼容边界（仍然成立）

- 除 Session Expiry Interval（0x11，M5.3 第一段）、SUBSCRIBE 订阅选项（M5.3 第二段）、
  Subscription Identifier（0x0B，M5.3 第三段）、Will Properties 六项白名单（M5.3 第四段）、
  PUBLISH 的 Message Expiry Interval（0x02，M5.3 第五段）、请求/响应属性（0x19 / 0x1A /
  0x08 / 0x09，M5.3 第六段）、PUBLISH 属性 0x01 / 0x03 / 0x26（M5.3 第七段）、Topic
  Alias Maximum 0x22 / Topic Alias 0x23（M5.3 第八段）与 Receive Maximum 0x21 / Maximum
  Packet Size 0x27（M5.3 第九段）、Request Problem Information 0x17（M5.3 第十段，仅 CONNECT）、
  5.0 PUBREC/PUBREL/PUBCOMP 的 Reason Code 合法值表及 0x1F Reason String / 0x26 User Property
  （M5.3 第十一段）与 5.0 UNSUBSCRIBE 的 0x26 User Property / UNSUBACK 的表 3-9 原因码与
  0x1F Reason String / 0x26 User Property（M5.3 第十二段）、5.0 AUTH 的 0x15 Authentication Method / 0x16 Authentication Data / 0x1F Reason String / 0x26 User Property（M5.3 第十三段）与 CONNACK 的 0x12 Assigned Client Identifier / 0x13 Server Keep Alive（M5.3 第十四段，0.7.24）与 CONNACK 的 0x24 Maximum QoS / 0x25 Retain Available / 0x28 Wildcard Subscription Available / 0x29 Subscription Identifiers Available / 0x2A Shared Subscription Available（M5.3 第十五段，0.7.25）与 DISCONNECT 的 0x11 Session Expiry Interval / 0x1C Server Reference / 0x1F Reason String / 0x26 User Property（M5.3 第十六段，0.7.26）外不解释、不生成具体 5.0 属性/选项；
  0x11 / 0x02 只按 4 字节大端无符号秒数处理，订阅选项只按标准 1 字节选项字段与其属性式 id
  处理，0x0B 只按最小 Variable Byte Integer 处理，Will Properties 只按白名单六项处理、白名单外
  原样保留在 `unknown_raw` 不猜；请求/响应属性与 PUBLISH 0x01/0x03/0x26 只按自身 id 解析、
  未知 id 报错；0x01 只接受 0/1，0x03 按 UTF-8 string，0x26 键值对重复保序；0x22 按 2
  字节大端 0..65535、0x23 按 2 字节大端 1..65535（0 非法），别名映射表每实例独立、仅连接内
  有效；0x21 按 2 字节大端 1..65535（0 非法）、0x27 按 4 字节大端 1..4294967295（0 非法），
  缺席分别默认 65535 / 不限制，流控状态每连接新建；reason code
  只映射 14 条白名单，其它保留原始数值分类 Unknown；QoS 2 握手报文只接受各自 Reason Code 合法值表
  （PUBREC 9 个值、PUBREL/PUBCOMP 0x00/0x92），属性只解释 0x1F Reason String（最多一次）与 0x26
  User Property（可重复保序），RL=2 省略 reason 与属性、RL=3 按空属性；UNSUBACK 只接受表 3-9 的 7 个原因码（每个 Topic Filter 一个、至少一个），属性只解释 0x1F Reason String（最多一次）与 0x26 User Property（可重复保序），5.0 UNSUBACK 无 RL 省略规则（最小 RL=4）；UNSUBSCRIBE 属性只解释 0x26 User Property（0x0B 按精确错误拒绝），载荷至少一个 Topic Filter；AUTH 只接受表 3-11 的 0x00/0x18/0x19，属性只解释 0x15（必填一次）、0x16（最多一次）、0x1F（最多一次）与 0x26（可重复保序），RL=0 最小 `F0 00` 接受、RL=1 拒绝；CONNECT/CONNACK 只解释 0x15/0x16 且 0x16 必须伴随 0x15；CONNACK 的 0x12 为非空 UTF-8 string（重复/空/截断/非法 UTF-8/NUL 精确拒绝）、0x13 为两字节大端 0..65535（重复/截断精确拒绝），混合段只跳过 0x11/0x19/0x21/0x22/0x27；0x24 只接受 0/1（缺席默认 2、拒绝 2/其它值）、0x25/0x28/0x29/0x2A 只接受 0/1（缺席默认支持），重复/非 0-1/截断精确拒绝，混合段额外跳过 0x12/0x13 与上述五项；DISCONNECT 只接受表 3-10 的 29 个原因码并按发送方方向校验，属性只解释 0x11（最多一次，Server 不得发送、CONNECT SEI=0 时 Client 不得设非零）、0x1C（最多一次，仅 Server 在 0x9C/0x9D 时）、0x1F（最多一次）与 0x26（可重复保序），RL=0/1 省略属性长度。
- 不修改现有 3.1.1 报文的帧布局与公开 API 签名（新增字段 `SubscribePacket.subscription_identifier`、
  `PublishPacket.subscription_identifiers`、`ConnectPacket.will_properties`、
  `PublishPacket.message_expiry_interval`、`ConnectPacket.request_response_information`、
  `PublishPacket.response_topic`、`PublishPacket.correlation_data`、
  `PublishPacket.payload_format_indicator`、`PublishPacket.content_type`、
  `PublishPacket.user_properties`、`ConnectPacket.topic_alias_maximum`、
  `PublishPacket.topic_alias`、`ConnectPacket.receive_maximum`、
  `ConnectPacket.maximum_packet_size`、`UnsubscribePacket.user_properties` 与 `ConnectPacket.authentication_method` / `authentication_data` 只是增量，构造器默认值保持旧行为，
  默认空 Will Properties、默认 0/缺失 Message Expiry、默认 None/缺失请求响应属性、默认
  None/None/[] PUBLISH 新属性与默认 None 的 0x22/0x23/0x21/0x27/0x17 的 5.0 输出仍为 0x00）：`encode_connect`、`decode_connack`、
  `encode_publish`、`decode_publish`、`encode_subscribe`、`decode_suback`、
  `decode_packet_id` 等原有入口的签名与 3.1.1 输出一字节不变；`encode_pubrec` / `encode_pubrel` /
  `encode_pubcomp` 的 3.1.1 字节不变，5.0 QoS 2 握手走新的 `protocol/qos2_v5.mbt` 与
  `session/qos2_v5.mbt`（`Qos2AckProperties` / `Qos2V5Session` 为新增类型），5.0 UNSUBSCRIBE/UNSUBACK 走新的 `protocol/unsubscribe_v5.mbt`（`UnsubackProperties` / `UnsubackPacket` 为新增类型），5.0 AUTH 走新的 `protocol/auth_v5.mbt` 与 `session/auth_v5.mbt`（`AuthV5Properties` / `AuthV5Session` 为新增类型），5.0 CONNACK 0x12/0x13 走新的 `protocol/connack_assignment_v5.mbt` 与 `session/connack_params_v5.mbt`（`ConnackAssignmentV5Properties` / `ConnectParamsV5Session` 为新增类型，`ConnectPacket::with_client_id` 为增量方法），5.0 走 `*_at_level` 新入口。
- 默认协议级别仍是 4，连接路径不自动升级到 5.0、也不自动做版本探测；`negotiate_protocol_level`
  只是给调用方显式用的纯函数。
- 高层客户端（`client/`、`core/`、`browser/`、`async/`）仍只发 3.1.1；对端发来 5.0 帧时，
  3.1.1 解码路径按 3.1.1 布局读，可能错位或报错，不承诺兼容。
- 版本探测接口对未知级别（除 4/5 外）仍返回 `None`；5.0 有名字不等于 5.0 已支持。

## 分期接入判据（进度）

1. **M5.1 版本协商探测**（2026-12-15 落地）：CONNECT 级别可配置，按 CONNACK 原因码判断
   broker 支持的版本；`protocol_level_name` 补全 5.0 名称映射。
2. **M5.2 Properties 框架**（2026-12-15 落地）：Properties Length 的读取、跳过与透传，
   不解释具体属性；3.1.1 帧路径不受影响。
3. **M5.3 原因码表**（部分完成）：保留 3.1.1 子集映射；CONNACK 判版 0x00/0x84；2026-12-16
   随 0.7.5 落地 14 条增量白名单（按实际链路增长，不是 5.0 全量表，未知码保留原始数值
   分类 Unknown），白盒断言在 `protocol/subscription_identifier_test.mbt`；0.7.17 起 PUBREC/PUBREL/PUBCOMP 的 Reason Code 合法值表在 `protocol/qos2_v5.mbt` 逐报文校验（不是全量表）；0.7.18 起 UNSUBACK 的 Reason Code 合法值表按 §3.11.3 表 3-9 在 `protocol/unsubscribe_v5.mbt` 逐项校验（不是全量表）；其余原因码待补，
   5.0 全量一次性铺开仍是永久不做项。
4. **M5.3 单属性落地**（第一至第十六段完成，第十四段为0.7.24，第十五段随 0.7.25，第十六段为0.7.26）：2026-12-16 随 0.7.3 落地 Session Expiry
   Interval（0x11，CONNECT/CONNACK/DISCONNECT，白盒 10 条 + 桩真链路）；2026-12-16 随
   0.7.5 落地 Subscription Identifier（0x0B，SUBSCRIBE/PUBLISH，白盒 12 条 + 桩真链路 +
   Mosquitto 2.1.4 最小往返）；2026-12-16 随 0.7.6 落地 Will Properties 六项白名单与 Will
   Delay（白盒 16 条 + 真实 Mosquitto 2.1.4 两段实测）；2026-12-17 随 0.7.7 落地 Message
   Expiry Interval（0x02，PUBLISH 侧，白盒 11 条 + 真实 Mosquitto 2.1.4 属性读写）；2026-12-17
   随 0.7.8 落地请求/响应属性（0x19/0x1A/0x08/0x09，白盒 18 条 + 真实 Mosquitto 2.1.4 转发
   0x08/0x09 原样到达与 CONNACK 回读，broker 不下发 0x1A 如实记录）；2026-12-18 随 0.7.9 落地
   PUBLISH 属性 0x01/0x03/0x26（白盒 13 条 + 真实 Mosquitto 2.1.4 转发三项原样到达与 User
   Property 顺序保持）；2026-12-18 随 0.7.10 落地 Topic Alias Maximum（0x22）与 Topic Alias
  （0x23，白盒 13 条 + 真实 Mosquitto 2.1.4 双向别名与主题名还原，非法场景未构造）；2026-12-18 随 0.7.11 落地 Receive Maximum（0x21）与 Maximum Packet Size（0x27，白盒 9 条 + 真实 Mosquitto 2.1.4 CONNACK 两项解析、小上限节流与超尺寸拒发，0x93/0x95 真实断连未构造）；2026-12-31 随 0.7.16 落地 M5.3 第十段 Request Problem Information（CONNECT 0x17，白盒 6 条 + 真实 Mosquitto 2.1.4 上 CONNECT 0x17=0/1 接受与 QoS1 往返，broker 抑制行为不可观测如实记录）；2026-12-31 随 0.7.17 落地 M5.3 第十一段 5.0 QoS 2（PUBREC/PUBREL/PUBCOMP 编解码 + Qos2V5Session 状态机，白盒 9+8 条 + 真实 Mosquitto 2.1.4 两次 QoS 2 往返含重复 PUBREL 与 packet_id 复用，broker 内部去重/状态不可观测如实记录）；2026-12-31 随 0.7.18 落地 M5.3 第十二段 MQTT 5.0 UNSUBSCRIBE / UNSUBACK（白盒 9 条 + 真实 Mosquitto 2.1.4 链路含 0x26 UNSUBSCRIBE、退订后不再投递与未订阅主题 UNSUBACK 实测 0x11，broker 内部订阅状态不可观测如实记录）；2026-12-31 随 0.7.23 落地 M5.3 第十三段 MQTT 5.0 AUTH 与增强认证（`protocol/auth_v5.mbt` 的 AUTH 0xF0 编解码与 Reason Code 0x00/0x18/0x19、Properties 0x15/0x16/0x1F/0x26，`protocol/connect.mbt` 的 CONNECT/CONNACK 0x15/0x16 增量接入，`session/auth_v5.mbt` 的 `AuthV5Session` 状态机；白盒 7+4 条；真实 Mosquitto 2.1.4 默认拒绝 CONNACK 0x8C + `--v5-auth` 测试夹具往返 `MQTT5_AUTH executed=38 passed=38 failed=0`，证据 `docs/evidence/2026-12-31-mqtt5-auth/`，桩不是可互操作对端，未接入 `decode_packet` 与 3.1.1/core/高层路径）；2027-01-01 0.7.24落地 M5.3 第十四段 CONNACK Assigned Client Identifier（0x12）/ Server Keep Alive（0x13）（`protocol/connack_assignment_v5.mbt` 白盒 5 条 + `session/connack_params_v5.mbt` 白盒 4 条 + `ConnectPacket::with_client_id`；真实 Mosquitto 2.1.4 `max_keepalive 10` 链路 `MQTT5_CONNACK_PARAMS executed=23 passed=23 failed=0`，证据 `docs/evidence/2027-01-01-mqtt5-connack-params/`；只在显式 5.0 层承载，未接入 `decode_packet`/3.1.1/core/高层路径）；2027-01-01 0.7.25落地 M5.3 第十五段 CONNACK 服务器能力/限制标志 0x24/0x25/0x28/0x29/0x2A（`protocol/connack_capabilities_v5.mbt` 白盒 6 条 + `session/connack_capabilities_v5.mbt` 白盒 4 条；真实 Mosquitto 2.1.4 三个 profile `MQTT5_CONNACK_CAPABILITIES executed=60 passed=57 skipped=3 failed=0`，证据 `docs/evidence/2027-01-01-mqtt5-connack-capabilities/`，0x28/0x29/0x2A 零值记 SKIP 并由白盒覆盖；只在显式 5.0 层承载，未接入 `decode_packet`/3.1.1/core/高层路径）；2027-01-02 0.7.26 落地 M5.3 第十六段 MQTT 5.0 DISCONNECT 完整语义（`protocol/disconnect_v5.mbt` 白盒 7 条；真实 Mosquitto 2.1.4 四个 profile + 本地 TCP 抓包逐字节断言 `MQTT5_DISCONNECT executed=65 passed=65 skipped=0 failed=0`，证据 `docs/evidence/2027-01-02-mqtt5-disconnect/`；只在显式 5.0 层承载，未接入 `decode_packet`/3.1.1/core/高层路径）；其它属性
  （Reason String、其余报文的
   User Property 等）仍待补，按实际场景逐个接入、独立回归；**5.0 全量属性一次性
   铺开永久不做**。
5. **M5.3 订阅与会话特性**（第二、三、四、十一、十二段完成）：2026-12-16 随 0.7.4 落地 SUBSCRIBE 订阅选项
   （No Local / RAP / Retain Handling，白盒 13 条 + 桩真链路 + Mosquitto 2.1.4 最小往返；
   No Local 仅编码，语义由对端处理）；2026-12-16 随 0.7.5 落地 Subscription Identifier 与
   14 条 reason code 白名单（同 id 合并支持到协议层按线上顺序保留、示例接受服务端 1 份或
   2 份）；2026-12-16 随 0.7.6 落地 Will Delay Interval 真实投递/取消验证（Mosquitto 2.1.4）；
   共享订阅路由语义、其它报文的 Reason String 等其余属性、Server Reference 等仍待补（CONNACK 0x12/0x13 已于0.7.24 第十四段完成；CONNACK 0x24/0x25/0x28/0x29/0x2A 能力标志已于0.7.25 第十五段完成，DISCONNECT 0x11/0x1C/0x1F/0x26 已于0.7.26 第十六段完成；共享订阅本身仍待补）
   （5.0 路径 QoS 2 已于 2026-12-31 随 0.7.17 落地；MQTT 5.0 UNSUBSCRIBE / UNSUBACK 已于 2026-12-31 随 0.7.18 落地；Session Expiry Interval 的 0x11 编解码已随第 4 段落，跨断链会话恢复语义仍不在本仓
   范围；Message Expiry Interval 的 0x02 编解码已随 0.7.7 第 4 段落，broker 端过期丢弃未构造）。

## 非目标

本周期仍不实现完整 MQTT 5.0：不把 5.0 属性语义塞进 3.1.1 编解码；不承诺 3.1.1 客户端
对 5.0 对端帧的兼容；不做 5.0 全量 reason code 的一次性铺开（永久不做）；不做 5.0 全量
属性的一次性铺开（永久不做，只按白名单逐项落地）。5.0 相关结论以后续版本 CHANGELOG 与
四后端实测为准。
