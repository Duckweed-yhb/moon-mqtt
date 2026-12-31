# 2026-12-31 async 发布订阅（examples/async-pubsub）证据

本目录记录 `async/AsyncClient` 非阻塞外观在真实 **Mosquitto 2.1.4**（Windows 11
回环 `127.0.0.1`，**不使用桩 broker**）上的最小明文 TCP QoS1 发布/订阅验收结果，
以及本轮补齐的 async 侧 QoS2 白盒测试。

## 文件

| 文件 | 内容 |
| --- | --- |
| [`01-async-pubsub.log`](./01-async-pubsub.log) | `python scripts/check_async_pubsub.py` 的命令、退出码、stdout/stderr |

## 命令

```sh
python scripts/check_async_pubsub.py
```

脚本自己起停只监听回环随机端口的真实 Mosquitto 2.1.4（`allow_anonymous true` /
`persistence false`），跑 `examples/async-pubsub`（native，MQTT 3.1.1 明文 TCP）：

1. `examples/async-pubsub` 用 `moonbitlang/core/async/socket` 的 `Tcp` 连接本机
   Mosquitto，并用它驱动 `async.AsyncClient`：收到的字节交给 `feed_bytes`，
   `drain_pending()` 的待发字节写回 socket，`drain_events()` 取事件；
2. CONNECT → CONNACK（accepted）→ SUBSCRIBE `moon/async/pubsub/#` QoS1 → SUBACK；
3. PUBLISH `moon/async/pubsub/data` payload `async-pubsub-ok` QoS1 → 收到 broker
   回投的同一条 PUBLISH（`PUBLISH_RECEIVED`）；`AsyncClient` 在 `feed_bytes` 时
   自动把 PUBACK 排进待发队列，示例 `flush_out` 写回；
4. DISCONNECT，关闭 TCP。

本机实测摘要行：

```text
ASYNC_PUBSUB executed=17 passed=17 failed=0
```

关键输出：`CONNECT role=client ... level=4`、`CONNACK accepted=true level=4`、
`SUBSCRIBE filter=moon/async/pubsub/# qos=1`、`SUBACK accepted=true`、
`PUBLISH_SENT ... payload=async-pubsub-ok qos=1`、
`PUBLISH_RECEIVED ... payload=async-pubsub-ok qos=1`、
`PUBACK_SENT role=client packet_id=inbound`、`DISCONNECT level=4`、
`BOUNDARY transport=plain-tcp no-tls note=real_local_mosquitto_qos1_echo_only`、
`DONE async_pubsub`。broker `-v` 日志核对到该客户端 `p4` 连接、`Received SUBSCRIBE`
（`moon/async/pubsub/# (QoS 1)`）、`Received PUBLISH`（`q1`、`moon/async/pubsub/data`）
与 `Received PUBACK`。

## 覆盖范围与边界（如实记录）

- **async QoS2 白盒（0.7.20 新增）**：`async/async_qos2_test.mbt` 3 条，覆盖
  出站 QoS2 PUBLISH→PUBREC→待发 PUBREL→PUBCOMP、入站 QoS2 首次只派发一次并自动回
  PUBREC（PUBREL 前重复 PUBLISH 只重发 PUBREC，PUBREL→PUBCOMP），以及
  `session_present=1` 重连自动重放 `DUP=1` 的 QoS2 PUBLISH 并完成握手；随四后端
  `moon test` 运行（native 480 / wasm 406 / wasm-gc 395 / js 395）。
- **真实链路边界**：`examples/async-pubsub` 与 `scripts/check_async_pubsub.py` 的
  真实 Mosquitto 链路只验证 async 外观在明文 TCP 上的 QoS1 发布/回投/PUBACK 与
  断开，**未单独构造 async 的真实 QoS2 链路**；async QoS2 由上述白盒测试覆盖，不
  冒充真实链路已验证。broker 内部状态不可观测（示例打印 `BOUNDARY` 行）。
- **传输边界**：`async/AsyncClient` 本身不持有 socket/定时器，本示例用
  `moonbitlang/core/async/socket` 的 `Tcp` 驱动；`transport/` 的阻塞明文路径与
  既有同步 API、公开签名、3.1.1 行为均未改。TLS/mTLS 的 async 路径另见
  `docs/evidence/2026-12-14-cli-tls/` 与 `scripts/tls/run_tls_probe.py` /
  `run_mtls_probe.py`。
- CI：`.github/workflows/ci.yml` 的 `mqtt5-interop` job 增加
  `moon build examples/async-pubsub --target native`、运行
  `python3 scripts/check_async_pubsub.py` 与 `grep -qF -- "ASYNC_PUBSUB executed=17 passed=17 failed=0"`
  step，失败 artifact 加入 `/tmp/async-pubsub.log`；既有 12 个 job 的断言未改。
