# 2026-12-18 MQTT 5.0 Subscription Identifier（0x0B）与 reason code 增量证据（M5.3 第三段）

本目录记录 M5.3 第三段两件事的真链路证据：
- **A：Subscription Identifier（Property 0x0B）**：SUBSCRIBE 携带 → 服务端 PUBLISH 回传 → 客户端解出并暴露给上层；
- **B：reason code 增量映射**：`protocol/reason_codes.mbt` 的 14 条白名单（SUBACK 3 + PUBACK/PUBREC 5 + DISCONNECT 6），未映射码保留原始数值、分类 Unknown、不猜名字。

## 桩不是可互操作对端

**`scripts/stub_broker_311.py` 是测试夹具，不是 MQTT broker 实现，也不是互操作对端。**
`--v5-subscription-identifier`（默认行为不变）只做本场景需要的事：解析 5.0 SUBSCRIBE
Properties 里的 0x0B（最小 varint，1..268435455，拒绝 0/超界/非最小/重复/未知），
在回送的 PUBLISH 里带上同一 id，并按 id 分组投递。它不实现完整 MQTT 5.0 会话、
QoS2、遗嘱、认证、TLS、共享订阅。

因此本目录的桩部分只证明「0x0B 真字节往返与分组可观察」，**不**证明互操作性；
真实对端的最小往返单独记在 `04-mosquitto-minimal.log`（本机 Mosquitto 2.1.4，
同一示例退出码 0），只覆盖本目录主题与选项。

## Subscription Identifier 语义与「同 id 合并」的声明支持到哪一层

- 规范 §3.8.2.1.2：一个 SUBSCRIBE 报文里最多一个 Subscription Identifier（0x0B），它
  作用于本帧里的所有 topic filter；不同订阅要不同 id，必须拆成多个 SUBSCRIBE 报文。
- PUBLISH 可携带多条 0x0B；协议层 `decode_subscription_identifiers` 按线上出现顺序
  全部保留，**不做去重/合并**；`PublishPacket.subscription_identifiers` 暴露给上层
  （示例读这个字段打印消息 id，订阅侧读 `SubscribePacket.subscription_identifier`）。
- 同一发布命中多个共享同一 id 的订阅时，规范允许服务端二选一：合并为 1 份 PUBLISH
  （可带匹配到的 Identifier），或按订阅各发 1 份且每份都带该 id。**本仓支持到这一层**：
  - 桩选择合并：同 id 重叠过滤器只发 1 份 PUBLISH、0x0B 只出现一次（`matched=2` 日志可核）；
  - 真实 Mosquitto 2.1.4 选择发 2 份、每份都带 id=21（`04-mosquitto-minimal.log` 可见
    `GROUPED count=2 ids=21`）；
  - 示例对两种行为都接受（1 或 2 份、每份 `ids=21`），不把某一种当唯一正确；协议层
    只按字节保留，不做服务端语义合并。
- 不传 id 时 SUBSCRIBE Properties Length 为 0，服务端回送的 PUBLISH 不带 0x0B。

## reason code 白名单（14 条，不是 5.0 全量表）

`protocol/reason_codes.mbt` 是按实际链路增长的白名单：

- SUBACK：0x00 / 0x01 / 0x02（Granted QoS 0/1/2）；
- PUBACK / PUBREC：0x10 / 0x80 / 0x83 / 0x87 / 0x97；
- DISCONNECT：0x00 / 0x8B / 0x8D / 0x93 / 0x9C / 0x9D。

未映射的码：`ReasonCode.raw()` 保留原始数值，`known()` 为 `None`、`is_unknown()` 为真、
`name()` 为 `None`（不猜名字、不塞进已知枚举）。本表**不是** 5.0 全量 reason code 表，
「一次性铺开全量」仍是 SCOPE/ROADMAP 的永久不做项。真实 Mosquitto 最小往返命中了
DISCONNECT 0x00（`Normal disconnection`，见 `02-client.log` / `04-mosquitto-minimal.log`
的 `DISCONNECT level=5 reason=0x00 name=Normal disconnection`）。

## 文件

| 文件 | 内容 |
| --- | --- |
| [`01-stub.log`](./01-stub.log) | 桩原始日志：各 SUBSCRIBE 的 0x0B、SUBACK、按 id 分组的 `matched=`、forward PUBLISH 的 id 与 hex（未带 id 的转发属性段为 `00`） |
| [`02-client.log`](./02-client.log) | `moon run examples/live_mqtt5_subscription_identifier --target native -- 127.0.0.1 18836` 的完整 stdout、stderr 与**退出码 0** |
| [`03-subscription-identifier-harness.log`](./03-subscription-identifier-harness.log) | `python scripts/check_mqtt5_subscription_identifier.py` 输出：`MQTT5_SUBSCRIPTION_IDENTIFIER executed=28 passed=28 failed=0` |
| [`04-mosquitto-minimal.log`](./04-mosquitto-minimal.log) | 对真实 **Mosquitto 2.1.4** 的同一示例最小往返：`exit_code: 0`；单/多不同 id 回传、同 id 发 2 份均带 21、无 id 不带属性、DISCONNECT 0x00 分类命中 |

## 采集条件

| 项 | 值 |
| --- | --- |
| 采集时间 | 2026-12-16T14:53:48+08:00（目录名按任务指定为 2026-12-18） |
| 基提交 | `ee18572`（0.7.4）；0.7.5 发布提交随后 |
| 工具链 | `moon 0.1.20261126 (ccd306a 2026-11-26)` |
| 主机 | Windows 本机（桩/客户端与真实 Mosquitto 都在回环） |
| 桩 | `python scripts/stub_broker_311.py --port 18836 --v5-subscription-identifier` |
| 客户端 | `moon run examples/live_mqtt5_subscription_identifier --target native -- 127.0.0.1 18836` |
| 真实 broker | `C:\Program Files\mosquitto\mosquitto.exe`（Mosquitto 2.1.4），端口 18837 |

## 观察到的链路（逐行可核）

客户端（`02-client.log`）：

```text
CONNECT host=127.0.0.1:18836 level=5
CONNACK level=5 accepted=true
SUBSCRIBE packet_id=1 topics=1 id=7
SUBACK packet_id=1 accepted=true
PUBLISH_SENT topic=moon/mqtt5/subid/single payload=single-ok
MESSAGE topic=moon/mqtt5/subid/single ids=7 payload=single-ok
SINGLE id=7
SUBSCRIBE packet_id=2 topics=1 id=11
SUBSCRIBE packet_id=3 topics=1 id=12
MESSAGE topic=moon/mqtt5/subid/multi/a ids=11 payload=multi-a-ok
MESSAGE topic=moon/mqtt5/subid/multi/b ids=12 payload=multi-b-ok
MULTI_DIFFERENT ids=11,12
SUBSCRIBE packet_id=4 topics=2 id=21
MESSAGE topic=moon/mqtt5/subid/same ids=21 payload=same-ok
GROUPED count=1 ids=21
SUBSCRIBE packet_id=5 topics=1 id=absent
MESSAGE topic=moon/mqtt5/subid/none ids=none payload=none-ok
NO_ID_PROPERTY ids=0
DISCONNECT level=5 reason=0x00 name=Normal disconnection
DONE subscription_identifier
```

桩侧关键行（`01-stub.log`）：

```text
stub: subscribe filter=moon/mqtt5/subid/single qos=1 subscription_identifier=7
stub: group subscription_identifier=7 matched=1
stub: sent forward PUBLISH topic=moon/mqtt5/subid/single subscription_identifier=7 (5.0 layout) bytes=39 hex=…020b07… 
stub: subscribe filter=moon/mqtt5/subid/same/# qos=1 subscription_identifier=21
stub: subscribe filter=moon/mqtt5/subid/same qos=1 subscription_identifier=21
stub: group subscription_identifier=21 matched=2
stub: sent forward PUBLISH topic=moon/mqtt5/subid/same subscription_identifier=21 (5.0 layout) bytes=35 hex=…020b15…
stub: subscribe filter=moon/mqtt5/subid/none qos=1 subscription_identifier=absent
stub: sent forward PUBLISH topic=moon/mqtt5/subid/none subscription_identifier=absent (5.0 layout) bytes=33 hex=…2f6e6f6e6500…
```

（hex 里 `02 0b 07` = Properties Length 2 + 属性 0x0B 值 7；`02 0b 15` = 值 0x15=21；
无 id 的转发属性段只有一个 `00`。）

真实 Mosquitto 2.1.4（`04-mosquitto-minimal.log`）关键行：

```text
MESSAGE topic=moon/mqtt5/subid/single ids=7 payload=single-ok
MESSAGE topic=moon/mqtt5/subid/multi/a ids=11 payload=multi-a-ok
MESSAGE topic=moon/mqtt5/subid/multi/b ids=12 payload=multi-b-ok
MESSAGE topic=moon/mqtt5/subid/same ids=21 payload=same-ok
MESSAGE topic=moon/mqtt5/subid/same ids=21 payload=same-ok
GROUPED count=2 ids=21
MESSAGE topic=moon/mqtt5/subid/none ids=none payload=none-ok
DISCONNECT level=5 reason=0x00 name=Normal disconnection
```

## 没证明什么

- **reason code 白名单不是全量表**：只映射本轮的 14 条；其它码按 Unknown 保留原值。
  PUBACK/PUBREC 的 0x00 不在本轮清单内，按 Unknown(0) 保留（不猜 Success）。
- **桩不是可互操作对端**；Mosquitto 只跑本目录最小往返（单客户端回环），未覆盖
  通配符多客户端、QoS2、遗嘱、持久会话、共享订阅、Will Delay 等。
- **同 id 合并只在桩上看到「合并为 1 份」，Mosquitto 上是「2 份各带同一 id」**；
  本仓不强制服务端选择其中一种，协议层按线上字节保留所有 0x0B。
- 未碰 QoS2/遗嘱/持久会话/共享订阅；未铺全量 reason code。
