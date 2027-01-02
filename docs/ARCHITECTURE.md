# 架构

moon-mqtt 由七个包组成：四个纯计算包、一个 js 宿主包、两个 native 包。

![架构总览](assets/architecture.png)

- **纯计算**：`protocol/` `session/` `core/` `async/`，四后端可测
- **浏览器宿主**：`browser/`，js 后端，持有 `core/ClientCore`，WebSocket 由 JS 胶水层持有
- **native 宿主**：`client/` + `transport/`，C FFI TCP

两条运行路径共用 `protocol/` 与 `session/`：

- **浏览器**：`browser/` 持有 `core/`；JS 胶水层持有 WebSocket，`onopen` 发 CONNECT，`onmessage` 把字节喂给 `core.feed()`，出站字节写回 broker。
- **native**：`client/` 组合 `protocol/` + `session/` + `transport/`，走 C FFI TCP，不经过 `core/`。

## 分层职责

### `protocol/`（纯计算，四后端）

只做报文字节数组 ↔ 结构体的转换。不持有状态，不做 I/O。

- `connect.mbt`：CONNECT 编码 / CONNACK 解码
- `publish.mbt`：PUBLISH 编解码
- `subscribe.mbt`：SUBSCRIBE/SUBACK/UNSUBSCRIBE/UNSUBACK 编解码
- `ping.mbt`：PINGREQ/PINGRESP/DISCONNECT 编解码
- `fixed_header.mbt`：固定头 + 剩余长度变长编码
- `topic.mbt`：topic filter 匹配（`+` / `#`）
- `decode.mbt`：统一入站分发 `decode_packet`
- `bytes_util.mbt`：字节读写辅助
- M5.x 的 5.0 显式模块（不接入 3.1.1 默认路径）：`session_expiry.mbt`、`subscribe_options.mbt`、`subscription_identifier.mbt`、`will_properties.mbt`、`message_expiry.mbt`、`request_response.mbt`、`publish_properties.mbt`、`topic_alias.mbt`、`flow_control.mbt`、`request_problem_information.mbt`、`qos2_v5.mbt`、`unsubscribe_v5.mbt`、`auth_v5.mbt`、`connack_assignment_v5.mbt`（0.7.24）、`connack_capabilities_v5.mbt`（0.7.25）、`disconnect_v5.mbt`（0.7.26）

### `session/`（纯计算，四后端）

持有会话状态，但不做 I/O。所有函数都是 `(store, input) -> (new_store, output)` 形式，方便单测。

- `SessionStore`：在途 QoS1/2 PUBLISH 表
  - `record_outbound(pkt)`：分配 packet_id，记录到 inflight
  - `on_puback/pubrec/pubcomp`：推进状态机
  - `replay()`：断线重连时产出待重发字节序列
  - `snapshot()/restore()`：字节级落盘快照
- packet_id 分配器：1..65535 循环，跳过 inflight 已占用 id

### `core/`（纯计算，四后端）

连接状态机，是 B 方案的核心：胶水层（JS WebSocket 或 C FFI）持有 socket，`core/` 只导出纯函数。

- `ClientCore::new(opts)` / `with_session(opts, store)`：初始状态 = Connecting
- `snapshot_session()` / `restore_session(opts, snapshot)`：完整会话快照，覆盖出站握手、入站 QoS2 去重、订阅表与 packet-id 游标；存储介质由应用注入
- `start() -> Array[Int]`：socket 打开后调用，返回 CONNECT 帧字节
- `feed(bytes) -> (Array[CoreEvent], Array[Int])`：喂入 broker 字节，返回事件列表 + 需要回发的出站字节
  - 收到 CONNACK → 状态切 Connected，抛 `ConnackReceived`
  - 收到 PUBLISH → 抛 `PublishReceived`；QoS1 自动追加 PUBACK，QoS2 自动追加 PUBREC
  - 收到 PUBREL → 自动追加 PUBCOMP
  - 收到 PUBACK/PUBREC/PUBCOMP → 推进内部 `SessionStore`（出站在途 QoS 握手）
- `on_transport_close()` / `reconnect_bytes()`：断线时状态切 Disconnected、SessionStore 保留；重连时重置状态、清 framer 残留缓冲、重新编码 CONNECT
- `reconnect_policy.mbt`：`ReconnectPolicy` 自动重连配额（连续失败最多 3 次、连接成功归零、主动断开不扣配额、达到上限后停止、手动重新连接重置），四后端可测；`browser/` 胶水层经 `browser_ws_opened` / `browser_ws_closed` 调用同一套状态转移
- `Framer`：把 socket 推过来的字节流拆成完整 MQTT 帧，处理半包 / 粘包

`core/` 不 import 任何 WebSocket / socket 依赖，同一份代码在四个后端下零改动编译。native 上 `core/` 供测试使用，`client/` 不走它；浏览器路径由 `core/` 驱动。

完整快照恢复采用全有或全无校验。出站条目沿用 `SessionStore::restore` 的字节与阶段校验；入站 packet-id 必须位于 1..65535 且不重复；订阅过滤器、QoS 和重复 topic 同样会被拒绝。这样坏盘或不完整的外部数据不会生成一份看似可用、实际会重复投递的会话。

### `persistence/`（纯计算，四后端）

把 `ClientSessionSnapshot` 编码为带版本号的 JSON，或从 JSON 严格解码。该层拒绝重复键、错误类型与未知版本；`core/` 再负责 MQTT 状态语义校验。文件、数据库和浏览器存储可以共用此格式。

### `persistence/native/`（Native）

基于 MoonBit async fs 的原子文件适配器。新快照先 Full-sync 到同目录临时文件，再 rename 替换正式文件；崩溃故障注入验证 rename 前失败不会破坏上一份已提交快照。

### `async/`（纯计算，四后端）

`core/ClientCore` 之上的非阻塞外观。不持有 socket，不做任何 I/O，也不自带定时器：调用方自己管理传输（TCP / WebSocket / 事件循环），把收到的字节交给 `feed_bytes`，再取走待发字节与事件。

- `AsyncClient`：持有一个 `ClientCore`
- `feed_bytes(bytes)`：喂入入站字节；先处理事件（含 `session_present=1` 在途重放）再追加 `core.feed` 的自动应答字节，同批 `CONNACK` + 入站 PUBLISH 时重放帧排在自动 PUBACK/PUBREC 之前
- `drain_pending()`：取走待写回传输的字节
- `drain_events()`：取走 CoreEvent 队列
- `subscribe` / `unsubscribe` / `publish` / `pingreq` / `disconnect` / `reconnect`：出站入口，字节进待发队列
- 收 SUBACK 且全部 accepted 时把订阅落进本地表，`unsubscribe` 从表里删除

当前这个包是状态机外观，不含 socket 与定时器：驱动完全由调用方负责。2026-12 起 TLS 两条路径已经把它接到真实异步 IO 运行时上——`transport/tls`、`transport/mtls` 用 `moonbitlang/core/async/socket` 的 `Tcp` 做读写，`examples/tls-probe`、`examples/mtls-probe` 用 `@async.with_timeout_opt` 套每轮读超时（本机 7/7 与 5/5）；明文 native 路径仍走阻塞式 `transport/` + `client/`（有意保留，公开签名不变）。它与 `browser/` 的 js 单例胶水是两条并列路径，互不替代。

### `browser/`（js only）

浏览器宿主的高层封装。内部持有 `core/ClientCore`，WebSocket 对象由 JS 胶水层持有，MoonBit 侧只做纯计算。

- `connect(host, port, client_id)`：WSS + `clean_session=true`
- `connect_opts(host, port, opts)`：自定义 CONNECT，可带认证 / 遗嘱 / clean_session
- `connect_persistent(host, port, client_id)`：`clean_session=false`，重连后拿回同一个会话
- `on_connect` / `on_suback` / `on_message`：CONNACK、SUBACK、PUBLISH 回调。`on_suback` 只在 broker 接受全部订阅项时触发；被拒的 SUBACK（含 0x80）交给 `report_error`；`async` 侧同一张决策表里 `SubackRejected` 也带返回码
- `subscribe` / `publish` / `disconnect`
- `publish` 支持 QoS0/1/2：QoS1/2 走 `core.publish()`，packet_id 与在途由 `core/` + `session/` 管理
- 断线后 1 秒自动重连，连续失败最多 3 次、连接成功归零、主动断开不扣配额、达到上限后不再重试、手动重新连接重置（计数由 `core.ReconnectPolicy` 管理，经 `browser_ws_opened` / `browser_ws_closed` 接线）；`session_present=1` 时把在途帧 replay 出去（不重订），`session_present=0` 时把本地订阅表里的 filter 自动打包成 SUBSCRIBE 重发
- 限制：单连接全局状态，一个页面实例只支持一个 client

### `transport/`（native only）

C FFI 原生 socket。Windows 用 winsock2，Linux/macOS 用 POSIX socket。

- `connect(host, port)`：阻塞连接
- `read_some(max)` / `write(bytes)`：读写原始字节
- `wait_read(timeout_ms)`：select 等待可读，用于 poll_once 超时
- `close()`：关闭 socket

字节经 MoonBit `String` 的 UTF-16 单元承载（每个单元存一个 0-255 字节值），避免 C 侧构造/返回数组。TLS 走独立的 `transport/tls` 子包（async，复用工具链 Schannel/OpenSSL 后端），与本包的同步明文 TCP 并列，见 `docs/TLS_SCOPE.md`。

### `client/`（native only）

把 `protocol/` + `session/` + `transport/` 组装成 `MqttClient`。阻塞式单线程。注意：native 路径不经过 `core/`，读帧与握手由 `client/` 自身完成。

- `connect_opts(host, port, ConnectPacket)`：握手 CONNECT/CONNACK
- `publish(topic, payload, qos)`：QoS0 直发 / QoS1 等 PUBACK / QoS2 三段握手
- `subscribe_with_handler(filter, qos, handler)`：注册回调
- `poll_once(timeout_ms)`：读一帧并派发
- `poll_loop(rounds, timeout_ms)`：连调 poll_once，自动心跳
- `reconnect()`：重连 + 带旧 store + 自动 replay
- `disconnect()`：发 DISCONNECT 并关 socket

## 数据流

### native 入站 PUBLISH 派发

```
broker ──bytes──► transport.read_some
                      │
                      ▼
              client.read_frame（拼帧：固定头 + 剩余长度变长）
                      │
                      ▼
              protocol.decode_packet
                      │
            ┌─────────┼─────────┐
            ▼         ▼         ▼
         PUBLISH   PUBACK/...  PINGRESP/SUBACK/...
            │         │         │
            ▼         ▼         ▼
       回 PUBACK/  推进 store   静默消化
       PUBREC+
            │
            ▼
       按 topic filter 匹配 subs 表，调 handler(topic, payload)
```

### 浏览器 / Node 入站（core.feed 循环）

```
broker ──WebSocket──► JS onmessage
                          │
                          ▼
                  core.feed(bytes)
                   │            │
                   ▼            ▼
              events[]     outgoing[]
              (给应用)    (胶水层写回 socket)
```

## 测试矩阵

| 包 / 示例 | wasm | wasm-gc | js | native |
|---|---|---|---|---|
| `protocol/` | ✅ | ✅ | ✅ | ✅ |
| `session/` | ✅ | ✅ | ✅ | ✅ |
| `core/` | ✅ | ✅ | ✅ | ✅ |
| `async/` | ✅ | ✅ | ✅ | ✅ |
| `browser/` | - | - | ✅ | - |
| `transport/` | - | - | - | ✅ |
| `client/` | - | - | - | ✅（`client_wbtest.mbt` 36 条，经 `Conn` 假连接覆盖主路径） |
| `examples/pubsub` | - | ✅ | - | ✅ |
| `examples/resume` | - | ✅ | - | ✅ |
| `examples/browser-demo` | - | - | ✅ | - |
| `examples/ws-spike` | - | - | ✅ | - |

四后端测试全绿（2027-01-01 季度验收复跑，0.7.23 已发布快照）：native 503/503、wasm 429/429、wasm-gc 418/418、js 420/420；0.7.24（新增 M5.3 第十四段 9 条白盒）为 native 512/512、wasm 438/438、wasm-gc 427/427、js 429/429；0.7.25（新增 M5.3 第十五段 10 条白盒）为 native 522/522、wasm 448/448、wasm-gc 437/437、js 439/439；0.7.26（新增 M5.3 第十六段 7 条白盒）为 native 529/529、wasm 455/455、wasm-gc 444/444、js 446/446；`moon fmt --check` 与 `moon check --target all --deny-warn` 四后端 0 警告，CI 同口径。证据 `docs/evidence/2027-01-quarter-final/`、`docs/evidence/2027-01-01-mqtt5-connack-params/` 与 `docs/evidence/2027-01-02-mqtt5-disconnect/`。0.7.1–0.7.26 落地的 M5.x 显式 5.0 模块（`protocol/session_expiry.mbt`、`protocol/will_properties.mbt`、`protocol/qos2_v5.mbt`、`protocol/unsubscribe_v5.mbt`、`protocol/auth_v5.mbt`、`protocol/connack_assignment_v5.mbt`、`protocol/connack_capabilities_v5.mbt`、`protocol/disconnect_v5.mbt`、`session/qos2_v5.mbt`、`session/auth_v5.mbt`、`session/connack_params_v5.mbt`、`session/connack_capabilities_v5.mbt` 等）只在显式 level 5 入口使用，不接入 3.1.1 默认路径；纯计算层和 JSON 快照编解码四后端可测，`browser/` 与两个浏览器示例只编 js，`transport/`、`client/` 与原子文件存储只编 native。
