# 贡献说明

面向评审的本轮改动记录，按「接手基线 / 本期新增 / 验证命令与实测数字 / 未覆盖边界」四段组织。赛前基线那部分随 `0.4.0`（2026-12-09）发布到 Mooncakes；双向 TLS 库 API、mqtts 互操作与性能基线随 `0.5.0`（2026-12-14）发布；本轮的命令行 TLS（M6）与会话基线随 `0.6.0`（2026-12-14）发布；此后 0.7.0–0.7.16 逐版落地 MQTT 5.0 M5.1/M5.2 与 M5.3 第一至十段、性能/浏览器等改动（逐版内容见 `CHANGELOG.md`），其中 0.7.16（2026-12-31）统一 CI Python 依赖到 `scripts/requirements-interop.txt` 并落地 M5.3 第十段 Request Problem Information（CONNECT 0x17）；0.7.17（2026-12-31）补齐 MQTT 5.0 路径 QoS 2（PUBREC/PUBREL/PUBCOMP 编解码 + Qos2V5Session 状态机）；0.7.18（2026-12-31）新增 MQTT 5.0 UNSUBSCRIBE / UNSUBACK（M5.3 第十二段），并把 0.7.17 文档与证据目录的日期笔误统一更正为 2026-12-31；0.7.19（2026-12-31）为纯文档版本：新增季度报告 `docs/QUARTERLY-2026-11_2027-01.md`，补充 0.7.17 提交日期误记说明，瘦身 README/README_EN 版本状态并同步 0.7.19 锚点，不改代码、协议、测试与证据；0.7.20（2026-12-31）补齐季度 Proposal 的「同步/异步双外观」：新增 `examples/async-pubsub` 真实明文 TCP QoS1 示例、`async/async_qos2_test.mbt` 3 条 QoS2 白盒与 `scripts/check_async_pubsub.py` 真实 Mosquitto 链路；0.7.21（2026-12-31）补齐 async 真实 QoS 2 链路：新增 `examples/async-qos2` 与 `scripts/check_async_qos2.py`（真实 Mosquitto 2.1.4 出站/入站 QoS2 往返与重连 DUP 重放）；0.7.22（2026-12-31）补齐 1 月待办的重连 / 断线边界：新增 `core/reconnect_policy.mbt`（browser `MAX_RECONNECT=3` 计数语义四后端可测）、14 条边界测试，并修复 async 同批 `CONNACK(session_present=1)` + 入站 PUBLISH 时重放帧排在自动 PUBACK 之后的顺序问题；0.7.23（2026-12-31）落地 M5.3 第十三段 MQTT 5.0 AUTH（0xF0）与增强认证：新增 `protocol/auth_v5.mbt`、`session/auth_v5.mbt` 的 `AuthV5Session` 与 CONNECT/CONNACK 0x15/0x16 增量字段，白盒 11 条；真实 Mosquitto 2.1.4 默认拒绝 CONNACK 0x8C 已记录，完整 0x18/0x19/0x00 交换由 `--v5-auth` 测试夹具验证（桩不是可互操作对端）。

## ① 赛前基线

接手时仓库已是一个可构建的 MQTT 3.1.1 阻塞客户端库，分层为：协议报文模型与编解码（`protocol/`）、QoS 0/1/2 与会话状态机（`session/`、`core/`）、原生 TCP 传输存根（`transport/`）、浏览器 WebSocket 适配（`browser/`）、版本化 JSON 快照与 Native 原子文件适配器（`persistence/`），以及 `pub` / `sub` / `will` 命令行入口（`cmd/moon-mqtt/`）。

基线已具备的能力：

- MQTT 3.1.1 控制报文编解码、QoS 0/1/2 发送与接收状态推进、持久会话与在途消息恢复；
- 完整会话快照：出站 QoS 在途、入站 QoS2 去重集、订阅表与 packet-id 游标，四后端共享同一套纯计算 API；
- CLI `sub --snapshot` 在启动时恢复快照、退出与服务循环中原子落盘；`--no-clean`、`--hold`、`--client-id`、`--qos`；
- 本地 Mosquitto 双向互操作 harness，19 个场景（core 10 / will 5 / recovery 4），摘要行 `MOSQUITTO_INTEROP executed=19 core=10 will=5 recovery=4`；
- 独立本机 WebSocket 互操作脚本 `scripts/check_websocket_interop.py`，摘要行 `WEBSOCKET_INTEROP executed=1 ws=1`，已进 CI 单列 `websocket-interop` job；
- TLS 走 `transport/tls`（async，复用工具链后端），真实握手已跑通并随 0.4.0 发布；`transport/mtls` 双向 TLS 库 API 随 0.5.0 发布；与 Mosquitto 的 `mqtts://` 互操作已在 `main` 跑通（4 个用例中 3 个为真实服务端互操作）。三态口径的唯一出处是 README「TLS 的三层说法」。

## ② 本期新增

按公开行为与能力列出，不按提交数统计。

### CLI 优雅退出（SIGTERM / SIGINT）

- 长驻 `sub --hold` 与 `will --hold` 进程收到退出信号后，在当前服务轮结束前检测到取消标记，走完快照落盘与 `DISCONNECT` 帧发送，再以退出码 0 返回；不再出现信号到达后裸 TCP 断开、进程被默认信号动作杀掉的情况。
- 退出判定抽成纯计算函数 `core.serve_continue(hold, once, received, signaled)`：`signaled` 为真时无条件结束循环，否则沿用原有 `--hold` / `--once` / 已收消息判定。该函数不碰 I/O，四后端可直接单测。
- 取消拦截由 MoonBit async 运行时的全局取消标记驱动；清理段用 `handle_cancellation` 包住，避免取消在挂起点直接 unwind 掉断开流程。清理完成后显式以 0 退出，跳过运行时按信号重抛的 `KilledBySignal`（那条路径退出码为 143）。

### 信号真链路验收脚本

- 新增 `scripts/check_signal_graceful_exit.py`：起本地 Mosquitto，native CLI 以 `--hold` 挂住订阅，分别投递 POSIX `SIGTERM` 与 `SIGINT`（两个独立用例、各自独立 broker），断言两件事——broker 日志出现该 client 的显式 `Received DISCONNECT`（不是裸 TCP 断开的 `closed its connection`）；进程退出码为 0。非 POSIX 平台跳过并在摘要行标注 `skipped`。

### Harness 异常掉线语义隔离

- 持久会话恢复场景 R2-A 的异常掉线改为显式 `SIGKILL`：这类场景语义就是进程被无条件杀死、走不到优雅退出，不能让客户端收到 `SIGTERM` 后发 `DISCONNECT`，否则 broker 清掉持久会话，排队消息重投的对照失效。POSIX 直接送 `SIGKILL`，Windows 回退到 `TerminateProcess`。`finish()` 超时补 `SIGKILL` 的兜底逻辑保留未动。

### WebSocket harness 接入 CI

- 新增独立 `websocket-interop` job，与主 Mosquitto 19 场景契约完全分开：只起一个 `protocol websockets` 监听，跑一条 `ws://` QoS1 往返，grep `WEBSOCKET_INTEROP executed=1 ws=1`。主 harness 的 `EXPECTED_TOTAL=19`、分类基线与既有摘要行未改动。

### 命令行 TLS（M6）

- `pub` / `sub` / `will` 三个子命令共用一套参数校验与 TLS 会话：`--tls --ca CA.pem` 走单向、`--mtls --cert --key --ca` 走双向；`--snapshot` 与 TLS 互斥。
- 握手失败只报错、不回落明文。证据是裸 TCP 监听在握手阶段收到 `0x16`（ClientHello）而不是 `0x10`（CONNECT），说明没有退化成明文连接；单向 `--tls` 的协议版本与密码套件取自 broker 日志，`--mtls` 由客户端自读。
- 验收脚本 `scripts/tls/run_cli_tls.py`，2026-12-14 本机 `CLI_TLS executed=8 passed=8 failed=0`（`TLSv1.3 / TLS_AES_256_GCM_SHA384`），证据 `docs/evidence/2026-12-14-cli-tls/`。该脚本未串进 CI。

### 会话保存 / 恢复 / 重放基线

- `examples/bench-session` + `docs/SESSION_BASELINE.md`：5 轮测量，`save_atomic` 中位 1.84–2.19 ms、`load_client` 1.37–1.41 ms、64 帧重放 109–170 µs、RSS 6,996–7,192 KiB。
- 无对等实现可对照：MQTT.js 的 `mqtt.Store()` 是内存实现、Paho Python 的 `clean_session=False` 只在内存、Paho C 未在本机构建。所以这是本仓自测基线，不是互操作对照。

### CI 依赖统一与 MQTT 5.0 M5.3 第十段 Request Problem Information（0.7.16）

- CI：`.github/workflows/ci.yml` 中 Mosquitto interop 与 TLS/mTLS job 的 Python 依赖安装统一为 `python(3) -m pip install -r scripts/requirements-interop.txt`，安装文件内仍是 `paho-mqtt==2.1.0` 与 `cryptography`，与原安装口径一致。
- 库：`protocol/request_problem_information.mbt` 按 §3.1.2.11.7 编解码 CONNECT 0x17（Byte 0/1，重复或非 0/1 Protocol Error，缺席默认 1），`ConnectPacket.with_request_problem_information` 与 `encode_connect_at_level(…,5)` 可选写入（默认 None 字节不变，level 4 带属性 abort）；0 值抑制 Reason String / User Property 的语义只写注释与文档口径；白盒 6 条。
- 真实链路：`examples/live_mqtt5_request_problem_information` + `scripts/check_mqtt5_request_problem_information.py`，真实 Mosquitto 2.1.4 上订阅方 CONNECT 0x17=0、发布方 0x17=1 均被接受并完成一次 QoS1 往返，`MQTT5_REQUEST_PROBLEM_INFO executed=18 passed=18 failed=0`，证据 `docs/evidence/2026-12-31-request-problem-information/`。边界：broker 是否按 0 值抑制 Reason String / User Property 不可观测，如实记录。

### MQTT 5.0 QoS 2 端到端（M5.3 第十一段，0.7.17）

- 协议：`protocol/qos2_v5.mbt` 新增 PUBREC（0x50）/PUBREL（0x62）/PUBCOMP（0x70）编解码：Packet Identifier + 可选 Reason Code + 属性长度（走既有 `skip_properties`/`encode_properties` 框架）与 0x1F Reason String（最多一次）/0x26 User Property（可重复保序）；RL=2 省略 reason 与属性（默认与旧 `encode_pubrec`/`encode_pubrel`/`encode_pubcomp` 逐字节相同）、RL=3 按空属性；Reason Code 合法值表（PUBREC 9 值、PUBREL/PUBCOMP 0x00/0x92）与越界/非法/截断/重复/未知 id 精确错误文本；`*_at_level(…,4)` 只接受默认值，3.1.1 既有公开签名与字节不变。
- 状态机：`session/qos2_v5.mbt` 的 `Qos2V5Session` 覆盖出站 PUBLISH→PUBREC→PUBREL→PUBCOMP（重复 PUBREC 重发 PUBREL、重复 PUBCOMP 幂等 Ignored、PUBREC 0x87/0x91 不发 PUBREL 并释放 packet id、PUBCOMP 0x92 终结并释放、PUBREL 后拒绝重发 PUBLISH、DUP=1 重发、packet id 分配/冲突拒绝/释放后复用）与入站只交付一次（重复 PUBLISH 只回 PUBREC、重复/未知 PUBREL 回 PUBCOMP 0x92、非成功 PUBREC 拒绝后按新消息处理）；3.1.1 的 `Qos2Send`/`Qos2Recv` 与 5.0 QoS 0/1 路径未改。
- 白盒：`protocol/qos2_v5_test.mbt` 9 条 + `session/qos2_v5_test.mbt` 8 条（四后端各 +17）。
- 真实链路：`examples/live_mqtt5_qos2` + `scripts/check_mqtt5_qos2.py`，真实 Mosquitto 2.1.4 上两次 QoS 2 往返（第 1 次 PUBREL 后线上重发一帧 PUBREL，broker 回两帧 PUBCOMP，第二帧状态机幂等 Ignored；第 2 次复用 packet_id=1），`MQTT5_QOS2 executed=37 passed=37 failed=0`，证据 `docs/evidence/2026-12-31-mqtt5-qos2/`。边界：broker 内部去重表/packet id 生命周期/重传策略不可观测（示例打印 BOUNDARY 行），如实记录。

### MQTT 5.0 UNSUBSCRIBE / UNSUBACK（M5.3 第十二段，0.7.18）

- 协议：`protocol/unsubscribe_v5.mbt` 新增 UNSUBSCRIBE（0xA2）与 UNSUBACK（0xB0）5.0 编解码：UNSUBSCRIBE 固定头 flags 必须 0xA2、Packet Identifier 1..65535、Properties 按 §3.10.2.1 只允许 0x26 User Property（可重复保序；0x0B Subscription Identifier 不在 UNSUBSCRIBE 属性表内，无论值是否合法都用精确错误 `property 0x0b subscription identifier is not allowed in unsubscribe (only PUBLISH and SUBSCRIBE)` 拒绝）、载荷至少一个 Topic Filter（[MQTT-3.10.3-2]）按 §4.7.1.2 校验；UNSUBACK 原因码按 §3.11.3 表 3-9（0x00/0x11/0x80/0x83/0x87/0x8F/0x91）逐个校验、与 Topic Filter 一一对应且至少一个，属性只允许 0x1F Reason String（最多一次，重复是 Protocol Error）与 0x26 User Property（可重复保序）；5.0 UNSUBACK 无 RL 省略规则、最小 RL=4，3.1.1 的 RL=2 只在 level 4 接受；`*_at_level(…,4)` 走旧布局且与 0.7.17 逐字节相同，level 4 带 0x26 或 5.0 UNSUBACK 原因码/属性拒绝。
- `protocol/subscribe.mbt`：`UnsubscribePacket` 增加增量字段 `user_properties : Array[(String, String)]` 与 `with_user_property(name, value)`（默认空，3.1.1 `encode_unsubscribe` 字节不变，非空时 abort）。
- 白盒：`protocol/unsubscribe_v5_test.mbt` 9 条（四后端各 +9：native 477、wasm 403、wasm-gc 392、js 392）。
- 真实链路：`examples/live_mqtt5_unsubscribe` + `scripts/check_mqtt5_unsubscribe.py`，真实 Mosquitto 2.1.4 上 5.0 CONNECT → 订阅 → QoS1 往返 → 带 0x26 User Property 的 UNSUBSCRIBE（packet_id=2）→ UNSUBACK 0x00 → 再发布后订阅方 500ms 内未收到（`NO_DELIVERY_AFTER_UNSUBSCRIBE timeout_ms=500 received=false`）→ 对从未订阅主题的 UNSUBSCRIBE（packet_id=3）→ UNSUBACK 实测 `0x11`（No subscription existed，不预设）→ DISCONNECT，`MQTT5_UNSUBSCRIBE executed=27 passed=27 failed=0`，证据 `docs/evidence/2026-12-31-mqtt5-unsubscribe/`。边界：broker 内部订阅状态表不可观测（示例打印 `BOUNDARY broker_internal_subscription_state=not-observable`），如实记录。

### 同步/异步双外观补齐：async 最小示例与 QoS2 白盒（0.7.20）

- 示例：`examples/async-pubsub`（native）用 `moonbitlang/core/async/socket` 的 `Tcp` 驱动 `async.AsyncClient`，连真实本机 Mosquitto 完成 CONNECT → CONNACK → SUBSCRIBE（`moon/async/pubsub/#`, QoS1）→ SUBACK → PUBLISH（`moon/async/pubsub/data`, `async-pubsub-ok`, QoS1）→ 收回声并自动回 PUBACK → DISCONNECT；真实明文 TCP，不使用桩；示例打印 BOUNDARY 行，真实链路只跑 QoS1 回声。
- 白盒：`async/async_qos2_test.mbt` 3 条（四后端各 +3）：出站 QoS2 PUBLISH→PUBREC→待发 PUBREL→PUBCOMP；入站 QoS2 首次只派发一次并自动回 PUBREC、PUBREL 前重复 PUBLISH 只重发 PUBREC、PUBREL→PUBCOMP；`session_present=1` 重连重放 `DUP=1` 的 QoS2 PUBLISH 并完成握手；四后端测试数 native 480 / wasm 406 / wasm-gc 395 / js 395。
- 真实链路：`scripts/check_async_pubsub.py` 起真实 Mosquitto 2.1.4，核对客户端输出与 broker 日志 17 项，`ASYNC_PUBSUB executed=17 passed=17 failed=0`，证据 `docs/evidence/2026-12-31-async-pubsub/`；CI `mqtt5-interop` 增加 `moon build examples/async-pubsub --target native`、运行脚本与 `grep -qF --` 摘要行 step，failure artifact 加入 `/tmp/async-pubsub.log`。
- 边界：未改既有同步 API、公开签名、协议字节与 3.1.1 行为；async QoS2 由白盒覆盖，真实链路未单独构造 QoS2；季度文档「同步/异步双外观」据此改为已完成。

### 异步真实 QoS 2 链路（examples/async-qos2，0.7.21）

- 示例：`examples/async-qos2`（native）用 `moonbitlang/core/async/socket` 的 `Tcp` 驱动 `async.AsyncClient`，连真实本机 Mosquitto 2.x：订阅方（`clean_session=true`）订阅 `moon/async/qos2/#` QoS2；发布方（`clean_session=false`）先完成正常 QoS2 往返（PUBLISH→PUBREC→PUBREL→PUBCOMP，订阅方入站 QoS2 只派发一次并回 PUBREC→PUBREL→PUBCOMP），再发一条 QoS2 PUBLISH 后不等 PUBREC 直接断 TCP，用同一 client id 重连，`CONNACK session_present=1` 时 `AsyncClient` 自动重放 `DUP=1` 的 QoS2 PUBLISH 并完成握手，订阅方收到 replay 消息；示例逐帧打印 `WIRE_READ`/`WIRE_WRITE`，末尾打印 BOUNDARY 行。
- 真实链路：`scripts/check_async_qos2.py` 起真实 Mosquitto 2.1.4（不用桩），核对客户端输出、逐帧 WIRE 日志（含 `WIRE_WRITE role=publisher PUBLISH qos=2 dup=true packet_id=2`）与 broker 日志（`(d1, q2, ... 'moon/async/qos2/replay')`、CONNACK `(1, 0)`），43 项检查，`ASYNC_QOS2 executed=43 passed=43 failed=0`，证据 `docs/evidence/2026-12-31-async-qos2/`；CI `mqtt5-interop` 增加 build/run/grep step 与 failure artifact `/tmp/async-qos2.log`。
- 白盒与边界：无新增 `.mbt` 单测，既有 `async/async_qos2_test.mbt` 3 条继续覆盖离线 QoS2 状态推进，四后端测试数保持 native 480 / wasm 406 / wasm-gc 395 / js 395；broker 内部 QoS2 去重表/持久会话内部状态/重传定时器不可观测（示例 BOUNDARY 行），不宣称覆盖。

### 重连 / 断线边界验收（0.7.22）

- 纯计算状态机：新增 `core/reconnect_policy.mbt` 的 `ReconnectPolicy`（连续失败最多 `max_attempts()=3`；`on_connected()` 返回是否由自动重连恢复并归零；`on_closed(manual_close)` 返回下次重试序号 1..3 或 0，主动断开不扣配额；`on_manual_connect()` 重置配额）；`browser/browser.mbt` 的 JS 胶水层改为调用导出的 `browser_ws_opened()` / `browser_ws_closed(manual)`，不再在 JS 里另存计数，`docs/demo/browser-demo.js` 与 `.map` 同步重建。
- 边界测试（共 14 条）：`core/reconnect_policy_test.mbt` 3 条（连续 3 次失败后停止、成功归零、主动断开与手动重新连接重置）；`core/reconnect_boundary_test.mbt` 4 条（`session_present=1` 在途按原序重放不重订且新控制报文 pid 不撞号、`session_present=0` 粘包时重订帧排在自动 PUBACK 之前、断线期间 `unsubscribe` 被忽略并保留重订、未 SUBACK 的挂起订阅不参与 `session_present=1` 重放）；`async/reconnect_boundary_test.mbt` 5 条（`session_present=1` / `session_present=0` 重连时在途重放或自动重订排在新 subscribe / unsubscribe / publish 之前、同批 CONNACK + 入站 PUBLISH 重放排在自动 PUBACK 之前、Connecting 窗口操作被忽略、连续两次 `reconnect()` 在途只重放一次）；js 专属 `browser/reconnect_wbtest.mbt` 2 条（验证 `browser_ws_opened` / `browser_ws_closed` 接线与无活动连接时惰性返回）。
- 修复：`async/async.mbt` 的 `feed_bytes` 先处理事件（含 `session_present=1` 在途重放）再追加 `core.feed` 的自动应答字节，保证同批 `CONNACK(session_present=1)` + 入站 PUBLISH 时重放帧排在自动 PUBACK / PUBREC 之前，与 browser 胶水层一致。
- 验证：四后端测试数 492/418/407/409（较 0.7.21 四后端各 +12，js 另 +2 browser 白盒）；`moon fmt --check`、`moon check --target all --deny-warn` 通过；`python scripts/check_browser_e2e.py` 重建后仍 PASS（`browser E2E: PASS (local 127.0.0.1:<port>; connect, subscribe, publish, reconnect, resubscribe, manual publish input)`）；季度文档 §五第 1、2 项勾选完成，第 3–5 项保留待办。

### MQTT 5.0 AUTH 与增强认证（M5.3 第十三段，0.7.23）

- 协议编解码：新增 `protocol/auth_v5.mbt` 的 `encode_auth_v5` / `decode_auth_v5` 与 `*_at_level` 入口；AUTH 固定头 0xF0，Reason Code 只接受表 3-11 的 0x00 Success / 0x18 Continue authentication / 0x19 Re-authenticate（越界/非法精确错误文本），RL=0 最小 `F0 00` 接受、RL=1 拒绝、截断/尾随/长度不匹配/未知 id/非法 UTF-8/NUL 精确拒绝；Properties 解释 0x15 Authentication Method（AUTH 报文必填一次，omit/重复拒绝）、0x16 Authentication Data（最多一次）、0x1F Reason String（最多一次）、0x26 User Property（可重复保序）；`protocol/connect.mbt` 的 `ConnectPacket` 增加 `authentication_method` / `authentication_data` 与 `with_authentication_method` / `with_authentication_data`，5.0 CONNECT 按 0x15→0x16 写入，默认字节不变，3.1.1 带任一属性 abort，CONNACK 通过 `decode_connack_authentication_properties` 解码。
- 状态机：新增 `session/auth_v5.mbt` 的 `AuthV5Session`（`AwaitingConnack` / `ContinueRequired` / `AwaitingServer` / `Authenticated` / `Rejected`；`on_auth` / `on_auth_frame` 识别 0x18/0x19/0x00，`respond_continue` 发客户端 AUTH 0x18，`start_reauthentication` 发 AUTH 0x19，`on_connack` 处理成功/拒绝；方法名不匹配/阶段错误/拒绝冻结/畸形帧拒绝；按 §4.12.0-5 要求每个 AUTH 与成功 CONNACK 带同一 Authentication Method）。
- 白盒与真实链路：白盒 11 条（`protocol/auth_v5_test.mbt` 7 条 + `session/auth_v5_test.mbt` 4 条），四后端 503/429/418/420；`examples/live_mqtt5_auth` + `scripts/check_mqtt5_auth.py` + `scripts/stub_broker_311.py --v5-auth`：真实 Mosquitto 2.1.4 默认对 CONNECT 0x15/0x16 回 CONNACK 0x8C Bad authentication method 并断连（raw `2003008c00`，broker `(0, 140)` / `bad AUTH method`），不伪造成功；完整 AUTH 0x18/0x19/0x00 往返由测试夹具验证（**桩不是可互操作对端**），摘要 `MQTT5_AUTH executed=38 passed=38 failed=0`，证据 `docs/evidence/2026-12-31-mqtt5-auth/`；CI `mqtt5-interop` 增加 build/run/grep step 与 failure artifact `/tmp/mqtt5-auth.log`。

## ③ 验证命令与实测数字

以下数字分两处实测：云主机 Linux（Ubuntu 22.04，mosquitto 2.0.11-1ubuntu1.2，MoonBit 工具链 0.1.20261207）与本机 Windows（mosquitto 2.1.4，moonc 1.0.0-rc1+3c0520448）。命令在仓库根目录执行。

格式与类型检查：

```sh
moon fmt --check
moon check --target all --deny-warn
```

四后端测试：

```sh
moon test --target all
```

实测计数（**0.4.0 提交时的快照**）：native 293/293，wasm 234/234，wasm-gc 230/230，js 230/230。相比 0.3.20 的 native 292、其余三后端 230：删掉 3 条同步 TLS 骨架白盒、补 4 条 `transport/tls` 配置语义白盒，native 净 +1；wasm 因新包声明支持 wasm 而多出这 4 条。TLS 真实握手另有 `python scripts/tls/run_tls_probe.py`，本机 Windows/Schannel 实测 7/7，协商 `TLSv1.3 / TLS_AES_256_GCM_SHA384`。**Windows 本机四后端全过**，`moon fmt --check` 与 `moon check --target js --deny-warn` 无告警。`main` 现在到 native 300 / wasm 241 / wasm-gc 230 / js 230（多出的是 `transport/mtls` 等尚未随版本发布的用例），两边数字不同不是测错，口径见 README「版本状态」表。

**0.7.23 当前实测（2026-12-31 实测，本机 Windows，Mosquitto 2.1.4；0.7.19 为纯文档版本，0.7.20 四后端各加 3 条 async QoS2 白盒，0.7.21 未新增白盒，0.7.22 四后端各加 12 条重连边界 + js 另加 2 条 browser 白盒，0.7.23 四后端各加 11 条 AUTH 白盒）**：native 503/503，wasm 429/429，wasm-gc 418/418，js 420/420（较 0.4.0 快照的增量来自 0.5.0–0.7.23 的逐版白盒：TLS/mTLS、CLI 与会话、MQTT 5.0 M5.1/M5.2、M5.3 第一至十三段、async QoS2、重连 / 断线边界、AUTH 等；0.7.21 新增真实链路检查 43 项、0.7.23 新增 AUTH 真实拒绝 + 测试夹具 38 项，详见 `CHANGELOG.md`）。`moon fmt --check` 与 `moon check --target all --deny-warn` 通过。

主互操作 harness：

```sh
python3 scripts/check_mosquitto_interop.py
```

实测摘要行：`MOSQUITTO_INTEROP executed=19 core=10 will=5 recovery=4`，19 场景全过。

WebSocket harness：

```sh
python3 scripts/check_websocket_interop.py
```

实测摘要行：`WEBSOCKET_INTEROP executed=1 ws=1`；同一 Ubuntu 打包的 mosquitto 可起 `protocol websockets` listener，ws 往返连通、订阅、发布、收包全过。Windows 本机（Mosquitto 2.1.4）同样 `executed=1 ws=1` PASS——Windows 官方包自带 websockets 支持。

信号优雅退出真链路：

```sh
python3 scripts/check_signal_graceful_exit.py
```

实测摘要行：`SIGNAL_GRACEFUL_EXIT executed=2 sigterm=1 sigint=1`。断言依据是 broker `-v` 日志：`Received DISCONNECT from moon-sig-graceful` 后接 `Client moon-sig-graceful disconnected.`；两个用例进程退出码均为 0，broker 均收到显式 `DISCONNECT`，SIGTERM 与 SIGINT 行为一致。

发布一致性检查：

```sh
pwsh scripts/check-release.ps1
```

比对 `moon.mod` version、CHANGELOG 最新段标题与 README 安装版本。该脚本依赖 PowerShell，在本地 Windows 实跑通过（0.3.19 时为 `release consistency OK: Duckweed/moon-mqtt@0.3.19 [README.md]`；0.7.17 实测 `release consistency OK: Duckweed/moon-mqtt@0.7.17 [README.md, README_EN.md]`；0.7.18 实测 `release consistency OK: Duckweed/moon-mqtt@0.7.18 [README.md, README_EN.md]`；0.7.19 实测 `release consistency OK: Duckweed/moon-mqtt@0.7.19 [README.md, README_EN.md]`；0.7.20 实测 `release consistency OK: Duckweed/moon-mqtt@0.7.20 [README.md, README_EN.md]`；0.7.21 实测 `release consistency OK: Duckweed/moon-mqtt@0.7.21 [README.md, README_EN.md]`；0.7.22 实测 `release consistency OK: Duckweed/moon-mqtt@0.7.22 [README.md, README_EN.md]`；0.7.23 实测 `release consistency OK: Duckweed/moon-mqtt@0.7.23 [README.md, README_EN.md]`）；云主机 Linux 环境未安装 pwsh，此项未在 Linux 上执行。

Windows 本机补充实跑（同一提交）：

```sh
python scripts/check_mosquitto_interop.py        # executed=19 core=10 will=5 recovery=4, PASS
python scripts/check_websocket_interop.py        # executed=1 ws=1, PASS
python scripts/check_signal_graceful_exit.py     # skipped=1 reason=windows-no-console-ctrlc（按设计跳过）
python scripts/check_cli_loopback.py             # QoS2 reconnect session_present=1/0 双路径 PASS
python scripts/check_browser_e2e.py              # browser E2E PASS（默认本地 Mosquitto WS 端点）
python scripts/check_async_pubsub.py             # ASYNC_PUBSUB executed=17 passed=17 failed=0, PASS
python scripts/check_async_qos2.py               # ASYNC_QOS2 executed=43 passed=43 failed=0, PASS
python scripts/check_codec_baseline.py           # codec baseline PASS, 8838 roundtrips/s
pwsh scripts/check-release.ps1                    # release consistency OK: Duckweed/moon-mqtt@0.7.23 [README.md, README_EN.md]
```

## ④ 未覆盖边界

- **MQTT 5.0**：默认协议级别仍是 3.1.1，对外受支持的协议版本仍只有 3.1.1，不宣称 5.0 兼容。M5.1 版本协商、M5.2 Properties 框架与 M5.3 第一至十二段（Session Expiry、订阅选项、Subscription Identifier 与原因码白名单、Will Properties、Message Expiry、请求/响应属性、PUBLISH 属性、Topic Alias、Receive Maximum/Maximum Packet Size、Request Problem Information、5.0 QoS 2 的 PUBREC/PUBREL/PUBCOMP 编解码与 Qos2V5Session 状态机、MQTT 5.0 UNSUBSCRIBE/UNSUBACK）已落地，逐项状态与边界见 `docs/MQTT5_COVERAGE.md` 与 `docs/MQTT5_SCOPE.md`；其余属性语义、AUTH、共享订阅、认证类属性等仍是**待补**，**不是永久不做**；永久不做的是「5.0 全量 reason code 一次性铺开」与「5.0 全量属性一次性铺开」。
- **TLS 握手**：库 API 层已支持——`transport/tls` 完成真实握手与证书链 / 主机名 / SNI 校验（本地 broker 7/7）；`transport/mtls` 与 `examples/mtls-interop` 完成双向 TLS 验收，随 0.5.0 发布。命令行 `--tls` / `--mtls` 已支持（**M6 完成**，随 0.6.0 发布，真链路 `CLI_TLS executed=8 passed=8`，握手失败不回落明文）；仍未覆盖的是与 Mosquitto `mqtts://` 端点的 CLI 层验证，以及 `will --tls` / `sub --hold --tls` 未进证据、脚本未进 CI。与 Mosquitto 的 `mqtts://` 库 API 互操作：4 个用例中 3 个是真实服务端互操作，私钥不匹配那支是本地即拒、不计入。OCSP 与 TLS 会话复用无实现、也未排期。
- **快照介质**：落盘适配器仅提供 Native 原子文件实现；JS / Wasm / Wasm-GC 侧没有对应持久化介质，快照由应用自行选择存储后端。
- **浏览器 E2E**：E2E harness 默认起本地 Mosquitto WS listener，无头浏览器页面连本地端点（本机 Windows 实测 PASS，端点 `local 127.0.0.1:<port>`）；公共 EMQX 仅保留为 `MOON_MQTT_E2E_BROKER=public` 兜底开关，人工打开的演示页面仍默认公共 EMQX。
- **Windows 信号路径**：POSIX SIGTERM / SIGINT 双用例真链路只在 Linux（云主机 Ubuntu 22.04.5）跑通。Windows 上 `TerminateProcess` / `taskkill /F` 是无条件杀死、不投递信号；Ctrl+C 经控制台控制事件走运行时注册路径，但本轮未在真实 Windows 控制台验证，结论不在此冒充通过。
- **CI runner 实跑**：`websocket-interop` job 已在 GitHub runner 上跑通（run `48021802811` success）；浏览器 E2E 切本地端点后的 runner 首跑待推送后由 CI 确认。
- **MQTT 5.0 AUTH 边界**：`decode_packet` 仍只做 3.1.1 入站分发，AUTH 只走 `protocol/auth_v5.mbt` / `session/auth_v5.mbt` 显式入口，未接入 3.1.1/core/高层路径；真实 Mosquitto 2.1.4 默认配置对 CONNECT 0x15/0x16 只返回 CONNACK 0x8C 并断连（不伪造成功），完整 AUTH 0x18/0x19/0x00 仅由 `stub_broker_311.py --v5-auth` 测试夹具验证（不是可互操作对端），没有真实增强认证插件对端，认证算法（SCRAM/Kerberos 等）与 broker 认证插件不在本仓范围。
- **重连 / 断线计数边界**：连续失败最多 3 次、连接成功归零、主动断开不扣配额、达到上限后不再自动重试、手动重新连接重置由 `core/reconnect_policy_test.mbt`（四后端）与 `browser/reconnect_wbtest.mbt`（js）覆盖；真实无头浏览器 E2E 仍只覆盖一次重连（`#1` + 自动重订），未在浏览器里实际演练连续 3 次失败或手动重连重置。`session_present=1` 重连只重放未完成握手的 PUBLISH/PUBREL、不重订；未收到 SUBACK 的挂起订阅不会在 `session_present=1` 时重放或落表；`session_present=0` 清空旧在途/入站 QoS2 去重/挂起订阅并自动重订；Connecting 窗口的 subscribe / publish / unsubscribe 被忽略且不产生字节。
- **QoS2 收敛证据**：R3-A 以入站去重集清空为收敛判据，未单独断言 PUBCOMP / PUBREL 的交互次数。
