# 2026-12-18 MQTT 5.0 遗嘱属性（Will Properties）与 Will Delay 真实 Mosquitto 2.1.4 证据（M5.3 第四段）

本目录记录 0.7.6 的两段真实实测。**真实对端只有 Mosquitto 2.1.4**；本轮没有使用
`scripts/stub_broker_311.py` 作为证据（桩不实现遗嘱，不能替遗嘱互操作说话）。

- ① Will Delay Interval = 3s、5.0 CONNECT 带 Session Expiry=60 且非干净断开（不发
  DISCONNECT 直接关 TCP）→ 订阅方收到遗嘱，记录精确 `closed_at_ms` /
  `received_at_ms` / `elapsed_ms`；
- ② 同样的 Will Delay=3 连接断开后约 1s，同 clientId 以 Clean Start=0 重连 →
  遗嘱被取消；订阅方在从断开算起的 **5000ms 超时窗口** 内必须收不到任何 PUBLISH。

同时验证 CONNECT 的 Will Properties 白名单六项：`0x18 Will Delay Interval`、
`0x01 Payload Format Indicator`、`0x03 Content Type`、`0x08 Response Topic`、
`0x09 Correlation Data`、`0x26 User Property`；白名单外属性原样不猜（`unknown_raw`）。

## 实测结果（不取整、不美化）

| 场景 | 证据文件 | 精确值 |
| --- | --- | --- |
| ① 直接跑客户端（`02-client.log`） | `WILL_RECEIVED ...` | `closed_at_ms=1797411525001`、`received_at_ms=1797411528026`、**`elapsed_ms=3025`**，退出码 0 |
| ① 跑 harness（`01-will-delay-harness.log`） | `MEASURED ...` | `closed_at_ms=1797411535001`、`received_at_ms=1797411538031`、**`elapsed_ms=3030`**，`MQTT5_WILL_DELAY executed=18 passed=18 failed=0` |
| ② 重连前早期窗口（`02-client.log` / `01-...`） | `NO_EARLY_DELIVERY ...` | `elapsed_ms=1011 frames=0` / `elapsed_ms=1007 frames=0`（3s 内没有提前投递） |
| ② 同 clientId 重连 | `RECONNECT ...` | `after_ms=1011 session_present=true within_window=true` / `after_ms=1007 ...`（均在 3s 内） |
| ② 取消后的超时窗口 | `WILL_CANCELLED ...` | `waited_ms=5007 window_ms=5000 frames=0` / `waited_ms=5002 window_ms=5000 frames=0`（收到 0 帧） |
| broker 侧日志（`03-mosquitto-broker.log`） | Mosquitto `-v` | A 的遗嘱在断开约 3s 后 `Sending PUBLISH to ... 'moon/mqtt5/will/delay'`；B 重连后 `No will message specified` 且后续无 cancel 主题的 `Sending PUBLISH` |

**Mosquitto 2.1.4 的 Will Delay 计时按整秒量化（实测现象，如实记录）**：
本机调试中，若在秒中关闭 TCP，Mosquitto 会按 `floor(time(NULL)) + 3s` 触发，实测出现
过 `elapsed_ms=2169` 与 `elapsed_ms=2615`（提前不足 1s）。本轮示例只把「关闭 A」这个
动作对齐到整秒边界附近（`@async.sleep` 到秒边界附近后轻转等待到边界后 1～2ms），
避免把 broker 的整秒定时器相位当成协议延迟；对齐后实测为 3017 / 3028 / 3025 / 3030ms。
harness 的断言下界是 `3000 - 50ms = 2950ms`（仅 50ms 调度/测量容差，不是放宽到能接受
立即投递），上界 5000ms；客户端日志里的 `elapsed_ms` 始终原样打印、不取整。

## 采集环境

| 项 | 值 |
| --- | --- |
| 采集时间 | 2026-12-16T16:58:44+08:00（目录名按任务指定为 2026-12-18） |
| 基提交 | `f94d690`（0.7.5）；0.7.6 发布提交随后 |
| 工具链 | `moon 0.1.20261126 (ccd306a 2026-11-26)` |
| 主机 | Windows 11（`Windows-11-10.0.22631-SP0`），回环 `127.0.0.1` |
| 真实 broker | `C:\Program Files\mosquitto\mosquitto.exe`，**Mosquitto 2.1.4**（broker 日志首行与 `mosquitto -h` 均认到 2.1.4） |
| 客户端 | `moon run examples/live_mqtt5_will_delay --target native -- 127.0.0.1 <port> 3` |
| harness | `python scripts/check_mqtt5_will_delay.py`（自己起真实 Mosquitto，随机回环端口） |

CI 的 `mqtt5-interop` job 新增 `Run MQTT 5.0 will delay harness against Mosquitto` 一步，
跑同一个 `scripts/check_mqtt5_will_delay.py` 并以
`MQTT5_WILL_DELAY executed=[0-9]+ passed=[0-9]+ failed=0` 为通过判据（无 `|| true`），
失败日志 `/tmp/mqtt5-will-delay.log` 进同一 artifact。CI runner 上由 apt 安装的
Mosquitto 版本会由 harness 的 `broker version:` 行原样打印；本目录的 2.1.4 是本机实测。

## Will Properties 白名单（不是 5.0 全量属性）

`protocol/will_properties.mbt`：

- 编码/解码六项：`0x18`（4 字节大端秒数，0..4294967295）、`0x01`（1 字节 0/1）、
  `0x03`（UTF-8 string）、`0x08`（UTF-8 string，合法 topic name、不得含通配符）、
  `0x09`（binary data）、`0x26`（UTF-8 string pair，可重复保序）；
- 未知 id：不猜值类型/长度/名字，从该 id 起的剩余字节原样收进 `unknown_raw`，重编码
  原样写回（`protocol/will_properties_test.mbt` 有断言）；
- 接入：`ConnectPacket` 增加 `will_properties` 字段与 `with_will_properties`；
  `encode_connect_at_level(…, 5)` 在 will topic 之前写 `encode_properties(will_raw)`
  （默认空仍输出 `0x00`，与 0.7.5 逐字节一致）；`encode_connect_v5_with_session_expiry`
  同时写 CONNECT 的 `0x11` 与 Will Properties；
  `decode_connect_will_properties(frame)` 从完整 5.0 CONNECT 帧取回并解码；
- 3.1.1（level 4）带非空 Will Properties 编码时 abort；白盒 16 条在
  `protocol/will_properties_test.mbt`，四后端各 +16。

## 文件

| 文件 | 内容 |
| --- | --- |
| [`01-will-delay-harness.log`](./01-will-delay-harness.log) | `python scripts/check_mqtt5_will_delay.py` 完整 stdout（客户端输出、逐项 PASS、`MEASURED will_delay_elapsed_ms=3030`、broker 日志末 25 行、`MQTT5_WILL_DELAY executed=18 passed=18 failed=0`）与 `exit_code: 0` |
| [`02-client.log`](./02-client.log) | 直接跑 `examples/live_mqtt5_will_delay` 的完整 stdout（含 `WILL_RECEIVED ... elapsed_ms=3025`、`NO_EARLY_DELIVERY`、`RECONNECT`、`WILL_CANCELLED`）与 `exit_code: 0` |
| [`03-mosquitto-broker.log`](./03-mosquitto-broker.log) | 与 `02-client.log` 同一次运行的真实 Mosquitto 2.1.4 `-v` 日志（版本行、两段 CONNECT、B 会话接管、无 cancel 遗嘱发送） |

## 没证明什么（没做清单）

- **AUTH 报文**、**共享订阅**、**Message Expiry Interval**、Request/Response 其余属性
  （Request Response Information / Request Problem Information 与 PUBLISH 侧的
  Response Topic / Correlation Data）、**5.0 路径的 QoS2**、认证类属性
  （Authentication Method / Data 等）均未做；3.1.1 既有的 QoS2 能力不在本轮改动范围。
- 没有跑 5.0 遗嘱的 QoS1/QoS2、Retain、Will Delay 跨会话过期（Session Expiry 先于
  Will Delay）等其它组合；只验证了上面两段与 broker 日志可核的路径。
- 未铺 5.0 全量属性；`0x11` / `0x0B` / 订阅选项 / Will Properties 六项白名单之外的属性
  仍不解释。
