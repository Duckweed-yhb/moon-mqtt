# 2026-12-17 MQTT 5.0 请求/响应属性（0x19/0x1A/0x08/0x09）真实 Mosquitto 2.1.4 证据（M5.3 第六段 / 0.7.8）

本目录记录 0.7.8 的请求/响应属性真实链路证据。**真实对端只有 Mosquitto 2.1.4**；
未使用 `scripts/stub_broker_311.py`（桩不参与本目录结论）。目录日期按 0.7.8 提交的
`git log -1 --format=%cs` 取 `2026-12-17`。

## 实测链路

命令：`python scripts/check_mqtt5_request_response.py`

1. 起真实 Mosquitto 2.1.4（回环随机端口，`allow_anonymous true` / `persistence false`）；
2. 跑 `moon run examples/live_mqtt5_request_response --target native -- 127.0.0.1 <port>`：
   - 订阅方 5.0 CONNECT 携带 Request Response Information（0x19=1）
     （`level=5 request_response_information=1`）；broker 接受连接（p5）并回 CONNACK，
     CONNACK 属性段 11 字节 `22000a27001e8480210014`。按 MQTT 5.0 属性长度手工/逐项
     核对为：0x22 Topic Alias Maximum=0x000a（10）、0x27 Maximum Packet Size=0x001e8480
     （2000000）、0x21 Receive Maximum=0x0014（20）；**不含 0x1A Response Information**。
     本仓单个属性解析器只认 0x1A、遇到未知首 id 0x22 按设计报错不猜长度，因此示例
     如实打印 `RESPONSE_INFORMATION role=subscriber status=unparsed
     detail=unsupported property id 0x22 in response information parser` 与原始
     `props_hex`，不伪造 Response Information；
   - 订阅方 SUBSCRIBE `moon/mqtt5/reqresp/#` 成功；
   - 发布方 5.0 CONNECT（不带 0x19）后发两条 PUBLISH：
     * `moon/mqtt5/reqresp/request`，payload `reqresp-request`，PUBLISH Properties 带
       Response Topic `0x08` = `moon/mqtt5/reqresp/reply/1` 与 Correlation Data `0x09` =
       `CA FE 01 02`（订阅端读回 `props_bytes=36`）；
     * `moon/mqtt5/reqresp/plain`，payload `reqresp-plain`，PUBLISH Properties 长度 0
       （订阅端读回 `response_topic=absent correlation_data=absent props_bytes=0`）；
   - 经真实 broker 转发后，订阅端校验 `response_topic=moon/mqtt5/reqresp/reply/1`、
     `correlation_data=cafe0102` 原样到达（`FORWARD_CHECK ... exact=true`）；
3. 核对客户端 stdout、退出码 0 与 broker `-v` 日志（两条 PUBLISH 的接收与转发、
   两客户端 DISCONNECT）；摘要行 `MQTT5_REQUEST_RESPONSE executed=17 passed=17 failed=0`。

## 采集环境

| 项 | 值 |
| --- | --- |
| 采集时间 | 2026-12-17（git 提交日；日志里的 `collected_at` 为系统本地时间 `2026-12-17T15:00:50+08:00`） |
| 基提交 | `a6c4559`（0.7.7）；0.7.8 提交随后 |
| 主机 | Windows 11，回环 `127.0.0.1` |
| 真实 broker | `C:\Program Files\mosquitto\mosquitto.exe`，**Mosquitto 2.1.4** |
| 客户端 | `moon run examples/live_mqtt5_request_response --target native -- 127.0.0.1 <port>` |
| harness | `python scripts/check_mqtt5_request_response.py` |

## 文件

| 文件 | 内容 |
| --- | --- |
| [`01-request-response-harness.log`](./01-request-response-harness.log) | harness 完整 stdout（客户端输出、17 项 PASS、broker 日志末 25 行、`MQTT5_REQUEST_RESPONSE executed=17 passed=17 failed=0`）与 `exit_code: 0` |
| [`02-client.log`](./02-client.log) | 直接跑客户端的完整 stdout（`CONNECT ... request_response_information=1/0`、`CONNACK ... props_hex=22000a27001e8480210014`、`RESPONSE_INFORMATION ... status=unparsed ...`、`PUBLISH_SENT`/`RECV`、`FORWARD_CHECK`、`ABSENT_CHECK`、`DONE request_response`）与 `exit_code: 0` |
| [`03-mosquitto-broker.log`](./03-mosquitto-broker.log) | 与 `02-client.log` 同一次运行的 Mosquitto 2.1.4 `-v` 日志（版本行、两客户端 `p5` 连接与 DISCONNECT、两条 PUBLISH 的 `Received/Sending PUBLISH`） |

## 没证明什么（如实写明）

- **Mosquitto 2.1.4 没有回 CONNACK Response Information（0x1A）**：收到带 0x19=1 的
  CONNECT 后，它的 CONNACK 属性段只有 0x22/0x27/0x21 三个属性，不含 0x1A。因此
  **真实链路上只验证了「客户端发出 0x19=1、broker 接受 CONNECT、客户端收到并记录
  CONNACK 原始属性段」**；0x1A 的编码与在 CONNACK 属性段中的解码由
  `protocol/request_response_test.mbt` 白盒覆盖（含独立构造 5.0 CONNACK 帧），
  **没有**在真实 broker 上验证 0x1A 的下发与回读。
- CONNACK 属性段先出现 0x22（其它 5.0 属性），本仓的单属性解析器按设计拒绝未知 id
  （不猜测其值长度），所以示例输出 `status=unparsed` 而非 `status=absent`；这不代表
  已逐项解析其余 CONNACK 属性——本仓未引入 5.0 全量属性表。
- **只验证了 0x08/0x09 经 broker 原样转发到订阅端**：发布方写入 Response Topic 与
  Correlation Data，真实 broker 转发后订阅端读回原样值；没有构造「订阅端再按
  Response Topic 回发响应」的完整应用层请求/响应往返，也没有验证 broker 对
  Response Topic 语义（例如别名/权限）的特殊处理。
- 未做清单保持不变：Request Problem Information、AUTH 报文、共享订阅、其它 5.0 属性
  语义、5.0 路径 QoS2、认证类属性；全量 reason code / 全量属性一次性铺开永久不做。
  高层 `client/` `core/` `browser/` `async/` 仍只走 3.1.1。
