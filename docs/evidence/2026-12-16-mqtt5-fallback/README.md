# 2026-12-16 MQTT 5.0 → 3.1.1 降级证据（桩 broker）

本目录记录 `examples/live_mqtt5_fallback` 对 `scripts/stub_broker_311.py` 跑出的
「发 5.0 → 收 0x84 → 判退回 4 → 以 3.1.1 重连并完成一次 QoS1 往返」的真链路输出。
它补的是 0.7.0 留下的那条缺口：`negotiate_protocol_level` 当时只有白盒，没有真链路上
「5.0 被拒 → 退回 3.1.1」的观察。

## 桩不是可互操作对端

**`scripts/stub_broker_311.py` 是测试夹具，不是 MQTT broker 实现，也不是互操作对端。**
它只实现降级验收需要的几条：按协议级别分流的 CONNECT/CONNACK（级别 5 → 5.0 布局的
`0x84`；级别 4 → `0x00`；其它级别 → `0x01`）、SUBSCRIBE/SUBACK、QoS1 PUBLISH/PUBACK
与本连接的回声、PINGREQ/PINGRESP、DISCONNECT。没有 QoS2、保留消息、遗嘱、持久会话、
认证、TLS，也没有真实 broker 的会话/流控语义。

因此：

- 本目录**只证明**「客户端收到 5.0 的 `0x84 Unsupported Protocol Version` 后，
  `decode_connack_at_level(…, 5)` 把它映射到被拒分支，`negotiate_protocol_level(5, …)`
  返回 4，并以级别 4 重连把一次 QoS1 往返做完」这一条降级链路；
- **不**用来证明任何互操作性：真实 broker 上的 3.1.1 与 5.0 两次往返由
  `scripts/check_mqtt5_interop.py` 对 **Mosquitto 2.1.4** 跑（同样入库在
  `docs/evidence/2026-12-15-mqtt5-properties/`，本目录 `04-mqtt5-interop.log` 是 0.7.1+ 上
  的复跑记录，固定端口 18830）；
- 桩的所有判定都写在它自己打印的日志里（每帧的帧类型与该连接的协议级别），可以被
  外部核对；harness `scripts/check_mqtt5_fallback.py` 同时核对客户端输出与桩日志两侧。

这与 opcua 仓 `scripts/ua_tcp_stub.py` 的定位相同：标准库写的、只为触发真实协议栈不会
主动下发的分支，结论范围只到「这条分支在真实字节上有观察」，不外推成互操作证据。

## 文件

| 文件 | 内容 |
| --- | --- |
| [`01-stub.log`](./01-stub.log) | 桩 broker 原始日志：两段连接（先 level=5 一次、再 level=4 一次）、每帧的类型与协议级别、发出的每条 CONNACK/SUBACK/PUBACK/回声 PUBLISH 的 hex |
| [`02-client.log`](./02-client.log) | `moon run examples/live_mqtt5_fallback --target native -- 127.0.0.1 <port>` 的完整 stdout、stderr 与**退出码 0**，含采集时间、基提交、工具链版本 |
| [`03-fallback-harness.log`](./03-fallback-harness.log) | `python scripts/check_mqtt5_fallback.py` 的输出：`MQTT5_FALLBACK executed=19 passed=19 failed=0`（harness 自己起桩在临时端口） |
| [`04-mqtt5-interop.log`](./04-mqtt5-interop.log) | `MOON_MQTT5_PORT=18830 python scripts/check_mqtt5_interop.py` 对真实 Mosquitto 2.1.4 的复跑：`MQTT5_INTEROP executed=23 passed=23 failed=0`（固定端口可用性同一轮验证） |

## 采集条件

| 项 | 值 |
| --- | --- |
| 采集时间 | 2026-12-15T15:15:38.755116+08:00（目录名按任务指定为 2026-12-16） |
| 基提交 | `aad5044`（0.7.1）；0.7.2 只加本目录、桩、示例、CI 与文档，不改 `protocol/` 语义 |
| 工具链 | `moon 0.1.20261126 (ccd306a 2026-11-26)` |
| 主机 | Windows 本机（桩与客户端都在本机回环）；CI 上另有 ubuntu runner 的 job（见 `.github/workflows/ci.yml` 的 `mqtt5-interop`） |
| 桩 | `python scripts/stub_broker_311.py --port <port>`，只认协议级别 4 |
| 客户端 | `moon run examples/live_mqtt5_fallback --target native -- 127.0.0.1 <port>` |

## 观察到的降级链路（逐行可核）

客户端（`02-client.log`）：

```text
PROBE connect level=5 name=MQTT 5.0
PROBE connack reason=132 properties_bytes=0 session_present=false
NEGOTIATED level=4 (fallback from 5)
RECONNECT level=4 name=MQTT 3.1.1
CONNACK level=4 accepted=true session_present=false
SUBACK packet_id=1 accepted=true
PUBLISH packet_id=2 qos=1 payload_bytes=11
PUBACK packet_id=2
ECHO topic=moon/mqtt5/echo payload=fallback-ok payload_bytes=11
DISCONNECT level=4
DONE fallback=4
```

桩侧（`01-stub.log`）：

```text
stub: recv CONNECT protocol_level=5 client_id=moon-mqtt5-probe-… bytes=45
stub: sent CONNACK 0x84 Unsupported Protocol Version (5.0 layout: ack_flags=0 reason=0x84 properties_length=0) bytes=5 hex=2003008400
stub: recv CONNECT protocol_level=4 client_id=moon-mqtt5-311-… bytes=42
stub: sent CONNACK 0x00 Connection Accepted (3.1.1 layout) bytes=4 hex=20020000
stub: recv frame type=8 level=4 bytes=22
stub: recv frame type=3 level=4 bytes=32
stub: sent PUBACK packet_id=2 bytes=4 hex=40020002
stub: sent echo PUBLISH topic=moon/mqtt5/echo packet_id=1 payload_bytes=11
stub: recv DISCONNECT level=4
```

## 没证明什么

- **降级后的成功只到桩这一层**：桩的回声逻辑是「自己订阅自己收」，不是真实 broker 的
  路由；降级后与真实 broker 的互操作仍需 Mosquitto 两级别复跑（`04-mqtt5-interop.log`），
  而 Mosquitto 的 5.0 一般会被接受，不会主动回 0x84。本机也没有只支持 3.1.1 的真实
  broker（Mosquitto 1.x）可用来替代桩。
- **没有「发 4 收到 0x84」的真链路**：那条走白盒（`protocol/mqtt5_test.mbt`）——真实
  3.1.1 对端不会对一个合法的 3.1.1 CONNECT 回 0x84。
- **不是 5.0 客户端**：降级后就是一次普通 3.1.1 会话；M5.3（原因码表、属性语义）仍未做。
- CI 的 `mqtt5-interop` job 在 run #170/#171/#172 三次红后已修到 run #173（`028035e`）
  全绿（修复链与 artifact 原文见 `docs/evidence/2026-12-16-mqtt5-interop-ci-fix/`）；
  本目录的证据来自本机 Windows。
