# 2026-12-17 MQTT 5.0 Message Expiry Interval（0x02，PUBLISH 侧）真实 Mosquitto 2.1.4 证据（M5.3 第五段 / 0.7.7）

本目录记录 0.7.7 的真实链路属性读写证据。**真实对端只有 Mosquitto 2.1.4**；未使用
`scripts/stub_broker_311.py`（桩不参与本目录结论）。目录日期按 0.7.7 提交的
`git log -1 --format=%cs` 取 `2026-12-17`。

## 实测链路

命令：`python scripts/check_mqtt5_message_expiry.py`

1. 起真实 Mosquitto 2.1.4（回环随机端口，`allow_anonymous true` / `persistence false`）；
2. 跑 `moon run examples/live_mqtt5_message_expiry --target native -- 127.0.0.1 <port>`：
   - 订阅方 5.0 CONNECT → SUBSCRIBE `moon/mqtt5/expiry/#`；
   - 发布方 5.0 发出两条 PUBLISH：
     * `moon/mqtt5/expiry/with`，payload `expiry-120`，PUBLISH Properties 带 `0x02` +
       `00 00 00 78`（120 秒）；
     * `moon/mqtt5/expiry/none`，payload `expiry-absent`，PUBLISH Properties 长度 0（缺失
       0x02，默认不过期）；
   - 订阅方解码并读回属性：带属性的消息 `message_expiry_interval=120 props_bytes=5`，
     缺失属性的消息 `message_expiry_interval=0 props_bytes=0`；
   - 本地投递判定演示（MQTT 5 §3.3.2.4）：`elapsed_seconds=0/119` → `DELIVER`，
     `elapsed_seconds=120` → `DROP ... reason=message expiry interval elapsed`；
     缺失属性 `elapsed_seconds=4294967295` → `DELIVER ... reason=no_expiry`；
3. 核对客户端 stdout、退出码 0 与 broker `-v` 日志（broker 日志记录两条 PUBLISH 的
   接收与转发）；摘要行 `MQTT5_MESSAGE_EXPIRY executed=15 passed=15 failed=0`。

## 采集环境

| 项 | 值 |
| --- | --- |
| 采集时间 | 2026-12-17（git 提交日；日志里的 `collected_at` 为系统本地时间 `2026-12-17T12:47:13+08:00`） |
| 基提交 | `30ba275`（0.7.6）；0.7.7 发布提交随后 |
| 主机 | Windows 11（`Windows-11-10.0.22631-SP0`），回环 `127.0.0.1` |
| 真实 broker | `C:\Program Files\mosquitto\mosquitto.exe`，**Mosquitto 2.1.4** |
| 客户端 | `moon run examples/live_mqtt5_message_expiry --target native -- 127.0.0.1 <port>` |
| harness | `python scripts/check_mqtt5_message_expiry.py` |

## 文件

| 文件 | 内容 |
| --- | --- |
| [`01-message-expiry-harness.log`](./01-message-expiry-harness.log) | harness 完整 stdout（客户端输出、15 项 PASS、broker 日志末 25 行、`MQTT5_MESSAGE_EXPIRY executed=15 passed=15 failed=0`）与 `exit_code: 0` |
| [`02-client.log`](./02-client.log) | 直接跑客户端的完整 stdout（`RECV ... message_expiry_interval=120/0`、`DELIVER`/`DROP` 判定、`DONE message_expiry`）与 `exit_code: 0` |
| [`03-mosquitto-broker.log`](./03-mosquitto-broker.log) | 与 `02-client.log` 同一次运行的 Mosquitto 2.1.4 `-v` 日志（版本行、两条 PUBLISH 的 `Received/Sending PUBLISH`、两客户端 DISCONNECT） |

## 没证明什么（如实写明）

- **只验证了属性写入与回读链路**：真实 broker 立即转发两条消息，订阅端读回
  `message_expiry_interval=120` 与缺失时的 0；**没有构造 broker 端过期丢弃**
  （例如持久会话离线排队超过 1 秒后重连不投递）——该项按任务要求只做属性读写链路。
- **本地过期丢弃**是协议层纯函数 `message_expiry_expired` / `PublishPacket::is_expired` /
  `PublishPacket::message_expiry_drop_reason` 与示例中的本地缓存等待判定演示，由
  `protocol/message_expiry_test.mbt` 白盒覆盖（过期/未过期/缺失三条路径）；本仓当前
  没有 5.0 消息本地缓存队列，高层 `client/` `core/` `browser/` `async/` 仍只走 3.1.1，
  因此没有把该判定接进会缓存 5.0 消息的队列（不存在该队列）。
- 未做清单保持不变：AUTH 报文、共享订阅、Message Expiry 之外的其它属性语义
  （Receive Maximum / Topic Alias / PUBLISH 侧 User Property 等）、Request/Response 其余
  属性、5.0 路径 QoS2、认证类属性；全量 reason code / 全量属性一次性铺开永久不做。
