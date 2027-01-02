# MQTT 5.0 覆盖度盘点

本仓默认只实现 MQTT 3.1.1（CONNECT 协议级别 = 4，`protocol/version.mbt` 的
`MQTT_311_LEVEL`）；0.7.0 起 M5.1（版本协商）与 M5.2（Properties 长度跳读/透传框架）
已落地，5.0 可按级别编解码；0.7.3 起 M5.3 第一段 **Session Expiry Interval（0x11）** 已支持，
0.7.4 起 M5.3 第二段 **SUBSCRIBE 订阅选项（No Local / Retain As Published / Retain
Handling）** 已支持；0.7.5 起 M5.3 第三段 **Subscription Identifier（0x0B）** 与 **14 条
reason code 增量白名单** 已支持；0.7.6 起 M5.3 第四段 **Will Properties 六项白名单**
（0x18 / 0x01 / 0x03 / 0x08 / 0x09 / 0x26）与 **Will Delay 真实 Mosquitto 2.1.4 投递/取消**
已支持；0.7.7 起 M5.3 第五段 **Message Expiry Interval（0x02，PUBLISH 侧）** 与真实
Mosquitto 2.1.4 属性读写已验证；0.7.8 起 M5.3 第六段 **请求/响应属性（CONNECT 0x19、
CONNACK 0x1A、PUBLISH 0x08 Response Topic 与 0x09 Correlation Data）** 已支持，真实
Mosquitto 2.1.4 转发 0x08/0x09 原样到达（broker 不下发 0x1A 已如实记录）；0.7.9 起
M5.3 第七段 **PUBLISH 侧 Payload Format Indicator（0x01）/ Content Type（0x03）/
User Property（0x26）** 已支持，真实 Mosquitto 2.1.4 转发三项原样到达且 User Property
顺序保持；0.7.10 起 M5.3 第八段 **Topic Alias Maximum（CONNECT/CONNACK 0x22）与
Topic Alias（PUBLISH 0x23）** 已支持，真实 Mosquitto 2.1.4 双向都有真实别名收发
（客户端→服务端 4 帧按映射表发送并还原，服务端→客户端下发 `wire_alias=1/1/2/1`）；
0.7.11 起 M5.3 第九段 **Receive Maximum（CONNECT/CONNACK 0x21）与 Maximum Packet
Size（CONNECT/CONNACK 0x27）** 已支持（发送配额/排队与超尺寸拒发，真实 Mosquitto 2.1.4
的 CONNACK 两项解析、小上限节流与超尺寸拒发）；0.7.16 起 M5.3 第十段 **Request Problem
Information（CONNECT 0x17，Byte 0/1，缺席默认 1）** 已支持（白盒 6 条 + 真实 Mosquitto
2.1.4 上 CONNECT 0x17=0/1 接受与 QoS1 往返；broker 抑制 Reason String/User Property 的
行为不可观测，如实记录）；0.7.17 起 M5.3 第十一段 **5.0 路径 QoS 2（PUBREC/PUBREL/PUBCOMP 编解码 + Qos2V5Session 出站/入站状态机）** 已支持（白盒 9+8 条 + 真实 Mosquitto 2.1.4 两次 QoS 2 往返含重复 PUBREL 与 packet_id 复用；broker 内部去重/状态不可观测，如实记录）；0.7.18 起 M5.3 第十二段 **MQTT 5.0 UNSUBSCRIBE / UNSUBACK** 已支持（UNSUBSCRIBE 属性只允许 0x26 User Property、0x0B 明确拒绝；UNSUBACK 原因码表 3-9、0x1F Reason String / 0x26 User Property；白盒 9 条 + 真实 Mosquitto 2.1.4 链路含未订阅主题 UNSUBACK 实测 0x11；broker 内部订阅状态不可观测，如实记录）；0.7.23 起 M5.3 第十三段 **MQTT 5.0 AUTH 与增强认证** 已支持（AUTH 0xF0；Reason Code 0x00/0x18/0x19；Properties 0x15 Authentication Method / 0x16 Authentication Data / 0x1F Reason String / 0x26 User Property；CONNECT/CONNACK 0x15/0x16 增量字段与 `AuthV5Session` 状态机；白盒 11 条，真实 Mosquitto 2.1.4 默认拒绝 CONNACK 0x8C 已记录，完整 0x18/0x19/0x00 交换由 `--v5-auth` 测试夹具验证，桩不是可互操作对端），2027-01-01 0.7.24 起 M5.3 第十四段 **Assigned Client Identifier（0x12）/ Server Keep Alive（0x13）** 已支持（`protocol/connack_assignment_v5.mbt` + `session/connack_params_v5.mbt`，白盒 9 条 + 真实 Mosquitto 2.1.4 `max_keepalive 10` 链路 `MQTT5_CONNACK_PARAMS executed=23 passed=23 failed=0`，证据 `docs/evidence/2027-01-01-mqtt5-connack-params/`；只在显式 5.0 层），0.7.25 起 M5.3 第十五段 **CONNACK 服务器能力/限制标志（0x24/0x25/0x28/0x29/0x2A）** 已支持（`protocol/connack_capabilities_v5.mbt` + `session/connack_capabilities_v5.mbt`，白盒 10 条 + 真实 Mosquitto 2.1.4 三个 profile `MQTT5_CONNACK_CAPABILITIES executed=60 passed=57 skipped=3 failed=0`，证据 `docs/evidence/2027-01-01-mqtt5-connack-capabilities/`，0x28/0x29/0x2A 零值记 SKIP 并由白盒覆盖；只在显式 5.0 层），0.7.26 起 M5.3 第十六段 **DISCONNECT 完整语义（0xE0，表 3-10 全部 29 个 Reason Code、0x11/0x1C/0x1F/0x26 属性、方向与适用限制）** 已支持（`protocol/disconnect_v5.mbt`，白盒 7 条 + 真实 Mosquitto 2.1.4 四个 profile + 本地 TCP 抓包逐字节断言 `MQTT5_DISCONNECT executed=65 passed=65 skipped=0 failed=0`，证据 `docs/evidence/2027-01-02-mqtt5-disconnect/`；只在显式 5.0 层），但
**0x11 / 0x0B / 0x02 / 订阅选项 / Will Properties / 请求响应属性 / PUBLISH
0x01/0x03/0x26 / 0x22 / 0x23 / 0x21 / 0x27 / 0x17 / CONNACK 0x12/0x13 / CONNACK 0x24/0x25/0x28/0x29/0x2A / DISCONNECT 0x11/0x1C/0x1F/0x26 / UNSUBSCRIBE 0x26 / UNSUBACK 0x1F 与 0x26 / AUTH 0x15/0x16/0x1F/0x26 之外的属性语义、5.0 QoS 2 握手、UNSUBSCRIBE/UNSUBACK 与 AUTH 之外的报文与白名单之外的原因码（M5.3 其余）未支持**。
本文把 5.0 的属性与语义逐项列出来，写明**当前是否支持**、不支持时的证据在哪，代替
「5.0 未实现」这种一句话。设计取舍与分期顺序见 [`MQTT5_SCOPE.md`](./MQTT5_SCOPE.md)；
本文只做覆盖度盘点。

判定口径：**已支持**＝有实现代码 + 自动测试或真实链路证据；**部分支持**＝只有列出的子集
有入口与证据，其余仍按「未支持」；**未支持**＝没有入口，并给出「为什么能这么说」的可核对
位置。全部条目在本轮（2027-01-01；0.7.23 已发布快照 + 0.7.24 的 M5.3 第十四段 Assigned Client Identifier 0x12 / Server Keep Alive 0x13 + 0.7.25 的 M5.3 第十五段 CONNACK 服务器能力/限制标志 0x24/0x25/0x28/0x29/0x2A + 0.7.26 的 M5.3 第十六段 DISCONNECT 完整语义 0xE0（0x11/0x1C/0x1F/0x26），其余条目与 0.7.23 相同）核对过。

本表用词与对外的三态只做一种对应：本表的「未支持」= README 三态里的**待补**（带
M5.x 里程碑号，见第五节），不是永久不做；本表不另立第四种状态。

## 一、协议版本与报文骨架

| 项 | 状态 | 证据 |
| --- | --- | --- |
| CONNECT 协议级别 = 5（M5.1） | 已支持（0.7.0） | `protocol/connect.mbt` 的 `encode_connect_at_level(pkt, level)` 可写 4 或 5，`decode_connack_at_level(data, level)` 按级别解 CONNACK，`negotiate_protocol_level` 按 CONNACK 判版；`protocol_level_name(5)` 返回 `Some("MQTT 5.0")`，`protocol/version_test.mbt` 与 `protocol/mqtt5_test.mbt` 有断言；真实 Mosquitto 2.1.4 上一轮 5.0 会话退出码 0（`docs/evidence/2026-12-15-mqtt5-properties/`）；降级（发 5 收 0x84 → 退回 4 → 重连走通）有白盒与对 `scripts/stub_broker_311.py`（只认级别 4 的测试桩，**不是可互操作对端**）的真链路（`docs/evidence/2026-12-16-mqtt5-fallback/`）。默认入口 `encode_connect` 仍写 4，高层客户端仍只发 3.1.1 |
| 5.0 的 Properties 长度框架（M5.2） | 已支持（0.7.0） | `protocol/properties.mbt`：`read_properties_length` / `skip_properties` / `encode_properties`，只读变长长度与整段跳过/透传；边界白盒 0 / 127 / 128 / 四字节 / 超长 / 截断在 `protocol/mqtt5_test.mbt`；5.0 报文的按级别编解码在 CONNECT/SUBSCRIBE/PUBLISH 插入 0 长度占位、在 CONNACK/SUBACK/PUBLISH/PUBACK 跳过并透传属性字节 |
| 5.0 的属性语义（逐个属性解释） | 部分支持（0.7.3 起 0x11；0.7.5 起 0x0B；0.7.6 起 Will Properties 六项；0.7.7 起 PUBLISH 0x02；0.7.8 起 请求/响应属性 0x19/0x1A/0x08/0x09；0.7.9 起 PUBLISH 0x01/0x03/0x26；0.7.10 起 Topic Alias Maximum 0x22 / Topic Alias 0x23；0.7.11 起 Receive Maximum 0x21 / Maximum Packet Size 0x27；0.7.16 起 Request Problem Information 0x17；0.7.18 起 UNSUBSCRIBE 0x26 / UNSUBACK 0x1F 与 0x26；0.7.23 起 AUTH 0x15/0x16/0x1F/0x26；0.7.24 起 CONNACK 0x12/0x13；0.7.25 起 CONNACK 0x24/0x25/0x28/0x29/0x2A；0.7.26 起 DISCONNECT 0x11/0x1C/0x1F/0x26） | 0.7.3 起解释 Session Expiry Interval（0x11）：`protocol/session_expiry.mbt`（白盒 10 条 + 桩真链路 `MQTT5_SESSION_EXPIRY executed=17 passed=17 failed=0`，证据 `docs/evidence/2026-12-16-mqtt5-session-expiry/`，桩不是互操作对端）；0.7.5 起解释 Subscription Identifier（0x0B）：`protocol/subscription_identifier.mbt`（白盒 12 条 + 桩真链路 `MQTT5_SUBSCRIPTION_IDENTIFIER executed=28 passed=28 failed=0`，证据 `docs/evidence/2026-12-16-mqtt5-subscription-identifier/`）；0.7.6 起解释 Will Properties 六项白名单：`protocol/will_properties.mbt`（白盒 16 条 + 真实 Mosquitto 2.1.4 两段实测，证据 `docs/evidence/2026-12-16-mqtt5-will-delay/`，不使用桩）；0.7.7 起解释 PUBLISH 的 Message Expiry Interval（0x02）：`protocol/message_expiry.mbt`（白盒 11 条 + 真实 Mosquitto 2.1.4 属性读写，证据 `docs/evidence/2026-12-17-message-expiry/`，不使用桩）；0.7.8 起解释请求/响应属性：`protocol/request_response.mbt`（白盒 18 条 + 真实 Mosquitto 2.1.4 转发 0x08/0x09 原样到达，证据 `docs/evidence/2026-12-17-request-response/`，不使用桩；broker 不下发 0x1A 已如实记录）；0.7.9 起解释 PUBLISH 侧 Payload Format Indicator（0x01）、Content Type（0x03）与 User Property（0x26）：`protocol/publish_properties.mbt`（白盒 13 条 + 真实 Mosquitto 2.1.4 转发三项原样到达与 User Property 顺序保持，证据 `docs/evidence/2026-12-18-publish-properties/`，不使用桩）；0.7.10 起解释 Topic Alias Maximum（CONNECT/CONNACK 0x22）与 Topic Alias（PUBLISH 0x23）：`protocol/topic_alias.mbt`（白盒 13 条 + 真实 Mosquitto 2.1.4 双向别名与主题名还原，证据 `docs/evidence/2026-12-18-topic-alias/`，不使用桩）；前两个解释器只接受自己的 id，遇到其它 id 显式报错，Will Properties 白名单外属性原样进 `unknown_raw` 不猜，请求/响应单属性解析器与 PUBLISH 三个单属性解析器同样只认自身 id，PUBLISH 解码器解释 0x01/0x02/0x03/0x08/0x09/0x0B/0x23/0x26 子集、首位其它不透明 id 保持透传；0.7.11 起解释 Receive Maximum（0x21）与 Maximum Packet Size（0x27）：`protocol/flow_control.mbt`（白盒 9 条 + 真实 Mosquitto 2.1.4 CONNACK 解析/节流/超尺寸拒发，证据 `docs/evidence/2026-12-18-flow-control/`，不使用桩）；0.7.16 起解释 CONNECT 的 Request Problem Information（0x17）：`protocol/request_problem_information.mbt`（白盒 6 条 + 真实 Mosquitto 2.1.4 上 CONNECT 0x17=0/1 接受与 QoS1 往返 `MQTT5_REQUEST_PROBLEM_INFO executed=18 passed=18 failed=0`，证据 `docs/evidence/2026-12-31-request-problem-information/`，不使用桩；broker 抑制 Reason String/User Property 的行为不可观测，如实记录）；0.7.18 起解释 UNSUBSCRIBE 的 0x26 User Property 与 UNSUBACK 的 0x1F Reason String / 0x26 User Property：`protocol/unsubscribe_v5.mbt`（白盒 9 条 + 真实 Mosquitto 2.1.4 链路 `MQTT5_UNSUBSCRIBE executed=27 passed=27 failed=0`，证据 `docs/evidence/2026-12-31-mqtt5-unsubscribe/`，不使用桩；UNSUBSCRIBE 属性表只有 0x26，0x0B 明确拒绝；broker 内部订阅状态不可观测，如实记录）；0.7.23 起解释 AUTH 与 CONNECT/CONNACK 的 Authentication Method（0x15，UTF-8 string；AUTH 必填一次、CONNECT/CONNACK 单独解析器要求 data 需 method）与 Authentication Data（0x16，binary，最多一次），AUTH 侧另解释 0x1F Reason String（最多一次）与 0x26 User Property（可重复保序）：`protocol/auth_v5.mbt`（白盒 7 条 + 真实 Mosquitto 2.1.4 默认拒绝 CONNACK 0x8C + `--v5-auth` 测试夹具往返 `MQTT5_AUTH executed=38 passed=38 failed=0`，证据 `docs/evidence/2026-12-31-mqtt5-auth/`；桩不是可互操作对端）；2027-01-01 0.7.24 起解释 CONNACK 的 Assigned Client Identifier（0x12，非空 UTF-8 string，空/重复/截断/非法 UTF-8/NUL 精确错误）与 Server Keep Alive（0x13，Two Byte Integer 0..65535，重复/截断/越界精确错误）：`protocol/connack_assignment_v5.mbt`（白盒 5 条）与 `session/connack_params_v5.mbt` 的 `ConnectParamsV5Session`（白盒 4 条；空 ClientID 采纳分配值用于重连 CONNECT，0x13 覆盖 Keep Alive 为 effective_keep_alive/ping_due_ms 并随重连生效；真实 Mosquitto 2.1.4 `max_keepalive 10` 链路 `MQTT5_CONNACK_PARAMS executed=23 passed=23 failed=0`，证据 `docs/evidence/2027-01-01-mqtt5-connack-params/`，不使用桩；只在显式 5.0 层，未接入 3.1.1/core/高层）；0.7.25 起解释 CONNACK 的 Maximum QoS（0x24，0/1，缺席默认 2）、Retain Available（0x25）、Wildcard Subscription Available（0x28）、Subscription Identifiers Available（0x29）、Shared Subscription Available（0x2A，0/1，缺席默认支持）：`protocol/connack_capabilities_v5.mbt`（严格与混合属性段解析、精确错误文本）与 `session/connack_capabilities_v5.mbt` 的 `ConnackCapabilitiesV5` 出站策略判定（白盒 10 条合计；真实 Mosquitto 2.1.4 三个 profile `MQTT5_CONNACK_CAPABILITIES executed=60 passed=57 skipped=3 failed=0`，证据 `docs/evidence/2027-01-01-mqtt5-connack-capabilities/`，0x28/0x29/0x2A 零值记 SKIP 并由白盒覆盖；只在显式 5.0 层，未接入 3.1.1/core/高层）；；0.7.26 起解释 DISCONNECT 的 0x11 Session Expiry Interval / 0x1C Server Reference / 0x1F Reason String / 0x26 User Property：`protocol/disconnect_v5.mbt`（白盒 7 条；真实 Mosquitto 2.1.4 四个 profile + 本地 TCP 抓包逐字节断言 `MQTT5_DISCONNECT executed=65 passed=65 skipped=0 failed=0`，证据 `docs/evidence/2027-01-02-mqtt5-disconnect/`，不使用桩；只在显式 5.0 层，未接入 3.1.1/core/高层）；第二节其余各行仍为未支持（Subscribe Options 非属性，见第二节对应行） |
| 5.0 原因码（PUBACK/PUBREC/PUBREL/PUBCOMP/SUBACK/UNSUBACK/CONNACK 的原因码表） | 部分支持（0.7.5，14 条增量白名单） | `protocol/reason_codes.mbt` 是按实际链路增长的白名单，共 14 条（SUBACK 0x00/0x01/0x02；PUBACK/PUBREC 0x10/0x80/0x83/0x87/0x97；DISCONNECT 0x00/0x8B/0x8D/0x93/0x9C/0x9D），按 `ReasonCodeContext` 分类；未知码保留 `raw` 原始数值、`known() = None`、`is_unknown() = true`、`name() = None`，不猜名字；白盒断言在 `protocol/subscription_identifier_test.mbt`；仍有 3.1.1 的 `ConnectReturnCode` / `SubAckCode` 子集；0.7.17 起 PUBREC/PUBREL/PUBCOMP 编解码另有各自合法值表校验（PUBREC 9 值、PUBREL/PUBCOMP 0x00/0x92，`protocol/qos2_v5.mbt`）；0.7.18 起 UNSUBACK 编解码按 §3.11.3 表 3-9 校验原因码（0x00/0x11/0x80/0x83/0x87/0x8F/0x91，`protocol/unsubscribe_v5.mbt`）；0.7.23 起 AUTH 编解码按 §3.15.2.1 表 3-11 校验 Reason Code（0x00 Success / 0x18 Continue authentication / 0x19 Re-authenticate，`protocol/auth_v5.mbt`）。**不是 5.0 全量表**，全量铺开仍是永久不做项 |
| PUBREC / PUBREL / PUBCOMP 与 5.0 QoS 2 状态机（M5.3 第十一段） | 已支持（0.7.17） | `protocol/qos2_v5.mbt` 按 §3.5/§3.6/§3.7 与 §4.3.3 实现 PUBREC（0x50）/PUBREL（0x62）/PUBCOMP（0x70）编解码：Packet Identifier、可选 Reason Code、属性长度走既有 `skip_properties`/`encode_properties` 框架并解释 0x1F Reason String（最多一次）与 0x26 User Property（可重复保序）；RL=2 省略 reason 与属性、RL=3 按空属性；Reason Code 合法值表 PUBREC 0x00/0x10/0x80/0x83/0x87/0x90/0x91/0x97/0x99、PUBREL/PUBCOMP 0x00/0x92，越界/非法值/截断/重复/未知 id 返回精确错误文本；`encode_pubrec`/`encode_pubrel`/`encode_pubcomp` 与 `decode_packet_id` 的 3.1.1 字节及既有公开签名不变，`*_at_level(…,4)` 只接受默认值且与旧编码逐字节相同。`session/qos2_v5.mbt` 的 `Qos2V5Session` 实现出站 PUBLISH→PUBREC→PUBREL→PUBCOMP（重复 PUBREC 重发 PUBREL、重复 PUBCOMP 幂等 Ignored、PUBREC 0x87/0x91 不发 PUBREL 并释放 packet id、PUBCOMP 0x92 终结并释放、已发 PUBREL 后拒绝重发 PUBLISH、DUP=1 重发）与入站只交付一次（重复 PUBLISH 只回 PUBREC、重复/未知 PUBREL 回 PUBCOMP 0x92、非成功 PUBREC 拒绝后按新消息处理）、packet id 分配/在途冲突拒绝/完成或拒绝后复用。白盒 `protocol/qos2_v5_test.mbt` 9 条 + `session/qos2_v5_test.mbt` 8 条；真实 Mosquitto 2.1.4 上 `scripts/check_mqtt5_qos2.py` 两次 QoS 2 往返（第 1 次线上重发 PUBREL，broker 回两帧 PUBCOMP，第二帧幂等 Ignored；第 2 次复用 packet_id=1），`MQTT5_QOS2 executed=37 passed=37 failed=0`，证据 `docs/evidence/2026-12-31-mqtt5-qos2/`（不使用桩）。**边界**：只验证线上握手、重复 PUBREL 的 broker 响应、packet id 复用与客户端状态计数；broker 内部去重表/packet id 生命周期/重传策略不可观测（示例打印 `BOUNDARY broker_internal_qos2_dedup_and_packet_id_state=not-observable`），未宣称覆盖 |
| UNSUBSCRIBE / UNSUBACK（M5.3 第十二段） | 已支持（0.7.18） | `protocol/unsubscribe_v5.mbt` 按 §3.10 / §3.11 实现 UNSUBSCRIBE（0xA2）与 UNSUBACK（0xB0）5.0 编解码与 `*_at_level` 入口：UNSUBSCRIBE 固定头 flags 必须 0xA2、Packet Identifier 1..65535、Properties 按 §3.10.2.1 **只允许 0x26 User Property**（可重复保序；0x0B Subscription Identifier 不属于 UNSUBSCRIBE，无论值合法/非法/重复都按精确错误 `property 0x0b subscription identifier is not allowed in unsubscribe (only PUBLISH and SUBSCRIBE)` 拒绝）、载荷至少一个 Topic Filter（[MQTT-3.10.3-2]）并按 §4.7.1.2 `validate_topic_filter` 校验；UNSUBACK 原因码按 §3.11.3 表 3-9（0x00/0x11/0x80/0x83/0x87/0x8F/0x91）逐个校验、与过滤器一一对应且至少一个，属性只允许 0x1F Reason String（最多一次，重复是 Protocol Error）与 0x26 User Property（可重复保序）；5.0 UNSUBACK 无 RL 省略规则、最小 RL=4，3.1.1 的 RL=2 只在 level 4 接受；`*_at_level(…,4)` 走旧布局且与 0.7.17 逐字节相同，level 4 带 0x26 或 5.0 UNSUBACK 原因码/属性拒绝；`protocol/subscribe.mbt` 的 `UnsubscribePacket` 增加 `user_properties` / `with_user_property`。白盒 `protocol/unsubscribe_v5_test.mbt` 9 条；真实 Mosquitto 2.1.4 上 `scripts/check_mqtt5_unsubscribe.py` 完成带 0x26 User Property 的 UNSUBSCRIBE、退订后再发布 500ms 内未收到（`NO_DELIVERY_AFTER_UNSUBSCRIBE timeout_ms=500 received=false`）与对未订阅主题的 UNSUBSCRIBE 返回实测 `0x11`，`MQTT5_UNSUBSCRIBE executed=27 passed=27 failed=0`，证据 `docs/evidence/2026-12-31-mqtt5-unsubscribe/`（不使用桩）。**边界**：只验证线上 UNSUBSCRIBE/UNSUBACK 帧、退订后不再投递与未订阅主题原因码；broker 内部订阅表不可观测（示例打印 `BOUNDARY broker_internal_subscription_state=not-observable`），未宣称覆盖 |
| AUTH 报文（类型 15）（M5.3 第十三段） | 已支持（0.7.23） | `protocol/auth_v5.mbt` 按 §3.15 / §4.12 实现 AUTH（0xF0）编解码与 `*_at_level` 入口：固定头 flags 0、Reason Code 表 3-11（0x00/0x18/0x19）、RL=0 最小 `F0 00`、RL=1 拒绝、Properties 0x15（AUTH 必填一次）/0x16/0x1F/0x26、精确错误文本；`session/auth_v5.mbt` 的 `AuthV5Session` 状态机处理 0x18 继续认证、0x19 重新认证、0x00 成功与 CONNACK 成功/拒绝；白盒 `protocol/auth_v5_test.mbt` 7 条 + `session/auth_v5_test.mbt` 4 条；真实 Mosquitto 2.1.4 默认配置对 CONNECT 0x15/0x16 回 CONNACK 0x8C Bad authentication method 并断连（raw `2003008c00`，broker `(0, 140)` / `bad AUTH method`），不伪造成功；完整 AUTH 0x18/0x19/0x00 往返由 `examples/live_mqtt5_auth` + `scripts/check_mqtt5_auth.py` + `scripts/stub_broker_311.py --v5-auth` 测试夹具验证（**桩不是可互操作对端**），`MQTT5_AUTH executed=38 passed=38 failed=0`，证据 `docs/evidence/2026-12-31-mqtt5-auth/`。边界：`decode_packet` 仍只做 3.1.1 入站分发，AUTH 只走显式 5.0 入口；无真实增强认证插件对端，认证算法与 broker 插件不在本仓范围 |
| Assigned Client Identifier（0x12） | CONNACK | 已支持（0.7.24，M5.3 第十四段） | `protocol/connack_assignment_v5.mbt` 按 §3.2.2.3.7 实现：UTF-8 Encoded String，空字符串（`assigned client identifier must not be empty`）与重复（`duplicate assigned client identifier property`）/截断/非法 UTF-8/NUL 精确错误；`encode_assigned_client_identifier` / `decode_assigned_client_identifier`、`ConnackAssignmentV5Properties`、严格解析 `decode_connack_assignment_properties` 与混合段 `decode_connack_assignment_mixed`（跳过既有 0x11/0x19/0x21/0x22/0x27）/整帧 `decode_connack_assignment_frame`；`session/connack_params_v5.mbt` 的 `ConnectParamsV5Session` 要求空 ClientID 连接的接受 CONNACK 必须带非空 0x12 并采纳为当前 Client Identifier，`reconnect_packet` 使用分配值重连（非空 ClientID 收到 0x12 拒绝）；白盒 `protocol/connack_assignment_v5_test.mbt` 5 条 + `session/connack_params_v5_test.mbt` 4 条；真实 Mosquitto 2.1.4 `max_keepalive 10` 上空 ClientID 获得 `auto-...` 分配值并用于第二次 CONNECT（broker 日志同 ID，`k60`→`k10`），`MQTT5_CONNACK_PARAMS executed=23 passed=23 failed=0`，证据 `docs/evidence/2027-01-01-mqtt5-connack-params/`（不使用桩）；只在显式 5.0 层，未接入 3.1.1/core/高层 |
| Server Keep Alive（0x13） | CONNACK | 已支持（0.7.24，M5.3 第十四段） | `protocol/connack_assignment_v5.mbt` 按 §3.2.2.3.14 实现：Two Byte Integer 0..65535（`encode_server_keep_alive` 越界精确错误、`decode_server_keep_alive` 截断/重复/未知 id 精确错误）；`ConnackAssignmentV5Properties` 固定顺序 0x12→0x13 编码；`session/connack_params_v5.mbt` 的 `ConnectParamsV5Session` 在 0x13 出现时覆盖请求 Keep Alive（`effective_keep_alive`/`ping_due_ms` 供保活定时，阈值与 core/keep_alive 半周期一致），缺席沿用本次 CONNECT 发送值，重连 CONNECT 沿用生效值；真实 Mosquitto 2.1.4 `max_keepalive 10` 上请求 Keep Alive=60 被 CONNACK 0x13=10 覆盖，重连以 k10 建立（broker 日志证实），第二次 CONNACK 无 0x13；白盒 9 条合计；只在显式 5.0 层，未接入 3.1.1/core/高层 |
| CONNACK 服务器能力/限制标志（0x24/0x25/0x28/0x29/0x2A，M5.3 第十五段） | 已支持（0.7.25） | `protocol/connack_capabilities_v5.mbt` 按 §3.2.2.3.4 / §3.2.2.3.5 / §3.2.2.3.11 / §3.2.2.3.12 / §3.2.2.3.13 实现五个 Byte 属性编解码与精确错误文本，`ConnackCapabilitiesV5Properties`、`encode_connack_capabilities_properties`（固定顺序 0x24→0x25→0x28→0x29→0x2A）、严格/混合属性段解析与 `decode_connack_capabilities_frame`；`session/connack_capabilities_v5.mbt` 的 `ConnackCapabilitiesV5` 出站策略判定（QoS 上限/retain/通配符/共享订阅/订阅标识符）；白盒 10 条（protocol 6 + session 4）；真实 Mosquitto 2.1.4 三个 profile 解码默认缺席、0x24=1 + 0x25=0、0x24=0 + 0x25=0，`MQTT5_CONNACK_CAPABILITIES executed=60 passed=57 skipped=3 failed=0`，证据 `docs/evidence/2027-01-01-mqtt5-connack-capabilities/`；0x28/0x29/0x2A 零值无配置项记 SKIP（白盒覆盖）；只在显式 5.0 层，未接入 3.1.1/core/高层 |
| DISCONNECT 带原因码与属性 | 已支持（0.7.26，M5.3 第十六段；旧 0.7.3/0.7.5 入口保留） | `protocol/disconnect_v5.mbt` 按 §3.14 / §3.14.2.1 表 3-10 / §3.14.2.2 / §4.11 实现 0xE0 5.0 编解码：RL=0 最小 `E0 00`、RL=1 仅原因码、RL≥2 带 Property Length + Properties；表 3-10 全部 29 个合法 Reason Code、发送方方向分类与精确错误；属性只允许 0x11 Session Expiry Interval、0x1C Server Reference、0x1F Reason String、0x26 User Property（可重复保序）；`encode_disconnect_at_level` / `decode_disconnect_at_level` level 4 只接受 `E0 00` 并拒绝 5.0 属性/非默认原因码；默认 `encode_disconnect()` 仍只产出 `0xE0 00`；旧的 `encode_disconnect_v5_with_session_expiry` / `decode_disconnect_v5_session_expiry` 行为不变；白盒 `protocol/disconnect_v5_test.mbt` 7 条；真实 Mosquitto 2.1.4 四个 profile + 本地 TCP 抓包逐字节断言 `MQTT5_DISCONNECT executed=65 passed=65 skipped=0 failed=0`，证据 `docs/evidence/2027-01-02-mqtt5-disconnect/`（不使用桩）；只在显式 5.0 层 |

## 二、属性逐项

| 属性 | 归属报文 | 状态 | 说明 |
| --- | --- | --- | --- |
| Session Expiry Interval（0x11） | CONNECT / CONNACK / DISCONNECT | 已支持（0.7.3，M5.3 第一段） | `protocol/session_expiry.mbt`：4 字节大端无符号秒数（0..4294967295）；`encode_session_expiry_interval` / `decode_session_expiry_interval`；CONNECT 用 `encode_connect_v5_with_session_expiry`，CONNACK 经 `decode_connack_at_level(…,5)` + 属性解码，DISCONNECT 用 `encode_disconnect_v5_with_session_expiry` / `decode_disconnect_v5_session_expiry`；白盒 `protocol/session_expiry_test.mbt`（10 条，含截断/重复/未知 id/非法范围精确错误文本）；桩真链路 `MQTT5_SESSION_EXPIRY executed=17 passed=17 failed=0`（`docs/evidence/2026-12-16-mqtt5-session-expiry/`，桩不是可互操作对端）。0.7.26 起 DISCONNECT 的 0x11 由 `protocol/disconnect_v5.mbt` 的 `DisconnectV5Properties.session_expiry_interval` / `decode_disconnect_properties` 支持（Server 不得发送 [MQTT-3.14.2-2]，CONNECT SEI=0 时 Client 不得设非零，白盒覆盖）；未验证真实 broker 的过期语义与跨断链恢复 |
| Server Reference（0x1C） | DISCONNECT（CONNACK 属性语义未做） | 已支持（DISCONNECT 场景，0.7.26，M5.3 第十六段） | `protocol/disconnect_v5.mbt` 按 §3.14.2.2.5 / §4.11 实现 UTF-8 Encoded String（最多一次，重复/截断/非法 UTF-8/NUL 精确错误）；`encode_server_reference` / `decode_server_reference` 与 `DisconnectV5Properties.server_reference`；仅 Server 可发送，且仅在 Reason Code 0x9C Use another server / 0x9D Server moved 时携带（`validate_disconnect_properties_for_sender` / `encode_disconnect_v5_for` / `decode_disconnect_v5_for`）；Client 探针不向真实 broker 发送，精确帧 `E0 08 9C 06 1C 00 03 62 61 6B` 与方向限制由白盒与本机编码断言覆盖；CONNACK 的 0x1C 语义仍未做 |
| Receive Maximum | CONNECT / CONNACK | 已支持（0.7.11，M5.3 第九段） | `protocol/flow_control.mbt` 按 §3.1.2.11.3 / §3.2.2.3.3 原文实现 0x21（Two Byte Integer 1..65535，重复或 0 是 Protocol Error，缺席默认 65,535，仅当前连接有效，不限制 QoS 0）：`encode_receive_maximum` / `decode_receive_maximum`（越界 0/65536、截断、重复、未知 id 精确错误文本）；`decode_flow_control_properties` / `decode_connect_flow_control` / `decode_connack_flow_control`（混合属性段只跳过已实现固定长度 0x11/0x19/0x22/0x27，不猜其它 id）与 `decode_connect_receive_maximum` / `decode_connack_receive_maximum`；`ConnectPacket.receive_maximum` 与 `with_receive_maximum`，`encode_connect_at_level(…,5)` 在 0x22 之后写 0x21（与 0x11/0x19/0x22 同帧顺序 0x11→0x19→0x22→0x21→0x27；默认 None 仍 0x00 与 0.7.10 逐字节相同，level 4 abort）；`FlowControlState` 分开保存本端/对端上限，`plan_outgoing_publish` 按对端 Receive Maximum 限制在途 QoS 1/2 PUBLISH（超限进入 FIFO 队列 `Queued` 不静默丢弃，QoS 0 不占配额，重复 packet id 拒绝），`on_puback` / `on_pubcomp` / `on_pubrec_error` 释放后 `drain_ready` 按原顺序继续发送，`set_peer_limits` 更新上限后重新计算；本端入站超限 `note_incoming_publish` 返回含 `0x93` 的明确错误（§3.3.4）。白盒 9 条（`protocol/flow_control_test.mbt`）；真实 Mosquitto 2.1.4 CONNACK 属性段 `22000a27001e8480210014` 解析出 0x21=20 与客户端打印及单属性解码器一致；本端 Receive Maximum=1 时 broker 只发第 1 条 QoS1，第 2/3 条等 PUBACK 后才发（`INFLIGHT_WINDOW timeout_ms=500 frames_before_ack=1 server_exceeded=false`、`SERVER_INFLIGHT observed_max_unacked=1 limit=1`，`docs/evidence/2026-12-18-flow-control/`，不使用桩）；向真实 broker 构造超发观察 0x93 断连未做（合规 broker 未超发，客户端侧守卫由白盒与示例演示） |
| Maximum Packet Size | CONNECT / CONNACK | 已支持（0.7.11，M5.3 第九段） | `protocol/flow_control.mbt` 按 §3.1.2.11.4 / §3.2.2.3.6 原文实现 0x27（Four Byte Integer 1..4294967295，重复或 0 是 Protocol Error，缺席不限制；报文大小是整个控制报文字节数 §2.1.4；`[MQTT-3.1.2-24]`/`[MQTT-3.1.2-25]`、`[MQTT-3.2.2-15]`）：`encode_maximum_packet_size` / `decode_maximum_packet_size`（0、截断、重复、未知 id 精确错误文本）；`ConnectPacket.maximum_packet_size` 与 `with_maximum_packet_size`，`encode_connect_at_level(…,5)` 在 0x21 之后写 0x27（默认 None 仍 0x00，level 4 abort）；`FlowControlState::check_outgoing_packet_size` 对超过对端上限的报文返回 `outgoing packet size N exceeds peer maximum packet size M` 且 `plan_outgoing_publish` 不发送、不占配额/不入队（`[MQTT-3.2.2-15]`）；`check_incoming_packet_size` 对超过本端声明上限的入站帧返回含 `0x95 packet too large` 的明确错误（`[MQTT-3.1.2-24]`）。白盒 9 条；真实 Mosquitto 2.1.4 CONNACK 0x27=2000000 与原始 `props_hex` 解析一致；构造 `size=2000138` 的超限 PUBLISH 被拒发（`OVERSIZE_REJECT limit=2000000 size=2000138 rejected=true`），broker `-v` 日志没有该主题，随后小 QoS0 仍可发（`docs/evidence/2026-12-18-flow-control/`，不使用桩）；向真实 broker 发超限帧观察 0x95 断连未构造（客户端侧已拒发），由白盒覆盖；CI 上对端若为 Mosquitto 2.0.x（不回 0x27），harness 把超尺寸拒发一项记 SKIP 并打印原因（0.7.12），不计入 passed |
| Topic Alias Maximum | CONNECT / CONNACK | 已支持（0.7.10，M5.3 第八段） | `protocol/topic_alias.mbt` 按 §3.1.2.11.5 / §3.2.2.3.8 原文实现 0x22（Two Byte Integer 0..65535，重复是 Protocol Error，缺席默认 0；`[MQTT-3.1.2-26]`/`[MQTT-3.1.2-27]` 与 `[MQTT-3.2.2-17]`/`[MQTT-3.2.2-18]`）：`encode_topic_alias_maximum` / `decode_topic_alias_maximum`（重复/截断/未知 id 精确错误文本）、`decode_leading_topic_alias_maximum(props)`（只读混合属性段首位 0x22，不猜后续未知属性长度）、`decode_connect_topic_alias_maximum(frame)` / `decode_connack_topic_alias_maximum(frame)`（单属性帧整帧取回，3.1.1 报 `connect topic alias maximum requires MQTT 5.0 (level 5), got 4`）；`ConnectPacket.topic_alias_maximum` 与 `with_topic_alias_maximum`，`encode_connect_at_level(…,5)` 写 0x22（与 0x11/0x19 同帧顺序 0x11→0x19→0x22；默认 None 仍 0x00，level 4 abort）；白盒 13 条（`protocol/topic_alias_test.mbt`）；真实 Mosquitto 2.1.4 上订阅方 0x22=5、发布方 0x22=3，CONNACK 首位 0x22=10 被读到（`docs/evidence/2026-12-18-topic-alias/`，不使用桩）；max=0 禁止别名与非法上限由白盒覆盖，未单独起真实 broker 验证 |
| Topic Alias | PUBLISH | 已支持（0.7.10，M5.3 第八段） | `protocol/topic_alias.mbt` 按 §3.3.2.3.4 / §3.3.2.1 原文实现 0x23（Two Byte Integer 1..65535，0 非法 `topic alias out of range: 0 (expected 1..65535)`，重复是 Protocol Error；`[MQTT-3.3.2-7]` 连接内有效、`[MQTT-3.3.2-8]` 禁止 0、`[MQTT-3.3.2-9]`..`[MQTT-3.3.2-12]` 双侧上限与独立映射）：`encode_topic_alias` / `decode_topic_alias`；`TopicAliasTable`（`plan_outgoing` 命中省略主题名 / 未命中带全名建立 / 到上限循环覆盖，`apply_incoming` 校验上限、首帧带名建立、仅别名还原、新主题名覆盖、未映射与空主题无别名报错）；`TopicAliasState` 分开维护 `client_to_server` 与 `server_to_client`；`PublishPacket.topic_alias` 与 `with_topic_alias`，`encode_publish_at_level(…,5)` 按 0x01→0x02→0x03→0x08→0x09→0x23→0x26 写属性，5.0 带别名时允许零长度主题名（否则 `publish: empty topic`），level 4 带别名 abort；`encode_publish_with_topic_alias` / `decode_publish_with_topic_alias` 状态化入口；白盒 13 条（`protocol/topic_alias_test.mbt`）；真实 Mosquitto 2.1.4 双向都有别名收发（客户端→服务端 4 帧还原 request/request/other/request；服务端→客户端 `wire_alias=1/1/2/1`，证据 `docs/evidence/2026-12-18-topic-alias/`，不使用桩）；非法别名、超上限与 max=0 的真实 broker 拒绝未构造，白盒覆盖 |
| User Property | 全部报文 | 部分支持（PUBLISH 与 Will 双侧；0.7.6 Will 侧、0.7.9 PUBLISH 侧，M5.3 第七段；0.7.17 起 PUBREC/PUBREL/PUBCOMP 侧，M5.3 第十一段；0.7.18 起 UNSUBSCRIBE/UNSUBACK 侧，M5.3 第十二段；其它报文仍无入口） | `protocol/will_properties.mbt` 编解码 Will Properties 的 0x26 UTF-8 string pair（可重复保序，白盒 16 条）；0.7.9 起 `protocol/publish_properties.mbt` 的 `encode_user_property` / `decode_user_properties` 与 `PublishPacket.user_properties`（`with_user_property` 追加保序）支持 PUBLISH 侧的 0x26（可重复且同名可重复、保序，白盒 13 条含 40 条顺序保持）；`encode_publish_at_level(…,5)` 写 0x26、`decode_publish_at_level(…,5)` 属性子集暴露字段；真实 Mosquitto 2.1.4 转发 5 条 User Property 顺序原样（`props_bytes=137`，证据 `docs/evidence/2026-12-18-publish-properties/`）。0.7.17 起 PUBREC/PUBREL/PUBCOMP 的 0x26 由 `protocol/qos2_v5.mbt` 的 `encode_qos2_ack_properties` / `decode_qos2_ack_properties` 与 `Qos2AckProperties.user_properties` 支持（可重复保序，白盒 `protocol/qos2_v5_test.mbt`）。0.7.18 起 UNSUBSCRIBE 与 UNSUBACK 的 0x26 由 `protocol/unsubscribe_v5.mbt` 的 `encode_unsubscribe_properties` / `decode_unsubscribe_properties` / `encode_unsuback_properties` / `decode_unsuback_properties` 与 `UnsubscribePacket.user_properties` / `UnsubackProperties.user_properties` 支持（可重复保序，白盒 `protocol/unsubscribe_v5_test.mbt`）；0.7.23 起 AUTH 的 0x26 由 `protocol/auth_v5.mbt` 的 `AuthV5Properties.user_properties` / `decode_auth_properties` 支持（可重复保序，白盒 `protocol/auth_v5_test.mbt`）；0.7.26 起 DISCONNECT 的 0x26 由 `protocol/disconnect_v5.mbt` 的 `DisconnectV5Properties.user_properties` / `decode_disconnect_properties` 支持（可重复保序，白盒 `protocol/disconnect_v5_test.mbt`）；CONNECT/CONNACK/SUBSCRIBE/PUBACK 等其它报文的 User Property 仍无键值对入口 |
| Reason String（0x1F） | PUBREC / PUBREL / PUBCOMP / UNSUBACK / AUTH | 部分支持（0.7.17 QoS 2 握手报文、0.7.18 UNSUBACK、0.7.23 AUTH，M5.3 第十一、十二、十三段） | `protocol/qos2_v5.mbt`：`encode_reason_string` / `decode_reason_string`（UTF-8 string，最多一次，重复是 Protocol Error；截断/非法 UTF-8/NUL/未知 id 精确错误文本）与 `decode_qos2_ack_properties` 混读 0x1F/0x26；白盒 `protocol/qos2_v5_test.mbt`；真实 Mosquitto 2.1.4 链路的 PUBREC/PUBREL/PUBCOMP 属性段实发为空（未下发 0x1F，示例与证据 README 如实记录），链路只验证握手帧。0.7.18 起 UNSUBACK 的 0x1F 由 `protocol/unsubscribe_v5.mbt` 的 `encode_unsuback_properties` / `decode_unsuback_properties` 支持（UTF-8 string，最多一次，重复是 Protocol Error；白盒 `protocol/unsubscribe_v5_test.mbt`），真实 Mosquitto 2.1.4 链路 UNSUBACK 未下发 0x1F（示例与 harness 记录 reason_string=absent）；0.7.23 起 AUTH 的 0x1F 由 `protocol/auth_v5.mbt` 的 `decode_auth_properties` 支持（UTF-8 string，最多一次，重复是 Protocol Error；白盒 `protocol/auth_v5_test.mbt`）；0.7.26 起 DISCONNECT 的 0x1F 由 `protocol/disconnect_v5.mbt` 的 `decode_disconnect_properties` 支持（UTF-8 string，最多一次，重复/截断/非法 UTF-8/NUL 精确错误；白盒 `protocol/disconnect_v5_test.mbt`）；CONNACK / PUBACK 等其它报文的 Reason String 仍无入口（属性段整段跳过/透传，不解释） |
| Subscription Identifier | SUBSCRIBE / PUBLISH | 已支持（0.7.5，M5.3 第三段） | `protocol/subscription_identifier.mbt`：属性 id 0x0B，最小 Variable Byte Integer，合法 1..268435455；`encode_subscription_identifier` / `decode_subscription_identifier`（SUBSCRIBE 最多一次）/ `decode_subscription_identifiers`（PUBLISH 可多条，按线上顺序保留）；拒绝 0、超界、非最小 varint、截断、超 4 字节、重复 0x0B 与未知 id（精确错误文本）；`SubscribePacket.subscription_identifier`（`with_subscription_identifier`）与 `PublishPacket.subscription_identifiers` 暴露给上层；5.0 SUBSCRIBE 带标识字节与不传时逐字节不变均有白盒（`protocol/subscription_identifier_test.mbt`，12 条，含选项+0x0B 同帧字节）；桩真链路 `MQTT5_SUBSCRIPTION_IDENTIFIER executed=28 passed=28 failed=0` 与 Mosquitto 2.1.4 最小往返退出码 0（`docs/evidence/2026-12-16-mqtt5-subscription-identifier/`，桩不是可互操作对端）。同 id 合并支持到「协议层按线上顺序保留、不去重；示例接受服务端 1 份或 2 份（桩合并为 1 份、Mosquitto 发 2 份各带 id=21）」这一层 |
| Request Response Information（0x19） | CONNECT | 已支持（0.7.8，M5.3 第六段） | `protocol/request_response.mbt`：1 字节 0/1；`encode_request_response_information` / `decode_request_response_information` 拒绝越界/截断/重复/未知 id（精确错误文本）；`decode_connect_request_response_information(frame)` 从完整 5.0 CONNECT 取回；`ConnectPacket.request_response_information` 与 `with_request_response_information`，`encode_connect_at_level(…,5)` 写 0x19 并与 0x11 同帧（默认 None 仍 0x00，level 4 abort）；白盒 `protocol/request_response_test.mbt`（18 条含本项）；真实 Mosquitto 2.1.4 接受带 0x19=1 的 5.0 CONNECT（p5），但不下发 0x1A（见下一行） |
| Response Information（0x1A） | CONNACK | 已支持（0.7.8，M5.3 第六段） | `protocol/request_response.mbt`：UTF-8 string，`encode_response_information` / `decode_response_information` 拒绝截断/重复/非法 UTF-8 与 NUL/未知 id；白盒构造 5.0 CONNACK 帧并解码 0x1A。真实 Mosquitto 2.1.4 的 CONNACK 属性段实发 11 字节 `22000a27001e8480210014`（0x22/0x27/0x21）**不含 0x1A**，客户端按设计报 `status=unparsed` 并打印原始字节；broker 不下发 Response Information 已如实记录，未在真实链路上验证 0x1A 回读 |
| Request Problem Information（0x17） | CONNECT | 已支持（0.7.16，M5.3 第十段） | `protocol/request_problem_information.mbt` 按 §3.1.2.11.7 原文实现（Byte 0/1，重复或非 0/1 是 Protocol Error，缺席默认 1，仅当前连接有效）：`encode_request_problem_information` / `decode_request_problem_information` / `decode_connect_request_problem_information` / `request_problem_information_default` / `request_problem_information_effective`（越界/截断/重复/未知 id 精确错误文本）；`ConnectPacket.request_problem_information` 与 `with_request_problem_information`，`encode_connect_at_level(…,5)` 在既有属性之后写 `0x17 0x00/0x01`（默认 None 与 0.7.15 逐字节相同，level 4 abort）；白盒 6 条（`protocol/request_problem_information_test.mbt`）；真实 Mosquitto 2.1.4 上 `scripts/check_mqtt5_request_problem_information.py` 订阅方 CONNECT 0x17=0、发布方 0x17=1，CONNACK 均接受并完成一次 QoS1 PUBLISH/PUBACK 往返，`MQTT5_REQUEST_PROBLEM_INFO executed=18 passed=18 failed=0`，证据 `docs/evidence/2026-12-31-request-problem-information/`（不使用桩）。**边界**：只证明 CONNECT 0x17=0/1 被接受与 QoS1 往返；broker 是否按 0 值抑制 Reason String/User Property 不可观测（示例打印 `BOUNDARY broker_problem_info_suppression=not-observable`），未宣称已覆盖；0 值语义只写注释与文档口径（`[MQTT-3.1.2-29]`、客户端收到按 0x82 断连） |
| Assigned Client Identifier（0x12） | CONNACK | 已支持（0.7.24，M5.3 第十四段） | `protocol/connack_assignment_v5.mbt` 按 §3.2.2.3.7 编解码与严格/混合属性段解析；`session/connack_params_v5.mbt` 的 `ConnectParamsV5Session` 要求空 ClientID 连接必须带非空分配值并采纳用于重连 CONNECT（非空 ClientID 收到 0x12 拒绝）；空/重复/截断/非法 UTF-8/NUL 精确错误；白盒 9 条合计；真实 Mosquitto 2.1.4 `max_keepalive 10` 验证空 ClientID 获得 `auto-...` 分配值且重连复用，`MQTT5_CONNACK_PARAMS executed=23 passed=23 failed=0`，证据 `docs/evidence/2027-01-01-mqtt5-connack-params/`（不使用桩）；只在显式 5.0 层，未接入 3.1.1/core/高层 |
| Server Keep Alive（0x13） | CONNACK | 已支持（0.7.24，M5.3 第十四段） | `protocol/connack_assignment_v5.mbt` 按 §3.2.2.3.14 编解码（0..65535，重复/截断/越界精确错误）；`ConnectParamsV5Session` 在 0x13 出现时覆盖请求 Keep Alive 并暴露 `effective_keep_alive`/`ping_due_ms`，重连 CONNECT 沿用生效值；真实 Mosquitto 2.1.4 上请求 Keep Alive=60 被 0x13=10 覆盖，重连以 k10 建立（broker 日志），第二次 CONNACK 无 0x13；证据 `docs/evidence/2027-01-01-mqtt5-connack-params/`；只在显式 5.0 层，未接入 3.1.1/core/高层 |
| Maximum QoS（0x24） | CONNACK | 已支持（0.7.25，M5.3 第十五段） | `protocol/connack_capabilities_v5.mbt` 按 §3.2.2.3.4 实现 Byte 0/1（拒绝 2：`maximum qos out of range: 2 (expected 0..1)`；重复/截断/未知 id 精确错误）；缺席默认 2；`encode_maximum_qos` / `decode_maximum_qos`、`maximum_qos_default` / `maximum_qos_effective`、`ConnackCapabilitiesV5Properties.maximum_qos`；`session/connack_capabilities_v5.mbt` 的 `ConnackCapabilitiesV5::check_publish_qos` 拒绝超过上限的 QoS（`publish qos N exceeds server maximum qos M`）；真实 Mosquitto 2.1.4 `max_qos 1` / `max_qos 0` 构造 0x24=1/0 并验证策略拒绝，证据 `docs/evidence/2027-01-01-mqtt5-connack-capabilities/` |
| Retain Available（0x25） | CONNACK | 已支持（0.7.25，M5.3 第十五段） | `protocol/connack_capabilities_v5.mbt` 按 §3.2.2.3.5 实现 Byte 0/1（重复/非 0-1/截断/未知 id 精确错误），缺席默认支持；`encode_retain_available` / `decode_retain_available`；`session/connack_capabilities_v5.mbt` 的 `check_publish_retain` 在 0 时拒绝 RETAIN=1（`retain not supported: server retain available=0`）；真实 Mosquitto 2.1.4 `retain_available false` 构造 0x25=0，证据 `docs/evidence/2027-01-01-mqtt5-connack-capabilities/` |
| Wildcard Subscription Available（0x28） | CONNACK | 已支持（0.7.25，M5.3 第十五段） | `protocol/connack_capabilities_v5.mbt` 按 §3.2.2.3.11 实现 Byte 0/1（重复/非 0-1/截断/未知 id 精确错误），缺席默认支持；`encode_wildcard_subscription_available` / `decode_wildcard_subscription_available`；`session/connack_capabilities_v5.mbt` 的 `check_wildcard_subscription` 拒绝含 `+`/`#` 的订阅过滤器（`wildcard subscription not supported: server wildcard subscription available=0`）；真实 Mosquitto 2.1.4 无法构造 0x28=0（候选配置键报 `Unknown configuration variable`，harness 记 SKIP），由白盒 `protocol/connack_capabilities_v5_test.mbt` / `session/connack_capabilities_v5_test.mbt` 覆盖 |
| Subscription Identifiers Available（0x29） | CONNACK | 已支持（0.7.25，M5.3 第十五段） | `protocol/connack_capabilities_v5.mbt` 按 §3.2.2.3.12 实现 Byte 0/1（重复/非 0-1/截断/未知 id 精确错误），缺席默认支持；`encode_subscription_identifier_available` / `decode_subscription_identifier_available`；`session/connack_capabilities_v5.mbt` 的 `check_subscription_identifier` 在 0 时拒绝携带订阅标识符（`subscription identifier not supported: server subscription identifier available=0`）；真实 Mosquitto 2.1.4 无法构造 0x29=0（候选配置键报 `Unknown configuration variable`，harness 记 SKIP），由白盒覆盖 |
| Shared Subscription Available（0x2A） | CONNACK | 已支持（0.7.25，M5.3 第十五段） | `protocol/connack_capabilities_v5.mbt` 按 §3.2.2.3.13 实现 Byte 0/1（重复/非 0-1/截断/未知 id 精确错误），缺席默认支持；`encode_shared_subscription_available` / `decode_shared_subscription_available`；`session/connack_capabilities_v5.mbt` 的 `check_shared_subscription` 拒绝 `$share/` 前缀（`shared subscription not supported: server shared subscription available=0`）；仅能力标志与策略，共享订阅路由语义本身仍待补；真实 Mosquitto 2.1.4 无法构造 0x2A=0（候选配置键报 `Unknown configuration variable`，harness 记 SKIP），由白盒覆盖 |
| Authentication Method / Data | CONNECT / CONNACK / AUTH | 已支持（0.7.23，M5.3 第十三段） | `protocol/auth_v5.mbt` 的 `encode_authentication_method` / `decode_auth_properties` / `decode_connection_authentication_properties` / `decode_connack_authentication_properties` / `decode_connect_authentication_properties`；`ConnectPacket.authentication_method` / `authentication_data` 与 `with_authentication_method` / `with_authentication_data`，5.0 CONNECT 在既有属性之后按 0x15→0x16 写入（默认 None 字节不变，level 4 abort，data 缺 method abort）；AUTH 报文 0x15 必须出现一次；白盒 `protocol/auth_v5_test.mbt` 7 条 + `session/auth_v5_test.mbt` 4 条；真实 Mosquitto 2.1.4 默认对 0x15/0x16 回 CONNACK 0x8C 并断连；完整交换由 `--v5-auth` 测试夹具验证（桩不是可互操作对端），`MQTT5_AUTH executed=38 passed=38 failed=0`，证据 `docs/evidence/2026-12-31-mqtt5-auth/` |
| Will Delay Interval | Will Properties | 已支持（0.7.6，M5.3 第四段） | `protocol/will_properties.mbt` 编解码 0x18（4 字节大端秒数 0..4294967295），`ConnectPacket.with_will_properties` 写入 5.0 CONNECT Will Properties，`decode_connect_will_properties` 从整帧取回；白盒 16 条（`protocol/will_properties_test.mbt`）。**真实 Mosquitto 2.1.4 两段实测**（无桩，`scripts/check_mqtt5_will_delay.py`）：Will Delay=3s、Session Expiry=60、非干净断开后收到遗嘱 `elapsed_ms=3025`（直接跑）/`3030`（harness）；断开后约 1s 同 clientId Clean Start=0 重连，`session_present=true`，5000ms 超时窗口内 `frames=0`（`waited_ms=5007/5002`）；证据 `docs/evidence/2026-12-16-mqtt5-will-delay/`。**Mosquitto 2.1.4 计时按整秒量化**：不对齐秒边界时实测 2169/2615ms（提前 <1s），示例只把关闭动作对齐到秒边界后 3025/3030ms；harness 下界 2950ms（3000ms 减 50ms 调度/测量容差），未放宽到接受立即投递，精确 elapsed_ms 原样记录 |
| Payload Format Indicator | PUBLISH / Will | 已支持（PUBLISH 与 Will 双侧；0.7.6 Will 侧、0.7.9 PUBLISH 侧，M5.3 第七段） | Will Properties 里 `protocol/will_properties.mbt` 编解码 0..1 并拒绝越界；0.7.9 起 PUBLISH 侧 `protocol/publish_properties.mbt` 的 `encode_payload_format_indicator` / `decode_payload_format_indicator` 按 §3.3.2.3.2 接受 0/1、其它值按协议错误拒绝（`payload format indicator out of range: N (expected 0..1)`，截断/重复/未知 id 精确错误文本）；`PublishPacket.payload_format_indicator` 与 `with_payload_format_indicator`，`encode_publish_at_level(…,5)` 写 0x01（默认 None 仍 0x00，level 4 abort），`decode_publish_at_level(…,5)` 属性子集 0x01/0x02/0x03/0x08/0x09/0x0B/0x26 暴露字段；白盒 13 条（`protocol/publish_properties_test.mbt`）；真实 Mosquitto 2.1.4 转发 `0x01=1` 原样到达（`props_bytes=137`，证据 `docs/evidence/2026-12-18-publish-properties/`）。`[MQTT-3.3.2-4]` 服务端转发 MUST 原样带出；本库不替应用校验载荷字节与 0x01=1 的一致性 |
| Message Expiry Interval | PUBLISH | 已支持（0.7.7，M5.3 第五段） | `protocol/message_expiry.mbt`：持久化属性 0x02（4 字节大端无符号秒数 0..4294967295）；`encode_message_expiry_interval(seconds : UInt32)` 与 `decode_message_expiry_interval(props)`（拒绝截断/重复/未知 id 精确错误文本）；`PublishPacket.message_expiry_interval : UInt32` 默认 0 表示不过期（编码不写属性；缺失/0 均不过期）与 `with_message_expiry_interval(seconds)`；`encode_publish_at_level(…,5)` 非零写 0x02，默认 0 仍空属性 0x00（与 0.7.6 逐字节相同），level 4 非零 abort；`decode_publish_at_level(…,5)` 暴露值并支持 0x02+0x0B 同帧。§3.3.2.4 无专用 reason code：`message_expiry_expired(seconds, elapsed_seconds)` / `PublishPacket::is_expired` / `PublishPacket::message_expiry_drop_reason`（到期返回 `message expiry interval elapsed`），调用方在本地等待 ≥ 剩余寿命时不投递并记日志；本仓无 5.0 本地缓存队列（高层仍 3.1.1）。白盒 11 条（`protocol/message_expiry_test.mbt`）。**真实 Mosquitto 2.1.4 属性读写**（无桩，`scripts/check_mqtt5_message_expiry.py`）：发布 0x02=120 与缺失两条，订阅端回读 120（`props_bytes=5`）与 0（`props_bytes=0`），`MQTT5_MESSAGE_EXPIRY executed=15 passed=15 failed=0`，证据 `docs/evidence/2026-12-17-message-expiry/`。**只验证属性写入与回读**；broker 端过期丢弃未构造，本地过期/未过期/缺失判定由白盒与示例 `examples/live_mqtt5_message_expiry` 覆盖 |
| Content Type | PUBLISH / Will | 已支持（PUBLISH 与 Will 双侧；0.7.6 Will 侧、0.7.9 PUBLISH 侧，M5.3 第七段） | Will Properties 的 0x03 UTF-8 string 编码/解码（截断、非法 UTF-8 精确错误文本）；0.7.9 起 PUBLISH 侧 `protocol/publish_properties.mbt` 的 `encode_content_type` / `decode_content_type`（UTF-8 string 符合 §1.5.4，截断/非法 UTF-8/NUL/重复 `duplicate content type property`/未知 id 精确错误文本）；`PublishPacket.content_type` 与 `with_content_type`，`encode_publish_at_level(…,5)` 写 0x03（默认 None 仍 0x00，level 4 abort），`decode_publish_at_level(…,5)` 属性子集暴露字段；白盒 13 条；真实 Mosquitto 2.1.4 转发 `application/json;charset=utf-8` 原样到达（`props_bytes=137`，证据 `docs/evidence/2026-12-18-publish-properties/`）。§3.3.2.3.9 `[MQTT-3.3.2-19]`/`[MQTT-3.3.2-20]` |
| Response Topic | PUBLISH / Will | 已支持（0.7.6 Will 侧；0.7.8 PUBLISH 侧，M5.3 第六段） | Will Properties 与 PUBLISH 共用 0x08：`protocol/will_properties.mbt` 与 `protocol/request_response.mbt` 均校验合法 topic name（拒绝通配符 `+`/`#`、空串与 NUL）并编解码；`PublishPacket.response_topic` 与 `with_response_topic`，`encode_publish_at_level(…,5)` 写 0x08（默认 None 仍 0x00，level 4 abort），`decode_publish_at_level(…,5)` 属性子集 0x02/0x0B/0x08/0x09 暴露字段；白盒 18 条（`protocol/request_response_test.mbt`）；真实 Mosquitto 2.1.4 转发 0x08 原样到达（`props_bytes=36`），证据 `docs/evidence/2026-12-17-request-response/` |
| Correlation Data | PUBLISH / Will | 已支持（0.7.6 Will 侧；0.7.8 PUBLISH 侧，M5.3 第六段） | Will Properties 与 PUBLISH 共用 0x09：`encode_correlation_data` / `decode_correlation_data`（binary data，拒绝超长/截断/重复/未知 id），`PublishPacket.correlation_data` 与 `with_correlation_data`；`encode_publish_at_level(…,5)` 写 0x09、`decode_publish_at_level(…,5)` 属性子集暴露字段（与 0x02/0x08/0x0B 同帧）；真实 Mosquitto 2.1.4 转发 `CA FE 01 02` 原样到达（`props_bytes=36`），证据 `docs/evidence/2026-12-17-request-response/` |
| Subscription Options（No Local / Retain As Published / Retain Handling） | SUBSCRIBE | 已支持（0.7.4，M5.3 第二段） | `protocol/subscribe_options.mbt`：No Local 位 `0x04`、Retain As Published 位 `0x08`、Retain Handling 位 4-5（0/1/2）进入 SUBSCRIBE 载荷的 1 字节选项；`subscription_options_byte` / `decode_subscription_options` 拒绝保留位、QoS=3、RH=3（精确错误文本）；属性式 id `0x04`/`0x08`/`0x09` 的 `encode_subscribe_option_property` / `decode_subscribe_option_properties` 拒绝长度不是 1、重复/未知 id 与越界值；`retain_handling_allows_retained`（RH 0/1/2）与 `retain_flag_on_forward`（RAP）客户端判定；白盒 `protocol/subscribe_options_test.mbt`（13 条，含不传选项与 0.7.3 逐字节一致）；桩真链路 `MQTT5_SUBSCRIBE_OPTIONS executed=30 passed=30 failed=0` 与 Mosquitto 2.1.4 最小往返退出码 0（`docs/evidence/2026-12-16-mqtt5-subscribe-options/`，桩不是可互操作对端）。**No Local 仅编码侧支持，语义由对端处理** |
| Shared Subscription（`$share/<group>/<topic>`） | SUBSCRIBE | 未支持 | 过滤器按 3.1.1 规则校验；`$share/...` 不会被当成共享订阅语义处理 |

## 三、能证明「支持到哪」的自动检查

不靠自述，跑下面这些就能核对：

- `protocol/version_test.mbt`：`protocol_level_name(5)` 必须是 `Some("MQTT 5.0")`，而
  `is_mqtt_311_level(5)` 必须是 `false`（对外受支持版本仍只 3.1.1）；
- `protocol/mqtt5_test.mbt`：Properties Length 边界（0 / 127 / 128 / 四字节 / 超长 / 截断）、
  跳读与透传字节不变、`decode_connack_at_level(…, 5)` 的返回码与属性透传、0x84 降级判版；
- `protocol/session_expiry_test.mbt`（10 条）：0x11 编码边界（0/60/0x01020304/0xFFFFFFFF）、
  负数与 >0xFFFFFFFF 精确错误文本、缺席返回 None 与往返、截断（got 3 / got 0）、重复、
  未知属性 id 0x21、CONNECT/CONNACK/DISCONNECT 字节级断言与旧 3.1.1 不变；
- `protocol/subscribe_options_test.mbt`（13 条）：选项字节往返、保留位/QoS=3/RH=3 精确
  错误、属性式接口长度不是 1 / 越界 / 重复 / 未知 id、带选项的 5.0 SUBSCRIBE 字节、
  不传选项与 0.7.3 逐字节一致、RH 0/1/2 与 RAP 判定矩阵；
- `protocol/subscription_identifier_test.mbt`（12 条）：0x0B varint 边界（1/127/128/16384/
  268435455）、0 与超界/超 4 字节/截断/非最小 varint/重复精确错误文本、PUBLISH 多 id
  顺序、SUBSCRIBE 带 id 的完整字节与不传 id 的 4/5 级别逐字节不变、选项+0x0B 同帧字节、
  PUBLISH 解码暴露 ids、reason code 14 条白名单与未知码保留原始数值分类 Unknown；
- `protocol/will_properties_test.mbt`（16 条）：六项白名单（0x18/0x01/0x03/0x08/0x09/0x26）
  字节级编码与往返解码、User Property 多条保序、未知属性原样进 `unknown_raw` 不猜、各类
  截断/非法 UTF-8/非法 topic/越界/重复精确错误文本、5.0 CONNECT 带 Will Properties 字节与
  `decode_connect_will_properties` 整帧取回、3.1.1/无遗嘱拒绝、默认空 Will Properties 仍 0x00；
- `protocol/message_expiry_test.mbt`（11 条）：0x02 编码边界（0/1/120/0x01020304/0xFFFFFFFF）、
  缺席返回 None 与往返、截断/重复/未知 id 精确错误文本、PUBLISH 5.0 带 0x02 字节与默认不变、
  接收暴露属性值、0x02+0x0B 同帧、过期/未过期/缺失三条本地投递判定、with_packet_id/with_dup
  保留；
- `protocol/request_response_test.mbt`（18 条）：0x19 编码边界（0/1/越界 -1/2）与缺席/往返、
  截断/重复/未知 id 精确错误文本、CONNECT 5.0 带 0x19 的完整字节与默认不变、与 0x11 同帧、
  `decode_connect_request_response_information` 整帧取回；0x1A UTF-8 编码/往返/空串/NUL 与
  截断/重复/非法 UTF-8/未知 id；0x08 Response Topic 往返/通配符 `+`/`#`/NUL/截断/重复/未知 id；
  0x09 Correlation Data 往返/空二进制/超长字节/截断/重复/未知 id；CONNACK 5.0 帧解码 0x1A 与
  缺席；PUBLISH 5.0 带 0x08/0x09 的完整字节、往返、0x02+0x08+0x09+0x0B 同帧、默认 3.1.1/5.0
  字节不变、畸形属性拒绝、with_packet_id/with_dup 保留；
- `protocol/publish_properties_test.mbt`（13 条）：0x01 编码边界（0/1/越界 -1/2/255）与
  缺席/往返/截断/重复/未知 id；0x03 UTF-8 往返/空串/NUL/截断/非法 UTF-8/重复/未知 id；
  0x26 键值对编码/空键值/可重复保序/40 条顺序保持/截断/非法 UTF-8/NUL/未知 id；PUBLISH
  5.0 带三项属性的完整字节与往返、0x01+0x02+0x03+0x08+0x09+0x0B+0x26 七项同帧（含交错
  顺序与两条同名 0x26）、重复 0x01/0x03 与非法帧拒绝、默认 3.1.1/5.0 字节不变、
  with_packet_id/with_dup 保留新字段；
- `protocol/topic_alias_test.mbt`（13 条）：0x22 编码边界（0/1/5/10/65535）与越界
  精确错误、重复/截断/未知 id、混合属性段首位 0x22 读取、CONNECT 5.0 带 0x22 与
  0x11/0x19 同帧字节及默认不变、CONNACK 5.0 解码 0x22（含混合段白盒）、0x23 编码
  边界（0 非法/1/65535）与重复/越界拒绝、PUBLISH 5.0 带 0x23 的完整字节与仅别名帧、
  零长度主题无别名拒绝（5.0 与 3.1.1 字节）、0x01+0x02+0x03+0x08+0x09+0x23+0x26
  同帧、映射表建立/复用/覆盖与双向独立、`with_packet_id`/`with_dup` 保留；
- `protocol/flow_control_test.mbt`（9 条）：0x21/0x27 编码边界（1/256/65535 与
  1/2000000/0xFFFFFFFF）与 0 值/越界/截断/重复/未知 id 精确错误；CONNECT 5.0 带
  0x21/0x27 与 0x19/0x22 同帧字节及默认 0x00 不变；CONNACK 混合属性段
  `22000a27001e8480210014` 解码 0x21=20/0x27=2000000；缺省语义（65535/不限制）；
  出站配额上限 2 时第 3 条排队、QoS 0 不占配额、重复 packet id 拒绝、PUBACK 释放后
  `drain_ready` 继续发送；QoS 2 的 PUBREC>=0x80/PUBCOMP 释放与对端上限更新后重新
  计算；出站超尺寸精确边界（等于上限允许、超 1 字节明确拒绝且不入队/不占状态）；
  入站 Receive Maximum 0x93 与入站 Maximum Packet Size 0x95 检查；
- `protocol/qos2_v5_test.mbt`（9 条）：PUBREC/PUBREL/PUBCOMP 默认与 reason/属性编码字节、RL=2/3/属性长度形态解码、Reason Code 合法值表与越界/非法值精确错误文本、0x1F Reason String（最多一次）与 0x26 User Property（可重复保序）编解码、截断/重复/未知 id/非法 UTF-8/NUL 精确错误文本、level 4 逐字节不变且拒绝 5.0 字段；`session/qos2_v5_test.mbt`（8 条）：出站 PUBLISH→PUBREC→PUBREL→PUBCOMP 全流程、重复 PUBREC/PUBCOMP 幂等、PUBREC 0x87/0x91 释放 packet id 且不发 PUBREL、PUBCOMP 0x92 终结并释放、packet id 分配/在途冲突拒绝/完成或拒绝后复用、DUP=1 重发与 PUBREL 后拒绝重发 PUBLISH、入站只交付一次/重复 PUBLISH 只回 PUBREC/重复 PUBREL 回 PUBCOMP 0x92、非成功 PUBREC 拒绝后按新消息处理、编解码往返联动；
- `protocol/unsubscribe_v5_test.mbt`（9 条）：level 5 UNSUBSCRIBE/UNSUBACK 字节与 0x26 往返、level 4 identity（与旧编码逐字节相同）、多过滤器与重复 User Property、空列表/非法过滤器/bad packet id、decode 畸形精确文本、0x0B 拒绝（含帧内）、UNSUBACK 原因码表 3-9 与编码、UNSUBACK 属性往返与重复/未知/截断错误、level 4 不变且 level 5 拒绝 RL=2/RL=3 与截断属性；
- `python scripts/check_mqtt5_session_expiry.py`：对 `scripts/stub_broker_311.py --v5-session-expiry`
  跑 5.0 CONNECT(0x11=60) → CONNACK 回显 → QoS1 往返 → DISCONNECT(0x11=60)
  （`MQTT5_SESSION_EXPIRY executed=17 … failed=0`）；`python scripts/check_mqtt5_subscribe_options.py`：
  对 `--v5-subscribe-options` 桩跑 RH 0/1/2、重订 RH1 与 RAP 0/1 转发
  （`MQTT5_SUBSCRIBE_OPTIONS executed=30 … failed=0`，另有 Mosquitto 2.1.4 最小往返
  `docs/evidence/2026-12-16-mqtt5-subscribe-options/04-mosquitto-minimal.log` 退出码 0）；
  `python scripts/check_mqtt5_subscription_identifier.py`：对 `--v5-subscription-identifier`
  桩跑单订阅 id=7、多订阅不同 id=11/12、重叠过滤器同 id=21、无 id 与 DISCONNECT 0x00 分类
  （`MQTT5_SUBSCRIPTION_IDENTIFIER executed=28 … failed=0`，另有 Mosquitto 2.1.4 最小往返
  `docs/evidence/2026-12-16-mqtt5-subscription-identifier/04-mosquitto-minimal.log` 退出码 0）；
  `python scripts/check_mqtt5_fallback.py`：对只认级别 4 的桩 broker 跑 5 → 0x84 → 4
  重连往返（`MQTT5_FALLBACK executed=19 … failed=0`）；`python scripts/check_mqtt5_interop.py`：
  对真实 Mosquitto 跑 3.1.1 与 5.0 两级别往返（`MQTT5_INTEROP executed=23 … failed=0`）；
  `python scripts/check_mqtt5_will_delay.py`：对**真实 Mosquitto 2.1.4**（不用桩）跑
  Will Delay=3s 延迟投递与 3s 内同 clientId 重连取消（`MQTT5_WILL_DELAY executed=18 …
  failed=0`，含精确 `MEASURED will_delay_elapsed_ms=3030`）；
  `python scripts/check_mqtt5_message_expiry.py`：对**真实 Mosquitto 2.1.4**（不用桩）跑
  PUBLISH 0x02=120 与缺失值时订阅端回读（`MQTT5_MESSAGE_EXPIRY executed=15 … failed=0`）；
  `python scripts/check_mqtt5_request_response.py`：对**真实 Mosquitto 2.1.4**（不用桩）跑
  带 0x19=1 的 5.0 CONNECT 与 CONNACK 回读（broker 实发 0x22/0x27/0x21，不含 0x1A，客户端
  如实报 `status=unparsed`）、带 0x08/0x09 的 PUBLISH 经 broker 转发后订阅端原样读回
  （`MQTT5_REQUEST_RESPONSE executed=17 … failed=0`）；
  `python scripts/check_mqtt5_publish_properties.py`：对**真实 Mosquitto 2.1.4**（不用桩）跑
  5.0 PUBLISH 带 0x01=1、0x03 与 5 条 0x26（含同名重复固定顺序），并与 0x08/0x09 同帧，
  订阅端原样读回（`props_bytes=137`，顺序 `trace-id=abc-123|seq=1|color=red|seq=2|color=blue`），
  无属性 PUBLISH `props_bytes=0`（`MQTT5_PUBLISH_PROPS executed=14 … failed=0`）；
 - `python scripts/check_mqtt5_topic_alias.py`：对**真实 Mosquitto 2.1.4**（不用桩）跑
  `examples/live_mqtt5_topic_alias`：双方 5.0 CONNECT 带 0x22（订阅方 5、发布方 3），
  CONNACK 首位 0x22=10；客户端→服务端按映射表发送 4 帧（建立 alias 1 → 仅别名 →
  建立 alias 2 → 复用 alias 1），订阅端还原主题 `restored_topics_exact=true`；
  服务端→客户端 Mosquitto 2.1.4 实际下发别名（`wire_alias=1/1/2/1`、
  `wire_topic_omitted=false/true/false/true`、`props_bytes=3`，
  `SERVER_TO_CLIENT_ALIAS observed=true`）（`MQTT5_TOPIC_ALIAS executed=20 … failed=0`）；
- `python scripts/check_mqtt5_flow_control.py`：对**真实 Mosquitto 2.1.4**（不用桩）跑
  `examples/live_mqtt5_flow_control`：CONNACK 属性段 `22000a27001e8480210014` 解析
  0x21=20/0x27=2000000 与客户端打印一致；订阅方本端 Receive Maximum=1，broker 把
  第 2/3 条 QoS1 节流到 PUBACK 之后再发（500ms 窗口 `frames_before_ack=1
  server_exceeded=false`、`SERVER_INFLIGHT observed_max_unacked=1 limit=1`）；超尺寸
  PUBLISH（`size=2000138` > `limit=2000000`）被 `plan_outgoing_publish` 拒发且 broker
  日志无该主题，随后小 QoS0 仍可发（`MQTT5_FLOW_CONTROL executed=28 … failed=0`）；
 `python scripts/check_mqtt5_qos2.py`：对**真实 Mosquitto 2.1.4**（不用桩）跑 `examples/live_mqtt5_qos2`：
 订阅方与发布方 5.0 CONNECT，订阅方以 QoS 2 订阅；第 1 次往返（发布方 packet_id=1）走
 PUBLISH→PUBREC→PUBREL→PUBCOMP，发布方在 PUBREL 后再发一帧重复 PUBREL（broker 回两帧
 PUBCOMP，第二帧状态机幂等 `Ignored`），第 2 次复用 packet_id=1 再走四步握手（broker 转发
 给订阅方时按自身连接分配 `m1`→`m2`）（`MQTT5_QOS2 executed=37 passed=37 failed=0`，退出码 0）；
- `python scripts/check_mqtt5_unsubscribe.py`：对**真实 Mosquitto 2.1.4**（不用桩）跑 `examples/live_mqtt5_unsubscribe`：订阅方与发布方 5.0 CONNECT，订阅 `moon/mqtt5/unsubscribe/#` 并收一次 QoS1 PUBLISH；带 0x26 User Property `trace=unsub-2` 的 UNSUBSCRIBE（packet_id=2）获 UNSUBACK `0x00`；发布方再发一帧后订阅方 500ms 内未收到（`NO_DELIVERY_AFTER_UNSUBSCRIBE timeout_ms=500 received=false`，发布方 PUBACK reason `0x10`）；对从未订阅的 `moon/mqtt5/unsubscribe/never-subscribed` 发 UNSUBSCRIBE（packet_id=3）获 UNSUBACK 实测 `0x11`（harness 只校验 reason 属于表 3-9 并把实测值写入 detail，不预设）；随后 DISCONNECT（`MQTT5_UNSUBSCRIBE executed=27 passed=27 failed=0`，退出码 0）；
 上述 harness 与 will delay/message expiry/request response/publish properties/topic alias/flow control/request problem information/QoS 2/unsubscribe step 已接进 CI 的 `mqtt5-interop` job；
- `moon test --target native` 里 `protocol` 包的用例：默认 `encode_connect` 仍是级别 4、
  默认 `encode_subscribe` 与 0.7.3 逐字节一致；
- 全仓检索 `reason_string` 只在 `protocol/qos2_v5.mbt`（PUBREC/PUBREL/PUBCOMP 的 0x1F，M5.3 第十一段）、`protocol/qos2_v5_test.mbt`、`protocol/unsubscribe_v5.mbt`（UNSUBACK 的 0x1F，M5.3 第十二段）、`protocol/unsubscribe_v5_test.mbt`、相关示例与 harness 中命中，其它报文仍无 Reason String 入口；`topic_alias` 只在 `protocol/topic_alias.mbt` /
  `protocol/topic_alias_test.mbt`、`protocol/connect.mbt` / `protocol/publish.mbt` /
  `protocol/message_expiry.mbt` / `protocol/publish_properties.mbt` 的接线、示例与 harness
  中出现（属性常量 0x22/0x23），`flow_control` 只在 `protocol/flow_control.mbt` /
  `protocol/flow_control_test.mbt`、`protocol/connect.mbt` 的字段与编码接线、示例与
  harness 中出现（属性常量 0x21/0x27），`session_expiry` 只在
  `protocol/session_expiry.mbt` / `protocol/session_expiry_test.mbt` 与示例、桩脚本、
  harness 中出现（属性常量 0x11），`subscribe_options` 只在
  `protocol/subscribe_options.mbt` / `protocol/subscribe_options_test.mbt` 与示例、桩脚本、
  harness 中出现，`subscription_identifier` 只在
  `protocol/subscription_identifier.mbt` / `protocol/subscription_identifier_test.mbt`、
  `protocol/subscribe.mbt` / `protocol/publish.mbt` 的字段与示例、桩脚本、harness 中出现
  （属性常量 0x0B），`reason_codes` 只在 `protocol/reason_codes.mbt` 与白盒中出现（14 条
  白名单），`will_properties` 只在 `protocol/will_properties.mbt` /
  `protocol/will_properties_test.mbt`、`protocol/connect.mbt` / `protocol/session_expiry.mbt`
  的接线与示例、harness 中出现（Will Properties 白名单 0x18/0x01/0x03/0x08/0x09/0x26），
  `message_expiry` 只在 `protocol/message_expiry.mbt` / `protocol/message_expiry_test.mbt`、
  `protocol/publish.mbt` 的字段与编码解码、示例与 harness 中出现（属性常量 0x02），
  `request_response` 只在 `protocol/request_response.mbt` / `protocol/request_response_test.mbt`、
  `protocol/connect.mbt` / `protocol/publish.mbt` / `protocol/message_expiry.mbt` 的接线、示例与
  harness 中出现（属性常量 0x19/0x1A/0x08/0x09），`publish_properties` 只在
  `protocol/publish_properties.mbt` / `protocol/publish_properties_test.mbt`、
  `protocol/publish.mbt` / `protocol/message_expiry.mbt` 的接线、示例与 harness 中出现
  （属性常量 0x01/0x03/0x26），
  `unsubscribe_v5` 只在 `protocol/unsubscribe_v5.mbt` / `protocol/unsubscribe_v5_test.mbt`、`protocol/subscribe.mbt` 的字段与示例、harness 中出现（属性常量 0x26/0x1F 与 UNSUBACK 表 3-9 原因码），
  `properties.mbt` 仍只有长度/跳过/透传函数。

## 四、对端发来 5.0 帧会怎样

分两条路径说：

- 按级别入口（`decode_*_at_level(…, 5)`，M5.1/M5.2 新增）：能读 5.0 的 CONNACK / SUBACK /
  PUBLISH / PUBACK 四种帧，属性段跳过并透传；原因码 CONNACK 判版映射 0 与 132，0.7.5 起
  `protocol/reason_codes.mbt` 对 14 条白名单按语境分类，其余未建表（M5.3）。
  0.7.3 起 `decode_session_expiry_interval` 只从属性原始字节里解释 0x11，遇到其它 id 明确报错；
  `decode_disconnect_v5_session_expiry` 读 5.0 DISCONNECT 的 reason + 0x11（旧入口保留）；0.7.26 起 `decode_disconnect_v5` / `decode_disconnect_at_level` 解释完整 DISCONNECT（0x11/0x1C/0x1F/0x26、表 3-10 29 个原因码与发送方方向校验）。
  0.7.4 起 `decode_subscription_options` 校验 SUBSCRIBE 选项字节（保留位/QoS=3/RH=3 报错），
  `decode_subscribe_option_properties` 校验属性式 id 0x04/0x08/0x09（长度/重复/未知/越界报错）。
  0.7.5 起 `decode_publish_at_level(…, 5)` 在属性段以 0x0B 开头时用
  `decode_subscription_identifiers` 严格解析并填入 `PublishPacket.subscription_identifiers`
  （其它不透明属性段仍透传）；`encode_subscribe_at_level(…, 5)` 可写 0x0B。
  0.7.6 起 5.0 CONNECT 的 Will Properties 可写白名单六项并由
  `decode_connect_will_properties(frame)` 从整帧取回；白名单外属性原样进 `unknown_raw` 不猜。
  0.7.7 起 5.0 PUBLISH 可写/读 0x02 Message Expiry Interval（属性段 0x02/0x0B 子集，
  首位其它不透明 id 仍透传），`PublishPacket.message_expiry_interval` 暴露值；本地等待
  判定用 `message_expiry_expired` / `is_expired` / `message_expiry_drop_reason`（不投递并记
  `message expiry interval elapsed`），高层 3.1.1 路径不变。
  0.7.8 起 CONNECT 0x19 可写并由 `decode_connect_request_response_information(frame)` 取回；
  CONNACK 0x1A 走属性解码器 `decode_response_information(props)`（单属性解析器拒绝未知首 id，
  不猜长度）；PUBLISH 属性段 0x02/0x0B/0x08/0x09 子集解析并暴露 `response_topic` 与
  `correlation_data`，首位其它不透明 id 仍透传。
  0.7.9 起 PUBLISH 属性段 0x01/0x02/0x03/0x08/0x09/0x0B/0x26 子集解析并暴露
  `payload_format_indicator` / `content_type` / `user_properties`（0x26 可重复且保序，
  重复 0x01/0x03 按协议拒绝），首位其它不透明 id 仍透传；单属性解码器
  `decode_payload_format_indicator` / `decode_content_type` / `decode_user_properties`
  只认自身 id、拒绝未知 id 不猜长度。
  0.7.10 起 CONNECT 0x22 可写并由 `decode_connect_topic_alias_maximum(frame)` 取回，
  CONNACK 首位 0x22 由 `decode_leading_topic_alias_maximum(props)` 读（单属性
  `decode_topic_alias_maximum` / `decode_connack_topic_alias_maximum` 拒绝混合段未知尾 id）；
  PUBLISH 属性段子集含 0x23，零长度主题名必须带 0x23（`decode_publish_with_topic_alias`
  结合映射表还原）。
  0.7.11 起 CONNECT 0x21/0x27 可写并由 `decode_connect_flow_control(frame)` 取回，
  CONNACK 0x21/0x27 走 `decode_connack_flow_control(frame)`（混合段只跳过已实现固定长度
  0x11/0x19/0x22，不猜其它；单属性解码器只认自身 id）；`FlowControlState` 用于发送配额/
  排队、出站超尺寸拒发与入站 Receive Maximum/尺寸检查。
  0.7.17 起 `decode_pubrec_at_level` / `decode_pubrel_at_level` / `decode_pubcomp_at_level` 可按 5.0
  解码 PUBREC/PUBREL/PUBCOMP（RL=2/3/属性、Reason Code 合法值表、0x1F/0x26 属性，精确错误文本）；
  `session/qos2_v5.mbt` 的 `Qos2V5Session` 为 5.0 路径出站/入站状态机。
  0.7.18 起 `decode_unsubscribe_at_level` / `decode_unsuback_at_level` 可按 5.0 解码 UNSUBSCRIBE/UNSUBACK（UNSUBSCRIBE 属性只认 0x26、UNSUBACK 原因码表 3-9 与 0x1F/0x26 属性，精确错误文本），`encode_unsubscribe_at_level` / `encode_unsuback_at_level` 写 5.0 帧；level 4 走旧布局。0.7.24 起 `decode_connack_assignment_properties` / `decode_connack_assignment_mixed` / `decode_connack_assignment_frame` 从 CONNACK 属性段解释 0x12 Assigned Client Identifier 与 0x13 Server Keep Alive（严格解析只认这两项，混合段只跳过既有 0x11/0x19/0x21/0x22/0x27，其它 id 报错），`ConnectPacket::with_client_id` 提供重连包构造接缝。0.7.25 起 `decode_connack_capabilities_properties` / `decode_connack_capabilities_mixed` / `decode_connack_capabilities_frame` 从 CONNACK 属性段解释 0x24/0x25/0x28/0x29/0x2A（严格解析只认这五项，混合段额外跳过既有 0x11/0x19/0x21/0x22/0x27 与 0x12/0x13，其它 id 报错），`protocol/connack_assignment_v5.mbt` 与 `protocol/flow_control.mbt` 的混合跳过表同步加入五项。0.7.26 起 `encode_disconnect_v5` / `decode_disconnect_v5` / `encode_disconnect_at_level` / `decode_disconnect_at_level` / `*_for` 解释完整 0xE0：RL=0/1/≥2 形态、表 3-10 全部 29 个原因码与发送方方向、0x11/0x1C/0x1F/0x26 属性，level 4 只接受 `E0 00`。
- 3.1.1 入口（`decode_connack`、`decode_packet`、`decode_publish` 等默认路径，级别 4）：
  仍按 3.1.1 布局读，对端发来 5.0 帧可能错位或报错，不承诺兼容。

这一点在 [`MQTT5_SCOPE.md`](./MQTT5_SCOPE.md) 与 README 的边界段是同一口径，没有第二种说法。

## 五、这些「未支持」怎么归口

上表未支持的条目按 ROADMAP 的里程碑归口，状态都是**待补**（不是永久不做）：

- **M5.1 版本协商**（**2026-12-15 已落地**）：CONNECT 级别可配、按 CONNACK 判版、
  `protocol_level_name` 补 5.0；第一节的「CONNECT 协议级别 = 5」属这一段。
- **M5.2 Properties 框架**（**2026-12-15 已落地**）：属性长度读取 / 跳过 / 透传，只搬字节、
  不解释具体属性；第一节的「Properties 长度框架」属这一段。
- **M5.3 原因码表、逐条属性落地、AUTH、DISCONNECT 原因码、订阅与会话语义**（第一段
  Session Expiry Interval 于 **2026-12-16 随 0.7.3 已落地**、第二段 Subscription Options 于
  **2026-12-16 随 0.7.4 已落地**、第三段 Subscription Identifier 与 14 条 reason code 增量
  白名单于 **2026-12-16 随 0.7.5 已落地**、第四段 Will Properties 六项白名单与 Will Delay
  于 **2026-12-16 随 0.7.6 已落地**、第五段 Message Expiry Interval 于 **2026-12-17 随
  0.7.7 已落地**、第六段请求/响应属性 0x19/0x1A/0x08/0x09 于 **2026-12-17 随 0.7.8 已落地**、
  第七段 PUBLISH 属性 0x01/0x03/0x26 于 **2026-12-18 随 0.7.9 已落地**、第八段 Topic
  Alias Maximum 0x22 / Topic Alias 0x23 于 **2026-12-18 随 0.7.10 已落地**、第九段
  Receive Maximum 0x21 / Maximum Packet Size 0x27 于 **2026-12-18 随 0.7.11 已落地**、第十段
  Request Problem Information 0x17 于 **2026-12-31 随 0.7.16 已落地**、第十一段 5.0 路径 QoS 2 于 **2026-12-31 随 0.7.17 已落地**、第十二段 MQTT 5.0 UNSUBSCRIBE / UNSUBACK 于 **2026-12-31 随 0.7.18 已落地**、第十三段 MQTT 5.0 AUTH 与增强认证于 **2026-12-31 随 0.7.23 已落地**、第十四段 MQTT 5.0 CONNACK Assigned Client Identifier / Server Keep Alive 于 **2027-01-01 0.7.24已落地**、第十五段 CONNACK 服务器能力/限制标志 0x24/0x25/0x28/0x29/0x2A 于 **2027-01-01 0.7.25已落地**、第十六段 MQTT 5.0 DISCONNECT 完整语义（0xE0、29 个原因码、0x11/0x1C/0x1F/0x26）于 **2027-01-02 0.7.26已落地**，其余待补）：
  第二节 Session Expiry Interval、Message Expiry Interval、Subscription Identifier、
  Subscription Options、Will Delay Interval、Request Response Information、Response Information、
  Response Topic（PUBLISH 与 Will 侧）、Correlation Data（PUBLISH 与 Will 侧）、Payload Format
  Indicator（PUBLISH 与 Will 双侧）、Content Type（PUBLISH 与 Will 双侧）、User Property
  （PUBLISH 与 Will 双侧）、Topic Alias Maximum、Topic Alias、Receive Maximum、Maximum
  Packet Size、Request Problem Information、0x1F Reason String 与 0x26 User Property（PUBREC/PUBREL/PUBCOMP）、UNSUBSCRIBE 0x26 User Property 与 UNSUBACK 0x1F Reason String / 0x26 User Property（0.7.18 第十二段）、AUTH 0x15/0x16/0x1F/0x26 与增强认证（0.7.23 第十三段）、CONNACK 0x12/0x13（0.7.24 第十四段）、CONNACK 0x24/0x25/0x28/0x29/0x2A（0.7.25 第十五段）、DISCONNECT 0x11/0x1C/0x1F/0x26（0.7.26 第十六段）各行属对应已落地段；其余属性
  （其余报文的 Reason String 与 User Property、CONNACK Server Reference
  等）、白名单之外的原因码、
  共享订阅路由语义等仍待补（CONNACK 0x2A 仅提供能力标志）。Message Expiry 仅验证属性写入与回读，
  broker 端过期丢弃未构造；本地过期判定由白盒与示例覆盖。请求/响应属性只验证了 mosquitto
  2.1.4 转发 0x08/0x09 原样到达与 CONNACK 回读（broker 不下发 0x1A 已如实记录），未构造订阅端
  按 Response Topic 回发响应的完整应用层往返；PUBLISH 0x01/0x03/0x26 只验证了真实 Mosquitto
  2.1.4 转发三项与 5 条 User Property 顺序原样到达，未向真实 broker 发送非法属性值观察断连、
  未验证 broker 对 0x01=1 非法载荷的校验（§3.3.2.3.2 只规定 MAY 校验），白盒覆盖协议错误
  拒绝。Topic Alias Maximum/Topic Alias 在真实 Mosquitto 2.1.4 上双向都有别名收发（服务端→客户端下发属 broker 行为，harness 只核对与实测一致），非法场景与 max=0 的真实 broker 拒绝未构造，由白盒覆盖。Receive Maximum/Maximum Packet Size 在真实 Mosquitto 2.1.4 上验证 CONNACK 两项解析、小 Receive Maximum 节流与超尺寸出站拒发；未向真实 broker 构造 0x93/0x95 断连（合规 broker 未超发、本库客户端侧已拒发），由白盒与示例覆盖。Request Problem Information 在真实 Mosquitto 2.1.4 上验证 CONNECT 0x17=0/1 被接受与 QoS1 往返，broker 是否按 0 值抑制 Reason String/User Property 不可观测，未构造真实断连/抑制观测，由白盒覆盖协议错误。5.0 QoS 2 在真实 Mosquitto 2.1.4 上验证两次 QoS 2 往返（含重复 PUBREL 与 packet_id 复用），broker 内部去重表/packet id 生命周期/重传策略不可观测，未宣称覆盖。MQTT 5.0 UNSUBSCRIBE / UNSUBACK 在真实 Mosquitto 2.1.4 上验证带 0x26 的 UNSUBSCRIBE、退订后再发布 500ms 内无投递与未订阅主题 UNSUBACK 实测 0x11（不预设该值），broker 内部订阅状态表不可观测（示例打印 BOUNDARY 行），未宣称覆盖。MQTT 5.0 AUTH 在真实 Mosquitto 2.1.4 默认配置上只观察到 CONNACK 0x8C Bad authentication method 并断连（不伪造成功）；完整 AUTH 0x18/0x19/0x00 交换由 `scripts/stub_broker_311.py --v5-auth` 测试夹具验证（桩不是可互操作对端），无真实增强认证插件对端，认证算法语义与 broker 认证插件不在本仓范围，AUTH 未接入 `decode_packet` 与 3.1.1/core/高层路径。CONNACK 0x12/0x13（0.7.24）在真实 Mosquitto 2.1.4 `max_keepalive 10` 上验证空 ClientID 获得分配值、0x13=10 覆盖请求 Keep Alive=60 并在重连以分配 ID 与 Keep Alive=10 建立（broker 日志两次同一分配 ID、`k60`→`k10`，第二次 CONNACK 无 0x12/0x13）；畸形/重复/拒绝/阶段错误由白盒覆盖；只在显式 5.0 层，未接入 3.1.1/core/高层。CONNACK 服务器能力/限制标志（0.7.25 第十五段）在真实 Mosquitto 2.1.4 上验证 0x24/0x25 的出现与 0/1 取值及能力属性缺席默认语义；0x28/0x29/0x2A 的 0 值在 Mosquitto 2.1.4 无配置项（候选键均报 `Unknown configuration variable`），harness 如实记 SKIP 并由白盒覆盖；其余策略拒绝分支由白盒覆盖；只在显式 5.0 层，未接入 3.1.1/core/高层，策略由调用方执行。DISCONNECT 完整语义（0.7.26 第十六段）在真实 Mosquitto 2.1.4 上以四个 profile 验证 `E0 00`、`E0 01 04`、`E0 07 00 05 11 0000001E`、`E0 1B 00 19 ...` 被接受并正常关闭连接（`Received DISCONNECT from` / `disconnected.` / 无 protocol error），且通过本地 TCP 透明抓包转发器对客户端→broker 线上字节逐帧精确断言（非桩对端）；broker 内部是否记录/执行原因码或属性不可观测（示例打印 BOUNDARY 行），未宣称覆盖；0x1C Server Reference 帧仅 Server 在 0x9C/0x9D 时发送，Client 探针不向真实 broker 发送，由白盒与本机编码断言覆盖；只在显式 5.0 层，未接入 3.1.1/core/高层。全量 reason code 与全量属性的一次性铺开仍是永久不做项。

里程碑编号的定义在 [`ROADMAP.md`](../ROADMAP.md) 的「里程碑编号」节，本文只引用；
每一步的验收判据见 [`MQTT5_SCOPE.md`](./MQTT5_SCOPE.md)。**永久不做**项是
「5.0 全量 reason code 一次性铺开」与「5.0 全量属性一次性铺开」（ROADMAP「不做」段）。
已落地的 M5.1/M5.2 只表示「按级别编解码与属性跳读框架可用」，**不等于 5.0 属性语义
已支持**；那部分仍待 M5.3。
