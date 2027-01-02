# 发布与验证

## 安装

```sh
moon add Duckweed/moon-mqtt@0.7.27
```

## 从源码复现

在仓库根目录检查格式、编译并运行测试：

```sh
moon fmt --check
moon check --target native --deny-warn
moon test --target native
```

## 验证 TCP 发布与订阅

```sh
python scripts/check_cli_loopback.py
```

使用回环 TCP 对端验证命令行发布与订阅。会话恢复示例可用 `moon run examples/resume --target native` 运行，核对 QoS 2 重放及确认后的在途记录。

## 验证会话持久化

版本化 JSON 编解码位于 `persistence/`，Native 原子文件存储位于 `persistence/native/`。完整设计、恢复顺序和断电边界见 [docs/SESSION_PERSISTENCE.md](docs/SESSION_PERSISTENCE.md)。当前测试规模（0.7.23，2027-01-01 复跑）为 Native 503/503，Wasm 429/429，JavaScript 420/420，Wasm-GC 418/418；0.7.24 为 Native 512/512，Wasm 438/438，JavaScript 429/429，Wasm-GC 427/427；0.7.25为 Native 522/522，Wasm 448/448，JavaScript 439/439，Wasm-GC 437/437；0.7.26 为 Native 529/529，Wasm 455/455，JavaScript 446/446，Wasm-GC 444/444；0.7.27 为 0.7.26 的 CI harness 兼容性修复版，协议/API/MoonBit 测试与 0.7.26 一致，四后端仍为 Native 529/529，Wasm 455/455，JavaScript 446/446，Wasm-GC 444/444。

## 验证本地 WebSocket 链路

```sh
python scripts/check_websocket_interop.py
```

在独立临时目录、随机端口起 Mosquitto WebSocket listener，MQTT.js 双对端经 `ws://` 完成连接、订阅、发布与收包往返；摘要行 `WEBSOCKET_INTEROP executed=1 ws=1`。该脚本本机已验证，并在 CI 单列 `websocket-interop` job 运行。

## 验证 MQTT 5.0 Session Expiry Interval（M5.3 第一段）

```sh
python scripts/check_mqtt5_session_expiry.py
```

起只解释 Session Expiry Interval（0x11）的测试桩（`scripts/stub_broker_311.py --v5-session-expiry`），客户端以 5.0 CONNECT 带 0x11=60、CONNACK 回显同一值，再走 5.0 QoS1 往返与带 0x11 的 DISCONNECT；本机实测摘要行 `MQTT5_SESSION_EXPIRY executed=17 passed=17 failed=0`，证据见 `docs/evidence/2026-12-16-mqtt5-session-expiry/`。该桩是测试夹具，不是可互操作对端。

## 验证 MQTT 5.0 SUBSCRIBE 订阅选项（M5.3 第二段）

```sh
python scripts/check_mqtt5_subscribe_options.py
```

起带 `--v5-subscribe-options` 的测试桩（默认行为不变），客户端发带 No Local / Retain As Published / Retain Handling 的 5.0 SUBSCRIBE，验证 RH 0/1/2 保留消息投递与 RAP 0/1 转发 RETAIN 标志；本机实测摘要行 `MQTT5_SUBSCRIBE_OPTIONS executed=30 passed=30 failed=0`，证据见 `docs/evidence/2026-12-16-mqtt5-subscribe-options/`（含 Mosquitto 2.1.4 最小往返退出码 0）。该桩是测试夹具，不是可互操作对端。

## 验证 MQTT 5.0 Subscription Identifier 与 reason code 增量白名单（M5.3 第三段）

```sh
python scripts/check_mqtt5_subscription_identifier.py
```

起带 `--v5-subscription-identifier` 的测试桩（默认行为不变），客户端发带 Subscription Identifier（0x0B）的 5.0 SUBSCRIBE（单订阅 id=7、多订阅不同 id=11/12、重叠过滤器同 id=21、不传 id），验证服务端 PUBLISH 回传同一 id、无 id 时不带属性、DISCONNECT 0x00 命中白名单；本机实测摘要行 `MQTT5_SUBSCRIPTION_IDENTIFIER executed=28 passed=28 failed=0`，证据见 `docs/evidence/2026-12-16-mqtt5-subscription-identifier/`（含 Mosquitto 2.1.4 最小往返退出码 0）。同 id 合并语义支持到「协议层按线上顺序保留所有 0x0B、示例接受服务端 1 份或 2 份」；reason code 为按实际链路增长的 **14 条白名单**（SUBACK 0x00/0x01/0x02、PUBACK/PUBREC 0x10/0x80/0x83/0x87/0x97、DISCONNECT 0x00/0x8B/0x8D/0x93/0x9C/0x9D），未知码保留原始数值、分类 Unknown、不猜名字，不是 5.0 全量表。该桩是测试夹具，不是可互操作对端。

## 验证 MQTT 5.0 Will Properties 与 Will Delay（M5.3 第四段）

```sh
python scripts/check_mqtt5_will_delay.py
```

脚本自己起真实 **Mosquitto 2.1.4**（不使用桩 broker，桩不实现遗嘱），跑 `examples/live_mqtt5_will_delay`：5.0 CONNECT 携带 Will Properties 白名单（0x18 Will Delay=3、0x01、0x03、0x08、0x09、0x26）与 Session Expiry=60，非干净断开后约 3s 订阅方收到遗嘱；随后断开后约 1s 同 clientId 以 Clean Start=0 重连，遗嘱被取消，订阅方在 5000ms 超时窗口内收到 0 帧。本机实测 `elapsed_ms=3025`（直接跑）/`3030`（harness）、`WILL_CANCELLED ... waited_ms=5007/5002 window_ms=5000 frames=0`，摘要行 `MQTT5_WILL_DELAY executed=18 passed=18 failed=0`；证据见 `docs/evidence/2026-12-16-mqtt5-will-delay/`。Mosquitto 2.1.4 的 Will Delay 计时按整秒量化（不对齐时实测 2169/2615ms，对齐秒边界后 3025/3030ms），实测现象与断言口径见证据 README。

## 验证 MQTT 5.0 Message Expiry Interval（M5.3 第五段）

```sh
python scripts/check_mqtt5_message_expiry.py
```

脚本自己起真实 **Mosquitto 2.1.4**（不使用桩 broker），跑 `examples/live_mqtt5_message_expiry`：5.0 PUBLISH 带 `0x02=120` 与不带 `0x02` 的两条消息，订阅端回读 `message_expiry_interval=120`（`props_bytes=5`）与缺失时的 `0`（`props_bytes=0`），并演示本地投递判定（elapsed=0/119 `DELIVER`、elapsed=120 `DROP reason=message expiry interval elapsed`、缺失属性任意等待 `DELIVER`）；本机摘要行 `MQTT5_MESSAGE_EXPIRY executed=15 passed=15 failed=0`，退出码 0，证据见 `docs/evidence/2026-12-17-message-expiry/`。只验证真实链路属性写入与回读；broker 端过期丢弃未构造（见证据 README）。

## 验证 MQTT 5.0 请求/响应属性（M5.3 第六段）

```sh
python scripts/check_mqtt5_request_response.py
```

脚本自己起真实 **Mosquitto 2.1.4**（不使用桩 broker），跑 `examples/live_mqtt5_request_response`：订阅方 5.0 CONNECT 携带 Request Response Information=1（0x19），CONNACK 属性段实发 11 字节 `22000a27001e8480210014`（0x22/0x27/0x21）不含 Response Information（0x1A）——Mosquitto 2.1.4 不下发该属性，客户端如实报 `status=unparsed` 并打印原始字节（0x1A 编解码由白盒覆盖）；发布方发带 Response Topic（0x08）`moon/mqtt5/reqresp/reply/1` 与 Correlation Data（0x09）`CA FE 01 02` 的 PUBLISH，经 broker 转发后订阅端原样读回（`props_bytes=36`），无属性 PUBLISH 两项缺失（`props_bytes=0`）；本机摘要行 `MQTT5_REQUEST_RESPONSE executed=17 passed=17 failed=0`，退出码 0，证据见 `docs/evidence/2026-12-17-request-response/`。broker 不下发 0x1A 与未构造完整应用层 Response Topic 回发往返均如实记录。

## 验证 MQTT 5.0 PUBLISH 属性（M5.3 第七段）

```sh
python scripts/check_mqtt5_publish_properties.py
```

脚本自己起真实 **Mosquitto 2.1.4**（不使用桩 broker），跑 `examples/live_mqtt5_publish_properties`：5.0 PUBLISH 带 Payload Format Indicator（0x01=1）、Content Type（0x03=`application/json;charset=utf-8`）与 5 条 User Property（0x26：`trace-id=abc-123`、`seq=1`、`color=red`、`seq=2`、`color=blue`，含同名重复），并与 `0x08` Response Topic / `0x09` Correlation Data 同帧；订阅端读回 `payload_format_indicator=1`、Content Type 原值、`user_properties=5` 且顺序逐项一致（`props_bytes=137`），无属性 PUBLISH `props_bytes=0`；真实 Mosquitto 2.1.4 对三项属性未丢弃或改写；本机摘要行 `MQTT5_PUBLISH_PROPS executed=14 passed=14 failed=0`，退出码 0，证据见 `docs/evidence/2026-12-18-publish-properties/`。规范条款按 §3.3.2.3.2 / §3.3.2.3.9 / §3.3.2.3.7 原文核对；未向真实 broker 发非法属性值观察断连、未验证 broker 对 `0x01=1` 非法载荷的校验（白盒覆盖协议错误拒绝），均如实写明。

## 验证 MQTT 5.0 Topic Alias Maximum / Topic Alias（M5.3 第八段）

```sh
python scripts/check_mqtt5_topic_alias.py
```

脚本自己起真实 **Mosquitto 2.1.4**（不使用桩 broker），跑 `examples/live_mqtt5_topic_alias`：订阅方 5.0 CONNECT 带 Topic Alias Maximum（0x22）=5、发布方带 0x22=3，两者 CONNACK 属性段首位 `0x22 000a` = 10 被 `decode_leading_topic_alias_maximum` 读到；发布方按 client→server 映射表发送 4 条 PUBLISH（主题 A 带全名建立 alias 1 → 同主题仅别名 1 → 主题 B 带全名建立 alias 2 → 主题 A 复用 alias 1），broker 日志按完整主题名转发 request/request/other/request，订阅端还原 `restored_topics_exact=true`；同时 Mosquitto 2.1.4 向订阅方实际下发别名（`wire_alias=1/1/2/1`、`wire_topic_omitted=false/true/false/true`、`props_bytes=3`，`SERVER_TO_CLIENT_ALIAS observed=true`），即本机双向都有真实别名收发。本机摘要行 `MQTT5_TOPIC_ALIAS executed=20 passed=20 failed=0`，退出码 0，证据见 `docs/evidence/2026-12-18-topic-alias/`。规范条款按 §3.1.2.11.5（CONNECT 0x22）/ §3.2.2.3.8（CONNACK 0x22）/ §3.3.2.3.4（PUBLISH 0x23）/ §3.3.2.1（零长度主题名必须带别名）原文核对；非法别名、超上限、重复属性与 max=0 的真实 broker 拒绝未构造，由白盒 `protocol/topic_alias_test.mbt`（13 条）覆盖。

## 验证 MQTT 5.0 Receive Maximum / Maximum Packet Size（M5.3 第九段）

```sh
python scripts/check_mqtt5_flow_control.py
```

脚本自己起真实 **Mosquitto 2.1.4**（不使用桩 broker），跑 `examples/live_mqtt5_flow_control`：双方 5.0 CONNECT 带 Receive Maximum（0x21）与 Maximum Packet Size（0x27），CONNACK 属性段 11 字节 `22000a27001e8480210014` 解析出 0x21=20、0x27=2000000，harness 独立解析 `props_hex` 并与客户端 `decode_connack_flow_control` 打印一致；订阅方本端 Receive Maximum=1 时 broker 只向订阅方发第 1 条 QoS1，第 2/3 条等 PUBACK 才发（`INFLIGHT_WINDOW timeout_ms=500 frames_before_ack=1 server_exceeded=false`、`SERVER_INFLIGHT observed_max_unacked=1 limit=1`），本地守卫对第二条给出 0x93 拒绝（`INBOUND_GUARD local_receive_maximum=1 unacked=1 second_rejected=true reason_has_0x93=true`）；发布方构造 `size=2000138` > `limit=2000000` 的 PUBLISH 被 `plan_outgoing_publish` 拒发（`OVERSIZE_REJECT ... rejected=true`），broker `-v` 日志没有该主题，随后小 QoS0 仍可发。本机摘要行 `MQTT5_FLOW_CONTROL executed=28 passed=28 failed=0`，退出码 0，证据见 `docs/evidence/2026-12-18-flow-control/`。规范条款按 §3.1.2.11.3（CONNECT 0x21）/ §3.1.2.11.4（CONNECT 0x27）/ §3.2.2.3.3、§3.2.2.3.6（CONNACK 0x21/0x27）/ §3.3.4（0x93）/ §4.9 原文核对；未向真实 broker 构造超发 0x93 或超限 0x95 断连（合规 broker 未超发、客户端侧已拒发），由白盒 `protocol/flow_control_test.mbt`（9 条）覆盖。

## 验证 MQTT 5.0 Request Problem Information（M5.3 第十段，0.7.16）

```sh
python scripts/check_mqtt5_request_problem_information.py
```

脚本自己起真实 **Mosquitto 2.1.4**（不使用桩 broker），跑
`examples/live_mqtt5_request_problem_information`：订阅方 5.0 CONNECT 携带
Request Problem Information=0（0x17），发布方携带 0x17=1，双方 CONNACK 均被接受并协商
level 5，订阅 `moon/mqtt5/rpi/#` 后完成一次 QoS1 PUBLISH/PUBACK 往返；本机摘要行
`MQTT5_REQUEST_PROBLEM_INFO executed=18 passed=18 failed=0`，退出码 0，证据
`docs/evidence/2026-12-31-request-problem-information/`。规范按 §3.1.2.11.7 原文核对：
Byte 0/1、重复或非 0/1 是 Protocol Error、缺席默认 1；0 值（Server 对 PUBLISH/
CONNACK/DISCONNECT 之外的报文 MUST NOT 发 Reason String/User Property，客户端收到按
0x82 断连）只写注释与文档口径。边界如实记录：真实链路只证明 Mosquitto 2.1.4 接受
0x17=0/1 的 CONNECT 并完成 QoS1 往返，broker 是否按 0 值抑制 Reason String/User
Property 不可观测，未宣称已覆盖；白盒 `protocol/request_problem_information_test.mbt`
（6 条）覆盖 0/1/非法值/缺省默认 1。

## 验证 MQTT 5.0 QoS 2（M5.3 第十一段，0.7.17）

```sh
python scripts/check_mqtt5_qos2.py
```

脚本自己起真实 **Mosquitto 2.1.4**（不使用桩 broker），跑 `examples/live_mqtt5_qos2`：
订阅方与发布方 5.0 CONNECT 协商 level 5，订阅方以 QoS 2 订阅 `moon/mqtt5/qos2/#`；
第 1 次 QoS 2 往返（发布方 packet_id=1）走 PUBLISH→PUBREC→PUBREL→PUBCOMP，
发布方在 PUBREL 后再发一帧重复 PUBREL，broker 回两帧 PUBCOMP（第二帧状态机幂等
`Ignored`）；第 2 次往返复用 packet_id=1 再次完成四步握手（broker 向订阅方转发时按
自身连接分配 `m1`→`m2`，示例按转发的 packet id 处理）；本机摘要行
`MQTT5_QOS2 executed=37 passed=37 failed=0`，退出码 0，证据
`docs/evidence/2026-12-31-mqtt5-qos2/`。协议与状态机按 §3.5/§3.6/§3.7 与 §4.3.3
原文核对：编解码含 Reason Code 合法值表、RL=2/3 与属性长度、0x1F Reason String /
0x26 User Property，越界/截断/重复/非法原因码精确错误文本；状态机覆盖出站/入站、
重复 PUBREC/PUBREL 幂等、PUBREC 0x87/0x91 与 PUBCOMP 0x92 处理、入站只交付一次、
DUP 重发与 packet id 复用；3.1.1 编码默认路径与既有公开签名不变。边界如实记录：
真实链路只验证线上握手、重复 PUBREL 的 broker 响应与发布方 packet id 复用；broker
内部去重表/packet id 生命周期/重传策略不可观测，示例打印
`BOUNDARY broker_internal_qos2_dedup_and_packet_id_state=not-observable`，不宣称覆盖；
白盒 `protocol/qos2_v5_test.mbt`（9 条）与 `session/qos2_v5_test.mbt`（8 条）覆盖
编解码错误文本、状态机、重发去重与错误原因码。

## 验证 MQTT 5.0 UNSUBSCRIBE / UNSUBACK（M5.3 第十二段，0.7.18）

```sh
python scripts/check_mqtt5_unsubscribe.py
```

脚本自己起真实 **Mosquitto 2.1.4**（不使用桩 broker），跑
`examples/live_mqtt5_unsubscribe`：订阅方与发布方 5.0 CONNECT 协商 level 5，
订阅方以 QoS 1 订阅 `moon/mqtt5/unsubscribe/#`；先收到一次 PUBLISH 并回 PUBACK；
发送 5.0 UNSUBSCRIBE（packet_id=2，携带 0x26 User Property `trace=unsub-2`），
读回 5.0 UNSUBACK（Reason Code 0x00，属性段为空）；再发布一次，订阅方 500ms
内不再收到（broker 给发布方 PUBACK reason 0x10 No matching subscribers）；最后对
从未订阅的过滤器 `moon/mqtt5/unsubscribe/never-subscribed` 发送 UNSUBSCRIBE
（packet_id=3），Mosquitto 2.1.4 实测返回 Reason Code 0x11（No subscription
existed，如实记录、未预设）；本机摘要行 `MQTT5_UNSUBSCRIBE executed=27 passed=27 failed=0`，
退出码 0，证据 `docs/evidence/2026-12-31-mqtt5-unsubscribe/`。协议按 §3.10/§3.11
原文核对：UNSUBSCRIBE 0xA2 只允许 0x26 User Property（§3.10.2.1/表 2-4；0x0B
Subscription Identifier 只属于 PUBLISH/SUBSCRIBE，不在 UNSUBSCRIBE 允许属性里，
遇到按规范精确拒绝），非空 Topic Filter 列表按 §4.7.1.2 校验；UNSUBACK 0xB0
Reason Code 合法值表 0x00/0x11/0x80/0x83/0x87/0x8F/0x91，Properties 为 0x1F
Reason String 最多一次 / 0x26 User Property 可重复保序，5.0 最小 RL=4 无省略规则
（3.1.1 的 RL=2 只在 level 4 接受）；3.1.1 默认路径与既有签名不变。边界如实记录：
真实链路只验证线上 UNSUBACK Reason Code/属性与退订后无投递；broker 内部订阅表
状态不可观测（示例打印 `BOUNDARY broker_internal_subscription_state=not-observable`），
其它拒绝原因码（0x80/0x83/0x87/0x8F/0x91）与非空 Reason String/User Property
回读未构造，由白盒 `protocol/unsubscribe_v5_test.mbt`（9 条）覆盖。

## 验证异步发布订阅（async/async-pubsub，0.7.20）

```sh
python scripts/check_async_pubsub.py
```

脚本自己起停真实 **Mosquitto 2.1.4**（回环随机端口，`allow_anonymous true` /
`persistence false`，**不使用桩 broker**），跑 `examples/async-pubsub`（native）：
`moonbitlang/core/async/socket` 的 `Tcp` 驱动 `async.AsyncClient`，走完 CONNECT →
CONNACK → SUBSCRIBE（`moon/async/pubsub/#`，QoS1）→ SUBACK → PUBLISH
（`moon/async/pubsub/data`，payload `async-pubsub-ok`，QoS1）→ 收回声并自动回
PUBACK → DISCONNECT；核对客户端输出与 broker 日志，本机摘要行
`ASYNC_PUBSUB executed=17 passed=17 failed=0`，退出码 0，证据
`docs/evidence/2026-12-31-async-pubsub/`。async 侧 QoS2（出站
PUBLISH→PUBREC→PUBREL→PUBCOMP、入站只派发一次并回 PUBREC/PUBCOMP、
`session_present=1` 重连重放 DUP QoS2）由 `async/async_qos2_test.mbt` 3 条白盒
覆盖（四后端各 +3：native 480 / wasm 406 / wasm-gc 395 / js 395）。边界如实
记录：本示例的真实 Mosquitto 链路只验证 QoS1 回声；async 真实 QoS2 链路由 0.7.21 新增的 `examples/async-qos2` + `scripts/check_async_qos2.py` 覆盖（见下节）；
`AsyncClient` 不持有 socket/定时器，明文 native 同步路径未改；CI
`mqtt5-interop` 增加 `moon build examples/async-pubsub --target native`、运行
脚本与 `grep -qF --` 摘要行 step，failure artifact 加入 `/tmp/async-pubsub.log`。

## 验证异步 QoS 2 真实链路（examples/async-qos2，0.7.21）

```sh
python scripts/check_async_qos2.py
```

脚本自己起停真实 **Mosquitto 2.1.4**（回环随机端口，`allow_anonymous true` /
`persistence false`，**不使用桩 broker**），跑 `examples/async-qos2`（native）：
`moonbitlang/core/async/socket` 的 `Tcp` 驱动 `async.AsyncClient`。订阅方
（`clean_session=true`）订阅 `moon/async/qos2/#` QoS2；发布方（`clean_session=false`）
先完成正常 QoS2 往返 PUBLISH→PUBREC→PUBREL→PUBCOMP（订阅方入站 QoS2 只派发一次并
回 PUBREC→PUBREL→PUBCOMP）；随后发布方发 QoS2 PUBLISH 后不等 PUBREC 直接断掉 TCP，
用同一 client id 重连，`CONNACK session_present=1` 时 `AsyncClient` 自动重放
`DUP=1` 的 QoS2 PUBLISH 并完成握手，订阅方收到该 replay 消息。客户端逐帧打印
`WIRE_READ`/`WIRE_WRITE`，脚本核对客户端输出与 broker 日志 43 项，摘要行
`ASYNC_QOS2 executed=43 passed=43 failed=0`，退出码 0，证据
`docs/evidence/2026-12-31-async-qos2/`。边界如实记录：broker 内部 QoS2 去重表/
持久会话内部状态/重传定时器不可观测（示例打印
`BOUNDARY broker_internal_qos2_state=not-observable`）；本链路为 3.1.1 明文 TCP，
未验证真实 broker 对 QoS2 重传定时器/重复 PUBREL 的行为（5.0 路径另见
`docs/evidence/2026-12-31-mqtt5-qos2/`）；四后端白盒数不变（既有
`async/async_qos2_test.mbt` 3 条保留）。CI `mqtt5-interop` 增加
`moon build examples/async-qos2 --target native`、运行脚本与 `grep -qF --` 摘要行
step，failure artifact 加入 `/tmp/async-qos2.log`。

## 验证重连 / 断线边界（0.7.22）

```sh
moon test --target native
moon test --target wasm
moon test --target wasm-gc
moon test --target js
python scripts/check_browser_e2e.py
```

0.7.22 把 browser 的 `MAX_RECONNECT=3` 计数语义抽到四后端可测的 `core/reconnect_policy.mbt`（连续失败最多 3 次、连接成功归零、主动断开不扣配额、达到上限后停止、手动重新连接重置），`browser/browser.mbt` JS 胶水层改调 `browser_ws_opened` / `browser_ws_closed`（`docs/demo/browser-demo.js` 同步重建）；新增 `core/reconnect_policy_test.mbt` 3 条、`core/reconnect_boundary_test.mbt` 4 条、`async/reconnect_boundary_test.mbt` 5 条与 js 专属 `browser/reconnect_wbtest.mbt` 2 条共 14 条边界测试，四后端测试数 492/418/407/409；修复 `async/async.mbt` 同批 `CONNACK(session_present=1)` + 入站 PUBLISH 时重放帧排在自动 PUBACK 之后的顺序问题（与 browser 胶水层一致）。真实无头浏览器 E2E 重建后仍 PASS（`browser E2E: PASS (local 127.0.0.1:<port>; connect, subscribe, publish, reconnect, resubscribe, manual publish input)`）。边界：真实浏览器 E2E 仍只覆盖一次重连；多次失败 / 上限 / 手动断开由 core 四后端与 browser js 白盒覆盖；未 SUBACK 的挂起订阅不在 `session_present=1` 时重放也不进入本地表。

## 验证 MQTT 5.0 AUTH 与增强认证（0.7.23）

```sh
python scripts/check_mqtt5_auth.py
```

0.7.23 落地 M5.3 第十三段：`protocol/auth_v5.mbt` 实现 AUTH（0xF0）编解码与按级别入口（Reason Code 表 3-11 的 0x00 Success / 0x18 Continue authentication / 0x19 Re-authenticate；Properties 0x15 Authentication Method（AUTH 必填一次）/ 0x16 Authentication Data / 0x1F Reason String / 0x26 User Property；RL=0 最小 `F0 00`、RL=1 拒绝与精确错误文本），`protocol/connect.mbt` 的 `ConnectPacket` 增加 `authentication_method` / `authentication_data` 与 `with_authentication_method` / `with_authentication_data`（level 5 CONNECT 按 0x15→0x16 写入，默认字节不变；CONNACK 属性段通过 `decode_connack_authentication_properties` 解码），`session/auth_v5.mbt` 的 `AuthV5Session` 处理 AUTH 0x18 继续认证、0x19 重新认证、0x00 成功与 CONNACK 成功/拒绝。白盒 11 条（protocol 7 + session 4），四后端测试数 503/429/418/420。

真实链路：`scripts/check_mqtt5_auth.py` 起真实 Mosquitto 2.1.4（不用桩）跑 `examples/live_mqtt5_auth`，CONNECT 携带 Authentication Method 0x15 / Data 0x16 时 broker 默认返回 CONNACK 0x8C Bad authentication method 并断连（原始帧 `2003008c00`，broker 日志 `(0, 140)` / `bad AUTH method`），示例如实打印 `MOSQUITTO_REJECT reason=0x8c bad_authentication_method`，不伪造成功。完整 AUTH 0x18→0x18→CONNACK 0x00 与 AUTH 0x19→0x18→0x18→AUTH 0x00 交换由 `scripts/stub_broker_311.py --v5-auth` 测试夹具验证（**桩不是可互操作对端**），摘要 `MQTT5_AUTH executed=38 passed=38 failed=0`，证据 `docs/evidence/2026-12-31-mqtt5-auth/`。CI `mqtt5-interop` 增加 `moon build examples/live_mqtt5_auth --target native`、运行脚本与 `grep -qF --` 摘要行 step，failure artifact 加入 `/tmp/mqtt5-auth.log`。

## 验证 MQTT 5.0 Assigned Client Identifier / Server Keep Alive（M5.3 第十四段，0.7.24）

```sh
python scripts/check_mqtt5_connack_params.py
```

脚本自己起真实 **Mosquitto 2.1.4**（不使用桩 broker，配置 `max_keepalive 10`、`allow_anonymous true`、`persistence false`），跑 `examples/live_mqtt5_connack_params`：以空 ClientID（Clean Start=1）+ Keep Alive=60 发 5.0 CONNECT，核对 CONNACK 带 Assigned Client Identifier（0x12，非空、由 broker 分配，不假设格式）与 Server Keep Alive（0x13=10），`session.ConnectParamsV5Session` 采纳分配值并把生效 Keep Alive 覆盖为 10（PING 阈值 5000ms）；正常 PINGREQ/PINGRESP 后断开，用会话构造的重连 CONNECT（ClientID=分配值、Keep Alive=10）重连，核对第二次 CONNACK 不再带 0x12/0x13、生效值保持 10；broker `-v` 日志核对两次连接使用同一个 broker 分配 ClientID，且 `(p5, c1, k60)` → `(p5, c1, k10)`。本机摘要行 `MQTT5_CONNACK_PARAMS executed=23 passed=23 failed=0`，退出码 0，证据 `docs/evidence/2027-01-01-mqtt5-connack-params/`。协议按 §3.2.2.3.7 / §3.2.2.3.14 原文核对：0x12 为 UTF-8 string（空/重复/截断/非法 UTF-8/NUL 精确错误），0x13 为 Two Byte Integer 0..65535（重复/截断/越界精确错误），重复均为 Protocol Error；混合属性段只跳过既有 0x11/0x19/0x21/0x22/0x27，不猜其它 id。边界：只在显式 5.0 层（`protocol/connack_assignment_v5.mbt` + `session/connack_params_v5.mbt` 的 `ConnectParamsV5Session`）承载，未接入 3.1.1 `client/` / `core/` / `browser/` / `async/` 高层默认路径；真实链路只验证接受路径，非法/重复/拒绝/阶段错误由白盒 `protocol/connack_assignment_v5_test.mbt`（5 条）与 `session/connack_params_v5_test.mbt`（4 条）覆盖。

## 验证 MQTT 5.0 CONNACK 服务器能力/限制标志（M5.3 第十五段，0.7.25）

```sh
python scripts/check_mqtt5_connack_capabilities.py
```

`protocol/connack_capabilities_v5.mbt` 按 §3.2.2.3.4 / §3.2.2.3.5 / §3.2.2.3.11 / §3.2.2.3.12 / §3.2.2.3.13 实现五个 CONNACK Byte 属性：Maximum QoS（0x24，只允许 0/1，缺席默认 2）、Retain Available（0x25）、Wildcard Subscription Available（0x28）、Subscription Identifiers Available（0x29）、Shared Subscription Available（0x2A，缺席默认支持；重复或非 0/1 为 Protocol Error）；`ConnackCapabilitiesV5Properties`、`encode_connack_capabilities_properties`（固定顺序 0x24→0x25→0x28→0x29→0x2A）、严格解析 `decode_connack_capabilities_properties`、混合段 `decode_connack_capabilities_mixed`（额外跳过既有 0x11/0x19/0x21/0x22/0x27 与 0x12/0x13，不猜其它 id）与整帧 `decode_connack_capabilities_frame`；`protocol/connack_assignment_v5.mbt` 与 `protocol/flow_control.mbt` 的混合跳过表同步加入五项。`session/connack_capabilities_v5.mbt` 的 `ConnackCapabilitiesV5` 把属性落成出站策略（默认 Maximum QoS 2、四个 Available=true；`from_properties` 拒绝非法值；`check_publish_qos` / `check_publish_retain` / `check_publish`、`check_wildcard_subscription`、`check_shared_subscription`、`check_subscription_identifier`、`check_subscribe` 返回精确拒绝原因），是纯策略判定，需调用方在发送前调用。

白盒 10 条（protocol 6 条 `protocol/connack_capabilities_v5_test.mbt` + session 4 条 `session/connack_capabilities_v5_test.mbt`），四后端测试数 522/448/437/439。

真实链路：`scripts/check_mqtt5_connack_capabilities.py` 起真实 **Mosquitto 2.1.4**（不使用桩）跑 `examples/live_mqtt5_connack_capabilities`，三个 profile 均以显式 5.0 CONNECT 建连并解码 CONNACK 属性帧：`default` 原始帧 `22000a27001e8480210014`（能力属性缺席，默认 Maximum QoS=2、四项 Available=true）；`max_qos 1 + retain_available false` 原始帧 `22000a250027001e84802100142401`（0x24=1、0x25=0，QoS2/retain=1 策略拒绝）；`max_qos 0 + retain_available false` 原始帧 `22000a250027001e84802100142400`（0x24=0、0x25=0，QoS1/2 与 retain=1 策略拒绝）。0x28/0x29/0x2A 的 0 值在 Mosquitto 2.1.4 无法通过配置构造（候选键 `wildcard_subscriptions`、`subscription_identifier_available`、`shared_subscription_available` 均报 `Unknown configuration variable`），harness 如实记 3 项 SKIP（不计 PASS），由白盒覆盖。本机摘要行 `MQTT5_CONNACK_CAPABILITIES executed=60 passed=57 skipped=3 failed=0`，退出码 0，证据 `docs/evidence/2027-01-01-mqtt5-connack-capabilities/`。CI `mqtt5-interop` 增加 `moon build examples/live_mqtt5_connack_capabilities --target native`、运行脚本与 `grep -qF --` 摘要行 step，failure artifact 加入 `/tmp/mqtt5-connack-capabilities.log`。边界：只在显式 5.0 层承载，未接入 3.1.1 `client/` / `core/` / `browser/` / `async/` 高层默认路径，不改 `decode_packet` 与既有编码器；策略由调用方执行；真实链路只验证 0x24/0x25 的出现/取值与缺席默认语义，重复/截断/越界/非 0-1/未知 id/混合属性链与全部策略拒绝分支由白盒覆盖。

## 验证 MQTT 5.0 DISCONNECT 完整语义（M5.3 第十六段，0.7.26）

```sh
python scripts/check_mqtt5_disconnect.py
```

`protocol/disconnect_v5.mbt` 按 §3.14 / §3.14.2.1 表 3-10 / §3.14.2.2 / §4.11 实现 DISCONNECT（0xE0）5.0 编解码：RL=0 最小形态 `E0 00`、RL=1 仅原因码（无属性长度）、RL≥2 带 Property Length + Properties；全部 29 个合法 Disconnect Reason Code 的名字与发送方分类（Client only 0x04；Server only 0x87/0x89/0x8B/0x8D/0x8E/0x8F/0x9A/0x9B/0x9C/0x9D/0x9E/0x9F/0xA0/0xA1/0xA2），越界/非法值精确错误；属性只允许 0x11 Session Expiry Interval、0x1C Server Reference、0x1F Reason String、0x26 User Property（可重复保序），重复/未知 id/截断/非法 UTF-8/NUL 精确拒绝；`encode_disconnect_at_level` / `decode_disconnect_at_level` 的 level 4 只接受 `E0 00` 并拒绝 5.0 属性/非默认原因码，默认 `encode_disconnect()` 仍逐字节输出 `E0 00`；`validate_disconnect_reason_for_sender` / `validate_disconnect_properties_for_sender` / `encode_disconnect_v5_for` / `decode_disconnect_v5_for` 校验表 3-10 发送方方向、Server MUST NOT 发 0x11 [MQTT-3.14.2-2]、0x1C 仅 Server 在 0x9C/0x9D 时携带 [§4.11]、CONNECT SEI=0 时 Client 不得设非零 [§3.14.2.2.2]。

白盒 7 条（`protocol/disconnect_v5_test.mbt`），四后端测试数 529/455/444/446。

真实链路：`scripts/check_mqtt5_disconnect.py` 起真实 **Mosquitto 2.1.4**（不使用桩 broker），跑 `examples/live_mqtt5_disconnect` 四个 profile：`minimal` 发 `E0 00`、`reason_only_will` 发 `E0 01 04`（Client only 的 0x04）、`session_expiry` 在 CONNECT SEI=60 后发 `E0 07 00 05 11 0000001E`、`full_props` 在 CONNECT SEI=60 后发 `E0 1B 00 19 ...`（0x11=30 + 0x1F="bye" + 两条 0x26 User Property `k=1`,`k=2`）。每个 profile 在客户端与 broker 之间插入本地 TCP 透明抓包转发器（只逐字节转发，不是桩对端），逐帧断言客户端→broker 只有 CONNECT 和 DISCONNECT 两帧且 DISCONNECT 线上字节与期望十六进制逐字节相等；broker `-v` 日志核对 `p5` 连接、`Received DISCONNECT from`、正常 `disconnected.` 且无 protocol error，客户端观察到 broker EOF。本机摘要行 `MQTT5_DISCONNECT executed=65 passed=65 skipped=0 failed=0`，退出码 0，证据 `docs/evidence/2027-01-02-mqtt5-disconnect/`。CI `mqtt5-interop` 增加 `moon build examples/live_mqtt5_disconnect --target native`、运行脚本与 `grep -qF --` 摘要行 step，failure artifact 加入 `/tmp/mqtt5-disconnect.log`。边界：只在显式 5.0 层承载，未接入 3.1.1 `client/` / `core/` / `browser/` / `async/` 高层默认路径，不改 `decode_packet` 与既有编码器；broker 内部是否记录/执行原因码或属性不可观测（示例打印 BOUNDARY 行）；0x1C Server Reference 按规范仅 Server 在 0x9C/0x9D 时发送，Client 探针不向真实 broker 发送，精确帧 `E0 08 9C 06 1C 00 03 62 61 6B` 与方向限制由白盒与本机编码断言覆盖。

## 验证 MQTT 5.0 DISCONNECT harness 的 Mosquitto 2.0.22 兼容性修复（0.7.27）

```sh
python scripts/check_mqtt5_disconnect.py --self-test-log-format
python scripts/check_mqtt5_disconnect.py
```

0.7.26 已发布并推送 tag `v0.7.26` 与 Mooncakes 0.7.26，但 GitHub Actions CI run `53289622107` 的 `mqtt5-interop` job 因 Ubuntu runner 的 Mosquitto 2.0.22 正常断开日志行 `Client <id> disconnected.`（无 `[addr]` 地址段）与旧正则 `Client <id> \[[^\]]+\] disconnected\.` 不兼容而失败（`MQTT5_DISCONNECT executed=65 passed=61 failed=4`），因此未创建 GitHub Release。0.7.27 仅修复 `scripts/check_mqtt5_disconnect.py`：正则改为 `Client <id>(?: \[[^\]]+\])? disconnected\.`，仍精确锚定 client_id，不放宽 `Received DISCONNECT from`、线上逐字节抓包或 protocol error 断言；新增 `--self-test-log-format` 合成日志自检（2.1.4/2.0.22 两种格式匹配，其它 client_id/前缀/缺 `disconnected.`/缺句点/仅 Received DISCONNECT 不误匹配），并在输出中打印检测到的 `mosquitto version` 与 `MQTT5_DISCONNECT_BROKER mosquitto_version=...`。本版不改任何 `.mbt` 源文件、不增删 MoonBit 测试；四后端保持 529/455/444/446；本机 Mosquitto 2.1.4 harness `MQTT5_DISCONNECT executed=65 passed=65 skipped=0 failed=0`，日志格式自检 `MQTT5_DISCONNECT_LOG_FORMAT_SELF_TEST executed=7 passed=7 failed=0`，证据 `docs/evidence/2027-01-02-mqtt5-disconnect-ci-fix/`。

## 验证真实 broker 吞吐与端到端时延基线（0.7.15）

```sh
python scripts/bench_mqtt_qos_throughput.py --build-mode both --output docs/evidence/2026-12-19-throughput/baseline-v2.json
python scripts/compare_paho_qos1.py --qos all --output docs/evidence/2026-12-19-throughput/paho-qos-all.json
python scripts/check_browser_e2e.py
```

0.7.14 在 `transport/tcp_stub.c` 的 connect 后给 socket 设置 `TCP_NODELAY`：旧基线
（`docs/evidence/2026-12-19-throughput/baseline.json`，0.7.13，保留）里 QoS 0 4661.96 <
QoS 1 6088.81 的倒挂来自 Nagle + delayed ACK 约 15 ms 停顿（旧 p95 15.072/14.641 ms），
修复前同脚本重跑 `pre-fix-repro.json` 为 21881.53 > 14413.72 不复现。修复后 schema v2
`baseline-v2.json` debug/release 并列：debug QoS 0/1/2 38442.64 / 31356.73 / 20149.45
msg/s（p95 0.461/0.577/1.133 ms），release 42519.68 / 30587.07 / 18039.77 msg/s；大载荷
debug 62.38/17.24、release 121.54/31.49 msg/s；max_unacked 0/17/17 与 8/8；broker
`0x27=2000000`，2 MiB 探针（帧 2,097,176 B）`peer_size_rejected=true`。同机同算例
Paho Python 2.1.0 三档（一次 `--qos all`）为 QoS0 7362.21 / QoS1 5296.67 / QoS2
2424.60 msg/s（p95 3.097 / 4.260 / 9.598 ms；QoS0 `acked=null`，QoS1/2
`acked=10000`）：同机对照，不同语言与运行时，不作优劣结论；旧 `paho-qos1.json`
（0.7.14 单档）保留，新证据 `paho-qos-all.json` / `04-paho-qos-all.log`；依赖记入
`scripts/requirements-interop.txt`。**0.7.13 及以前的吞吐数字受 Nagle 影响偏低，不要在
对比或引用中取用；历史值仅作为 `baseline.json` 的对照保留**。浏览器 demo 手动
publish 输入框由 `scripts/check_browser_e2e.py` 在真实无头 Chrome 里点击并断言回投，
证据 `docs/evidence/2026-12-19-browser-manual-publish/`（`screenshot.png` /
`autotest-dom.html` / `01-browser-e2e.log`）。说明与前后对照见
`docs/PERFORMANCE_BASELINE.md` 与 `docs/evidence/2026-12-19-throughput/README.md`。
库代码与协议属性、编码字节未改；已发布 0.7.23 实测 Native
503/503，Wasm 429/429，JavaScript 420/420，Wasm-GC 418/418；0.7.24 四后端各加 9 条 M5.3 第十四段白盒（protocol 5 + session 4），为 Native 512/512、Wasm 438/438、JavaScript 429/429、Wasm-GC 427/427（0.7.19 为纯文档版本未改测试数，0.7.20 四后端各加 3 条 async QoS2 白盒，0.7.21 未新增白盒、新增 async 真实 QoS2 链路与 43 项检查，0.7.22 四后端各加 12 条 core + async 重连边界白盒、js 另加 2 条 browser 白盒，0.7.23 四后端各加 11 条 AUTH 白盒（protocol 7 + session 4），0.7.24 四后端各加 9 条 CONNACK 0x12/0x13 白盒（protocol 5 + session 4）；0.7.25 四后端各加 10 条 M5.3 第十五段 CONNACK 能力标志白盒（protocol 6 + session 4），为 Native 522/522、Wasm 448/448、JavaScript 439/439、Wasm-GC 437/437；0.7.26 四后端各加 7 条 M5.3 第十六段 DISCONNECT 白盒（`protocol/disconnect_v5_test.mbt`），为 Native 529/529、Wasm 455/455、JavaScript 446/446、Wasm-GC 444/444；0.7.27 为 CI harness 兼容性修复版，不改 MoonBit 源文件/测试，保持 Native 529/529、Wasm 455/455、JavaScript 446/446、Wasm-GC 444/444）；CI 的
`mosquitto-interop` job 2000 条 QoS 1 轻量冒烟保持（只断言退出码 0 且吞吐 > 0，
不做绝对门槛比较）。

## TLS 与双向 TLS 状态

`transport/tls` 提供 MQTT over TLS，握手、记录层加解密、证书链与主机名/SNI 校验由工具链 `moonbitlang/core/async/tls` 真实执行（Windows Schannel / POSIX OpenSSL），本仓不自写密码学代码。2026-12-09 本机 Windows 实测：`python scripts/tls/run_tls_probe.py` 七个正负场景全部通过，协商 `TLSv1.3 / TLS_AES_256_GCM_SHA384`。

`transport/mtls` 提供双向 TLS：客户端证书与私钥由 `ClientIdentity` 加载并在发出任何字节前校验是否成对，握手与记录层由纯 MoonBit 的 `moonbitstack/moontls` 驱动（工具链 TLS 的客户端入口没有注入客户端证书的参数）。2026-12-11 本机 Windows 实测：`python scripts/tls/run_mtls_probe.py` 输出 `mtls-probe: 5/5 scenarios passed`，broker 侧看到客户端证书 `CN=moon-mqtt-client`，三条失败路径（证书缺失、私钥与证书不匹配、对端拒绝不受信客户端证书）各有断言。

未做部分：带口令的加密私钥加载、OCSP、会话复用、密码套件白名单；与 Mosquitto `mqtts://` 端点的 CLI 层互操作未验证，`will --tls` / `sub --hold --tls` 未进证据、`run_cli_tls.py` 未串进 CI。与 Mosquitto 的 `mqtts://` 双向 TLS 库 API 互操作【0.5.0 起】共 4 个用例，其中 3 个是真实服务端互操作（受信证书成功握手 / 缺证书被拒 `certificate_required` / 不受信 CA 被拒 `unknown_ca`），第 4 个（私钥不匹配）在客户端本地即拒、不计入互操作，证据 `docs/evidence/mosquitto-tls-interop.md`。Linux/macOS 的 OpenSSL 后端未在本机跑过，以 CI 为准。三层边界见 README 的「TLS 的三层说法」，细节见 [docs/TLS_SCOPE.md](docs/TLS_SCOPE.md)。

性能基线与 API 稳定性政策分别在 [docs/PERFORMANCE_BASELINE.md](docs/PERFORMANCE_BASELINE.md) 与 [docs/API_STABILITY.md](docs/API_STABILITY.md)。

[使用说明](README.md) · [版本记录](CHANGELOG.md) · [代码与数据来源](PROVENANCE.md)
