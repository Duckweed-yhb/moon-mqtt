# 2026-12-31 async 真实 QoS2（examples/async-qos2）证据

本目录记录 `async/AsyncClient` 非阻塞外观在真实 **Mosquitto 2.1.4**（Windows 11
回环 `127.0.0.1`，**不使用桩 broker**）上的 QoS 2 端到端与重连 DUP 重放验收结果。

## 文件

| 文件 | 内容 |
| --- | --- |
| [`01-async-qos2.log`](./01-async-qos2.log) | `python scripts/check_async_qos2.py` 的命令、退出码、stdout/stderr |

## 命令

```sh
python scripts/check_async_qos2.py
```

脚本自己起停只监听回环随机端口的真实 Mosquitto 2.1.4（`allow_anonymous true` /
`persistence false`），跑 `examples/async-qos2`（native，MQTT 3.1.1 明文 TCP）：用
`moonbitlang/core/async/socket` 的 `Tcp` 驱动 `async.AsyncClient`，示例在线上逐帧
打印 `WIRE_READ` / `WIRE_WRITE`（不改变的 MQTT 语义，只观察字节边界）。

1. 订阅方（`clean_session=true`）CONNECT → CONNACK → SUBSCRIBE
   `moon/async/qos2/#` QoS2 → SUBACK；
2. 发布方（`clean_session=false`）CONNECT → CONNACK → 正常 QoS2 往返：
   PUBLISH `moon/async/qos2/data` payload `async-qos2-ok` QoS2 →
   broker PUBREC → AsyncClient 自动排队 PUBREL → broker PUBCOMP；
3. 订阅方收到入站 QoS2 PUBLISH（`PublishReceived` 只派发一次）→ 自动回
   PUBREC → 收 PUBREL → 自动回 PUBCOMP；
4. 重连 DUP 路径：发布方再发 QoS2 PUBLISH `moon/async/qos2/replay` payload
   `async-qos2-replay` 后**不等 PUBREC 直接断掉 TCP**（`on_transport_close`）；
   用同一 client id / `clean_session=false` 新建 TCP 并 `reconnect()`，broker 回
   `CONNACK session_present=1`（broker `-v` 日志 `Sending CONNACK ... (1, 0)`），
   `AsyncClient::feed_bytes` 自动把 `DUP=1` 的 QoS2 PUBLISH 放进待发队列并写回
   TCP（`WIRE_WRITE ... PUBLISH qos=2 dup=true packet_id=2`）；随后完成
   PUBREC → PUBREL → PUBCOMP；
5. 订阅方在发布方 PUBREL 之后收到 replay 消息（broker 日志第二条
   `Sending PUBLISH ... q2 ... 'moon/async/qos2/replay'`），同样回
   PUBREC → PUBCOMP；双方 DISCONNECT。

本机实测摘要行：

```text
ASYNC_QOS2 executed=43 passed=43 failed=0
```

关键实测行（原文见日志）：

- `CONNACK role=publisher phase=replay accepted=true session_present=true`
- `WIRE_WRITE role=publisher PUBLISH qos=2 dup=true packet_id=2`
- `REPLAY_DUP_PUBLISH role=publisher phase=replay dup=true qos=2 packet_id=2`
- broker `-v` 日志：`Received PUBLISH ... (d0, q2, ... 'moon/async/qos2/data')`、
  `Received PUBLISH ... (d1, q2, ... 'moon/async/qos2/replay')`、两次
  `Sending PUBREC` / `Received PUBREL` / `Sending PUBCOMP`，以及订阅方两次
  `Sending PUBLISH ... q2` 与 `Received PUBREC` / `Sending PUBREL` / `Received PUBCOMP`。

## 覆盖范围与边界（如实记录）

- **覆盖**：`examples/async-qos2` + `scripts/check_async_qos2.py` 真实 Mosquitto 2.1.4
  链路覆盖出站 QoS2（PUBLISH→PUBREC→PUBREL→PUBCOMP）、入站 QoS2（订阅方收
  一条 QoS2 PUBLISH 只派发一次并回 PUBREC/PUBCOMP）、以及 `session_present=1`
  重连后的 `DUP=1` QoS2 PUBLISH 重放与完整握手；43 项检查全过。
- **不可观测边界**：broker 内部 QoS2 去重表、持久会话内部状态与重传定时器不可观测，
  示例打印 `BOUNDARY broker_internal_qos2_state=not-observable`；只按线上帧、broker
  `-v` 日志与客户端事件/字节计数核对，不宣称覆盖 broker 内部实现。
- **与既有 async QoS2 白盒的关系**：`async/async_qos2_test.mbt`（3 条，四后端）继续
  覆盖离线状态推进与重复帧边界；本目录是真实 broker 链路证据，二者均保留。
- **其它边界**：`async/AsyncClient` 不持有 socket/定时器，示例由 `@socket.Tcp` 驱动；
  明文同步 `client/`+`transport/` 路径、既有公开 API 与 3.1.1 行为未改；未验证真实
  broker 对 QoS2 重传定时器/重复 PUBREL 的行为（该部分在 `docs/evidence/2026-12-31-mqtt5-qos2/`
  的 MQTT 5.0 QoS2 路径单独记录，本示例为 3.1.1）。CI `.github/workflows/ci.yml`
  的 `mqtt5-interop` job 增加 `moon build examples/async-qos2 --target native`、运行
  `python3 scripts/check_async_qos2.py` 与 `grep -qF -- "ASYNC_QOS2 executed=43 passed=43 failed=0"`
  step，failure artifact 加入 `/tmp/async-qos2.log`；既有断言未改。
