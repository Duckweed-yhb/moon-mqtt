# MQTT 5.0 扩展边界（M5.1 / M5.2 已落地，M5.3 第一、二段已落地、其余待补）

`moon-mqtt` 默认的协议版本仍是 MQTT 3.1.1（CONNECT 协议级别 4，`protocol/version.mbt`
的 `MQTT_311_LEVEL`），**对外报为受支持的协议版本也只有 3.1.1**。0.7.0 起按本文件的
顺序落地了前两段：**M5.1 版本协商**与**M5.2 Properties 框架**；0.7.3 起落地 **M5.3
第一段 Session Expiry Interval（0x11）**；0.7.4 起落地 **M5.3 第二段 SUBSCRIBE 订阅选项**
（No Local / Retain As Published / Retain Handling）；**M5.3 其余未做**（原因码表、
其余属性语义、AUTH、共享订阅等）。

对外状态只有三态（已支持 / 待补（带 M 号）/ 永久不做）：M5.1 与 M5.2 已落地并有真实
对端证据（Mosquitto 2.1.4，见 `docs/evidence/2026-12-15-mqtt5-properties/`），M5.3 的
Session Expiry Interval 与 SUBSCRIBE 订阅选项已有白盒 + 桩真链路证据（桩是测试夹具，
不是可互操作对端；订阅选项另有 Mosquitto 2.1.4 最小往返），M5.3 其余项是**待补**；
唯一列为永久不做的是「5.0 全量 reason code 一次性铺开」。
M5.1 / M5.2 / M5.3 的编号定义在 [`ROADMAP.md`](../ROADMAP.md) 的「里程碑编号」节。

## 当前状态（2026-12-17，0.7.4）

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
  载荷的选项字节支持 No Local / Retain As Published / Retain Handling。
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
  `docs/evidence/2026-12-17-mqtt5-subscribe-options/`（含 Mosquitto 2.1.4 最小往返退出码 0；
  桩不是可互操作对端）。
- **其余尚未做（M5.3）**：5.0 原因码只有 CONNACK 的 0 与 132 两个映射；SUBACK 里 ≥0x80 的原因
  只统一当作「被拒」；PUBACK 的 reason 原样返回不解释；AUTH 报文、0x11 与订阅选项之外的
  属性语义、共享订阅、Will Delay 等全部未做。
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

### 1. Properties（属性长度 + 属性列表）—— 框架已落地（M5.2），0x11 语义已落地（M5.3 第一段）

5.0 在 CONNECT、PUBLISH、SUBSCRIBE、SUBACK、UNSUBSCRIBE、UNSUBACK、DISCONNECT、AUTH 等
报文的可变头之后插入 2 字节（变长）Properties Length 与属性列表。

M5.2 只做「长度读取 / 跳过 / 透传」的通用框架，并把它接进了上面列出的几种报文的按级别
编解码；0.7.3 起 M5.3 第一段只解释 Session Expiry Interval（0x11）一个属性，逐个属性的
其余解释仍待 M5.3。`decode_session_expiry_interval` 遇到 0x11 之外的 id 明确报错，不猜长度。

### 2. Reason Code 扩展 —— 只有 CONNACK 两个码（M5.1 判版用）

PUBACK、PUBREC、PUBREL、PUBCOMP、SUBACK、UNSUBACK、CONNACK 的返回码从 3.1.1 的单字节
结果扩展为带原因码的结构，5.0 新增大量可恢复/不可恢复原因码。现有 `ConnectReturnCode` 与
SUBACK 码表保留 3.1.1 子集；5.0 侧只映射了用于判版的 0x00 与 0x84，全表建表属 M5.3。

### 3. 报文与订阅语义变化 —— 除 Session Expiry 与订阅选项外未做（M5.3）

- Session Expiry Interval（0x11）：**已做（0.7.3 第一段）**，见上面当前状态；
- SUBSCRIBE 订阅选项（No Local / Retain As Published / Retain Handling）：**已做（0.7.4
  第二段）**，见上面当前状态（No Local 仅编码，语义由对端处理）；
- 共享订阅：`$share/<group>/<topic>` 过滤器；
- Subscription Identifier：订阅级标识，随 PUBLISH 回传；
- Topic Alias：用短别名替代长主题名；
- Flow Control：Receive Maximum、发送/接收配额；
- Will Delay、Message Expiry、Reason String、Server Keep Alive；
- 新增 AUTH 报文（5.0 把类型 15 从保留位启用）；
- DISCONNECT 携带原因码与属性（0x11 之外的属性与其它原因码未做）。

## 向后兼容边界（仍然成立）

- 除 Session Expiry Interval（0x11，M5.3 第一段）与 SUBSCRIBE 订阅选项（M5.3 第二段）
  外不解释、不生成具体 5.0 属性/选项；0x11 只按 4 字节大端无符号秒数处理，订阅选项只按
  标准 1 字节选项字段与其属性式 id 处理。
- 不修改现有 3.1.1 报文的帧布局与公开 API 签名：`encode_connect`、`decode_connack`、
  `encode_publish`、`decode_publish`、`encode_subscribe`、`decode_suback`、
  `decode_packet_id` 等原有入口的签名与 3.1.1 输出一字节不变；5.0 走 `*_at_level` 新入口。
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
3. **M5.3 原因码表**（待补）：扩展 PUBACK/PUBREC/PUBREL/PUBCOMP/SUBACK/UNSUBACK/CONNACK 的
   5.0 原因码，保留 3.1.1 子集映射。
4. **M5.3 单属性落地**（第一段完成）：2026-12-16 随 0.7.3 落地 Session Expiry Interval
   （0x11，CONNECT/CONNACK/DISCONNECT，白盒 10 条 + 桩真链路）；其它属性（Topic Alias、
   Message Expiry、User Property、Will Delay 等）仍待补，按实际场景逐个接入、独立回归。
5. **M5.3 订阅与会话特性**（第二段完成）：2026-12-17 随 0.7.4 落地 SUBSCRIBE 订阅选项
   （No Local / RAP / Retain Handling，白盒 13 条 + 桩真链路 + Mosquitto 2.1.4 最小往返；
   No Local 仅编码，语义由对端处理）；共享订阅、Subscription Identifier 等仍待补
   （Session Expiry Interval 的 0x11 编解码已随第 4 段落，跨断链会话恢复语义仍不在本仓范围）。

## 非目标

本周期仍不实现完整 MQTT 5.0：不把 5.0 属性语义塞进 3.1.1 编解码；不承诺 3.1.1 客户端
对 5.0 对端帧的兼容；不做 5.0 全量 reason code 的一次性铺开（永久不做）。5.0 相关结论以
后续版本 CHANGELOG 与四后端实测为准。
