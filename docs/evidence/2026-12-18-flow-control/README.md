# 2026-12-18 MQTT 5.0 Receive Maximum / Maximum Packet Size（0x21/0x27）真实 Mosquitto 2.1.4 证据（M5.3 第九段 / 0.7.11）

本目录记录 0.7.11 的 Receive Maximum 与 Maximum Packet Size 真实链路证据。**真实对端
只有 Mosquitto 2.1.4**；未使用 `scripts/stub_broker_311.py`（桩不参与本目录结论）。
目录日期按 0.7.11 提交的 `git log -1 --format=%cs` 取 `2026-12-18`。

## 规范条款（MQTT 5.0 OASIS Standard 原文，2026-12-18 取回核对）

取回地址：`https://docs.oasis-open.org/mqtt/mqtt/v5.0/os/mqtt-v5.0-os.html`
（保存于会话 scratch `mqtt5-spec.html`，逐节核对）。

- **§3.1.2.11.3 Receive Maximum（CONNECT，0x21）**：33（0x21）Byte；后跟 Two Byte
  Integer。重复包含或值为 0 都是 Protocol Error；表示 Client 愿意并发处理的 QoS 1 与
  QoS 2 发布数量（不限制 QoS 0）；仅当前 Network Connection 有效；缺席默认 65,535；
  用法见 §4.9。
- **§3.1.2.11.4 Maximum Packet Size（CONNECT，0x27）**：39（0x27）Byte；后跟 Four
  Byte Integer，表示 Client 愿意接受的最大报文尺寸；缺席时除协议自身的剩余长度编码
  与报头限制外不设上限；重复包含或值为 0 都是 Protocol Error；报文大小是 MQTT Control
  Packet 的全部字节数（§2.1.4）。Server MUST NOT 发送超过该值的报文
  `[MQTT-3.1.2-24]`；Client 收到超限报文按 Protocol Error 用 DISCONNECT 0x95
  （Packet too large）处理；Server 遇到过大报文 MUST 丢弃且不发送
  `[MQTT-3.1.2-25]`。
- **§3.2.2.3.3 Receive Maximum（CONNACK，0x21）**：同样的 Two Byte Integer 语法、
  重复/0 为 Protocol Error 与缺席默认 65,535；表示 Server 愿意为 Client 并发处理
  的 QoS 1/2 发布数量（不限制 QoS 0）；仅当前连接有效；用法见 §4.9。
- **§3.2.2.3.6 Maximum Packet Size（CONNACK，0x27）**：同样的 Four Byte Integer
  语法、重复/0 为 Protocol Error 与缺席不限制语义；表示 Server 愿意接受的最大报文
  尺寸；Client MUST NOT 发送超过该值的报文 `[MQTT-3.2.2-15]`；Server 收到超限报文按
  Protocol Error 用 DISCONNECT 0x95（Packet too large）处理。
- **§3.3.4 PUBLISH Actions**：Client MUST NOT 发送超过 Receive Maximum 条尚未收到
  PUBACK / PUBCOMP / 原因码 >= 128 的 PUBREC 的 QoS 1/2 PUBLISH
  `[MQTT-3.3.4-7]`；如果 Server 收到超过 Receive Maximum 条尚未回复 PUBACK/PUBCOMP
  的 QoS 1/2 PUBLISH，用 DISCONNECT 0x93（Receive Maximum exceeded）；反过来 Server
  MUST NOT 发送超过 Receive Maximum 条未确认 QoS 1/2 PUBLISH `[MQTT-3.3.4-9]`；
  Client 收到超限时用 DISCONNECT 0x93；配额用尽也不得延迟 PUBLISH 之外的报文
  `[MQTT-3.3.4-8]` / `[MQTT-3.3.4-10]`。
- **§4.9 Flow Control**：初始 send quota 为不超过 Receive Maximum 的非零值
  `[MQTT-4.9.0-1]`；每发一条 QoS > 0 的 PUBLISH 配额减 1，归零后 MUST NOT 再发
  QoS > 0 PUBLISH `[MQTT-4.9.0-2]`，可以继续发 QoS 0，且 MUST 继续处理并回复所有
  其它控制报文 `[MQTT-4.9.0-3]`；每收到 PUBACK 或 PUBCOMP（不论原因码）或收到
  原因码 >= 0x80 的 PUBREC 配额加 1，且不会超过初始配额；send quota 与
  Receive Maximum 都不跨 Network Connection 保留。

## 实测链路

命令：`python scripts/check_mqtt5_flow_control.py`

1. 起真实 Mosquitto 2.1.4（回环随机端口，`allow_anonymous true` / `persistence false`）；
2. 跑 `moon run examples/live_mqtt5_flow_control --target native -- 127.0.0.1 <port>`：
   - **① CONNACK 两项实际取值与本库解析一致**：订阅方/发布方 5.0 CONNECT 分别带
     `0x21=1`/`0x21=10` 与 `0x27=65536`；两者 CONNACK 属性段实发 11 字节
     `22000a27001e8480210014`（`0x22=10`、`0x27=2000000`、`0x21=20`），客户端用
     `decode_connack_flow_control` 与单属性解码器 `decode_connack_receive_maximum` /
     `decode_connack_maximum_packet_size` 读出 `broker_receive_maximum=20`、
     `broker_maximum_packet_size=2000000`；harness 独立解析 `props_hex` 得
     `raw_0x21=20`、`raw_0x27=2000000` 并与客户端打印逐项一致，然后
     `FlowControlState::set_peer_limits` 生效：`peer_receive_maximum=20`、
     `peer_maximum_packet_size=2000000`、`send_quota=20`；
   - **② 本端 Receive Maximum 设小（1）时服务端在途行为**：发布方发 3 条 QoS1
     PUBLISH（`moon/mqtt5/flowcontrol/data`，packet id 1/2/3），broker 逐条回
     PUBACK 给发布方，但只向订阅方发出第 1 条（`Sending PUBLISH ... m1`），第 2、3 条
     要等订阅方 PUBACK 后才发送（见 `03-mosquitto-broker.log` 第 31-35 行：收到
     `PUBACK ... Mid: 1` 后才 `Sending PUBLISH ... m2`，收到 `Mid: 2` 后才发 `m3`）。
     订阅方读第一条后**先不发 PUBACK**，在 500ms 窗口内确认没有第二帧到达：
     `INFLIGHT_WINDOW timeout_ms=500 frames_before_ack=1 server_exceeded=false`；
     客户端本地守卫演示未确认 1 条时再收到 QoS1 会被拒：
     `INBOUND_GUARD local_receive_maximum=1 unacked=1 second_rejected=true
     reason_has_0x93=true`；随后逐条 PUBACK，3 条按序收完
     `SERVER_INFLIGHT observed_max_unacked=1 limit=1 within_limit=true`。
     即 **Mosquitto 2.1.4 遵守客户端公布的小 Receive Maximum，把后续 PUBLISH 节流在
     1 条在途之内**，没有向订阅方超发；向真实 broker 构造「服务端超发被客户端 0x93
     断连」未做（合规 broker 不会超发，客户端侧 0x93 拒绝由白盒与示例第 2 步守卫覆盖）；
   - **③ 超过对端 Maximum Packet Size 的 PUBLISH 被拒发**：发布方用 CONNACK 的
     `0x27=2000000` 构造 payload 长度 2,000,100 的 QoS0 PUBLISH，编码后整帧
     `size=2000138` 超过上限，`plan_outgoing_publish` 返回
     `Err("outgoing packet size 2000138 exceeds peer maximum packet size 2000000")`，
     打印 `OVERSIZE_REJECT limit=2000000 size=2000138 rejected=true ...`；broker `-v`
     日志里**没有** `moon/mqtt5/flowcontrol/oversize` 主题（确实未发送）；随后同连接
     发一条小 QoS0 到 `moon/mqtt5/flowcontrol/after` 成功（broker 日志收到），证明
     拒发没有破坏连接；
3. 核对客户端 stdout、退出码 0 与 broker `-v` 日志（两客户端 `p5` 连接、3 条 QoS1
   `Received PUBLISH` 与转发节流、1 条 after QoS0、两客户端 DISCONNECT）；摘要行
   `MQTT5_FLOW_CONTROL executed=28 passed=28 failed=0`。

## 采集环境

| 项 | 值 |
| --- | --- |
| 采集时间 | 2026-12-18（git 提交日；日志里的 `collected_at` 为系统本地时间 `2026-12-18T18:29:08+08:00`） |
| 基提交 | `be8e77a`（0.7.10）；0.7.11 提交随后 |
| 主机 | Windows 11，回环 `127.0.0.1` |
| 真实 broker | `C:\Program Files\mosquitto\mosquitto.exe`，**Mosquitto 2.1.4** |
| 客户端 | `moon run examples/live_mqtt5_flow_control --target native -- 127.0.0.1 <port>` |
| harness | `python scripts/check_mqtt5_flow_control.py` |

## 文件

| 文件 | 内容 |
| --- | --- |
| [`01-flow-control-harness.log`](./01-flow-control-harness.log) | harness 完整 stdout（客户端输出、28 项 PASS、broker 日志末 30 行、`MQTT5_FLOW_CONTROL executed=28 passed=28 failed=0`）与 `exit_code: 0` |
| [`02-client.log`](./02-client.log) | 直接跑客户端的完整 stdout（CONNECT/CONNACK/FLOW_STATE、3 条 PUBLISH_SENT/PUBACK_RECV、3 条 RECV/PUBACK_SENT、`INFLIGHT_WINDOW`、`OVERSIZE_REJECT`、`DONE flow_control`）与 `exit_code: 0` |
| [`03-mosquitto-broker.log`](./03-mosquitto-broker.log) | 与 `02-client.log` 同一次运行的 Mosquitto 2.1.4 `-v` 日志（版本行、两客户端 `p5` 连接与 DISCONNECT、3 条 QoS1 的 `Received PUBLISH`、按 PUBACK 逐条 `Sending PUBLISH` 的节流顺序、after QoS0） |

## 没证明什么（如实写明）

- 没有向真实 broker 发送超过其 Maximum Packet Size 的报文观察 broker 用 DISCONNECT
  0x95 断连：本库在客户端侧就拒发（满足 `[MQTT-3.2.2-15]` Client MUST NOT 发送），
  broker 侧 0x95 行为未构造；本端 Maximum Packet Size 入站超限的 `check_incoming_packet_size`
  0x95 拒绝由白盒覆盖。
- 没有让真实 broker 超发 Receive Maximum 以观察客户端发 DISCONNECT 0x93：Mosquitto
  2.1.4 实测遵守客户端公布的 Receive Maximum=1（节流而非超发）；本端
  `note_incoming_publish` 的超限 0x93 拒绝由白盒与示例 `INBOUND_GUARD` 行演示。
- 没有向真实 broker 发送 0x21=0 / 0x27=0 / 重复 0x21/0x27 / 截断属性观察 broker
  断连：这些 Protocol Error 的编码/解码拒绝由 `protocol/flow_control_test.mbt` 覆盖。
- 没有验证 send quota / Receive Maximum 跨 Network Connection 重置的真实链路行为；
  由 `FlowControlState` 每连接新建实例的设计与白盒覆盖。
- 未做清单保持不变：Request Problem Information、Reason String、Assigned Client
  Identifier、Server Keep Alive、Authentication Method / Data、AUTH、共享订阅、
  5.0 路径 QoS2、认证类属性；全量 reason code / 全量属性一次性铺开永久不做。高层
  `client/` `core/` 仍只走 3.1.1。

## 0.7.12 补记（2026-12-18）

本目录的 `01-flow-control-harness.log` 是 0.7.11 时的 28 项全通过记录（本机 Mosquitto
2.1.4），保持原样不改。0.7.11 发布后 GitHub runner 的同名作业变红，原因是 runner 用 apt
装的 Mosquitto 是 2.0.x，CONNACK 只回 0x21、不回 0x27，harness 把「对端未宣告 0x27」
判成 FAIL。0.7.12 的处置：

- `scripts/check_mqtt5_flow_control.py` 新增 SKIP 语义：`connack-flow-control-observed`
  与 `oversize-publish-rejected` 在对端无 0x27 时记 SKIP 并打印缺席即不限制的原因；
  `connack-receive-maximum-observed` 成为新的硬检查（0x21 必须真被宣告）。
- 摘要行变为 `executed=… passed=… skipped=… failed=…`；本机 Mosquitto 2.1.4 重跑为
  `executed=29 passed=29 skipped=0 failed=0`（新增的 0x21 硬检查通过，0x27=2000000 仍在）。
- CI 只接受两种精确形状：29/29/skipped=0（对端回 0x27）或 30/28/skipped=2（对端不回 0x27），
  且 skipped=2 时必须存在两条带原因的 SKIP 行。

因此本目录的证据依旧是 Mosquitto 2.1.4 的超尺寸拒发实测；runner 上 2.0.x 的跑法是把
该子项如实标为未验证，而不是把它算成通过。
