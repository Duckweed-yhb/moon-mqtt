# 2026-12-14 会话保存 / 恢复 / 重放基线（A2）

本目录是 `examples/bench-session` 的原始输出，配合 [`docs/SESSION_BASELINE.md`](../../SESSION_BASELINE.md)
阅读。数字的解释、口径与限制都在那份文档里；这里只放证据本身。

## 文件

| 文件 | 内容 |
| --- | --- |
| [`01-bench-session.log`](./01-bench-session.log) | 5 轮 `moon run examples/bench-session --target native` 的完整 stdout，含采集时间戳、基提交、工具链版本、夹具参数与每轮退出码 |

## 采集条件（与文档一致）

- 日期 2026-12-14，Windows 本机；`moon 0.1.20261126 (ccd306a 2026-11-26)`；**debug 构建**。
- 采集时 `HEAD` 为 `a91c378`；`examples/bench-session` 随 A2 提交入库。
- 单进程、无 broker、无网络；夹具 64 条在途 QoS1 帧、8 条订阅、16 个入站 QoS2 id、24534 字节 JSON。
- 每块 200 个样本 + 5 轮预热；计时来自进程内单调时钟。

## 证明什么

- 在这台机器、这个构建下，一次 `save_atomic`（临时文件 + `sync=Full` + rename）的中位耗时是
  **1.84～2.19 ms**，一次 `load_client`（读 + JSON 解码 + MQTT 语义校验）是 **1.37～1.41 ms**，
  重放 64 条在途帧是 **109～170 µs**；5 轮全部退出码 0，帧数每轮都等于 64。
- 进程峰值常驻 **6996～7192 KiB**（整个基线程序的峰值，不是「单会话占用」）。

## 没证明什么

- 没有跨规模曲线：只测了 64 条在途帧一个规模。
- 没有 release 构建、没有 Linux/macOS、没有 CI runner 上的读数。
- **没有对等实现对照**：MQTT.js 自带的 `mqtt.Store()` 是内存实现，Paho Python 明说不落盘，
  Paho C 的落盘路径本机未构建、未核实。因此只给本库绝对值，「无对等实现」这句写在
  `docs/SESSION_BASELINE.md` 的「对等实现对照」一节。
- 未测坏文件恢复、并发写同一路径、fsync 在机械盘 / 网络盘上的行为。
