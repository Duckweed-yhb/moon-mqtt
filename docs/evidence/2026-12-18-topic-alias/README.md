# 2026-12-18 MQTT 5.0 Topic Alias（0x22/0x23）真实 Mosquitto 2.1.4 证据（M5.3 第八段 / 0.7.10）

本目录记录 0.7.10 的 Topic Alias Maximum 与 Topic Alias 真实链路证据。**真实对端
只有 Mosquitto 2.1.4**；未使用 `scripts/stub_broker_311.py`（桩不参与本目录结论）。
目录日期按 0.7.10 提交的 `git log -1 --format=%cs` 取 `2026-12-18`。

## 规范条款（MQTT 5.0 OASIS Standard 原文，2026-12-18 取回核对）

- **§3.1.2.11.5 Topic Alias Maximum（CONNECT，0x22）**：34（0x22）+ Two Byte Integer；
  重复包含是 Protocol Error；缺席默认 0；表示 Client 愿意从 Server 接受的最高别名值；
  Server MUST NOT 发送大于该值的 Topic Alias `[MQTT-3.1.2-26]`；缺席或 0 时 Server
  MUST NOT 发送任何 Topic Alias `[MQTT-3.1.2-27]`。
- **§3.2.2.3.8 Topic Alias Maximum（CONNACK，0x22）**：同样的 Two Byte Integer 语法、
  重复 Protocol Error 与缺席默认 0；表示 Server 愿意从 Client 接受的最高别名值；
  Client MUST NOT 发送大于该值的 Topic Alias `[MQTT-3.2.2-17]`；缺席或 0 时 Client
  MUST NOT 发送任何 Topic Alias `[MQTT-3.2.2-18]`。
- **§3.3.2.3.4 Topic Alias（PUBLISH，0x23）**：35（0x23）+ Two Byte Integer；重复
  包含是 Protocol Error；非零长度 Topic Name + Alias 建立映射，之后可用零长度 Topic
  Name + 同一 Alias 复用；发送端可用同一 Alias + 不同非零 Topic Name 覆盖映射；映射
  仅在当前 Network Connection 有效 `[MQTT-3.3.2-7]`；Alias 0 不允许 `[MQTT-3.3.2-8]`；
  Client MUST NOT 发送大于 CONNACK 上限的值 `[MQTT-3.3.2-9]`；Client MUST 接受
  1..<=CONNECT 上限的值 `[MQTT-3.3.2-10]`；Server MUST NOT 发送大于 CONNECT 上限的
  值 `[MQTT-3.3.2-11]`；Server MUST 接受 1..<=CONNACK 上限的值 `[MQTT-3.3.2-12]`；
  两个方向的映射彼此独立。
- **§3.3.2.1**：Topic Name 为零长度且没有 Topic Alias 是 Protocol Error。

## 实测链路

命令：`python scripts/check_mqtt5_topic_alias.py`

1. 起真实 Mosquitto 2.1.4（回环随机端口，`allow_anonymous true` / `persistence false`）；
2. 跑 `moon run examples/live_mqtt5_topic_alias --target native -- 127.0.0.1 <port>`：
   - 订阅方 5.0 CONNECT 带 `0x22=5`、发布方带 `0x22=3`；两者 CONNACK 属性段实发
     11 字节 `22000a27001e8480210014`，首位 `0x22 000a` = 10（broker 允许客户端发送
     的别名上限），客户端用 `decode_leading_topic_alias_maximum` 读到 10；
   - **客户端→服务端**（发布方按 client→server 映射表发送 4 条 PUBLISH）：
     * seq 1：主题 `moon/mqtt5/topicalias/request`，未命中 → 带全名 + alias 1 建立；
     * seq 2：同一主题命中 → 零长度主题名 + alias 1；
     * seq 3：主题 `moon/mqtt5/topicalias/other`，未命中 → 带全名 + alias 2；
     * seq 4：主题 `moon/mqtt5/topicalias/request` 命中 → 零长度主题名 + alias 1；
     broker `-v` 日志按 4 帧转发且主题均为还原后的完整主题名
     （`request`、`request`、`other`、`request`），订阅端按 server→client 映射表
     还原主题 `restored_topics_exact=true`；
   - **服务端→客户端**：订阅方 CONNECT 公布 Topic Alias Maximum=5 后，Mosquitto 2.1.4
     实际向订阅端下发了 Topic Alias：4 帧分别读到
     `wire_alias=1/1/2/1`、`wire_topic_omitted=false/true/false/true`、
     `props_bytes=3`（只含 0x23 属性），订阅端映射表把别名-only 帧还原为正确主题；
     `SERVER_TO_CLIENT_ALIAS observed=true`。即 **本机 Mosquitto 2.1.4 上两个方向都
     有真实别名收发**（不是只验证单方向）；harness 仍只核对输出与实测一致，不强制
     其它版本 broker 一定下发服务端→客户端别名；
3. 核对客户端 stdout、退出码 0 与 broker `-v` 日志（4 条 PUBLISH 的接收与转发、
   两客户端 DISCONNECT）；摘要行
   `MQTT5_TOPIC_ALIAS executed=20 passed=20 failed=0`。

## 采集环境

| 项 | 值 |
| --- | --- |
| 采集时间 | 2026-12-18（git 提交日；日志里的 `collected_at` 为系统本地时间 `2026-12-18T15:24:24+08:00`） |
| 基提交 | `67e2ee3`（0.7.9）；0.7.10 提交随后 |
| 主机 | Windows 11，回环 `127.0.0.1` |
| 真实 broker | `C:\Program Files\mosquitto\mosquitto.exe`，**Mosquitto 2.1.4** |
| 客户端 | `moon run examples/live_mqtt5_topic_alias --target native -- 127.0.0.1 <port>` |
| harness | `python scripts/check_mqtt5_topic_alias.py` |

## 文件

| 文件 | 内容 |
| --- | --- |
| [`01-topic-alias-harness.log`](./01-topic-alias-harness.log) | harness 完整 stdout（客户端输出、20 项 PASS、broker 日志末 25 行、`MQTT5_TOPIC_ALIAS executed=20 passed=20 failed=0`）与 `exit_code: 0` |
| [`02-client.log`](./02-client.log) | 直接跑客户端的完整 stdout（CONNECT/CONNACK `broker_topic_alias_maximum=10`、4 条 `PUBLISH_SENT`、4 条 `RECV ... wire_alias=... wire_topic_omitted=...`、`SERVER_TO_CLIENT_ALIAS observed=true`、`DONE topic_alias`）与 `exit_code: 0` |
| [`03-mosquitto-broker.log`](./03-mosquitto-broker.log) | 与 `02-client.log` 同一次运行的 Mosquitto 2.1.4 `-v` 日志（版本行、两客户端 `p5` 连接与 DISCONNECT、4 条 PUBLISH 的 `Received/Sending PUBLISH`） |

## 没证明什么（如实写明）

- 没有向真实 broker 发送非法场景观察 broker 断连/拒绝：Alias 0、别名超 CONNACK/
  CONNECT 上限、重复 0x23、未映射别名、零长度主题且无 Topic Alias 均由
  `protocol/topic_alias_test.mbt` 白盒覆盖。
- 没有用 broker 配置 `max_topic_alias 0` 单独起实例验证「Topic Alias Maximum=0 时
  真实 broker 拒绝客户端别名」；发送/接收侧 max=0 行为由白盒覆盖。
- 没有抓取 broker 内部转发帧做逐字节比对；「broker 转发主题名还原正确」由订阅端
  解码结果与 broker `-v` 日志中的完整主题名共同佐证。
- 没有验证跨 Network Connection 的映射隔离（规范要求不携带）；映射表是每个
  `TopicAliasTable`/`TopicAliasState` 实例独立持有、连接结束即丢弃，白盒覆盖了
  两方向独立，无跨连接持久化代码路径。
- 未做清单保持不变：Receive Maximum、Maximum Packet Size、Request Problem
  Information、Reason String、Assigned Client Identifier、Server Keep Alive、
  Authentication Method / Data、AUTH、共享订阅、5.0 路径 QoS2、认证类属性；全量
  reason code / 全量属性一次性铺开永久不做。高层 `client/` `core/` 仍只走 3.1.1。
