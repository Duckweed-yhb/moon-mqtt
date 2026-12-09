# TLS 传输（真实握手已跑通，CLI 与 Mosquitto 互操作未做）

`transport/tls` 提供 MQTT over TLS 的字节接缝，握手、记录层加解密、证书链与主机名/SNI 校验都真实执行。本文记录落地后的分层、验收实测结果，以及仍然没做的部分。

## 后端选型：复用工具链，不自写密码学代码

原设计稿打算参照 `transport/tcp_stub.c` 自己写一套 Schannel / OpenSSL 的 C 存根。落地时改了路线：MoonBit 工具链自带 `moonbitlang/core/async/tls`（Apache-2.0），已经提供完整 TLS 客户端，Windows 走 Schannel、POSIX 走 OpenSSL，`native` 与 `wasm` 都支持。

改路线的理由：

- 本仓的自研价值在 MQTT 协议编解码、会话状态机与 QoS 重传，不在 TLS 实现。自写一套 FFI 只会增加未经审计的密码学代码面，评审时是减分项而不是加分项。
- 本机没有 C 工具链（`gcc` / `cl` / `clang` / `cmake` 全部缺失），自写存根无法在本地编译验证，只能交一份「写了但没跑过」的代码。
- 工具链 TLS 已在同一台机器上被 `moon-facet` 的远程预取探针用真实证书正负路径验证过，能力是被证明的，不是推测的。

依赖边界写清楚：TLS 由工具链提供，本仓提供的是配置语义、字节接缝转换与 MQTT 侧的接线。

## 分层

```
broker ──TLS record──► transport/tls.TlsConn（工具链握手 + 加解密）
                              │ 明文 MQTT 字节 Array[Int32]
                              ▼
                        async.AsyncClient（传输无关状态机）
                              │
                              ▼
                  protocol/ · session/ · core/
```

- 加密属于 socket 边界职责，`protocol/`、`session/`、`core/` 一行没改，继续只看明文字节。
- `async/` 本来就是传输无关的状态机外观（`feed_bytes` / `drain_pending` / `drain_events`，不持有 socket），TLS 路径直接驱动它，不需要新的会话逻辑。
- 明文 native 传输 `transport/TcpClient` 与它的公开签名保持不变，3.1.1 用户代码不需要迁移。
- 浏览器 WSS 仍由 JS _glue_ 层的 `WebSocket` 在浏览器边界完成，不走这套包。

## 公开 API

```moonbit
let config = @tls.TlsConfig::new("localhost", 8883)
  .with_ca("scripts/tls/generated/ca.pem")   // 不给就用系统信任库
let conn = @tls.connect_tls(config)          // async，失败返回 Err，不回落明文
conn.write(bytes)                            // Array[Int32]，每项 0-255
conn.read_some(4096)                         // 对端关闭返回空数组
conn.close()
```

- `TlsConfig::with_sni` 覆盖 SNI 主机名，`without_verification` 关闭校验（仅本地自测）。
- `verify=false` 显式映射到工具链的 `NoVerification`；给了 `ca_file` 走 `CustomPemFile`，否则 `SystemRoot`。
- 字节接缝沿用全仓的 `Array[Int32]` 表示，与工具链 `Bytes` 之间在本包内转换，不外溢。

### 与同步接缝的差异

同步 `TcpClient` 有 `wait_read(timeout_ms)`；异步 TLS 路径没有对应方法，等待由 async 挂起承担，超时用 `@async.with_timeout_opt` 在调用侧套。这是异步模型的正常差异，不是缺失的握手能力。

## 验收实测（2026-12-09，Windows / Schannel）

harness：`python scripts/tls/run_tls_probe.py`。它生成测试证书、拉起四个本地 TLS broker、跑 `examples/tls-probe`，再从 broker 日志核对真实协商结果。

| 场景 | 期望 | 实测 |
| --- | --- | --- |
| good 证书 + 指定 CA | 握手成功并走完 MQTT 往返 | PASS |
| good 证书 + 关闭校验 | 握手成功并走完 MQTT 往返 | PASS |
| good 证书 + 系统信任库 | 拒绝（CA 不在系统根里） | PASS |
| 自签名证书 + 测试 CA | 拒绝（链终止于不受信根） | PASS |
| 主机名不匹配（连 127.0.0.1，证书 SAN 只有 DNS localhost） | 拒绝 | PASS |
| SNI 不符（`wrong.example.invalid`） | 拒绝 | PASS |
| 过期证书 | 拒绝（有效期校验） | PASS |

`tls-probe: 7/7 scenarios passed`。正路径完整链路：CONNECT → CONNACK(rc=0) → SUBSCRIBE → SUBACK → PUBLISH(QoS1) → PUBACK → 收到自己订阅的回声 → 客户端 PUBACK → DISCONNECT。

broker 侧实测协商结果：`version=TLSv1.3 cipher=TLS_AES_256_GCM_SHA384`。

回归覆盖：

- `transport/tls/tls_wbtest.mbt` 4 条白盒（默认配置语义、builder 覆盖语义、两条信任根映射），进 `moon test`，不需要 broker。
- 真实握手正负路径在 `examples/tls-probe`，需要本地 broker，由 harness 拉起，不进 `moon test`。
- 四后端 `moon test`：native 293、wasm 234、wasm-gc 230、js 230，全部通过，失败 0。

两个读数注意事项：

- TLS 1.3 下服务端会先完成自己那条腿，mismatch / expired 的 broker 日志里也会出现 `handshake ok`，随后客户端校验失败并断开。判断负路径要看客户端是否拒绝，不能只看服务端日志。
- harness 里负路径只有拿到 `tls: handshake failed` 前缀才算 PASS。连不上 broker 属于环境问题，不能伪造成「证书校验拒绝」。

## 对照原验收标准

| 原标准 | 状态 |
| --- | --- |
| 1. TCP + 握手 + 证书链校验，字节接缝对齐，明文签名不变 | 达成（`wait_read` 由异步挂起替代，见上） |
| 2. native CLI `sub`/`pub` 经 TLS 连本地 Mosquitto | **未达成**：CLI 未加 `--tls`，本机无 Mosquitto。改为 `examples/tls-probe` 对本地 Python TLS broker 完成等价往返，broker 日志可见 TLS 版本与密码套件 |
| 3. 不受信 / 主机名不匹配 / SNI 不符时拒绝且不回落明文 | 达成 |
| 4. 保留骨架白盒回归，补真实握手成功与校验失败用例 | 部分调整：同步骨架已删除，其配置语义覆盖移植为新包 4 条白盒；真实正负路径 7 条走本地 broker |
| 5. README / DELIVERY / INTEROPERABILITY 按实测更新 | 达成 |

## 仍然没做

- **CLI `--tls` 开关**：`cmd/moon-mqtt` 仍只有明文 TCP。TLS 目前只能从 `transport/tls` 的 async API 用，命令行用户用不上。
- **Mosquitto TLS 互操作**：本机没有 Mosquitto，也没有 Docker。与真实 broker 的 `mqtts://` 互操作、以及与 Paho / MQTT.js 的双向核对都未做。当前对端是自写的最小 Python TLS broker，它只实现验收链路需要的报文，不是通用 broker。
- **双向 TLS**：客户端证书与私钥加载未做，原骨架里预留的 `cert_file` / `key_file` 字段随之删除，没有留下假装支持的配置项。
- **OCSP、吊销检查、会话复用、密码套件白名单**：均未做，交给工具链默认行为。
- **Linux / macOS 后端实测**：代码路径支持 OpenSSL 后端，但本机只有 Windows。OpenSSL 侧结果以 CI 为准，未在本机跑过。