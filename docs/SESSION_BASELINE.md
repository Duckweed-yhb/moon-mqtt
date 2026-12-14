# 会话保存 / 恢复 / 重放的延迟与内存基线

本文只记录**本机实测**的绝对值与测量条件。它不是「快」或「慢」的结论，也不与
MQTT.js / Paho 做横向比较（原因见文末「对等实现对照」）。

对应提交：**A2 提交**（`examples/bench-session` 与本文在同一次提交里入库），采集时
`HEAD` 为 `a91c378`。`examples/bench-session` 自 `0.6.0` 起随包发布，因此 `0.6.0` 的注册表
读数与本文数字同源；`0.5.0` 及更早的发布包不含该示例。

重跑命令（仓根目录，无需 broker、无需网络）：

```sh
moon run examples/bench-session --target native
```

每行输出一个 `PERF ...` 键值对；`docs/evidence/2026-12-14-session-baseline/01-bench-session.log`
是 5 轮运行的原始输出。

## 测的是什么

| 块 | 被测入口 | 一次样本的含义 |
| --- | --- | --- |
| `snapshot_write` | `persistence/native.save_atomic` | 把 JSON 写进 `<path>.tmp`、以 `sync=Full` 落盘、再 rename 覆盖正式文件 |
| `snapshot_load` | `persistence/native.load_client` | 读文件 + `decode_json` + `ClientCore::restore_session` 的 MQTT 语义校验（packet-id、在途 QoS 阶段、订阅记录） |
| `replay` | `ClientCore::replay_bytes()` | 把恢复出的 64 条在途 QoS1 帧重新编码一遍 |

夹具规模（固定值，来自 `examples/bench-session/main.mbt` 顶部常量）：

| 项 | 值 |
| --- | --- |
| 在途 QoS1 帧 | 64 条 |
| 本地订阅 | 8 条 |
| 入站 QoS2 去重 id | 16 个 |
| 快照 JSON | 24534 字节（文件 24534 字节，与 JSON 一致） |
| 每块样本数 | 200（另加 5 轮预热，不计入统计） |

## 测量条件

| 项 | 取值 |
| --- | --- |
| 日期 | 2026-12-14 |
| 机器 | Windows（本机开发机），未在 CI runner 上跑 |
| 工具链 | `moon 0.1.20261126 (ccd306a 2026-11-26)` |
| 构建 | `moon run --target native`（**debug 构建**，未开优化） |
| 进程存活口径 | 单进程、无 broker、无网络；三个测量块在同一次运行里前后脚执行；夹具与快照在计时前构造完毕 |
| 计时 | 进程内单调时钟（`examples/bench-session/bench_clock.c`：Windows `QueryPerformanceCounter`、POSIX `clock_gettime(CLOCK_MONOTONIC)`），纳秒级，换算成微秒输出 |
| 内存 | 被测进程自己读 `PeakWorkingSetSize`（Windows）/ `VmHWM`（Linux）；macOS 无 `/proc`，输出 `note=platform-without-rss-counter` |

## 实测（5 轮，单位微秒）

| 轮 | write 中位 | write p95 | write 最大 | load 中位 | load p95 | replay 中位（64 帧） | replay p95 | 峰值 RSS |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 1838.30 | 2560.10 | 6453.80 | 1370.80 | 1989.60 | 157.10 | 191.50 | 7172 KiB |
| 2 | 1924.90 | 3277.90 | 9611.10 | 1395.80 | 1882.00 | 108.70 | 179.00 | 7120 KiB |
| 3 | 2166.50 | 3389.90 | 8750.00 | 1381.00 | 2083.50 | 169.50 | 234.80 | 7184 KiB |
| 4 | 2187.80 | 3719.00 | 7721.80 | 1402.60 | 1843.70 | 113.70 | 177.30 | 7192 KiB |
| 5 | 1978.20 | 2741.10 | 6172.40 | 1414.30 | 1949.80 | 112.70 | 147.50 | 6996 KiB |

合并成区间（对外引用用这一行，不要挑单轮最好值）：

| 指标 | 区间 |
| --- | --- |
| 快照写入（含 fsync + rename），24534 B | 中位 **1.84～2.19 ms**，p95 **2.56～3.72 ms**，最大 6.17～9.61 ms |
| 快照读取 + 语义校验 | 中位 **1.37～1.41 ms**，p95 **1.84～2.08 ms** |
| 重放 64 条在途帧 | 中位 **109～170 µs**（合每帧 **1.7～2.7 µs**），p95 **148～235 µs** |
| 进程峰值常驻 | **6996～7192 KiB**（≈ 6.8～7.0 MiB） |

写入块的尾部长（最大 6～9.6 ms）出现在少数样本上，和文件系统刷盘时机有关；用中位与
p95 判断回归，不要用单次最大值。

## 这个数字能说明什么、不能说明什么

- 能说明：在**这台机器、这个 debug 构建、这个夹具规模**下，一次原子快照写入是毫秒级，
  读取加语义校验与写入同量级，重放 64 条在途帧是百微秒级。三者都随夹具规模线性增长的
  假设**未验证**（只测了一个规模）。
- 不能说明：生产吞吐、与 broker 的交互延迟、跨平台（Linux/macOS）的绝对值、release 构建的
  绝对值。**`native` 后端独有**：JS / Wasm / Wasm-GC 没有 `persistence/native`。
- RSS 是**整个基线程序**的峰值，包含夹具构造、JSON 文本、恢复出的客户端与运行时固定开销；
  它不是「一个会话占多少内存」，引用时必须连夹具规模一起引用。
- 未测：快照规模从 64 拉到 512 / 4096 的曲线、坏文件恢复路径的耗时、fsync 在机械盘 / 网络盘上的
  行为、并发写同一路径。

## 对等实现对照

结论：**无对等实现，只给本库绝对值。** 依据（2026-12-14 核对公开文档，本机未安装这两个栈的
持久化组件）：

- **MQTT.js 5.16.1**：提供 `Store` 接口（`incomingStore` / `outgoingStore`），但自带的
  `mqtt.Store()` 是 *In-memory implementation of the message store*；落盘要自己接第三方 Store，
  仓库不自带。因此没有「开箱即用的一次原子快照写入」可以对比。
- **Paho Python 2.1.0**：README 明确写 "When `clean_session` is False, the session is only stored
  in memory and not persisted."，即没有落盘入口。
- **Paho C** 有 `MQTTCLIENT_PERSISTENCE_DEFAULT` 这类落盘选项，但本机没有 C 工具链、没有构建过它，
  也没有核对过它的落盘口径（不是原子快照 + 全量语义校验），**本轮未核实、未对照**。

所以本文不写「比 MQTT.js / Paho 快多少或慢多少」——那需要一个真正等价的落盘实现来比，
本轮没有，也不拿不存在的对手凑数。

## 与 `docs/PERFORMANCE_BASELINE.md` 的分工

- `PERFORMANCE_BASELINE.md`：编解码吞吐、TLS 记录层开销、进程峰值内存的**吞吐**基线；
- 本文：会话**落盘 / 恢复 / 重放**的**延迟**基线。
两边的 RSS 读数都来自被测进程自己，但夹具不同，数字不可互相换算。
