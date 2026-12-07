# 发布与验证

## 安装

```sh
moon add Duckweed/moon-mqtt@0.3.19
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

在独立临时目录、随机端口起 Mosquitto WebSocket listener，MQTT.js 双对端经 `ws://` 完成连接、订阅、发布与收包往返；摘要行 `WEBSOCKET_INTEROP executed=1 ws=1`。该脚本本机已验证，未接入 CI（runner mosquitto websocket 构建待确认）。

## TLS 状态

原生传输当前为普通 TCP。TLS 仅有设计稿 [docs/TLS_SCOPE.md](docs/TLS_SCOPE.md) 与最小握手骨架：配置结构与字节接缝形状已固定，真实握手、证书链校验、SNI/主机名校验、OCSP 与双向 TLS 均未实现，骨架握手未在本机跑通验证。

[使用说明](README.md) · [版本记录](CHANGELOG.md) · [代码与数据来源](PROVENANCE.md)
