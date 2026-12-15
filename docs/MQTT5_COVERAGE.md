# MQTT 5.0 覆盖度盘点

本仓默认只实现 MQTT 3.1.1（CONNECT 协议级别 = 4，`protocol/version.mbt` 的
`MQTT_311_LEVEL`）；0.7.0 起 M5.1（版本协商）与 M5.2（Properties 长度跳读/透传框架）
已落地，5.0 可按级别编解码，但**属性语义与原因码表（M5.3）未支持**。本文把 5.0 的属性与语义
逐项列出来，写明**当前是否支持**、不支持时的证据在哪，代替「5.0 未实现」这种一句话。
设计取舍与分期顺序见 [`MQTT5_SCOPE.md`](./MQTT5_SCOPE.md)；本文只做覆盖度盘点。

判定口径：**已支持**＝有实现代码 + 自动测试或真实链路证据；**未支持**＝没有入口，
并给出「为什么能这么说」的可核对位置。全部条目在本轮（2026-12-16）核对过。

本表用词与对外的三态只做一种对应：本表的「未支持」= README 三态里的**待补**（带
M5.x 里程碑号，见第五节），不是永久不做；本表不另立第四种状态。

## 一、协议版本与报文骨架

| 项 | 状态 | 证据 |
| --- | --- | --- |
| CONNECT 协议级别 = 5（M5.1） | 已支持（0.7.0） | `protocol/connect.mbt` 的 `encode_connect_at_level(pkt, level)` 可写 4 或 5，`decode_connack_at_level(data, level)` 按级别解 CONNACK，`negotiate_protocol_level` 按 CONNACK 判版；`protocol_level_name(5)` 返回 `Some("MQTT 5.0")`，`protocol/version_test.mbt` 与 `protocol/mqtt5_test.mbt` 有断言；真实 Mosquitto 2.1.4 上一轮 5.0 会话退出码 0（`docs/evidence/2026-12-15-mqtt5-properties/`）；降级（发 5 收 0x84 → 退回 4 → 重连走通）有白盒与对 `scripts/stub_broker_311.py`（只认级别 4 的测试桩，**不是可互操作对端**）的真链路（`docs/evidence/2026-12-16-mqtt5-fallback/`）。默认入口 `encode_connect` 仍写 4，高层客户端仍只发 3.1.1 |
| 5.0 的 Properties 长度框架（M5.2） | 已支持（0.7.0） | `protocol/properties.mbt`：`read_properties_length` / `skip_properties` / `encode_properties`，只读变长长度与整段跳过/透传；边界白盒 0 / 127 / 128 / 四字节 / 超长 / 截断在 `protocol/mqtt5_test.mbt`；5.0 报文的按级别编解码在 CONNECT/SUBSCRIBE/PUBLISH 插入 0 长度占位、在 CONNACK/SUBACK/PUBLISH/PUBACK 跳过并透传属性字节 |
| 5.0 的属性语义（逐个属性解释） | 未支持 | 本仓不解释任何属性标识符与值——`protocol/properties.mbt` 只有跳读与透传，第二节逐项全部未支持 |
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

## 三、能证明「支持到哪」的自动检查

不靠自述，跑下面这些就能核对：

- `protocol/version_test.mbt`：`protocol_level_name(5)` 必须是 `Some("MQTT 5.0")`，而
  `is_mqtt_311_level(5)` 必须是 `false`（对外受支持版本仍只 3.1.1）；
- `protocol/mqtt5_test.mbt`：Properties Length 边界（0 / 127 / 128 / 四字节 / 超长 / 截断）、
  跳读与透传字节不变、`decode_connack_at_level(…, 5)` 的返回码与属性透传、0x84 降级判版；
- `python scripts/check_mqtt5_fallback.py`：对只认级别 4 的桩 broker 跑 5 → 0x84 → 4 重连往返
  （`MQTT5_FALLBACK executed=19 … failed=0`）；`python scripts/check_mqtt5_interop.py`：对真实
  Mosquitto 跑 3.1.1 与 5.0 两级别往返（`MQTT5_INTEROP executed=23 … failed=0`）；两者已接进
  CI 的 `mqtt5-interop` job；
- `moon test --target native` 里 `protocol` 包的用例：默认 `encode_connect` 仍是级别 4；
- 全仓检索 `topic_alias` / `reason_string` / `subscription_identifier` / `session_expiry`
  在 `protocol/`、`session/`、`core/`、`client/`、`async/` 下**仍然没有实现命中**——
  `properties.mbt` 只出现长度/跳过/透传函数，没有任何属性标识符常量。

## 四、对端发来 5.0 帧会怎样

分两条路径说：

- 按级别入口（`decode_*_at_level(…, 5)`，M5.1/M5.2 新增）：能读 5.0 的 CONNACK / SUBACK /
  PUBLISH / PUBACK 四种帧，属性段跳过并透传；原因码只映射 CONNACK 的 0 与 132，其余未建表（M5.3）。
- 3.1.1 入口（`decode_connack`、`decode_packet`、`decode_publish` 等默认路径，级别 4）：
  仍按 3.1.1 布局读，对端发来 5.0 帧可能错位或报错，不承诺兼容。

这一点在 [`MQTT5_SCOPE.md`](./MQTT5_SCOPE.md) 与 README 的边界段是同一口径，没有第二种说法。

## 五、这些「未支持」怎么归口

上表未支持的条目按 ROADMAP 的里程碑归口，状态都是**待补**（不是永久不做）：

- **M5.1 版本协商**（**2026-12-15 已落地**）：CONNECT 级别可配、按 CONNACK 判版、
  `protocol_level_name` 补 5.0；第一节的「CONNECT 协议级别 = 5」属这一段。
- **M5.2 Properties 框架**（**2026-12-15 已落地**）：属性长度读取 / 跳过 / 透传，只搬字节、
  不解释具体属性；第一节的「Properties 长度框架」属这一段。
- **M5.3 原因码表、逐条属性落地、AUTH 与 DISCONNECT 原因码、订阅与会话语义**（待补）：
  第二节逐项属性全部仍在这里，包括 Session Expiry、共享订阅、Subscription Identifier 等。

里程碑编号的定义在 [`ROADMAP.md`](../ROADMAP.md) 的「里程碑编号」节，本文只引用；
每一步的验收判据见 [`MQTT5_SCOPE.md`](./MQTT5_SCOPE.md)。唯一列为**永久不做**的是
「5.0 全量 reason code 一次性铺开」（ROADMAP「不做」段）。已落地的 M5.1/M5.2 只表示
「按级别编解码与属性跳读框架可用」，**不等于 5.0 属性语义已支持**；那部分仍待 M5.3。
