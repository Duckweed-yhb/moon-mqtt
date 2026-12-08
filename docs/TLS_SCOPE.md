# TLS 传输设计稿（骨架已写，握手未验证）

当前 `moon-mqtt` 只在 native 路径提供普通 TCP 传输，TLS 尚未接入。本文划定 TLS 扩展的最小边界：现状、计划分层、需要的 API 变更、本周期明确不做什么，以及骨架当前的真实验证状态。

## 当前状态

- native 传输是 `transport/TcpClient`：C FFI 原生 socket，Windows winsock2 / POSIX socket，只做 TCP 连接与原始字节读写，见 `transport/transport.mbt` 与 `transport/tcp_stub.c`。
- 上层 `client/` 通过 `Conn` 字节接缝消费传输：`write` / `read_some` / `wait_read` / `close`，`TcpClient` 实现了这套接缝；协议编解码在 `protocol/`、会话状态机在 `session/`，都不感知底层是明文还是加密通道。
- 浏览器路径（`browser/`）的 WSS 由 JS 胶水层的 `WebSocket` 对象在浏览器边界完成，MoonBit 侧只处理字节，不碰 TLS。
- 本周期没有任何真实 TLS 握手代码；`transport/tls.mbt` 是纯 MoonBit 占位骨架，不声明新的 extern C 符号，native 链接仍只走现有 TCP 存根。

## 计划分层

TLS 适配器放在 `transport/` 包内，与 `TcpClient` 并列，而不是放在 `client/` 之上：

- 加密属于 socket 边界职责：握手、记录层加解密、证书校验都在传输层完成；`protocol/`、`session/`、`core/` 继续只看字节流，不引入 TLS 概念。
- 适配器实现与 `TcpClient` 相同的字节接缝（`write` / `read_some` / `wait_read` / `close`），未来可被 `client/` 现有的 `Conn` 接缝直接接纳，上层握手与 QoS 状态机零改动。
- 浏览器/WSS 不经过这套 native 骨架：加密由浏览器 `WebSocket` 承担，MoonBit 侧维持现状。

```
broker ──TLS record──► transport/TlsClient（握手 + 加解密）
                              │ 明文 MQTT 字节
                              ▼
                        client/Conn 接缝
                              │
                              ▼
                  protocol/ · session/ · core/
```

## 需要的 API 变更（预留形状，未落地）

### 配置与连接入口

`transport/tls.mbt` 已预留：

- `TlsConfig { host, port, sni, ca_file, cert_file, key_file, verify }`：连接参数、SNI、受信 CA、双向 TLS 证书私钥、是否校验证书链。
- `TlsConfig::new(host, port)`：默认 SNI 跟随 host、校验开启、不携带客户端证书。
- `connect_tls(config) -> Result[TlsClient, String]`：预留连接入口，未来完成 TCP 连接 + TLS 握手 + 证书校验后返回客户端。
- `TlsClient::write / read_some / wait_read / close`：与 `TcpClient` 同签名的字节接缝占位。

### 上层接线（后续周期）

- `client/` 增加按传输接缝构造客户端的入口（现有 `Conn` trait 已就位），或提供 `connect_tls(host, port, opts, tls_config)` 变体；明文 TCP 路径保持不变。
- CLI（`cmd/moon-mqtt`）后续增加 `--tls` 开关与可选 CA / 客户端证书路径；默认仍为明文 TCP。
- C 侧需要新增一个 TLS 存根（参照 `tcp_stub.c` 的 FFI 边界写法）：Windows 走 Schannel，Linux/macOS 走 OpenSSL 或系统 TLS 库；具体库与链接方式在落地周期确定，本周期不引入未链接的 extern C 声明。

## 本周期明确不做

- 不实现真实 TLS 握手、记录层加解密与 TLS 版本协商。
- 不做证书链校验、主机名 / SNI 校验、OCSP、吊销检查、密码套件配置。
- 不做双向 TLS 的证书私钥加载与发送（字段已预留，路径未通）。
- 不接入浏览器 WSS 的额外校验逻辑；WSS 行为维持浏览器默认。
- 不修改现有明文 TCP 的公开 API 签名；3.1.1 用户代码不需要随 TLS 改动迁移。

## 骨架验证状态

- 骨架已写：`transport/tls.mbt`（配置结构 + 字节接缝占位）与 `transport/tls_wbtest.mbt`（3 条白盒：连接入口返回未实现、默认配置语义、字节接缝返回未实现）。
- 握手未验证：未接入任何 TLS 后端，`connect_tls` 当前返回 `Err("TLS transport skeleton: handshake not implemented")`，本机没有跑通真实 TLS 握手，也没有收发过一帧加密报文。骨架只固定了类型与接缝形状，不代表 TLS 链路可用。

## 最小实现前置条件与验收标准（后续里程碑，本轮不实现握手）

本节只定义后续轮次的推进判据，不代表当前已经具备这些能力。

### 前置条件

- **测试向量**：本地用 openssl / mkcert 生成一套自签 CA、服务端证书与私钥，用于正向握手；另备一份过期或主机名不匹配的证书，用于校验失败路径。
- **互操作 broker 目标**：本地 Mosquitto 起 TLS 监听（如 `listener 8883` 配 `cafile` / `certfile` / `keyfile`），对端可用 Eclipse Paho 或 MQTT.js 经 `mqtts://` 双向核对；不依赖公共 TLS broker。
- **后端选型**：Windows 走 Schannel，Linux/macOS 走 OpenSSL 或系统 TLS 库；FFI 边界参照 `tcp_stub.c` 的写法，落地周期再定具体链接方式。

### 验收标准（全部满足才算 TLS 最小实现落地）

1. `connect_tls` 完成 TCP 连接 + TLS 握手 + 证书链校验；`write` / `read_some` / `wait_read` / `close` 字节接缝与 `TcpClient` 行为对齐，明文 TCP 路径的公开签名保持不变。
2. 端到端往返：native CLI `sub` / `pub` 经 TLS 连上本地 Mosquitto，走完 CONNECT → CONNACK → PUBLISH / SUBACK；broker `-v` 日志可见协商的 TLS 版本与密码套件。
3. 失败路径：证书不受信、主机名不匹配或 SNI 不符时握手被拒并返回明确错误，不回落到明文连接。
4. 测试覆盖：现有骨架白盒回归保留；补至少一条真实握手成功用例与一条校验失败用例，均走本地 broker，不访问外部公共服务。
5. 文档同步：README、`DELIVERY.md`、`INTEROPERABILITY.md` 按实测结论更新 TLS 状态；已知限制清单与版本说明一并对齐。

### 最小实现之后再评估

OCSP 装订、双向 TLS 证书私钥加载与发送、会话复用、密码套件白名单等，不在最小实现范围内，落地周期再排。
