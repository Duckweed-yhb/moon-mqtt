# 2026-12-16 MQTT 5.0 Session Expiry Interval 证据（桩 broker，M5.3 第一段）

本目录记录 M5.3 第一段「Session Expiry Interval（属性 0x11）」在
`examples/live_mqtt5_session_expiry` 与 `scripts/stub_broker_311.py --v5-session-expiry`
之间的真链路：5.0 CONNECT 带 0x11=60 → 5.0 CONNACK 回显同一个 60 → 5.0 QoS1
往返 → 5.0 DISCONNECT 再带 0x11=60，进程退出码 0。

## 桩不是可互操作对端

**`scripts/stub_broker_311.py` 是测试夹具，不是 MQTT broker 实现，也不是互操作对端。**
`--v5-session-expiry` 只做 Session Expiry Interval 场景需要的事：解析 5.0 CONNECT
可变头 Properties 里的 0x11（4 字节大端秒数，其它属性 id 显式报错）、在 5.0
CONNACK 里回显同一个值、按 5.0 布局处理 SUBSCRIBE/PUBLISH/回声/DISCONNECT。它
**不**实现会话保留（不会在断链后真的保留订阅与在途消息），没有 QoS2、遗嘱、
保留消息、认证、TLS，也不解释 0x11 之外的属性。

因此：

- 本目录**只证明**「0x11 在 CONNECT 里按 `0x11 + 4 字节大端` 编出去、对端在
  CONNACK 里回显后被本库解出同一个值、DISCONNECT 里也能带同一个属性」这一条；
- **不**证明真实 broker 的 Session Expiry 过期语义，也不证明跨断链会话恢复；
  真实 broker 的 3.1.1/5.0 往返证据仍是 Mosquitto 2.1.4 的
  `docs/evidence/2026-12-15-mqtt5-properties/`，本目录不引用为互操作证据；
- 桩日志逐帧打印协议级别、属性原始字节与 hex，可被外部逐字节复核；harness
  `scripts/check_mqtt5_session_expiry.py` 同时核对客户端输出与桩日志两侧。

## 文件

| 文件 | 内容 |
| --- | --- |
| [`01-stub.log`](./01-stub.log) | 桩 broker 原始日志：CONNECT 里的 `session_expiry_interval=60`、回出的 CONNACK `hex=2008000005110000003c`、5.0 SUBSCRIBE/PUBLISH/回声、DISCONNECT 里的 `session_expiry_interval=60` |
| [`02-client.log`](./02-client.log) | `moon run examples/live_mqtt5_session_expiry --target native -- 127.0.0.1 18833 60` 的完整 stdout、stderr 与**退出码 0**，含采集时间、基提交、工具链版本 |
| [`03-session-expiry-harness.log`](./03-session-expiry-harness.log) | `python scripts/check_mqtt5_session_expiry.py` 的输出：`MQTT5_SESSION_EXPIRY executed=17 passed=17 failed=0`（harness 自己起桩在随机端口） |

## 采集条件

| 项 | 值 |
| --- | --- |
| 采集时间 | 2026-12-15T17:24:17+08:00（目录名按任务指定为 2026-12-16） |
| 基提交 | `028035e`（0.7.2 + CI 修复提交）；0.7.3 发布提交随后 |
| 工具链 | `moon 0.1.20261126 (ccd306a 2026-11-26)` |
| 主机 | Windows 本机（桩与客户端都在本机回环）；CI 上另有 `mqtt5-interop` job 真跑 |
| 桩 | `python scripts/stub_broker_311.py --port 18833 --v5-session-expiry` |
| 客户端 | `moon run examples/live_mqtt5_session_expiry --target native -- 127.0.0.1 18833 60` |

## 观察到的链路（逐行可核）

客户端（`02-client.log`）：

```text
CONNECT host=127.0.0.1:18833 level=5 session_expiry=60
CONNACK level=5 accepted=true session_expiry=60 properties_bytes=5
SUBACK packet_id=1 accepted=true
PUBLISH packet_id=2 qos=1 payload_bytes=9
PUBACK packet_id=2 reason=0
ECHO topic=moon/mqtt5/session payload=expiry-ok payload_bytes=9
DISCONNECT level=5 session_expiry=60
DONE session_expiry=60
```

桩侧（`01-stub.log`）：

```text
stub: recv CONNECT protocol_level=5 client_id=moon-mqtt5-se-… session_expiry_interval=60 bytes=47
stub: sent CONNACK 0x00 Success session_expiry_interval=60 (5.0 layout: ack_flags=0 reason=0x00) bytes=10 hex=2008000005110000003c
stub: recv frame type=8 level=5 bytes=26
stub: sent SUBACK packet_id=1 qos=1 (5.0 layout) bytes=6 hex=900400010001
stub: recv frame type=3 level=5 bytes=34
stub: publish topic=moon/mqtt5/session qos=1 packet_id=2 payload_bytes=9 properties_bytes=0
stub: sent PUBACK packet_id=2 bytes=4 hex=40020002
stub: sent echo PUBLISH topic=moon/mqtt5/session packet_id=1 payload_bytes=9 (5.0 layout) bytes=34 hex=322000126d6f6f6e2f6d717474352f73657373696f6e0001006578706972792d6f6b
stub: recv frame type=14 level=5 bytes=9
stub: recv DISCONNECT level=5 reason=0 session_expiry_interval=60
```

属性编码本身（白盒 `protocol/session_expiry_test.mbt` 逐字节断言）：

- 原始属性：`11 00 00 00 3c`（id 0x11 + 4 字节大端 60）；
- CONNECT 可变头里：`05 11 00 00 00 3c`（Properties Length=5 + 属性）；
- CONNACK：`20 08 00 00 05 11 00 00 00 3c`；
- DISCONNECT：`e0 07 00 05 11 00 00 00 3c`（reason 0x00 + Properties Length=5 + 属性）。

## 没证明什么

- **没有真实 broker 的会话过期语义证据**：Mosquitto 的过期/断链保留行为未在本机
  以此场景验证；本目录只用桩证明字节与编解码边界。
- **DISCONNECT 修改会话过期的 broker 语义未验证**：只验证了本库把 0x11 编进
  DISCONNECT 且桩按 5.0 布局解析回来。
- **其它 5.0 属性仍未支持**：Receive Maximum / Topic Alias / User Property / Will
  Delay 等仍列在 `docs/MQTT5_COVERAGE.md`「未支持（待补，M5.3）」里；`decode_session_expiry_interval`
  遇到 0x11 之外的属性 id 明确报错，不猜长度。
- CI：harness 已接进 `.github/workflows/ci.yml` 的 `mqtt5-interop` job；本目录
  的 `03-session-expiry-harness.log` 是本机 Windows 实测，不是 runner 日志。
