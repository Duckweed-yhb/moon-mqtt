# 2026-12-18 MQTT 5.0 PUBLISH 属性（0x01/0x03/0x26）真实 Mosquitto 2.1.4 证据（M5.3 第七段 / 0.7.9）

本目录记录 0.7.9 的 PUBLISH 侧 Payload Format Indicator（0x01）、Content Type（0x03）
与 User Property（0x26）真实链路证据。**真实对端只有 Mosquitto 2.1.4**；未使用
`scripts/stub_broker_311.py`（桩不参与本目录结论）。目录日期按 0.7.9 提交的
`git log -1 --format=%cs` 取 `2026-12-18`。

## 规范条款（MQTT 5.0 OASIS Standard 原文，2026-12-18 取回核对）

- **§3.3.2.3.2 Payload Format Indicator（0x01）**：1 字节，取值只有 0（载荷为未指定
  字节，等同不发该属性）与 1（载荷是 UTF-8 编码字符数据）；`[MQTT-3.3.2-4]` 服务端
  转发时 MUST 原样带出该属性；接收端 MAY 校验载荷格式，不符时可回 PUBACK/PUBREC/
  DISCONNECT 0x99（Payload format invalid）。
- **§3.3.2.3.9 Content Type（0x03）**：UTF-8 Encoded String（须符合 §1.5.4
  `[MQTT-3.3.2-19]`）；同一 PUBLISH 中重复出现是 Protocol Error；`[MQTT-3.3.2-20]`
  服务端 MUST 原样转发。
- **§3.3.2.3.7 User Property（0x26）**：UTF-8 String Pair，允许出现多次且同名可重复；
  `[MQTT-3.3.2-17]` 服务端 MUST 原样转发全部 User Property，`[MQTT-3.3.2-18]` 服务端
  MUST 保持转发顺序。

## 实测链路

命令：`python scripts/check_mqtt5_publish_properties.py`

1. 起真实 Mosquitto 2.1.4（回环随机端口，`allow_anonymous true` / `persistence false`）；
2. 跑 `moon run examples/live_mqtt5_publish_properties --target native -- 127.0.0.1 <port>`：
   - 订阅方 5.0 CONNECT + SUBSCRIBE `moon/mqtt5/pubprops/#`；
   - 发布方 5.0 PUBLISH `moon/mqtt5/pubprops/with`（payload `pubprops-payload`，合法
     UTF-8）同时带：
     * `0x01` Payload Format Indicator = 1；
     * `0x03` Content Type = `application/json;charset=utf-8`；
     * `0x26` User Property 5 条（含同名重复、固定顺序）：
       `trace-id=abc-123`、`seq=1`、`color=red`、`seq=2`、`color=blue`；
     * `0x08` Response Topic = `moon/mqtt5/pubprops/reply/1` 与 `0x09` Correlation Data =
       `CA FE 01 02`（与上一段既有属性同帧）；
   - 另发一条不带任何属性的 PUBLISH `moon/mqtt5/pubprops/plain`（payload
     `pubprops-plain`）；
   - 订阅端解码并逐项比对：带属性那条读回
     `payload_format_indicator=1 content_type=application/json;charset=utf-8
     user_properties=5 props_bytes=137`，User Property 顺序
     `trace-id=abc-123|seq=1|color=red|seq=2|color=blue` 原样（同名重复顺序保留），
     `0x08`/`0x09` 原样；无属性那条 `payload_format_indicator=absent
     content_type=absent user_properties=0 props_bytes=0`；
3. 核对客户端 stdout、退出码 0 与 broker `-v` 日志（两条 PUBLISH 的接收与转发、
   两客户端 DISCONNECT）；摘要行
   `MQTT5_PUBLISH_PROPS executed=14 passed=14 failed=0`。

**Mosquitto 2.1.4 对这三项属性没有丢弃或改写**：三项均原样到达订阅端，5 条 User
Property（含同名 `seq`/`color` 与无重复名的 `trace-id`）顺序与发送端一致，`0x08`/`0x09`
也原样保留。

## 采集环境

| 项 | 值 |
| --- | --- |
| 采集时间 | 2026-12-18（git 提交日；日志里的 `collected_at` 为系统本地时间 `2026-12-18T06:01:55+08:00`） |
| 基提交 | `b7d9d45`（0.7.8）；0.7.9 提交随后 |
| 主机 | Windows 11，回环 `127.0.0.1` |
| 真实 broker | `C:\Program Files\mosquitto\mosquitto.exe`，**Mosquitto 2.1.4** |
| 客户端 | `moon run examples/live_mqtt5_publish_properties --target native -- 127.0.0.1 <port>` |
| harness | `python scripts/check_mqtt5_publish_properties.py` |

## 文件

| 文件 | 内容 |
| --- | --- |
| [`01-publish-properties-harness.log`](./01-publish-properties-harness.log) | harness 完整 stdout（客户端输出、14 项 PASS、broker 日志末 25 行、`MQTT5_PUBLISH_PROPS executed=14 passed=14 failed=0`）与 `exit_code: 0` |
| [`02-client.log`](./02-client.log) | 直接跑客户端的完整 stdout（`PUBLISH_SENT`、`RECV ... props_bytes=137`、`USER_PROPERTIES_ORDER ...`、`CHECK ...`、无属性 `ABSENT_CHECK ...`、`DONE publish_properties`）与 `exit_code: 0` |
| [`03-mosquitto-broker.log`](./03-mosquitto-broker.log) | 与 `02-client.log` 同一次运行的 Mosquitto 2.1.4 `-v` 日志（版本行、两客户端 `p5` 连接与 DISCONNECT、两条 PUBLISH 的 `Received/Sending PUBLISH`） |

## 没证明什么（如实写明）

- **只验证了这三项属性经真实 broker 转发后原样到达订阅端**：没有抓取 broker 内部
  报文来核对转发帧逐字节；订阅端用本仓解码器读回的值与发送端一致，`props_bytes=137`
  说明属性段长度与发送端编码一致（`0x01` 2 字节 + `0x03` 33 字节 + 5 条 `0x26`
  65 字节 + `0x08` 30 字节 + `0x09` 7 字节）。
- 真实链路中 `0x01=1` 的载荷是合法 UTF-8，因此**没有验证 broker 对 `0x01=1` 非法
  载荷的校验行为**（§3.3.2.3.2 只规定接收端 MAY 校验并可回原因码 0x99）；本库发送
  侧也不替应用校验载荷字节与 `0x01=1` 的一致性。
- 没有向真实 broker 发送非法 `0x01`（非 0/1）、重复 `0x01`/`0x03`、截断或非法 UTF-8
  属性观察断连行为；这些协议错误拒绝由 `protocol/publish_properties_test.mbt` 白盒覆盖。
- 0x0B Subscription Identifier 由服务端在转发时按订阅附加，真实链路本段未把 0x0B 与
  新三项一起验证（客户端发 0x0B 不是规范允许的发送侧行为）；**0x01+0x02+0x03+0x08+
  0x09+0x0B+0x26 同帧解码**由白盒覆盖。
- 未做清单保持不变：Request Problem Information、AUTH 报文、共享订阅、其余 5.0 属性
  语义（Receive Maximum / Maximum Packet Size / Topic Alias / Reason String / Assigned
  Client Identifier / Server Keep Alive / Authentication Method / Data）、5.0 路径 QoS2、
  认证类属性；全量 reason code / 全量属性一次性铺开永久不做。高层 `client/` `core/`
  `browser/` `async/` 仍只走 3.1.1。
