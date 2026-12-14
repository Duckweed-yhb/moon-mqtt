# 2026-12-14 CLI `--tls` / `--mtls` 真实链路证据（M6）

本目录记录 `cmd/moon-mqtt` 的 `--tls` / `--mtls` 开关在本机跑通的原始输出。
要回答的只有一个问题：**命令行是不是真的能用 TLS 连上 broker 并走完一次 MQTT 往返**，
而不是「库里有个 TLS 子包」。

## 环境与命令

| 项 | 值 |
| --- | --- |
| 采集时间 | 2026-12-14T14:50:34.173003+08:00（本机时区 +08:00） |
| 主机 | Windows（本机开发机），未在 CI runner 上跑 |
| 工具链 | `moon 0.1.20261126 (ccd306a 2026-11-26)` |
| Python | 3.13.5 |
| broker | `scripts/tls/tls_broker.py`（Python `ssl` 的最小 MQTT 3.1.1 over TLS broker） |
| 证书 | `scripts/tls/make_certs.py` 现场生成：`ca.pem` / `good.pem` / `client.pem` |
| 客户端 | `moon run cmd/moon-mqtt --target native -- ...` |
| harness | `python scripts/tls/run_cli_tls.py` |
| 原始日志 | [`01-cli-tls.log`](./01-cli-tls.log)（摘要行 + 协商行，退出码 0） |

复现：

```sh
python scripts/tls/make_certs.py            # 已有证书则跳过
python scripts/tls/run_cli_tls.py           # 起 broker、跑 CLI、打印 PASS/FAIL
```

手工等价命令（端口按 broker 实际输出）：

```sh
python scripts/tls/tls_broker.py --cert good --port 18893
moon run cmd/moon-mqtt --target native -- sub localhost 18893 cli/tls/echo --once --qos 1 \
  --tls --ca scripts/tls/generated/ca.pem
moon run cmd/moon-mqtt --target native -- pub localhost 18893 cli/tls/echo hello --qos 1 \
  --tls --ca scripts/tls/generated/ca.pem
```

## 证明了什么

摘要行 `CLI_TLS executed=8 passed=8 failed=0`，逐条：

| 用例 | 断言 |
| --- | --- |
| `tls-roundtrip` | `sub --once --tls` 与 `pub --tls` 两个进程走完 CONNECT→CONNACK→SUBSCRIBE/SUBACK→PUBLISH(QoS1)→PUBACK→收到回声→DISCONNECT，**两个进程退出码都是 0**，且 `pub` 侧打印 `PUBACK received`（判据是回帧固定头 0x40，不是「有字节回来就算」） |
| `mtls-roundtrip` | 同一往返改用 `--mtls --cert client.pem --key client-key.pem --ca ca.pem`；broker 以 `--client-ca ca.pem` 要求客户端证书 |
| `reject-missing-ca-file` | `--tls --ca does-not-exist.pem` → 非 0 退出，输出 `TLS CA file not found: ...`（在连 broker 之前就拒绝） |
| `reject-cert-without-key` | `--mtls --cert client.pem`（缺 `--key`）→ 非 0 退出，输出 `--cert requires --key` |
| `reject-both-transports` | `--tls --mtls` 同时给 → 非 0 退出，输出 `mutually exclusive` |
| `no-plaintext-fallback` | 对一个「只记录首字节、不说 TLS」的裸 TCP 监听跑 `--tls`：对端收到的第一个字节是 **0x16（TLS handshake record）**，不是 **0x10（MQTT CONNECT）**，且 CLI 非 0 退出——即握手失败时没有退回明文 |
| 协商（tls） | broker 日志 `handshake ok: version=TLSv1.3 cipher=TLS_AES_256_GCM_SHA384 client=-` |
| 协商（mtls） | broker 日志 `handshake ok: version=TLSv1.3 cipher=TLS_AES_256_GCM_SHA384 client=commonName=moon-mqtt-client` |

两处 `DISCONNECT` 也各自出现在 broker 日志里（harness 断言），说明不是裸断 TCP。

关于「协商版本」的口径：单向 `--tls` 的版本与套件**来自 broker 侧日志**——`transport/tls` 没有把
版本读取暴露给调用方，所以 CLI 自己打印的是 `version=未读到（…以 broker 日志为准）`，不拿 broker
的读数冒充客户端自读。双向 `--mtls` 由 `MtlsConn::tls_version()` 自读。

## 没证明什么

- **没在 CI 上跑**：本轮只在 Windows 本机执行，`run_cli_tls.py` 尚未串进 `.github/workflows/ci.yml`，
  runner 上的结论待下一次推送后确认。
- **没对 Mosquitto 的 `mqtts` 跑 CLI**：本机没有常驻 Mosquitto。与真实 broker 的 mqtts 互操作由
  `scripts/check_mosquitto_tls_interop.py` + `examples/mtls-interop` 覆盖（库 API 层），**CLI 这一层
  没有对 Mosquitto 验证过**，不要拿两者互相顶替。
- **Linux/macOS 的 OpenSSL 后端**本机没跑，以 CI 的 `tls-handshake` / `mtls-handshake` 为准。
- **`will --tls`、`sub --hold --tls` 的优雅退出**没有进这份日志：harness 只跑 `pub` 与
  `sub --once`。两条命令走同一套 `run_tls_*` 代码但与信号相关的收尾未在本轮验证。
- **`--snapshot` 与 TLS 不能同时用**：CLI 显式拒绝（`--snapshot is not supported with --tls / --mtls`），
  因为 TLS 会话没有快照接缝。这条是拒绝，不是支持。
- **QoS 2 与持久会话**没有测：broker 只实现 QoS 0/1 与一次性会话。
