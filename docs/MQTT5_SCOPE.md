# MQTT 5.0 扩展边界（设计稿：未实现，分阶段编号 M5.1 → M5.3）

当前 `moon-mqtt` 只实现 MQTT 3.1.1。本文划定 5.0 扩展的最小边界：哪些位置将来接、按什么顺序接、本周期明确不做什么。协议版本锚点集中在 `protocol/version.mbt`，3.1.1 级别常量为 `MQTT_311_LEVEL`，`protocol_level_name(5)` 返回 `None`——5.0 在落地前不会被当成受支持版本对外上报。

对外状态只有三态（已支持 / 待补（带 M 号）/ 永久不做）：5.0 除了「全量 reason code 一次性铺开」列为永久不做，其余全部是**待补**；M5.1 / M5.2 / M5.3 的编号定义在 [`ROADMAP.md`](../ROADMAP.md) 的「里程碑编号」节，本文只给接入顺序与验收判据，不另起一套阶段名。

## 当前状态

- CONNECT 可变头协议级别固定为 4（MQTT 3.1.1），编码路径见 `protocol/connect.mbt`。
- 入站解码只认 3.1.1 报文布局：CONNACK、PUBLISH、PUBACK/PUBREC/PUBREL/PUBCOMP、SUBACK、UNSUBACK、PINGRESP。
- 5.0 专属报文与字段（Properties、原因码表、共享订阅、Topic Alias 等）在解码侧没有入口；若对端发来 5.0 帧，解码器按 3.1.1 布局读取，可能错位或拒绝，行为不做承诺。

## 5.0 相对 3.1.1 的结构差异（后续接入点）

### 1. Properties（属性长度 + 属性列表）

5.0 在 CONNECT、PUBLISH、SUBSCRIBE、SUBACK、UNSUBSCRIBE、UNSUBACK、DISCONNECT、AUTH 等报文的可变头之后插入：

- 2 字节（变长）Properties Length；
- 按属性标识符编码的属性列表（用户属性、Topic Alias、Message Expiry、Content Type、Subscription Identifier、Session Expiry、Will Delay 等）。

接入时需要先有一个「跳过/透传 Properties」的通用框架，再逐个属性落地；不能在 3.1.1 解码器里直接按固定偏移读字段。

### 2. Reason Code 扩展

PUBACK、PUBREC、PUBREL、PUBCOMP、SUBACK、UNSUBACK、CONNACK 的返回码从 3.1.1 的单字节结果扩展为带原因码的结构，5.0 新增大量可恢复/不可恢复原因码。现有 `ConnectReturnCode` 与 SUBACK 码表需要保留 3.1.1 子集，再叠加 5.0 码表。

### 3. 报文与订阅语义变化

- 共享订阅：`$share/<group>/<topic>` 过滤器；
- Subscription Identifier：订阅级标识，随 PUBLISH 回传；
- Topic Alias：用短别名替代长主题名；
- Flow Control：Receive Maximum、发送/接收配额；
- Will Delay、Message Expiry、Reason String、Server Keep Alive；
- 新增 AUTH 报文（5.0 把类型 15 从保留位启用）；
- DISCONNECT 携带原因码与属性。

## 向后兼容边界（本周期不做）

- 不解析、不生成 5.0 Properties；不引入 5.0 专属公开类型。
- 不修改现有 3.1.1 报文的帧布局与公开 API 签名；3.1.1 用户代码不需要随 5.0 改动迁移。
- 不实现 5.0 握手协商：客户端不主动发级别 5，也不自动把 3.1.1 会话升级到 5.0。
- 版本探测接口对未实现级别返回 `None`，上层不能据此宣称支持 5.0。

## 分期接入判据

启动 5.0 工作前，先满足 ROADMAP 既有前提：3.1.1 会话恢复 E2E、可靠性与延迟/内存基线完成。之后按下列顺序推进，每一步都配四后端回归，不一次性铺开：

1. **M5.1 版本协商探测**：CONNECT 级别可配置，按 CONNACK 原因码判断 broker 支持的版本；`protocol_level_name` 补全 5.0 名称映射。
2. **M5.2 Properties 框架**：先实现 Properties Length 的读取、跳过与透传，不解释具体属性；确保 3.1.1 帧路径不受影响。
3. **M5.3 原因码表**：扩展 PUBACK/PUBREC/PUBREL/PUBCOMP/SUBACK/UNSUBACK/CONNACK 的 5.0 原因码，保留 3.1.1 子集映射。
4. **M5.3 单属性落地**：按实际场景逐个接入 Topic Alias、Message Expiry、用户属性等，每个属性独立提交、独立回归。
5. **M5.3 订阅与会话特性**：共享订阅、Subscription Identifier、Session Expiry 等最后评估。

## 非目标

本周期不实现完整 MQTT 5.0；不把 5.0 字段塞进 3.1.1 编解码；不承诺对端 5.0 帧的兼容性。5.0 相关结论以后续版本 CHANGELOG 与四后端实测为准。
