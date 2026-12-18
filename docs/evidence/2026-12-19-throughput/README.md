# 2026-12-19 MQTT 3.1.1 真实 broker 吞吐与端到端时延基线（0.7.13 旧基线 + 0.7.14 修复与对照 + 0.7.15 三档对照）

本目录记录 `moon-mqtt` 在**真实 Mosquitto** 上的 QoS 0/1/2 吞吐、端到端时延分位与
在途最大未确认数基线。**不使用 stub broker**；不是与其他客户端实现的优劣结论。0.7.13
的旧基线 `baseline.json` 原样保留；0.7.14 关闭客户端 Nagle 后的 debug/release 基线、
同机 Paho 对照与修复前复现分别在下列新文件里。

文件：

| 文件 | 内容 |
| --- | --- |
| [`baseline.json`](./baseline.json) | 0.7.13 旧基线（schema v1，debug，修复前，保留不覆盖） |
| [`01-baseline-run.log`](./01-baseline-run.log) | 生成 `baseline.json` 的那次命令的 stdout/stderr 与退出码 |
| [`baseline-v2.json`](./baseline-v2.json) | 0.7.14 修复后 schema v2：debug/release 并列，每条 case 带 `build_mode` |
| [`02-baseline-v2-run.log`](./02-baseline-v2-run.log) | 生成 `baseline-v2.json` 的 `--build-mode both` 命令日志 |
| [`pre-fix-repro.json`](./pre-fix-repro.json) | 修复前用同一脚本重跑的复现读数（倒挂不复现） |
| [`paho-qos1.json`](./paho-qos1.json) | 0.7.14 同机 Paho Python 2.1.0 QoS1 64 B × 10000 单档对照 JSON（历史保留） |
| [`03-paho-qos1.log`](./03-paho-qos1.log) | 生成 `paho-qos1.json` 的命令 stdout/stderr |
| [`paho-qos-all.json`](./paho-qos-all.json) | 0.7.15 同机 Paho Python 2.1.0 QoS 0/1/2 三档对照 JSON（schema v2，每档一条 case） |
| [`04-paho-qos-all.log`](./04-paho-qos-all.log) | 生成 `paho-qos-all.json` 的命令 stdout/stderr |

## 环境

| 项 | 值 |
| --- | --- |
| 采集时间 | 系统本地 `2026-12-18T21:50:42+08:00`（目录按 0.7.13 发布日 2026-12-19 命名） |
| 主机 | Windows 11，回环 `127.0.0.1` |
| 真实 broker | `C:\Program Files\mosquitto\mosquitto.exe`，**Mosquitto 2.1.4** |
| 被测程序 | `examples/bench_mqtt_qos`（native；`@core.ClientCore` + `@transport.TcpClient`，MQTT 3.1.1） |
| harness | `scripts/bench_mqtt_qos_throughput.py` |

## 命令

```sh
python scripts/bench_mqtt_qos_throughput.py --output docs/evidence/2026-12-19-throughput/baseline.json
```

脚本自己起一个只监听回环随机端口、`allow_anonymous true` / `persistence false` 的真实
Mosquitto 2.1.4，依次跑：

- 小载荷：QoS 0 / QoS 1 / QoS 2 各 **10000** 条，载荷 **64 字节**（前 4 字节大端序号，
  其余固定填充），端到端在途窗口 **16**；
- 大载荷：QoS 1，**256 KiB × 100 条** 与 **1 MiB × 50 条**，窗口 **8**；
- 尺寸探针：MQTT 5.0 CONNECT 读 CONNACK 的 0x21 Receive Maximum / 0x27 Maximum
  Packet Size（5.0 模式只用于探针，不参与吞吐测量），判断对应载荷的 5.0 PUBLISH 帧
  是否超过对端上限；
- 另跑一个 **2 MiB** 超限探针（`oversize_probe`）。

## 本机实测（`baseline.json`）

| 用例 | QoS | 载荷 | 条数 | 吞吐（msg/s） | p50 / p95 / p99（ms） | max_unacked | 对端尺寸拒绝 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| qos0-small | 0 | 64 B | 10000 | 4661.96 | 0.495 / 15.072 / 17.627 | 0 | false |
| qos1-small | 1 | 64 B | 10000 | 6088.81 | 0.633 / 14.641 / 20.703 | 17 | false |
| qos2-small | 2 | 64 B | 10000 | 3717.12 | 1.099 / 16.875 / 30.444 | 17 | false |
| large-256kib-qos1 | 1 | 262144 B | 100 | 40.38 | 196.266 / 229.788 / 244.951 | 8 | false |
| large-1mib-qos1 | 1 | 1048576 B | 50 | 11.15 | 700.129 / 767.696 / 781.751 | 8 | false |

`oversize_probe`：payload `2097152` B，5.0 PUBLISH 帧 `2097176` B，broker 宣告
`peer_receive_maximum=20`、`peer_maximum_packet_size=2000000`，`peer_size_rejected=true`
（`FlowControlState::check_outgoing_packet_size` 在客户端侧拒绝，不发送）。

## 0.7.14 修复与倒挂解释

旧基线里 QoS 0 4661.96 < QoS 1 6088.81 的倒挂是客户端传输层未设 `TCP_NODELAY` 时
Nagle + Windows delayed ACK 造成的：逐条 `TcpClient::write` 小报文被扣到 ACK 到达，
旧 p95/p99 落在约 15 ms；QoS 1 的反向 PUBACK 改变 ACK 节奏，让单次运行里停顿少于纯
QoS 0。修复只改 `transport/tcp_stub.c` 在 connect 后 `setsockopt(TCP_NODELAY)`，不改
协议语义与公开 API。修复前同一脚本重跑（`pre-fix-repro.json`）为 QoS 0 21881.53 >
QoS 1 14413.72，倒挂不复现；修复后 debug 为 38442.64 / 31356.73 / 20149.45
（QoS 0/1/2），release 为 42519.68 / 30587.07 / 18039.77，大载荷 debug 62.38 / 17.24、
release 121.54 / 31.49 msg/s，p95 回到亚毫秒到毫秒级；`max_unacked` 与尺寸探针不变。
完整前后表与分项说明见 [`docs/PERFORMANCE_BASELINE.md`](../../PERFORMANCE_BASELINE.md)。

## 同机 Paho 对照（0.7.14 QoS1 单档历史记录）

同机对照，不同语言与运行时，不作优劣结论。同一台机器、同一个真实 Mosquitto 2.1.4、
同一个 QoS 1 64 B × 10000 窗口 16 算例，Paho Python 2.1.0 / Python 3.13.5 为
6887.80 msg/s（p50 2.212 / p95 2.963 / p99 4.149 ms，`paho-qos1.json`）；同机另一次重复
为 7322.71 msg/s（p50 1.966 / p95 2.625 ms）。脚本 `scripts/compare_paho_qos1.py` 自己
起停 broker 与收尾，依赖记入 `scripts/requirements-interop.txt`。

## 同机 Paho 三档对照（0.7.15，不同语言与运行时，不作优劣结论）

同机对照，不同语言与运行时，不作优劣结论。`scripts/compare_paho_qos1.py --qos all`
在同机同 Mosquitto 2.1.4 上跑 QoS 0/1/2 各 64 B × 10000、窗口 16（Paho Python 2.1.0 /
Python 3.13.5），每档一条 case 写入 `paho-qos-all.json`（`schema`
`moon-mqtt-external-paho-qos-v2`）：

| QoS | 吞吐（msg/s） | p50 / p95 / p99（ms） | completed | acked | 完成判据 |
| --- | --- | --- | --- | --- | --- |
| 0 | 7362.21 | 2.019 / 3.097 / 3.713 | 10000 | null | 发送循环全部返回 + 排空全部回声 PUBLISH；QoS0 无 MQTT ack |
| 1 | 5296.67 | 2.808 / 4.260 / 5.681 | 10000 | 10000 | 全部回声 + 全部 PUBACK |
| 2 | 2424.60 | 5.960 / 9.598 / 16.561 | 10000 | 10000 | 全部回声 + 全部 PUBCOMP |

QoS0 的 `acked` 固定为 `null`，不与 QoS1/2 的已确认条数混报。三档读数与同目录
`baseline-v2.json` 的 MoonBit debug/release 读数并列见
[`docs/PERFORMANCE_BASELINE.md`](../../PERFORMANCE_BASELINE.md)；Paho 在本次三档都低于同机
MoonBit 两档，可能原因包括 Python 解释执行、Paho 纯 Python 报文编解码与回调/线程队列
调度、GIL 切换，未调参去凑结果，也不作优劣结论。

## 读法

- **吞吐 `throughput_msg_per_s`** = `count` / 从首条调用 `publish` 起、到全部回声到达
  并收完 QoS 1/2 握手（`SessionStore` 在途清零、入站 QoS 2 去重清零）的墙钟时间。
- **时延 `latency_ms`**：单条从调用 `publish` 前取单调时钟，到收到 broker 转发的同
  序号回声 PUBLISH 为止；`p50/p95/p99` 为排序后按 `floor(N*p/100)` 取下标的截断值，
  毫秒保留 3 位小数（微秒精度）。测量含本库编码/解码与回环 TCP，经 broker 中转。
- **`max_unacked`**：QoS 1/2 取库内 `SessionStore` 记录的最大未确认出站 PUBLISH 数
  （采样于发送与收包之后，可能略高于窗口 16，因为确认与回声到达存在交错）；QoS 0
  没有协议确认，恒为 `0`。
- **`window`**：本进程在途窗口（已发未收到回声的条数上限）。3.1.1 不协商 Receive
  Maximum；Mosquitto 默认 `max_inflight_messages=20`，单连接同时订阅同一主题并自发
  自收 QoS 2 时在途超过 20 会被 broker 以 PUBREC 0x97 拒收，因此小载荷固定 16、大载荷
  固定 8（这是测量配置，不是库上限，也不是 broker 上限）。
- **`peer_size_rejected`**：`probe` 模式读 MQTT 5.0 CONNACK 的 0x27 后用
  `FlowControlState` 判断对应载荷 5.0 PUBLISH 帧是否超过对端上限；本机 Mosquitto 2.1.4
  宣告 2,000,000 字节，256 KiB（帧 262167 B）与 1 MiB（帧 1048599 B）均未触发拒绝，
  2 MiB 探针（帧 2097176 B）触发拒绝。
- **机器无关字段**：`schema` / `broker` / `broker_version` / `transport` /
  `protocol_level` / `cases[]`（`name, qos, payload_bytes, count, completed, window,
  throughput_msg_per_s, latency_ms.{p50,p95,p99}, max_unacked, peer_size_rejected`）/
  `oversize_probe`。JSON 里没有时间戳、随机 client id、主机名或路径，方便跨运行比对
  schema 与数值变化。

## 本机数字不代表上限

这些数字是**本机、本版本、单进程单连接、回环 TCP、固定窗口**的纵向基线，用来发现回归
和给出可重跑的量级参考：**不代表协议上限、库的理论上限或硬件上限**，也不写「优于 X」
的结论。`baseline-v2.json` 已并列 debug/release；`paho-qos1.json`（0.7.14 单档历史）与
`paho-qos-all.json`（0.7.15 三档）只做同机同算例数字对照。不同机器、连接数、QoS 并发、broker 配置（`max_inflight_messages` /
`max_queued_messages` / 持久化等）都会改变数字。

## 没证明什么

- 没有对比大连接数或高并发发布者/订阅者场景；
- 没有做其它 MQTT 客户端实现的优劣结论：同机 Paho 对照只登记数字，不据此写谁更快；
- 没有做发送端聚合写（那需要新增批量写接口，改传输层公开 API 未在本轮进行）；
- 没有把大载荷 QoS 2 或超过 broker 2,000,000 字节的报文真正发给 broker（超限在客户端
  5.0 `FlowControlState` 侧即被拒发）；
- 本机数字只覆盖 Mosquitto 2.1.4 on Windows 11 回环；debug/release 读数会被本机后台
  负载影响，正式采集要求机器空闲且分模式使用独立 broker 进程；CI 只用 2000 条 QoS 1
  冒烟（断言退出码 0 且吞吐 > 0），不做绝对门槛比较。
