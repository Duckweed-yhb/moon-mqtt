# moon-mqtt Roadmap

> 更新：2026-12-05
> 当前版本：0.3.19（Mooncakes latest）
> 状态：MQTT 3.1.1 客户端、浏览器演示、互操作矩阵和跨进程会话持久化均已发布

## 总评

结构已经稳定，后续以补边界和补生态为主，不再动分层。

现在的分层：

- 纯计算：`protocol/` `session/` `core/`，四后端可测
- 浏览器宿主：`browser/`（js 后端，WebSocket 胶水层）
- native 宿主：`client/` + `transport/`（C FFI TCP）

## 已完成

### 0.1.x

- 报文编解码、QoS2 状态机、native TCP、阻塞式 client、CI、mooncakes 发布

### 0.2.x

- 出站 QoS1/2 在途追踪 + `replay()`
- `core/` 抽成纯计算连接状态机，浏览器路径由它驱动；native 仍由 `client/` 自持读帧与握手
- `docs/ARCHITECTURE.md`、测试矩阵、手动验证步骤、AI 工具说明

### 0.3.x（2026-10-22）

- `browser/` 高层 API：`connect` / `connect_opts` / `connect_persistent`，`on_connect` / `on_suback` / `on_message`，`subscribe` / `publish` / `disconnect`
- `browser.publish` 支持 QoS0/1/2，QoS1/2 走 `core.publish()`，握手由 `core.feed()` 推进
- `session_present=1` 时重放在途帧；浏览器 demo 实测 connect → suback → publish QoS1 → recv → 强制断开 → 重连
- `docs/demo/` 静态页面 + `scripts/build-demo.ps1` + GitHub Pages
- 架构图换成 SVG/PNG；README 改成浏览器优先，去掉竞品表
- 0.3.1 同步 README / CHANGELOG / `moon.mod`，修复 0.3.0 发布包内 README 仍写 `@0.2.1` 的问题

### 0.3.2（2026-10-22 修复）

- `client.poll_once` 入站 QoS2 不再嵌套阻塞等 PUBREL；PUBREL 由后续 poll 回 PUBCOMP
- 入站 QoS2 按 packet_id 去重（core + client），重复 PUBLISH 不重复派发
- CONNACK 拒绝码不再切 Connected；browser 的 `on_connect` 只在 Accepted 触发
- reconnect 在 `session_present=false` 时清空本地在途；重连前关闭旧 socket，避免 fd 泄漏
- 单次 socket 读加 5 秒超时；PUBLISH topic 按 UTF-8 字节长度校验；`decode_publish` 越界返回 Err
- SUBACK 0x80 返回 Err；`UnknownPacketType` 报真实类型；通配符不匹配 `$SYS`
- browser `disconnect` 不自动重连；发送前检查 `readyState`；subscribe packet_id 与 core 共享

### 当时工程质量基线（0.3.2）

- `moon test --target wasm-gc` 99/99
- `moon test --target native` 124/124
- `moon check --target js --deny-warn` 通过，0 警告
- CI：check + 四后端 build/test + 两个浏览器 demo 构建

### 0.3.3（2026-10-26）

- `client/` 层 `Conn` 接缝 + 脚本化假连接，补 22 条主路径单测（`client_wbtest.mbt` 共 25 条）
- `browser/` 自动重连成功后归零失败计数：原 `MAX_RECONNECT=3` 实为「整页共 3 次」，现为「连续失败最多 3 次」
- 测试数 82/85 → 82/107；README / `docs/ARCHITECTURE.md` 同步

### 0.3.4（2026-11-07）

- `core/` 会话恢复纯计算层、`async/` 非阻塞外观骨架、`browser/` JS 驱动保活 tick
- `client/` 握手等待期不再丢弃插帧 PUBLISH；`protocol/` 收紧 PUBLISH 畸形帧（QoS0 禁 DUP、QoS1/2 packet_id 非零）
- 测试数 wasm-gc 105/105、native 131/131；发布到 mooncakes `Duckweed/moon-mqtt@0.3.4`

### 当时未发布维护（2026-11-09，后续已发版）

- `client/` 补 2 条 QoS2 握手插帧回归用例：等 PUBREC 期间消化入站 QoS1 PUBLISH 并回 PUBACK；等 PUBCOMP 期间消化入站 PUBREL 并回 PUBCOMP；`client_wbtest.mbt` 共 27 条
- 本轮实测 wasm-gc 105/105、native 135/135；`moon check --target js --deny-warn` 0 警告；改动未发版，并入下一个版本号

### 当时未发布维护（2026-11-10，后续已发版）

- `async/AsyncClient::on_transport_close` 清空未落网待发字节，避免重连后与 DUP 重放重复出站；SessionStore 权威重发职责不变
- 补 2 条 `async/` 回归用例（Connected 出站 QoS1 排队；断线清队列且重连仅发新 CONNECT）
- 本轮实测 wasm-gc 107/107、native 137/137；`moon check --target js --deny-warn` 0 警告；改动未发版，并入下一个版本号

### 0.3.18（2026-12-05）

- 完整客户端会话快照覆盖出站 QoS 1/2、入站 QoS 2 去重、已确认订阅和 Packet ID 游标；坏快照按全有或全无语义拒绝。
- `persistence/` 提供四后端通用的版本化 JSON 编解码；`persistence/native/` 提供 Full-sync 临时文件加 rename 的原子文件存储。
- 故障注入验证 rename 前崩溃不会破坏上一份正式快照。
- Native 239/239，JavaScript、Wasm、Wasm-GC 各 187/187；本地 Mosquitto、MQTT.js、Paho 和浏览器 WebSocket 场景继续由 CI 验证。
- 发布至 Mooncakes：`Duckweed/moon-mqtt@0.3.18`。

### 0.3.19（2026-12-07）

- 会话恢复摘要新增 Prometheus exposition 与稳定 JSON，`recovery_records` / `requires_recovery` 可在不读主题与载荷的前提下判断待恢复状态。
- 恢复指标补齐 HELP/TYPE；失败原因按快照解码、出站在途、入站 QoS2、订阅、其它五类计数，标签只取固定枚举 token。
- 新增故障注入回归：packet-id 回绕、QoS 1/2 重传、重复 PUBACK/PUBREC/PUBREL/PUBCOMP、握手各阶段断线、Session Present 差异。
- MQTT 3.1.1 合规加固：严格帧长校验、UTF-8 禁用字符、畸形剩余长度、非法固定头 flags、主题名与过滤器长度边界。
- 固定版本锚点 `protocol/version.mbt`，新增 MQTT 5.0 扩展边界设计稿 `docs/MQTT5_SCOPE.md`（仅设计，未解析 5.0 报文）。
- Native 275/275，JavaScript、Wasm、Wasm-GC 各 219/219。
- 发布至 Mooncakes：`Duckweed/moon-mqtt@0.3.19`。

### 未发布维护（2026-12-08，并入下一个版本号）

- 独立本机 WebSocket 互操作脚本：随机端口 + 临时目录起 Mosquitto WS listener，MQTT.js 双对端 `ws://` 往返；本机实跑 `WEBSOCKET_INTEROP executed=1 ws=1`，未进 CI。
- TLS 设计稿 `docs/TLS_SCOPE.md` 与 `transport/` 最小骨架：配置结构与字节接缝就位，握手未验证；补 3 条骨架白盒回归，Native 282→285，JS/Wasm/Wasm-GC 各 223。

## 下一阶段（12 月起）

- [ ] MQTT 5.0 基础字段（CONNECT/PUBLISH properties、CONNACK reason code）：完成 MQTT 3.1.1 的恢复 E2E 与可靠性基准后再启动，完整 5.0 后续评估；扩展边界与分期判据见 [`docs/MQTT5_SCOPE.md`](docs/MQTT5_SCOPE.md)
- [ ] native TLS 接入：设计稿与最小握手骨架已立（`docs/TLS_SCOPE.md`、`transport/tls.mbt`），真实握手、证书链/SNI/OCSP 与双向 TLS 未做，后端（Schannel / OpenSSL）视工具链在 2027 评估
- [x] Will message 的端到端测试（异常断链 QoS1/QoS0 retained/QoS2 均由真实 broker 投递给独立订阅者）。
- [x] 会话快照、版本化 JSON 与 Native 原子文件落盘；恢复路径覆盖 QoS 1/2、入站去重、订阅和 Packet ID。
- [x] 真实 broker 崩溃/重启的端到端场景：客户端进程在 QoS2 PUBREC 后退出、重启加载文件快照对重发 DUP PUBLISH 去重（R3-A）；`persistence true` broker 重启后从落盘会话恢复并送达排队 QoS1/QoS2（R2-C）。
- [x] 本机独立 WebSocket broker harness：Mosquitto `protocol websockets` listener + MQTT.js 双对端 `ws://` 往返（`scripts/check_websocket_interop.py`），本机已验证，尚未接入 CI。
- [ ] 浏览器 E2E 改走本地 WS 端点、移除浏览器 CI 对公共 EMQX 的依赖（当前本地脚本覆盖的是 broker ws 往返，不是无头浏览器页面链路）。
- [ ] 会话保存、恢复、重放的延迟和内存基线，并与成熟客户端形成可复现对照。
- [ ] 异步 / 回调封装（保持 native 阻塞式 API 不变，另起一层）：`async/` 非阻塞外观骨架已立（`AsyncClient` + 待发 / 事件队列），真实非阻塞 IO 运行时待接
- [ ] 浏览器 demo 增加手动 publish 输入框（当前是 SUBACK 后自动发一条）

## 不做

- native `client/` 不做后台自动重连循环：调用方在 `poll_loop` 失败后自己调 `reconnect()`，避免黑盒
  - 浏览器 `browser/` 是高层的，内置最多 3 次、每次间隔 1 秒的自动重连
- native 不做异步 / 回调 IO：保持阻塞式，定位是 CLI 与边缘遥测
- 不做 MQTT 5.0 的全量 reason code：先把 3.1.1 打透

## 历史 bug 修复

- `set_session_store` 缺 `-> Unit`（wasm-gc 宽松没报，native 严格报）
- `qos != AtMostOnce` 不能直接比较 enum variant（要 match）
- `Array[Bool]` workaround 是因为 struct 字段不可变
- JS FFI 边界从 `Array[Int]` 改成 `FixedArray[Int]`，消除 3 条弃用警告
