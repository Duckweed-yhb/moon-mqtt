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

版本化 JSON 编解码位于 `persistence/`，Native 原子文件存储位于 `persistence/native/`。完整设计、恢复顺序和断电边界见 [docs/SESSION_PERSISTENCE.md](docs/SESSION_PERSISTENCE.md)。当前测试规模为 Native 279/279，JavaScript、Wasm、Wasm-GC 各 223/223。

[使用说明](README.md) · [版本记录](CHANGELOG.md) · [代码与数据来源](PROVENANCE.md)
