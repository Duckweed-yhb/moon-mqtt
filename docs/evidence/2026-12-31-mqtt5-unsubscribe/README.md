# 2026-12-31 MQTT 5.0 UNSUBSCRIBE / UNSUBACK（M5.3 第十二段）证据

本目录记录 MQTT 5.0 `UNSUBSCRIBE`（0xA2）/ `UNSUBACK`（0xB0）编解码在真实
**Mosquitto 2.1.4**（Windows 11 回环 `127.0.0.1`，**不使用桩 broker**）上的
验收结果。

## 文件

| 文件 | 内容 |
| --- | --- |
| [`01-mqtt5-unsubscribe.log`](./01-mqtt5-unsubscribe.log) | `python scripts/check_mqtt5_unsubscribe.py` 的命令、退出码、stdout/stderr |

## 命令

```sh
python scripts/check_mqtt5_unsubscribe.py
```

脚本自己起停只监听回环随机端口的真实 Mosquitto 2.1.4（`allow_anonymous true` /
`persistence false`），跑 `examples/live_mqtt5_unsubscribe`（native，MQTT 5.0）：

1. 订阅方与发布方 5.0 CONNECT 协商 level 5；订阅方以 QoS 1 订阅
   `moon/mqtt5/unsubscribe/#`；
2. 发布方发一条 QoS 1 PUBLISH（payload `before-unsub`），订阅方收到一次并回
   PUBACK（发布方读回 PUBACK reason `0x00`）；
3. 订阅方发送 5.0 UNSUBSCRIBE（packet_id=2，携带 0x26 User Property
   `trace=unsub-2`），读 broker 返回的 5.0 UNSUBACK；
4. 发布方再发一条 QoS 1 PUBLISH（payload `after-unsub`），订阅方在 500ms 窗口内
   确认没有收到（`NO_DELIVERY_AFTER_UNSUBSCRIBE timeout_ms=500 received=false`）；
   发布方读回 broker 的 PUBACK，本机 Mosquitto 2.1.4 返回 reason `0x10`
   No matching subscribers（示例如实打印，不预设）；
5. 订阅方对从未订阅过的过滤器 `moon/mqtt5/unsubscribe/never-subscribed` 发送 5.0
   UNSUBSCRIBE（packet_id=3），读 UNSUBACK 并如实记录 Mosquitto 返回的 Reason
   Code；
6. 双方 DISCONNECT，示例打印
   `BOUNDARY broker_internal_subscription_state=not-observable`。

本机实测摘要行：

```text
MQTT5_UNSUBSCRIBE executed=27 passed=27 failed=0
```

本机实测关键输出：

- 已订阅过滤器退订：`UNSUBACK_RECV role=subscriber packet_id=2 reason=0x00 reason_codes=1 reason_string=absent user_properties=0`；
- 从未订阅过滤器退订：`UNSUBACK_RECV role=subscriber packet_id=3 reason=0x11 reason_codes=1 reason_string=absent user_properties=0`
  （**0x11 No subscription existed 是 Mosquitto 2.1.4 实测结果，未预设**）；
- 退订后第二次发布：订阅方 500ms 内未收到任何帧；broker 日志对发布方回
  `Sending PUBACK ... (m2, rc16)`（0x10 No matching subscribers）；
- broker `-v` 日志核对到两个 5.0 客户端（`p5`）、两次 `Received PUBLISH`（`q1`）、
  两次 `Received UNSUBSCRIBE`（分别 `moon/mqtt5/unsubscribe/#` 与
  `moon/mqtt5/unsubscribe/never-subscribed`）与两次 `Sending UNSUBACK`。

## 协议语义与边界（如实记录）

- **规范核对结论（Subscription Identifier 0x0B）**：MQTT 5.0 §3.10.2.1
  UNSUBSCRIBE Properties 只定义 Property Length 与 **User Property（0x26）**；
  §2.2.2.3 表 2-4 明确 Subscription Identifier（0x0B）只出现在 PUBLISH 与
  SUBSCRIBE。**0x0B 不属于 UNSUBSCRIBE 的合法属性**。因此本库 UNSUBSCRIBE 属性
  解码只接受 0x26，遇到 0x0B（无论值是否合法、是否重复）都按协议错误以精确文本
  `property 0x0b subscription identifier is not allowed in unsubscribe (only PUBLISH and SUBSCRIBE)`
  拒绝，不把它解析为合法属性；0x0B 自身的 varint 值域/非最小/截断/重复校验仍由
  SUBSCRIBE/PUBLISH 既有解析器负责（白盒已有 12 条）。
- **UNSUBSCRIBE**：固定头 flags 必须 0010（0xA2）；可变头 Packet Identifier（非零）
  + Properties（只允许 0x26 User Property，可重复保序）；Payload 必须至少一个
  Topic Filter（[MQTT-3.10.3-2]），UTF-8 String 且按 §4.7.1.2 校验（空、NUL、
  `#`/`+` 不在整层/`#` 不在末层等非法过滤器拒绝并给精确错误文本）。
- **UNSUBACK**：固定头 0xB0；可变头 Packet Identifier + Properties（0x1F Reason
  String 最多一次、0x26 User Property 可重复保序；未知 id/重复/截断/非法
  UTF-8/NUL 精确错误文本）；Payload 是逐 Topic Filter 的 Reason Code 列表，顺序
  一致且至少一个；合法值按 §3.11.3 表 3-9：0x00/0x11/0x80/0x83/0x87/0x8F/0x91，
  其它值精确拒绝。§3.11.2/§3.11.3 没有 3.1.1 那种 RL 省略规则：5.0 最小 RL=4
  （pid 2 + Property Length 0 + 1 reason code），3.1.1 的 RL=2 形态只在
  level = 4 路径接受。
- **3.1.1 不变**：`encode_unsubscribe` / `decode_unsuback` 的公开签名与字节行为
  不变；`encode_unsubscribe_at_level(…,4)` 与 `encode_unsubscribe` 逐字节相同，
  `decode_unsuback_at_level(…,4)` 走旧 `decode_unsuback` 路径；`encode_unsuback_at_level(…,4)`
  产出 3.1.1 四字节形态并拒绝 reason code/属性。
- **真实链路边界**：只验证了已订阅过滤器退订（Reason Code 0x00）、从未订阅过滤器
  退订（本机 Mosquitto 实测 0x11）、退订后 500ms 无投递与 broker 日志的
  PUBLISH/PUBACK/UNSUBSCRIBE/UNSUBACK 帧；broker 内部订阅表状态不可观测（示例打印
  `BOUNDARY broker_internal_subscription_state=not-observable`），不宣称覆盖。
  UNSUBACK 的其它拒绝原因码（0x80 Unspecified error / 0x83 Implementation specific
  error / 0x87 Not authorized / 0x8F Topic Filter invalid / 0x91 Packet Identifier
  in use）、非空 Reason String/User Property 的真实链路回读以及非法过滤器被 broker
  拒绝的分支未在真实链路构造，由白盒 `protocol/unsubscribe_v5_test.mbt`（9 条）覆盖。
- 3.1.1 既有公开签名与默认编码字节不变；白盒同时断言 level 4 与旧
  `encode_unsubscribe` / `decode_unsuback` 一致。
