# 2026-12-15 MQTT 5.0（M5.1/M5.2）真实对端证据

本目录是 `scripts/check_mqtt5_interop.py` 对**真实 Mosquitto 2.1.4** 跑 3.1.1 与 5.0
两次会话往返的原始输出。要回答的问题：按级别的编解码（M5.1）与 Properties 跳读/占位
（M5.2）在真实 broker 上是不是真的通，且被跳过的属性字节数与 broker 下发的长度一致。

## 环境与命令

| 项 | 值 |
| --- | --- |
| 采集时间 | 见日志头部 `# captured:`（2026-12-15，本机时区 +08:00） |
| 主机 | Windows（本机开发机），未在 CI runner 上跑 |
| broker | Mosquitto **2.1.4**（`C:\Program Files\mosquitto\mosquitto.exe`），`listener 127.0.0.1:<随机端口>` + `allow_anonymous true` |
| 客户端 | `moon run examples/live_mqtt5 --target native -- 127.0.0.1 <port> 4\|5` |
| harness | `python scripts/check_mqtt5_interop.py` |
| 原始日志 | [`01-mqtt5-interop.log`](./01-mqtt5-interop.log)（23 条 PASS + 两级别完整 stdout + broker 日志行） |

复现：

```sh
python scripts/check_mqtt5_interop.py
# 或指定 broker：set MOON_MQTT_MOSQUITTO=C:\Program Files\mosquitto\mosquitto.exe
```

## 证明了什么

摘要行 `MQTT5_INTEROP executed=23 passed=23 failed=0`。两级别各走一遍完整流程，**两个进程退出码 0**：

| 流程步 | 3.1.1（level 4） | 5.0（level 5） |
| --- | --- | --- |
| CONNECT | `level=4 name=MQTT 3.1.1`，帧里没有属性段 | `level=5 name=MQTT 5.0`，keep_alive 后带 `0x00`（空 Properties Length） |
| CONNACK | `negotiated=4 properties_bytes=0` | `negotiated=5 properties_bytes=11`，broker 实发 11 字节属性 |
| SUBSCRIBE/SUBACK | `SUBACK packet_id=1 accepted=true` | 同左，SUBACK 属性 0 字节 |
| PUBLISH(QoS1)/PUBACK | 收到 `PUBACK packet_id=2` | `PUBACK packet_id=2 reason=0`，属性 0 字节 |
| 收回声 → 回 PUBACK → DISCONNECT | `ECHO topic=moon/mqtt5/echo payload_bytes=11` → `DISCONNECT level=4` → `DONE` | 同左，`DISCONNECT level=5` → `DONE` |

**被跳过的 Properties 字节数 vs broker 实际下发**：5.0 每次收到带属性段的帧，客户端打印
`PROPERTIES <what> skipped=N bytes=<hex> frame=<hex>`；harness 用一个**独立的 Python 解析器**
重新解析 `frame` 的固定头、剩余长度与变长属性长度，核对 `skipped == 帧里声明的属性长度 ==
实际属性字节数`，四条全部一致（connack 11 字节、suback/publish/puback 各 0 字节）：

- CONNACK 帧 `200e00000b22000a27001e8480210014`：剩 14 字节 = ack flags(1) + reason(1) + 属性长度(1, =0x0B) + 11 字节属性；
- 属性内容只作为不透明字节透传，**未解释**（M5.2 的边界，属性语义在 M5.3）。

**broker 侧协议级别**：Mosquitto 日志里两条 `New client connected ... (p4, c1, k60)` 与
`(p5, c1, k60)` —— 服务端独立记到一次 protocol level 4、一次 level 5，不是客户端自说自话。

**3.1.1 路径未变**：level 4 的每一步都打印 `skipped=0 (3.1.1: no properties field)`，
且同一批白盒断言 `encode_connect_at_level(4) == encode_connect`、`encode_publish_at_level(4) ==
encode_publish`、`decode_*_at_level(…, 4)` 与原入口等价（`protocol/mqtt5_test.mbt`）。

## 没证明什么

- **不是完整 MQTT 5.0 客户端**：`examples/live_mqtt5` 是按级别编解码的往返探针，走
  protocol + transport 两层；`client/`、`core/`、`browser/`、`async/` 这些高层路径仍按 3.1.1
  级别发 CONNECT，**默认协议级别仍是 4**。M5.3 落地前不要把「库支持 MQTT 5.0」理解为
  `@client.connect` 会谈 5.0。
- **不解释属性**：11 字节 CONNACK 属性只被跳读与透传；不建立任何属性语义（Topic Alias、
  Session Expiry 等全部未支持，见 `docs/MQTT5_COVERAGE.md`）。
- **原因码没建表**：5.0 只映射了 CONNACK 的 0（成功）与 132（0x84 不支持该版本），
  SUBACK 里 ≥0x80 的原因只当「被拒」，PUBACK reason 原样返回不解释。
- **没有对 3.1.1 以外的旧 broker 验证降级**：判版函数 `negotiate_protocol_level` 有单测
  （5.0 被拒 → 退回 4），但本机没有只支持 3.1.1 的 broker，**降级真链路未执行**。
- **未进 CI**：`check_mqtt5_interop.py` 尚未串进 `.github/workflows/ci.yml`；本机跑通不等于
  runner 上跑过。
- QoS2、持久会话、遗嘱、TLS 上的 5.0 均未覆盖。
