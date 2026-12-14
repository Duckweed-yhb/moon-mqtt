# MQTT 5.0 覆盖度盘点

本仓只实现 MQTT 3.1.1（CONNECT 协议级别 = 4，`protocol/version.mbt` 的
`MQTT_311_LEVEL`）。本文把 5.0 的属性与语义逐项列出来，写明**当前是否支持**、
不支持时的证据在哪，代替「5.0 未实现」这种一句话。设计取舍与分期顺序见
[`MQTT5_SCOPE.md`](./MQTT5_SCOPE.md)；本文只做覆盖度盘点。

判定口径：**已支持**＝有实现代码 + 自动测试或真实链路证据；**未支持**＝没有入口，
并给出「为什么能这么说」的可核对位置。全部条目在本轮（2026-12-13）核对过。

本表用词与对外的三态只做一种对应：本表的「未支持」= README 三态里的**待补**（带
M5.x 里程碑号，见第五节），不是永久不做；本表不另立第四种状态。

## 一、协议版本与报文骨架

| 项 | 状态 | 证据 |
| --- | --- | --- |
| CONNECT 协议级别 = 5 | 未支持 | `protocol/connect.mbt` 编码固定写 `MQTT_311_LEVEL`（= 4）；`protocol_level_name(5)` 返回 `None`，`protocol/version_test.mbt` 有断言 |
| 5.0 的 Properties 段（可变头里的属性长度 + 属性列表） | 未支持 | 仓库内没有任何 properties 编解码入口（`protocol/` 无相关类型与函数） |
| 5.0 原因码（PUBACK/PUBREC/PUBREL/PUBCOMP/SUBACK/UNSUBACK/CONNACK 的原因码表） | 未支持 | 现只有 3.1.1 的 `ConnectReturnCode` / `SubAckCode` 子集 |
| AUTH 报文（类型 15） | 未支持 | 解码侧只认 3.1.1 报文类型；15 不在表内 |
| DISCONNECT 带原因码与属性 | 未支持 | `encode_disconnect()` 只产出 `0xE0 0x00` |

## 二、属性逐项

| 属性 | 归属报文 | 状态 | 说明 |
| --- | --- | --- | --- |
| Session Expiry Interval | CONNECT / CONNACK / DISCONNECT | 未支持 | 3.1.1 用 Clean Session 单比特表达；无秒级过期语义 |
| Receive Maximum | CONNECT / CONNACK | 未支持 | 无流控配额，发送侧不做在途上限 |
| Maximum Packet Size | CONNECT / CONNACK | 未支持 | 只有帧长上限（`core` 的 frame limit），不是协议协商值 |
| Topic Alias Maximum | CONNECT / CONNACK | 未支持 | — |
| Topic Alias | PUBLISH | 未支持 | 主题名始终整串编码，无别名映射表 |
| User Property | 全部报文 | 未支持 | 无键值对透传入口 |
| Reason String | CONNACK / PUBACK 等 | 未支持 | 错误原因只在本进程内以 `Err(String)` 表达，不上线 |
| Subscription Identifier | SUBSCRIBE / PUBLISH | 未支持 | 订阅表只记 filter + QoS |
| Request Response Information | CONNECT | 未支持 | — |
| Request Problem Information | CONNECT | 未支持 | — |
| Assigned Client Identifier | CONNACK | 未支持 | 客户端 id 由调用方给定 |
| Server Keep Alive | CONNACK | 未支持 | Keep Alive 只取调用方配置 |
| Authentication Method / Data | CONNECT / CONNACK / AUTH | 未支持 | 认证靠 TLS 客户端证书或 broker 侧配置 |
| Will Delay Interval | Will Properties | 未支持 | Will 在断链时立即投递（3.1.1 语义） |
| Payload Format Indicator | PUBLISH / Will | 未支持 | 载荷按 `Array[Int32]` 原样搬运，不解释格式 |
| Message Expiry Interval | PUBLISH | 未支持 | 无逐消息过期 |
| Content Type | PUBLISH | 未支持 | — |
| Response Topic | PUBLISH / Will | 未支持 | — |
| Correlation Data | PUBLISH | 未支持 | — |
| Subscription Options（No Local / Retain As Published / Retain Handling） | SUBSCRIBE | 未支持 | 订阅只带 QoS |
| Shared Subscription（`$share/<group>/<topic>`） | SUBSCRIBE | 未支持 | 过滤器按 3.1.1 规则校验；`$share/...` 不会被当成共享订阅语义处理 |

## 三、能证明「未支持」的自动检查

不靠自述，跑下面这些就能核对：

- `protocol/version_test.mbt`：`protocol_level_name(5)` 必须是 `None`；
- `moon test --target native` 里 `protocol` 包的用例：CONNECT 编码结果是级别 4；
- 全仓检索 `Properties` / `topic_alias` / `reason_string` / `subscription_identifier`
  在 `protocol/`、`session/`、`core/`、`client/`、`async/` 下**没有实现命中**。

## 四、对端发来 5.0 帧会怎样

不承诺兼容：解码器按 3.1.1 布局读，可能错位或报错。这一点在
[`MQTT5_SCOPE.md`](./MQTT5_SCOPE.md) 与 README 的边界段是同一口径，没有第二种说法。

## 五、这些「未支持」怎么归口

上表「未支持」的条目全部按 ROADMAP 的里程碑分成三段，状态都是**待补**（不是永久不做）：

- **M5.1**：报文骨架里的版本协商——CONNECT 级别可配置、按 CONNACK 原因码判版、
  `protocol_level_name` 补 5.0；第一节的「CONNECT 协议级别 = 5」在这一段。
- **M5.2**：Properties 框架（属性长度读取 / 跳过 / 透传），只搬字节、不解释具体属性；
  第一节的「Properties 段」与第二节全部属性表的入口都依赖它。
- **M5.3**：原因码表、逐条属性落地、AUTH 与 DISCONNECT 原因码、订阅与会话语义
  （Session Expiry、共享订阅、Subscription Identifier 等）。

里程碑编号的定义在 [`ROADMAP.md`](../ROADMAP.md) 的「里程碑编号」节，本文只引用；
每一步的验收判据见 [`MQTT5_SCOPE.md`](./MQTT5_SCOPE.md)。唯一列为**永久不做**的是
「5.0 全量 reason code 一次性铺开」（ROADMAP「不做」段）。本轮**不**新增 5.0 代码，
也不把这些条目写成「已支持」。
