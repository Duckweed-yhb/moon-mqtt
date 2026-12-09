# 发布与验证

## 安装

```sh
moon add Duckweed/moon-mqtt@0.4.0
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

版本化 JSON 编解码位于 `persistence/`，Native 原子文件存储位于 `persistence/native/`。完整设计、恢复顺序和断电边界见 [docs/SESSION_PERSISTENCE.md](docs/SESSION_PERSISTENCE.md)。当前测试规模为 Native 285/285，JavaScript、Wasm、Wasm-GC 各 223/223。

## 验证本地 WebSocket 链路

```sh
python scripts/check_websocket_interop.py
```

在独立临时目录、随机端口起 Mosquitto WebSocket listener，MQTT.js 双对端经 `ws://` 完成连接、订阅、发布与收包往返；摘要行 `WEBSOCKET_INTEROP executed=1 ws=1`。该脚本本机已验证，并在 CI 单列 `websocket-interop` job 运行。

## TLS 状态

`transport/tls` 提供 MQTT over TLS，握手、记录层加解密、证书链与主机名/SNI 校验由工具链 `moonbitlang/core/async/tls` 真实执行（Windows Schannel / POSIX OpenSSL），本仓不自写密码学代码。

2026-12-09 本机 Windows 实测：`python scripts/tls/run_tls_probe.py` 拉起四个本地 TLS broker，`examples/tls-probe` 七个正负场景全部通过（7/7）。正路径走完 CONNECT → CONNACK → SUBSCRIBE/SUBACK → PUBLISH(QoS1)/PUBACK → 回声 → DISCONNECT，broker 日志协商结果为 `TLSv1.3 / TLS_AES_256_GCM_SHA384`。不受信 CA、自签名、主机名不匹配、SNI 不符、过期证书五种情况均被拒绝，且不回落明文。

未做部分：CLI `--tls` 开关、与 Mosquitto 的 `mqtts://` 互操作（本机无 Mosquitto 与 Docker）、双向 TLS、OCSP、会话复用、密码套件白名单；Linux/macOS 的 OpenSSL 后端未在本机跑过，以 CI 为准。详见 [docs/TLS_SCOPE.md](docs/TLS_SCOPE.md)。

[使用说明](README.md) · [版本记录](CHANGELOG.md) · [代码与数据来源](PROVENANCE.md)
