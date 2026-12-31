# 2026-12-31 MQTT 5.0 Request Problem Information（CONNECT 0x17，M5.3 第十段）证据

本目录记录 MQTT 5.0 `CONNECT` 属性 **Request Problem Information（0x17，Byte，0/1，缺席默认 1）**
在真实 **Mosquitto 2.1.4**（Windows 11 回环 `127.0.0.1`，**不使用桩 broker**）上的
验收结果。

## 文件

| 文件 | 内容 |
| --- | --- |
| [`01-request-problem-information.log`](./01-request-problem-information.log) | `python scripts/check_mqtt5_request_problem_information.py` 的命令、退出码、stdout/stderr |

## 命令

```sh
python scripts/check_mqtt5_request_problem_information.py
```

脚本自己起停只监听回环随机端口的真实 Mosquitto 2.1.4（`allow_anonymous true` /
`persistence false`），跑 `examples/live_mqtt5_request_problem_information`（native，
MQTT 5.0）：

1. 订阅方 5.0 CONNECT 携带 `Request Problem Information = 0`（0x17）；
2. 发布方 5.0 CONNECT 携带 `Request Problem Information = 1`（0x17）；
3. 双方 CONNACK 均被接受并按 `negotiate_protocol_level` 协商为 level 5；
4. 订阅方订阅 `moon/mqtt5/rpi/#`（QoS 1），发布方向 `moon/mqtt5/rpi/data` 发一条
   QoS 1 PUBLISH，订阅方收到转发后回 PUBACK，发布方收到 broker 的 PUBACK（reason 0x00）；
5. 双方 DISCONNECT。

本机实测摘要行：

```text
MQTT5_REQUEST_PROBLEM_INFO executed=18 passed=18 failed=0
```

broker 日志核对到两个 5.0 客户端（`p5`）分别以 `request_problem_information=0` 与
`request_problem_information=1` 连接并被接受，CONNACK 属性段为 11 字节
`22000a27001e8480210014`，QoS 1 往返完整（PUBLISH → PUBACK）。

## 协议语义与边界（如实记录）

- MQTT 5.0 §3.1.2.11.7：0x17 是 Byte 值 0/1；重复出现或值不是 0/1 是 Protocol Error；
  缺席时默认值为 1。
- 0 值语义（只写注释与文档口径，不在 3.1.1 路径实现）：若值为 0，Server MAY 在
  CONNACK / DISCONNECT 里返回 Reason String 或 User Property，但对 PUBLISH、CONNACK、
  DISCONNECT 之外的报文 MUST NOT 发送 Reason String 或 User Property
  （[MQTT-3.1.2-29]）；客户端若在这些报文之外收到，按 §4.13 以 Reason Code 0x82
  （Protocol Error）发送 DISCONNECT。值为 1 时 Server 可在规范允许的任意报文里返回。
- **真实链路只验证了 Mosquitto 2.1.4 接受 0x17=0 与 0x17=1 的 CONNECT 并完成一次
  QoS 1 往返**；broker 是否真的按 0 值抑制 Reason String / User Property 在当前
  成功链路中不可观测，本证据不宣称已覆盖该抑制行为（示例显式打印
  `BOUNDARY broker_problem_info_suppression=not-observable`）。
- 编码/解码/非法值/缺省默认 1 由 `protocol/request_problem_information_test.mbt`
  白盒覆盖（四后端测试）。
