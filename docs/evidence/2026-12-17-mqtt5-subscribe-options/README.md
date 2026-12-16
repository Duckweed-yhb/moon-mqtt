# 2026-12-17 MQTT 5.0 SUBSCRIBE 订阅选项证据（M5.3 第二段）

本目录记录 M5.3 第二段「SUBSCRIBE 订阅选项（No Local / Retain As Published /
Retain Handling）」在桩 broker 与真实 Mosquitto 2.1.4 上的最小往返证据。

## 口径说明（不是 SUBSCRIBE Properties）

按 MQTT 5.0 §3.8.3.1，No Local（位掩码 `0x04`）、Retain As Published（`0x08`）
与 Retain Handling（位 4-5，值 0/1/2）是 SUBSCRIBE **载荷里每个 topic filter 后面
的 1 字节 Subscription Options**，不是 SUBSCRIBE 可变头 Properties。本轮实现：
- 线上帧按标准选项字节编码（`protocol/subscribe_options.mbt` 的
  `subscription_options_byte` / `decode_subscription_options`），3.1.1 与
  `protocol/*_at_level` 默认输出不变；
- 另提供任务要求的属性式编解码接口（id `0x04` / `0x08` / `0x09`，
  `encode_subscribe_option_property` / `decode_subscribe_option_properties`），
  对「长度不是 1」「重复 id」「未知 id」「Retain Handling 0..2 之外」都有精确错误文本；
- 客户端侧行为：`retain_handling_allows_retained`（RH 0/1/2）、
  `retain_flag_on_forward`（RAP）；`examples/live_mqtt5_subscribe_options` 用这两个
  辅助函数处理收到的保留/转发消息。
- **No Local 只在编码/解码侧支持**，语义由对端处理（示例与桩不把 No Local 当
  已验证的服务端语义；SCOPE 同样写明）。

## 桩不是可互操作对端

**`scripts/stub_broker_311.py` 是测试夹具，不是 MQTT broker 实现，也不是互操作对端。**
`--v5-subscribe-options`（默认行为不变）只做本场景需要的事：解析 5.0 SUBSCRIBE 的
选项字节并回 SUBACK，按 Retain Handling 0/1/2 决定是否投递保留消息，对建立订阅后
的转发 PUBLISH 按 RAP 决定 RETAIN 标志。它不实现完整 MQTT 5.0 会话、QoS2、遗嘱、
认证、TLS，也不实现 No Local 的服务端语义。

因此：
- 本目录的桩部分只证明「选项字节编出去了、SUBACK 回来了、RH 0/1/2 与 RAP 的
  判定在真字节链路上可观察」，**不**用来证明互操作性；
- 真实对端的**最小往返**单独记在 `04-mosquitto-minimal.log`（本机 Mosquitto 2.1.4，
  同一示例退出码 0）；它只覆盖本次示例主题与选项，不代表全量 5.0 互操作结论；
  更早的两级别互操作证据仍是 `docs/evidence/2026-12-15-mqtt5-properties/`。

## 文件

| 文件 | 内容 |
| --- | --- |
| [`01-stub.log`](./01-stub.log) | 桩 broker 原始日志：三次 SUBSCRIBE 的选项解析（`rh=0/1/2`、`rap=0/1`、`existed=0/1`）、`no-retained` 决策、SUBACK、retained 与 forward PUBLISH 的 RETAIN 标志 |
| [`02-client.log`](./02-client.log) | `moon run examples/live_mqtt5_subscribe_options --target native -- 127.0.0.1 18834` 的完整 stdout、stderr 与**退出码 0** |
| [`03-subscribe-options-harness.log`](./03-subscribe-options-harness.log) | `python scripts/check_mqtt5_subscribe_options.py` 的输出：`MQTT5_SUBSCRIBE_OPTIONS executed=30 passed=30 failed=0` |
| [`04-mosquitto-minimal.log`](./04-mosquitto-minimal.log) | 对真实 **Mosquitto 2.1.4** 的同一示例最小往返：`exit_code: 0`，broker 日志显示 rap0 转发 `r0`、rap1 转发 `r1` |

## 采集条件

| 项 | 值 |
| --- | --- |
| 采集时间 | 2026-12-16T12:09:05+08:00（目录名按任务指定为 2026-12-17） |
| 基提交 | `506f3e0`（0.7.3）；0.7.4 发布提交随后 |
| 工具链 | `moon 0.1.20261126 (ccd306a 2026-11-26)` |
| 主机 | Windows 本机（桩/客户端在回环；真实 Mosquitto 也为本机回环） |
| 桩 | `python scripts/stub_broker_311.py --port 18834 --v5-subscribe-options` |
| 客户端 | `moon run examples/live_mqtt5_subscribe_options --target native -- 127.0.0.1 18834` |
| 真实 broker | `C:\Program Files\mosquitto\mosquitto.exe`（Mosquitto 2.1.4），端口 18835 |

## 观察到的链路（逐行可核）

客户端（`02-client.log`）：

```text
CONNECT host=127.0.0.1:18834 level=5
CONNACK level=5 accepted=true
RETAINED_PUBLISH topic=moon/mqtt5/retained/rh0 retain=true payload=retained-rh0
RETAINED_PUBLISH topic=moon/mqtt5/retained/rh1 retain=true payload=retained-rh1
RETAINED_PUBLISH topic=moon/mqtt5/retained/rh2 retain=true payload=retained-rh2
SUBACK packet_id=4 accepted=true topics=3
RETAINED topic=moon/mqtt5/retained/rh0 retain=true payload=retained-rh0 rh=0
RETAINED topic=moon/mqtt5/retained/rh1 retain=true payload=retained-rh1 rh=1
RETAINED_COUNT rh0=1 rh1=1 rh2=0
SUBACK packet_id=5 accepted=true topics=2
RETAINED topic=moon/mqtt5/retained/rh0 retain=true payload=retained-rh0 rh=0
RESUBSCRIBE_COUNT rh0=1 rh1=0
SUBACK packet_id=6 accepted=true topics=2
RAP_PUBLISH topic=moon/mqtt5/options/rap0 retain=true payload=rap0-ok
RAP_PUBLISH topic=moon/mqtt5/options/rap1 retain=true payload=rap1-ok
FORWARD topic=moon/mqtt5/options/rap0 retain=false payload=rap0-ok
FORWARD topic=moon/mqtt5/options/rap1 retain=true payload=rap1-ok
DISCONNECT level=5
DONE subscribe_options
```

桩侧关键行（`01-stub.log`）：

```text
stub: subscribe filter=moon/mqtt5/retained/rh0 qos=1 no_local=0 rap=0 rh=0 existed=0
stub: subscribe filter=moon/mqtt5/retained/rh1 qos=1 no_local=0 rap=0 rh=1 existed=0
stub: subscribe filter=moon/mqtt5/retained/rh2 qos=1 no_local=0 rap=0 rh=2 existed=0
stub: no-retained filter=moon/mqtt5/retained/rh2 rh=2 existed=0
stub: sent SUBACK packet_id=4 codes=1,1,1 (5.0 layout) bytes=8 hex=9006000400010101
stub: sent retained PUBLISH topic=moon/mqtt5/retained/rh0 payload=retained-rh0 retain=true rh=0 existed=0 (5.0 layout)
stub: sent retained PUBLISH topic=moon/mqtt5/retained/rh1 payload=retained-rh1 retain=true rh=1 existed=0 (5.0 layout)
stub: subscribe filter=moon/mqtt5/retained/rh1 qos=1 no_local=0 rap=0 rh=1 existed=1
stub: no-retained filter=moon/mqtt5/retained/rh1 rh=1 existed=1
stub: sent retained PUBLISH topic=moon/mqtt5/retained/rh0 payload=retained-rh0 retain=true rh=0 existed=1 (5.0 layout)
stub: subscribe filter=moon/mqtt5/options/rap0 qos=1 no_local=0 rap=0 rh=2 existed=0
stub: subscribe filter=moon/mqtt5/options/rap1 qos=1 no_local=0 rap=1 rh=2 existed=0
stub: sent forward PUBLISH topic=moon/mqtt5/options/rap0 retain=false rap=0 sub_qos=1 (5.0 layout)
stub: sent forward PUBLISH topic=moon/mqtt5/options/rap1 retain=true rap=1 sub_qos=1 (5.0 layout)
```

真实 Mosquitto 2.1.4（`04-mosquitto-minimal.log`）的 broker 日志片段：

```text
Sending PUBLISH to moon-mqtt5-subopt-… (d0, q0, r0, m0, 'moon/mqtt5/options/rap0', …)
Sending PUBLISH to moon-mqtt5-subopt-… (d0, q0, r1, m0, 'moon/mqtt5/options/rap1', …)
Received DISCONNECT from moon-mqtt5-subopt-…
```

即真实 broker 同样接受带选项的 5.0 SUBSCRIBE，并在 rap0（RAP=0）清 RETAIN、在
rap1（RAP=1）保留 RETAIN。

## 没证明什么

- **No Local 的服务端语义未验证**：只在选项字节与属性式编解码里支持；示例主题
  都是单客户端回环，未对「同一客户端不收到自己发布」下断言。
- **桩不是可互操作对端**；真实 Mosquitto 只跑了本目录的最小往返（同一示例），
  未覆盖通配符、多客户端、QoS2、跨断链会话等。
- 属性式接口（id 0x04/0x08/0x09）是本仓的客户端侧编解码 API；线上标准帧使用
  Subscription Options 字节，不是 MQTT Properties。
