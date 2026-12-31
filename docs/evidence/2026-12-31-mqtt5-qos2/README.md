# 2026-12-31 MQTT 5.0 QoS 2（PUBREC/PUBREL/PUBCOMP，M5.3 第十一段）证据

本目录记录 MQTT 5.0 路径 QoS 2 端到端在真实 **Mosquitto 2.1.4**（Windows 11
回环 `127.0.0.1`，**不使用桩 broker**）上的验收结果：`protocol/qos2_v5.mbt`
的 PUBREC/PUBREL/PUBCOMP 编解码与 `session/qos2_v5.mbt` 的 5.0 QoS 2 会话状态机
经真实 broker 完成两次 QoS 2 往返。

## 文件

| 文件 | 内容 |
| --- | --- |
| [`01-mqtt5-qos2.log`](./01-mqtt5-qos2.log) | `python scripts/check_mqtt5_qos2.py` 的命令、退出码、stdout/stderr |

## 命令

```sh
python scripts/check_mqtt5_qos2.py
```

脚本自己起停只监听回环随机端口的真实 Mosquitto 2.1.4（`allow_anonymous true` /
`persistence false`），跑 `examples/live_mqtt5_qos2`（native，MQTT 5.0）：

1. 订阅方与发布方都以 5.0 CONNECT 连接并协商到 level 5；
2. 订阅方以 QoS 2 订阅 `moon/mqtt5/qos2/#`；
3. 第 1 次 QoS 2 往返（outbound packet_id=1）：
   - 发布方 `Qos2V5Session::begin_publish` 发 QoS 2 PUBLISH → broker 回 PUBREC
     （reason 0x00）→ 发布方 `on_pubrec` 产生 PUBREL 并发送；
   - 发布方随后调用 `retransmit_pubrel` 在线上再发一帧**重复 PUBREL**（重发/
     重复场景）→ broker 对两次 PUBREL 各回一帧 PUBCOMP（本机实测均 reason 0x00）；
     第一帧走 `Completed`，第二帧由状态机按幂等 `Ignored` 处理；
   - 订阅方收到 broker 转发的 QoS 2 PUBLISH（`delivered=true` 仅交付一次）→ 回
     PUBREC（reason 0x00）→ 收 PUBREL → 回 PUBCOMP（reason 0x00）；
4. 第 2 次 QoS 2 往返（发布方复用 packet_id=1，前一次 PUBCOMP 已完成释放）：
   再次完成 PUBLISH → PUBREC → PUBREL → PUBCOMP；broker 向订阅方转发时按其自身
   连接分配新的 packet id（本机实测 `m1` → `m2`），示例与订阅方状态机按转发的
   packet id 处理，发布方侧仍严格复用 `packet_id=1`；
5. 双方 DISCONNECT，示例打印 `BOUNDARY broker_internal_qos2_dedup_and_packet_id_state=not-observable`。

本机实测摘要行：

```text
MQTT5_QOS2 executed=37 passed=37 failed=0
```

broker `-v` 日志核对到两个 5.0 客户端（`p5`）、QoS 2 PUBLISH（`q2`）、
发布方共 3 帧 `Received PUBREL`（含第 1 次往返的重复帧）、3 帧 `Sending PUBCOMP`
与订阅方两帧 `Received PUBCOMP`；客户端侧状态计数为
`pub_completed=2 pub_rejected=0 pub_duplicate_pubrec=0 sub_delivered=2`。

## 协议语义与边界（如实记录）

- 编解码按 MQTT 5.0 §3.5 / §3.6 / §3.7 / §3.5.2.1 / §3.5.2.2 / §3.6.2.1 /
  §3.6.2.2 / §3.7.2.1 / §3.7.2.2 原文：可变头 Packet Identifier + 可选 Reason Code
  + 可选 Properties（属性长度走既有 `skip_properties` / `encode_properties` 框架）；
  RL=2 省略 Reason Code 与属性，RL=3 只带 Reason Code（无 Property Length），
  属性只解释 0x1F Reason String（最多一次）与 0x26 User Property（可重复保序）；
  Reason Code 必须属于各报文合法值表（PUBREC：0x00/0x10/0x80/0x83/0x87/0x90/0x91/
  0x97/0x99；PUBREL/PUBCOMP：0x00/0x92），越界/非法值/截断/重复/未知 id 返回
  精确错误文本。
- 状态机按 §4.3.3：出站 PUBLISH→PUBREC→PUBREL→PUBCOMP；重复 PUBREC 重发
  PUBREL，重复 PUBCOMP 幂等忽略，PUBREC 0x87 Not Authorized / 0x91 Packet
  Identifier in use 不发 PUBREL 并立即释放 packet id，PUBCOMP 0x92 Packet
  Identifier not found 同样终结并释放；已发 PUBREL 后拒绝重发 PUBLISH
  （[MQTT-4.3.3-6]）。入站首次收到 QoS 2 PUBLISH 只交付一次并回 PUBREC，PUBREL
  前重复 PUBLISH 只重发 PUBREC 不再交付，重复/未知 PUBREL 回 PUBCOMP 0x92，
  PUBCOMP 之后同 id 的 PUBLISH 按新消息处理（[MQTT-4.3.3-12]）。
- **真实链路只验证了线上 QoS 2 握手（含一次重复 PUBREL 与 broker 的第二帧
  PUBCOMP）、packet id 在发布方侧完成后的复用，以及客户端状态机计数**；
  Mosquitto 内部去重表、packet id 生命周期与重传策略在当前链路中不可观测，
  本证据不宣称覆盖这些 broker 内部行为（示例显式打印 BOUNDARY 行）。本机还观察
  到 Mosquitto 2.1.4 在收到发布方 PUBREL 之前不向订阅方转发 QoS 2 PUBLISH
  （先回发布方 PUBREC，收到 PUBREL 后回 PUBCOMP 并转发），示例按发布方半程→
  订阅方半程的顺序驱动。
- 3.1.1 编码默认路径（`encode_pubrec` / `encode_pubrel` / `encode_pubcomp`）与
  既有公开签名不变；5.0 QoS 0/1 路径与既有 3.1.1 测试全部回归通过。
- 编解码/状态机/错误文本由白盒覆盖：`protocol/qos2_v5_test.mbt`（9 条）与
  `session/qos2_v5_test.mbt`（8 条），四后端测试。
