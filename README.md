# moon-mqtt

在浏览器遥测面板中通过 WebSocket 订阅数据，或在原生程序中通过 TCP 收发消息。两个客户端共用 MoonBit 实现的 MQTT 3.1.1 编解码器和会话状态机，支持 QoS 0、1、2。

| 运行环境 | 使用的包 | 连接与恢复 |
|---|---|---|
| 浏览器（JS） | `browser/` | 回调式接口，断线后 1 秒自动重连 |
| 原生程序 | `client/` | 阻塞式接口，自动发送心跳。调用 `reconnect()` 可重放在途消息 |
| 自定义传输 | `protocol/`、`session/`、`core/` | 纯计算，可在 Native、JS、Wasm 和 Wasm-GC 上运行 |

QoS 2 在进程运行期间对入站消息去重。进程重启后的入站去重状态恢复和 MQTT 5.0 支持仍在开发范围之外。

## 在两个终端中发布和订阅消息

原生客户端支持 IPv4、IPv6 和 ASCII 域名。域名解析出多个地址时会依次尝试连接。CLI 的 IPv6 地址可直接写成 `::1`。

以下命令在仓库根目录运行。CLI 使用 MQTT 3.1.1、明文 TCP、匿名连接和 QoS 1。先启动允许本机匿名连接的 broker，例如在单独的终端运行 `mosquitto -p 1883`。

仓库还提供完全本地的 Mosquitto 双向互操作 Harness，自动验证 MoonBit→Mosquitto、Mosquitto→MoonBit、QoS 1、`+` 通配符、UTF-8 与保留消息；完整矩阵见 [`docs/INTEROPERABILITY.md`](docs/INTEROPERABILITY.md)：

```bash
python scripts/check_mosquitto_interop.py
```

在第一个终端运行订阅命令，等待出现 `SUBACK sensors/#`：

```sh
moon run cmd/moon-mqtt --target native -- sub 127.0.0.1 1883 "sensors/#" --once
```

在第二个终端发布一条消息：

```sh
moon run cmd/moon-mqtt --target native -- pub 127.0.0.1 1883 sensors/temp "23.5"
```

发布端收到 broker 确认后打印 `PUBACK sensors/temp`。订阅端打印 `sensors/temp 23.5` 后退出。省略 `--once` 可持续订阅，按 Ctrl+C 结束。运行 `moon run cmd/moon-mqtt --target native -- --help` 查看用法。

## 安装

需要 [MoonBit 工具链](https://www.moonbitlang.com/)（moon 0.1.20261104 及以上；源码用 `#derive(...)` 前缀写法，旧工具链不认）。浏览器项目用 js 后端，native 显式使用 `--target native`。

```bash
moon add Duckweed/moon-mqtt@0.3.17
```

包在 mooncakes 上的命名空间是 `Duckweed`，GitHub 仓库挂在 `Duckweed-yhb` 账号下。两者是同一位作者，`moon add` 用前者，仓库地址用后者。

也可以直接写进 `moon.mod`：

```toml
import {
  "Duckweed/moon-mqtt@0.3.17",
}
```

## 在线 demo

demo：https://duckweed-yhb.github.io/moon-mqtt/docs/demo/

入口页：https://duckweed-yhb.github.io/moon-mqtt/docs/ 。页面源文件在 `docs/demo/`。

页面连公共 EMQX `broker.emqx.io:8084`，订阅 `sensors/#` QoS1，收到 SUBACK 后发一条 QoS1 再收回自己的消息。点「强制断开（测试重连）」能走一次重连。完整 I/O 记录（首连、重连、QoS2）见 [docs/CASES.md](docs/CASES.md)。

页面支持 `?autotest=1` 自检：打开 https://duckweed-yhb.github.io/moon-mqtt/docs/demo/?autotest=1 ，页面自动走「连接 → 订阅 → 收发 → 强制断开 → 重连 → 重连后重订」5 步。全部通过时页面出现 `AUTOTEST: PASS` 结果框，日志末尾是 `[autotest] finished: PASS`（失败则 FAIL）。页面自检本身只负责执行和显示结果，下面的 Harness 负责自动启动浏览器并判定成败。

仓库还提供无头浏览器 Harness，启动本地静态服务器并让 Chrome 打开同一页面，再检查最终渲染的 `AUTOTEST: PASS`：

```bash
python scripts/check_browser_e2e.py
```

这条检查已作为独立 CI job 运行，覆盖真实浏览器、WebSocket 和公共 EMQX 的连接、订阅、QoS1 收发、断线重连与自动重订。它依赖公网 broker，因此与不联网的协议和状态机单测分开显示。

本地起服务：

```powershell
pwsh scripts/build-demo.ps1   # moon build --target js examples/browser-demo，产物复制到 docs/demo/
python -m http.server 8765    # 在仓库根目录
# 浏览器打开 http://127.0.0.1:8765/docs/demo/
```

页面加载同目录的 `browser-demo.js`，不依赖 `_build` 路径，所以直接静态托管也能跑。

## 浏览器用法

`browser/` 是 js 后端的高层封装，内部持有 `core/ClientCore`。WebSocket 对象由 JS 胶水层拿着，MoonBit 侧只做纯计算：`onopen` 发 CONNECT，`onmessage` 把字节喂给 `core.feed()`，回包再写回 broker。

```moonbit
// your-app/main.mbt
import {
  "Duckweed/moon-mqtt/browser" @browser,
  "Duckweed/moon-mqtt/protocol" @protocol,
}

fn main() -> Unit {
  let client = @browser.connect_persistent("broker.emqx.io", 8084, "my-browser-client")

  @browser.on_connect(client, fn() {
    println("connected")
    @browser.subscribe(client, "sensors/#", @protocol.qos1())
  })

  // SUBACK 之后再发，broker 已经建好订阅，能收到自己发的消息
  @browser.on_suback(client, fn() {
    @browser.publish(client, "sensors/hello", [0x68, 0x69], @protocol.qos1())
  })

  @browser.on_message(client, fn(topic, payload) {
    println("recv " + topic + " " + payload.length().to_string() + " bytes")
  })
}
```

API：

| 函数 | 说明 |
|---|---|
| `connect(host, port, client_id)` | WSS 连上去，发 CONNECT，clean_session=true |
| `connect_opts(host, port, opts)` | 自定义 CONNECT：认证、遗嘱、clean_session |
| `connect_persistent(host, port, client_id)` | clean_session=false，重连后拿回同一个会话 |
| `on_connect(client, handler)` | 收到 CONNACK 后回调 |
| `on_suback(client, handler)` | 收到 broker 接受全部订阅项的 SUBACK 后回调，适合在这里开始 publish。有任一项返回 0x80 时**不回调**，改走 `report_error`（`suback rejected: ...`），避免把拒绝当成功 |
| `on_message(client, handler)` | 收到 PUBLISH 时回调 `(topic, payload)` |
| `subscribe(client, topic, qos)` | 订阅主题（过滤器非法时上报并拒绝） |
| `unsubscribe(client, topic)` | 退订并同步删本地订阅表——不删的话重连自动重订会把它订回来 |
| `publish(client, topic, payload, qos)` | 发布消息，QoS0/1/2（非法 topic 上报并拒绝） |
| `on_error(client, handler)` | CONNACK 拒绝 / 畸形帧 / 被拒的订阅与发布 |
| `disconnect(client)` | 发 DISCONNECT 并关闭连接 |

无头 Chrome 实测（2026-11-04，连公共 EMQX，`?autotest=1` 模式，`clean_session=true`）：

```
[browser] session_present=0, resubscribe 0 topic(s)
[demo] connected, subscribing sensors/# QoS1
[browser] suback
[demo] suback, publishing QoS1 sensors/hello
[demo] recv topic=sensors/hello payload=2 bytes
```

点页面上的「强制断开（测试重连）」之后：

```
[browser] reconnect attempt #1 in 1s
[browser] session_present=0, resubscribe 1 topic(s)
[demo] reconnected, rely on core auto-resubscribe
[browser] suback
```

这一轮走 `clean_session=true`，broker 不保留会话，重连后回 `session_present=0`。`resubscribe 1 topic(s)` 是 `core/` 把本地订阅表里的 `sensors/#` 自动打包成 SUBSCRIBE 重发；demo 重连后不再手动订阅，第二个 SUBACK 完全来自这条重订帧。

换成 `connect_persistent`（`clean_session=false`）时 broker 会回 `session_present=1`，此时不重订，改为按 `replay()` 重发在途 QoS1/2 帧。

## 运行示例

| 示例 | 跑法 | 做什么 |
|---|---|---|
| `examples/pubsub` | `moon run examples/pubsub` | 报文编解码往返，不连 broker |
| `examples/resume` | `moon run examples/resume` | QoS2 中断重连时间线，纯计算 |
| `examples/scripted-broker` | `moon run examples/scripted-broker --target native` | 进程内脚本化 broker：CONNECT/SUBSCRIBE/PUBLISH QoS1+QoS2/PING/UNSUBSCRIBE/DISCONNECT 全链路，不需要网络 |
| `examples/browser-demo` | `pwsh scripts/build-demo.ps1` | 浏览器端到端，页面在 `docs/demo/` |
| `examples/ws-spike` | `moon build --target js examples/ws-spike` | 裸 WebSocket spike，留作协议层对照 |

### pubsub：报文编解码

```moonbit
let qos = match @protocol.qos_from_int(1) { Some(q) => q None => return }
let pkt = @protocol.PublishPacket::new(
  "sensors/temp", [0x32, 0x33], qos, false, false, 7,
)
let bytes = @protocol.encode_publish(pkt)
match @protocol.decode_publish(bytes) { ... }
```

输出：`encoded (20 bytes)` / `decoded: topic=sensors/temp payload=[50, 51] qos=1`

### resume：QoS2 中断重连

不连 broker，纯计算走一遍：发 QoS2 PUBLISH → 收 PUBREC → 断线 → 重连 replay → 发 PUBREL → 收 PUBCOMP → 清空。MQTT 3.1.1 持久会话语义的核心演示。

### browser-demo：浏览器端到端

见上文「在线 demo」。`examples/ws-spike/` 是更早的一次裸 WebSocket spike：胶水层直接手写 JS，收到 CONNACK 就订阅 `sensors/#` 并发一条 QoS2，用来对照协议层。

## Native TCP

`client/` 是阻塞式的 `MqttClient`，适合 CLI 和边缘遥测上报这类确定性场景。

```moonbit
// 自定义 CONNECT（带认证 + 遗嘱 + 持久会话）
let opts = @protocol.ConnectPacket::new("demo-client")
  .with_keep_alive(30)
  .with_clean_session(false)
  .with_auth("user", [0x70, 0x61, 0x73, 0x73])   // "pass"
  .with_will("status", "offline".to_bytes(), @protocol.qos1(), false)

let client = @client.connect_opts("broker.hivemq.com", 1883, opts)?

client.subscribe_with_handler("sensors/#", @protocol.qos1(), fn(topic, payload) {
  println("recv " + topic)
})?

// 每 1 秒 poll 一次，累计到 keep_alive 自动发 PINGREQ
match client.poll_loop(600, 1000) {
  Ok(_) => ()
  Err(_) => {
    let client = client.reconnect()?
    println("reconnected, session_present=" + client.is_session_present().to_string())
  }
}
client.disconnect()?
```

`?` 是 Result 传播。`qos0()` / `qos1()` / `qos2()` 用来跨包构造 QoS 枚举。

典型用法：连上后周期 publish 传感器读数（QoS1），订阅控制指令（QoS0），到点 ping，结束 disconnect。

## 命令行验证

js 产物也能在 Node 里跑，本地排查时不用每次开浏览器。`examples/ws-spike/` 编译成 js bundle 后连公共 EMQX，把每帧 hex 打出来：

```powershell
moon build --target js examples/ws-spike
node "_build\js\debug\build\examples\ws-spike\ws-spike.js"
```

输出里有 CONNECT 22 字节、CONNACK `20 02 00 00`、SUBACK，以及 `sensors/test` 上收到的 `68 65 6C 6C 6F`（ASCII "hello"）。spike 还会在 CONNACK 之后发一条 QoS2 PUBLISH，PUBREC 回来时 core 自动回 PUBREL，收到 PUBCOMP 清掉在途。这一段是命令行链路自检；浏览器证据看上面无头 Chrome 的日志。

## 设计

![moon-mqtt 架构](docs/assets/architecture.png)

> 矢量图在 [docs/assets/architecture.svg](docs/assets/architecture.svg)。颜色区分应用、宿主 API、传输层和纯计算层。

两条路径的关系：

- **浏览器**：`browser/` 持有 `core/ClientCore`，JS 胶水层持有 `WebSocket`，经 mangled 名回调 MoonBit 的 `browser_on_message` / `browser_on_close`。`core/` 吐事件给应用，同时吐出站字节由 `browser_send` 写回 broker。
- **native**：`client/` 用 `protocol/` + `session/` + `transport/` 组装阻塞式 `MqttClient`，走 C FFI TCP。
- `protocol/`、`session/`、`core/` 不 import 任何 platform 依赖；`transport/` 和 `client/` 只编 native，`browser/` 只编 js。
- QoS2 exactly-once（PUBREC/PUBREL/PUBCOMP 三段握手）和断线重连的状态边界是核心。

`feed()` 一次调用同时产出事件和出站字节，所以胶水层不需要自己判断该回哪个包：

```mermaid
sequenceDiagram
    participant B as Broker
    participant G as 胶水层 (WebSocket / C FFI)
    participant C as core.ClientCore
    participant A as 应用回调
    G->>C: start()
    C-->>G: CONNECT 字节
    G->>B: send CONNECT
    B-->>G: CONNACK 字节
    G->>C: feed(bytes)
    C-->>G: [Connack] + 出站 []
    G->>A: on_connack(session_present)
    B-->>G: PUBLISH (QoS2) 字节
    G->>C: feed(bytes)
    C-->>G: [Publish] + [PUBREC]
    G->>A: on_publish(topic, payload)
    G->>B: send PUBREC
    B-->>G: PUBREL
    G->>C: feed(bytes)
    C-->>G: [] + [PUBCOMP]
    G->>B: send PUBCOMP
```

详细设计见 [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)。

### CONNECT 字段支持

| MQTT 3.1.1 CONNECT 字段 | 支持 |
|---|---|
| Client Identifier | ✅ 必填 |
| Keep Alive | ✅ 默认 60s，可配 |
| Clean Session | ✅ 默认 true，可配 |
| Username / Password | ✅ 可选 |
| Will Message（topic / payload / QoS / retain） | ✅ 可选 |
| 持久会话恢复 | ✅ 在途 QoS1/2 PUBLISH 由 `SessionStore` 记录，重连后 `replay()` 按 §4.4 重发 |

## 状态

- [x] `protocol/` MQTT 3.1.1 报文编解码
- [x] `session/` 会话状态机（QoS2 exactly-once、packet_id 分配、在途持久化）
- [x] `core/` ClientCore（start/feed、入站 QoS1/2 自动握手、出站 QoS1/2 在途追踪、reconnect、replay）
- [x] `transport/` native TCP（C FFI，跨平台，read 带超时）
- [x] `client/` 阻塞式高层 API（poll_loop 自动心跳、reconnect 自动 replay、subscribe_with_handler / unsubscribe）
- [x] `browser/` 浏览器高层 API（connect / connect_persistent / on_connect / on_suback / on_message / subscribe / publish / disconnect）
- [x] 会话恢复：`core/` 本地订阅表 + `session_present=0` 时自动重订；`browser/` 在 subscribe 时登记待确认订阅，SUBACK 通过后自动落库
- [x] 浏览器端到端实测：2026-11-04 无头 Chrome（`?autotest=1`），首连订阅、publish QoS1、收消息、强制断开、重连后由 core 自动重订并收到第二次 SUBACK
- [x] `async/` 非阻塞外观骨架（`AsyncClient`：`feed_bytes` / `drain_pending` / `drain_events` 与 subscribe / unsubscribe / publish / reconnect），真实非阻塞 IO 运行时接入属下阶段
- [x] 浏览器 MQTT 保活：`browser_tick` 由 JS 每秒驱动，每 `keep_alive/2` 秒发 PINGREQ，连续 3 次无 PINGRESP 主动断开重连
- [x] 事件 → 动作的决策表：`core/plan_event` 把「该不该关连接、该回调谁」做成纯函数，`browser/` 与 `async/` 共用同一张表
- [x] 主题校验（§4.7）：publish 的 topic name 拒绝空串 / 通配符 / U+0000；subscribe 的过滤器拒绝 `a/#/b`、`a/x+` 这类越界写法；解码侧同样拒绝 broker 发来的非法 topic
- [x] 会话恢复会核对快照中的 QoS 与握手阶段，拒绝将 QoS 1 消息恢复为等待 PUBCOMP。
- [x] `moon check --deny-warn` 四个后端 0 警告
- [x] 发布到 mooncakes（0.3.17）

## 构建与测试

```bash
moon check
moon check --target js --deny-warn   # 0 警告
moon test --target wasm              # 182/182
moon test --target wasm-gc           # 182/182
moon test --target js                # 182/182
moon test --target native            # 231/231
moon run examples/pubsub
moon run examples/resume
python scripts/check_cli_loopback.py  # 本地 TCP 对端验证命令行 pub 和 sub --once
pwsh scripts/build-demo.ps1          # 浏览器 demo
```

CI 的系统与目标矩阵见 `.github/workflows/`，包含检查、构建、测试与示例任务。当前本地验证结果见文首；本地通过不代表远端 CI 已运行本轮未提交修改。

## 看一眼输出：一次完整握手

不需要 broker 进程、不需要网络，一行命令把整套时序跑一遍：

```bash
moon run examples/scripted-broker --target native
```

```
[ok]   CONNECT / CONNACK
[ok]   SUBSCRIBE sensors/# → SUBACK
[ok]   PUBLISH qos1 → PUBACK
[ok]   PUBLISH qos2 → PUBREC/PUBREL/PUBCOMP
[ok]   PINGREQ → PINGRESP
[ok]   UNSUBSCRIBE sensors/# → UNSUBACK
[ok]   DISCONNECT
client pushed 8 frame(s)
```

`client pushed 8 frame(s)` 是两边真实对账的计数（broker 侧记录收到的帧数），
不是写死的常量——少一帧就说明有一帧没出去。这条路径用可插拔的 `Conn` trait
绕开真实 socket，所以它在 CI 里也能跑。

## 手动验证（native 连真 broker）

```bash
# 1. 起本地 broker
mosquitto -p 1883 -v

# 2. 另开终端订阅
mosquitto_sub -h 127.0.0.1 -t 'sensors/#' -v

# 3. 跑 MoonBit 程序（connect → publish → subscribe → ping → disconnect）
#    代码见上文「Native TCP」
```

## 测试依据

编解码测试按 OASIS MQTT 3.1.1 规范核对报文字段，并验证编码、解码后的字段一致性。

## 已知限制

- **会话快照落盘**：`SessionStore` 提供 `snapshot()` / `restore()` 字节级原语，写盘由调用方自己做，库不碰文件。
- **`transport/` 和 `client/` 仅 native**：依赖 C FFI socket。`protocol/`、`session/`、`core/` 四后端可测；浏览器走 `browser/` + WebSocket 胶水层，已端到端验证。`browser/` 仅 js 后端。
- **阻塞式 API**：`client/` 是阻塞的，适合 CLI / 边缘遥测；高并发长连接要异步封装。`async/` 目前是非阻塞外观骨架（`AsyncClient` 由调用方驱动 `feed_bytes` / `drain_pending` / `drain_events`），还没有接真实非阻塞 IO 运行时。
- **同步握手期间收到 PUBLISH（已修，2026-11-07）**：`publish` 等 PUBACK/PUBREC/PUBCOMP、`subscribe` 等 SUBACK、`ping` 等 PINGRESP 的等待统一走 `read_control`，途中到达的业务 PUBLISH 照常按订阅表派发、入站 PUBREL 照常回 PUBCOMP，不再当成「非目标帧」丢弃。
- **坏协议帧（已修，2026-11-10）**：`core/Framer` 现在区分半包与畸形头。畸形头（保留报文类型、剩余长度超 4 字节）或缓冲超过协议最大帧时，清空缓冲并返回 `Err`；`ClientCore::feed` 把它转成 `FramerError` 事件，调用方据此断开连接。半包仍按原语义等下一批字节。
- **读超时**：单次 socket 读默认 5 秒（`wait_read`），CONNACK/PUBACK/PINGRESP 等同步等待不会永久挂起。跨公网 / 大报文体 / broker 回包慢时用 `connect_opts_with_timeout` 或 `connect_with_conn_timeout` 放宽；读超时会把连接标成 `desynced`（帧边界已丢），只能重连，所以宁可设宽一些。
- **浏览器自动重连上限**：`browser/` 断线后 1 秒重连，**连续失败**最多 3 次；每次连上成功即把计数归零，长期在线不会耗尽配额。连续 3 次失败后刷新页面才会重新建立连接。
- **`client/` 层测试**：40 条白盒单测（`client/client_wbtest.mbt`），经 `Conn` 接缝注入脚本化假连接，覆盖 CONNECT/CONNACK 各分支、QoS0/1/2 发布握手、SUBACK、poll 派发与 QoS2 去重、自动心跳、断开、分帧上下限、握手等待期间（含 QoS2 等 PUBREC、等 PUBCOMP 两个等待点）的插帧派发（当前源码 wasm-gc 181 / native 230）。native + C FFI 无法在 wasm 后端实例化。
- **首条订阅消息**：原生客户端可将早于 SUBACK 的首条 PUBLISH 交给新过滤器的回调；订阅遭拒时会撤销该注册。运行 `python scripts/check_cli_loopback.py` 可通过回环 TCP 复现这个时序，并核对客户端回送的 PUBACK。
- **native 重连的入站 QoS2 去重**：`reconnect` 在 `session_present=1` 时保留旧客户端的 `inbound_qos2` 表，避免 broker 重发「已派发、PUBREL 尚未完成」的 PUBLISH 被重复派发；`session_present=0` 时清空。运行 `python scripts/check_cli_loopback.py` 可在真实 TCP 回环上验证两种 CONNACK：恢复旧会话时回调一次，新会话复用同一报文标识符时再次投递。
- **`browser/` 层**：`scripts/check_browser_e2e.py` 已自动覆盖真实 Chrome + WebSocket + 公共 broker 的五步重连场景；公共服务不可用时，该独立 CI job 会明确失败。决策层另有单测：事件 → 动作的映射统一走 `core/plan_event`（`core/dispatch_wbtest.mbt` 8 条），拒绝 CONNACK 与畸形帧都必须走「关连接」分支，被拒的 SUBACK 必须走 `SubackRejected` 而不是「订阅成功」，不会再被 `_ => ()` 静默吞掉。
- **畸形帧后的收尾（2026-11-10 补）**：`ClientCore::feed` 产出 `FramerError` 之后，`browser/` 现在会关 WebSocket 并回调 `on_error`，`async/` 会冻结实例并让 `AsyncClient::fatal()` 返回原因；此前两层都把它当普通事件忽略，与「调用方应断开」的约定不符。
- **解码级协议错误的收尾（2026-11-17 补）**：`Framer` 能切出完整帧、但 `decode_packet` 报错（例如 PUBLISH 的主题为空、含通配符，或报文长度与内容对不上）时，`ClientCore::feed` 记一条 `MalformedFrame`，把核心状态退回 `Disconnected` 并立刻停止处理同一批里的后续帧 - 后面的字节不再当成新报文解析，`publish` 也不再往这条连接写包。回归用例：`malformed frame stops subsequent delivery in same batch`。
- **MQTT 5.0 本期不做**：CONNECT/PUBLISH properties、CONNACK reason code 等基础字段列入 11–1 月维护计划；完整 5.0 与 native TLS 视工具链在 2027 评估（浏览器侧的 TLS 由浏览器负责，不属本项目范围）。

## 测试记录

2026-11-27 本地源码验证：native 231/231，js、wasm、wasm-gc 各 182/182。四个后端的严格编译检查均通过。

## 许可证

MIT © Duckweed-yhb

来源、第三方参考、测试数据与 AI 使用范围见 [`PROVENANCE.md`](PROVENANCE.md)。

API 形状参考 [MQTT.js](https://github.com/mqttjs/MQTT.js)（MIT），协议行为对照 [Eclipse Paho C](https://github.com/eclipse/paho.mqtt.c)（EPL-2.0 / EDL-1.0）。实现依据 OASIS MQTT 3.1.1 规范，源码为 MoonBit 原创重写，不复制上述项目的代码。
