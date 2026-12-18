# 性能基线：吞吐与峰值内存

本文只记录**本机实测**的读数与测量条件。它不是「性能良好」的结论，也不是与
MQTT.js / Paho 的横向对比——那是另一件事，本仓没有做。

会话**落盘 / 恢复 / 重放**的延迟基线另见 [`SESSION_BASELINE.md`](./SESSION_BASELINE.md)：
那边的夹具（64 条在途帧的会话快照）与计时口径（纳秒级进程内时钟）与本文的吞吐块不同，
两边的数字不可互相换算。

重跑命令（仓根目录，无需 broker、无需网络）：

```sh
moon run examples/perf-baseline --target native
```

被测程序是 `examples/perf-baseline`，每行输出一个 `PERF ...` 键值对。

## 测量条件

| 项 | 取值 |
| --- | --- |
| 日期 | 2026-12-11（首测）；2026-12-12（复测，见「复测」一节） |
| 机器 | Windows，`PROCESSOR_IDENTIFIER=Intel64 Family 6 Model 186 Stepping 2, GenuineIntel`，`NUMBER_OF_PROCESSORS=16`，`PROCESSOR_ARCHITECTURE=AMD64` |
| 工具链 | `moon 0.1.20261126 (ccd306a 2026-11-26)` |
| 构建 | `moon run --target native`（debug 构建，未加 `-O` 之外的调优参数） |
| 消息大小 | 32 B / 256 B / 1024 B 载荷（PUBLISH payload） |
| QoS | 0 与 1（QoS 2 未测） |
| 连接数 | 编解码块 0（无 socket）；记录层块 1（进程内一对 mTLS 端点） |
| TLS | 关闭：编解码块不加密、不过 socket。开启：mTLS 记录层（客户端证书 + TLS 1.3） |
| 迭代次数 | 每档 20000 次 |
| 计时 | `@async.now()`（毫秒）；耗时 < 1 ms 的档按 1 ms 计，因此只作上界参考 |

## 吞吐（2026-12-11 三次运行中的第三次）

编解码往返：编码一条 PUBLISH 再解回来，校验载荷长度（QoS 0 / QoS 1 各三档）。

| 载荷 | QoS | 耗时 | 消息/秒 | MiB/秒 |
| --- | --- | --- | --- | --- |
| 32 B | 0 | 145 ms | 137931.03 | 4.20 |
| 256 B | 0 | 240 ms | 83333.33 | 20.34 |
| 1024 B | 0 | 484 ms | 41322.31 | 40.35 |
| 32 B | 1 | 142 ms | 140845.07 | 4.29 |
| 256 B | 1 | 238 ms | 84033.61 | 20.51 |
| 1024 B | 1 | 475 ms | 42105.26 | 41.11 |

TLS 记录层：同一批 256 B 的 PUBLISH 帧，一次只按帧长累加（`memref`，无加密无分配的
搬运上界），一次过 mTLS 记录层（`mtls_record`，客户端证书、TLS 1.3、连接数 1）。

| 路径 | 载荷 | 耗时 | 消息/秒 | MiB/秒 |
| --- | --- | --- | --- | --- |
| `memref`（无加密上界） | 256 B | < 1 ms | 上界 20000000.00 | 上界 4882.81 |
| `mtls_record`（TLS 1.3 记录层） | 256 B | 1056 ms | 18939.39 | 4.62 |
| `mtls_handshake`（含客户端证书认证） | — | 84 ms | — | — |

`memref` 那一行耗时落在毫秒以下，只有「上界」意义，不能当成一条真实链路的吞吐。
能直接比较的是**同一档 256 B / QoS 1**：按下文八轮区间，编解码是 41493.77～87336.24 消息/秒
（无加密、无 socket），mTLS 记录层是 15552.09～19379.84 消息/秒（含加解密与进程内搬运）。
两者不在同一量级：记录层最好的一轮（19379.84）仍低于编解码最差的一轮（41493.77）。
上两节里的单轮数字只用于记录，对外引用请用「波动范围」那张区间表。

## 峰值内存

| 项 | 读数 |
| --- | --- |
| 进程峰值常驻（`PERF kind=rss peak_kib=8804`） | 8804 KiB ≈ 8.6 MiB |

读数由被测进程自己取：Windows 用 `GetProcessMemoryInfo` 的 `PeakWorkingSetSize`，
Linux 用 `/proc/self/status` 的 `VmHWM`（实现见 `examples/perf-baseline/rss_stub.c`）。
macOS 没有 `/proc`，该平台会输出 `note=platform-without-rss-counter`，即「未取到」。

这个数字是**整个基线程序**的峰值，包含编解码、进程内 mTLS 端点、测试证书解析
（RSA 2048 的 X.509 与私钥）以及运行时的固定开销；它不是「库本身的内存占用」，
引用时必须连条件一起引用。

## 复测（2026-12-12）

同一条命令再跑两次（同一台机器、同一工具链），用来看单次读数能差多少：

| 档位 | 复测第 1 次（消息/秒） | 复测第 2 次（消息/秒） |
| --- | --- | --- |
| codec QoS 0 / 32 B | 80645.16 | 122699.38 |
| codec QoS 0 / 1024 B | 29154.51 | 35778.17 |
| codec QoS 1 / 256 B | 43478.26 | 72727.27 |
| mtls_record / 256 B | 15552.09 | 15564.20 |
| mtls_handshake（耗时） | 118 ms | 98 ms |
| 峰值内存 | 9388 KiB | 8772 KiB |

两次读数的差距比首测三次之间更大（编解码最快与最慢相差约 1.7 倍），主因是同一台机器上
有其它负载时调度不稳。因此下文给出合并多次测量的区间，而不是单一数字。

## 第三次复测（2026-12-13）

同一条命令（`moon run examples/perf-baseline --target native`）在这台机器上再跑三次，
机器不变（Windows，`Intel64 Family 6 Model 186 Stepping 2, GenuineIntel`，16 逻辑核，
`moon 0.1.20261126`，debug 构建）：

| 档位 | 第 1 次 | 第 2 次 | 第 3 次 |
| --- | --- | --- | --- |
| codec QoS 0 / 32 B（消息/秒） | 80971.65 | 110497.23 | 139860.13 |
| codec QoS 0 / 256 B | 56980.05 | 60975.60 | 90090.09 |
| codec QoS 0 / 1024 B | 28288.54 | 31695.72 | 40322.58 |
| codec QoS 1 / 32 B | 62111.80 | 123456.79 | 132450.33 |
| codec QoS 1 / 256 B | 41493.77 | 72727.27 | 87336.24 |
| codec QoS 1 / 1024 B | 25673.94 | 35650.62 | 43196.54 |
| mtls_record / 256 B | 16326.53 | 17256.25 | 19379.84 |
| mtls_handshake（耗时） | 114 ms | 112 ms | 80 ms |
| 峰值内存 | 9424 KiB | 8780 KiB | 8792 KiB |

## 波动范围

同一命令共跑八次（2026-12-11 三次 + 2026-12-12 两次 + 2026-12-13 三次），
同档位的最小值～最大值：

| 档位 | 八次范围（消息/秒） |
| --- | --- |
| codec QoS 0 / 32 B | 80645.16 ～ 139860.13 |
| codec QoS 0 / 256 B | 55248.61 ～ 90090.09 |
| codec QoS 0 / 1024 B | 28288.54 ～ 41322.31 |
| codec QoS 1 / 32 B | 62111.80 ～ 142857.14 |
| codec QoS 1 / 256 B | 41493.77 ～ 87336.24 |
| codec QoS 1 / 1024 B | 25673.94 ～ 43196.54 |
| mtls_record / 256 B | 15552.09 ～ 19379.84 |
| mtls_handshake（耗时） | 80 ～ 118 ms |
| 峰值内存 | 8772 ～ 9424 KiB |

结论说清楚：这台机器上的单次读数只能精确到**同一量级**。记录层块相对稳（八次里 15552～19380，
约 ±11%），编解码块在有空闲与有负载时能差 1.7 倍；要判回归就看量级，不要拿两次相邻读数直接比。

## 这份基线怎么用

- 它是同机、同工具链、同版本的**纵向**基线：改动后用同一条命令重跑，掉一个数量级
  就说明有回归。
- 它**不是**吞吐承诺：不同 CPU、release 构建、真实网络都会给出不同数字。
- 它的前两节口径（编解码、mTLS 记录层）**不覆盖**真实 broker 往返、多连接与持久会话
  重放；真实 Mosquitto 2.1.4 上的 QoS 0/1/2 吞吐、端到端时延与 debug/release 对照见下方
  「真实 broker 吞吐与端到端时延」一节。多连接与持久会话重放仍属「未执行」，不在此处补数字。

## 真实 broker 吞吐与端到端时延（2026-12-19，0.7.14 起）

本节是 `examples/bench_mqtt_qos` + `scripts/bench_mqtt_qos_throughput.py` 在真实
**Mosquitto 2.1.4**（Windows 11 回环 `127.0.0.1`，native）上的纵向基线。0.7.13 的旧读数
（`docs/evidence/2026-12-19-throughput/baseline.json`，schema
`moon-mqtt-real-broker-throughput-v1`，debug）原样保留；0.7.14 修复传输层后的重测读数在
同目录 `baseline-v2.json`（schema v2，`build_modes` 列出 debug/release，每条 case 带
`build_mode`），旧文件没有被覆盖。

### 改了什么、为什么、旧数字为什么低

改动只有一处：`transport/tcp_stub.c` 的 `mqtt_tcp_connect` 在 connect 成功后对 socket
设置 `TCP_NODELAY`（关闭 Nagle 算法）。不改变 MQTT 协议语义，不改编码字节，也不改
`TcpClient` 的公开接口签名。

旧基线里 QoS 0（4661.96 msg/s）低于 QoS 1（6088.81 msg/s）的倒挂，是客户端传输层
Nagle 与对端 delayed ACK 造成的测量伪影，不是 QoS 1 路径更快。旧基线每条 PUBLISH 由
`TcpClient::write` 单独发起一次小写入（64 B 载荷的 PUBLISH 帧约 72 B，10000 条 =
10000 次 write）；socket 未设 `TCP_NODELAY` 时 Nagle 把后续小写扣到 ACK 到达，Windows
回环上表现为约 15 ms 停顿，旧基线 p95/p99 正好落在 15.072/17.627 ms（QoS 0）与
14.641/20.703 ms（QoS 1），时间记在 `pump` 的读等待里。临时插桩（5000 条、窗口 16）
实测：修复前 QoS 0 的 `pump_ms` 为 487–498 ms、`write_ms` 70–73 ms、`encode_ms` 22–23 ms；
关闭 Nagle 后同一测量 `pump_ms` 降到 62–80 ms，`write_ms`/`encode_ms` 基本不变
（66–75 / 19–21 ms）。QoS 1 多出反向 PUBACK 流量，会改变 ACK 节奏并让那次单次运行里的
停顿次数少于纯 QoS 0，于是协议更重的路径在旧读数里反而显得更快；旧倒挂在修复前的
重复运行里无法复现（同一脚本重跑 `pre-fix-repro.json`：QoS 0 21881.53 > QoS 1
14413.72 msg/s；另一轮探针 12560.38 > 8223.94），是单次采样噪声叠加 Nagle 停顿。

关闭 Nagle 后，同一脚本的读数回到协议开销顺序 QoS 0 > QoS 1 > QoS 2（见下表），p95 从
约 15 ms 降到亚毫秒到毫秒级。逐条 write 的开销仍在（约 13–15 µs/条），本轮没有做发送端
聚合写：它需要新增批量写接口或改传输层公开接口，按约定不擅自改接口，留给后续版本决定。

同一组用例的前后对照（吞吐 msg/s，括号内为 p50 / p95 / p99 ms）：

| 用例 | 旧基线 debug（修复前，`baseline.json`） | 修复后 debug（`baseline-v2.json`） | 修复后 release（`baseline-v2.json`） |
| --- | --- | --- | --- |
| qos0-small 64 B × 10000 | 4661.96 (0.495 / 15.072 / 17.627) | 38442.64 (0.285 / 0.461 / 0.541) | 42519.68 (0.304 / 0.412 / 0.654) |
| qos1-small 64 B × 10000 | 6088.81 (0.633 / 14.641 / 20.703) | 31356.73 (0.397 / 0.577 / 0.814) | 30587.07 (0.401 / 0.661 / 0.903) |
| qos2-small 64 B × 10000 | 3717.12 (1.099 / 16.875 / 30.444) | 20149.45 (0.620 / 1.133 / 1.552) | 18039.77 (0.672 / 1.094 / 10.534) |
| large-256kib-qos1 256 KiB × 100 | 40.38 (196.266 / 229.788 / 244.951) | 62.38 (128.522 / 133.064 / 135.105) | 121.54 (65.551 / 69.751 / 70.667) |
| large-1mib-qos1 1 MiB × 50 | 11.15 (700.129 / 767.696 / 781.751) | 17.24 (454.296 / 464.835 / 470.949) | 31.49 (254.445 / 260.874 / 263.362) |

`max_unacked` 与尺寸探针在两版中一致：小载荷 0 / 17 / 17，大载荷 8 / 8；2 MiB 探针帧
2,097,176 B 超过 broker 宣告的 `0x27=2000000`，`peer_size_rejected=true`。

### debug / release 并列（schema v2）

重跑命令（脚本自己起停真实 Mosquitto；`both` 会为 debug 与 release 各起一个全新 broker
进程，避免同一 broker 跨模式顺序影响）：

```sh
python scripts/bench_mqtt_qos_throughput.py --build-mode both \
  --output docs/evidence/2026-12-19-throughput/baseline-v2.json
```

release 侧先执行 `moon build --release --target native` 再用 `moon run --release` 跑同一组
用例。schema 从 v1 升到 `moon-mqtt-real-broker-throughput-v2`：顶层加
`build_modes: ["debug", "release"]`，`cases[]` 每条加 `build_mode`，其余字段与固定顺序
不变；v1 的 `baseline.json` 原样保留作旧条目，上表左右两列就是 debug/release 并列读数。
单次读数仍会被本机后台负载影响：采集时同时跑其它编译/工具进程会把 p95 抬回 15 ms 量级并
压低吞吐，因此正式采集要求机器空闲、且用独立 broker 进程分模式跑。

### 同机 Paho 对照（0.7.14 QoS1 单档历史记录）

> 0.7.14 首次记录的单档 QoS1 读数保留如下；0.7.15 起扩到 QoS 0/1/2 三档并加入
> MoonBit debug/release 对照，见下一小节。

同机对照，不同语言与运行时，不作优劣结论。

同一台机器、同一个真实 Mosquitto 2.1.4、同一个算例（MQTT 3.1.1，QoS 1，64 B 载荷，
10000 条，端到端在途窗口 16，自发自收同一主题，均设置 `TCP_NODELAY`；Paho 侧
`max_inflight_messages_set(16)`、Paho 2.1.0 / Python 3.13.5）：

| 客户端 / 运行时 | 构建 | 吞吐 msg/s | p50 ms | p95 ms | p99 ms |
| --- | --- | --- | --- | --- | --- |
| MoonBit `@core.ClientCore` + `@transport.TcpClient` | native debug | 31356.73 | 0.397 | 0.577 | 0.814 |
| MoonBit `@core.ClientCore` + `@transport.TcpClient` | native release | 30587.07 | 0.401 | 0.661 | 0.903 |
| Eclipse Paho Python 2.1.0 / Python 3.13.5 | Python 解释运行 | 6887.80 | 2.212 | 2.963 | 4.149 |

脚本 `scripts/compare_paho_qos1.py` 自己起停 broker、自己收尾，输出确定性 JSON
（`docs/evidence/2026-12-19-throughput/paho-qos1.json`，运行日志
`03-paho-qos1.log`）；同一机器同日另一次重复为 7322.71 msg/s（p50 1.966 / p95 2.625 ms），
单次读数存在约 ±6% 波动。新装的 Python 依赖记录在 `scripts/requirements-interop.txt`
（`paho-mqtt==2.1.0`、`cryptography`）。该表只登记同机同算例数字，不据此给任何
「谁更快」的结论。

### 同机 Paho 三档对照（2026-12-19，0.7.15）

同机对照，不同语言与运行时，不作优劣结论。**0.7.13 及以前的吞吐数字受 Nagle 影响偏低，
不要在对比或引用中取用；历史值仅作为 `baseline.json` 的对照保留**。

同一台机器、同一个真实 Mosquitto 2.1.4、同一组算例（MQTT 3.1.1，QoS 0/1/2 各
10000 条 64 B 载荷，端到端在途窗口 16，自发自收同一主题，均设置 `TCP_NODELAY`；
Paho 侧 `max_inflight_messages_set(16)`、Paho 2.1.0 / Python 3.13.5）。MoonBit 列取自
同目录 `baseline-v2.json` 的 debug/release 小载荷用例；Paho 列取自同次
`python scripts/compare_paho_qos1.py --qos all` 的 `paho-qos-all.json`。

| 客户端 / 构建 | QoS | 吞吐 msg/s | p50 ms | p95 ms | p99 ms | completed / acked |
| --- | --- | --- | --- | --- | --- | --- |
| MoonBit debug native | 0 | 38442.64 | 0.285 | 0.461 | 0.541 | 10000 / —（QoS0 无 ack） |
| MoonBit release native | 0 | 42519.68 | 0.304 | 0.412 | 0.654 | 10000 / —（QoS0 无 ack） |
| Paho Python 2.1.0 / Python 3.13.5 | 0 | 7362.21 | 2.019 | 3.097 | 3.713 | 10000 / null（QoS0 无 ack） |
| MoonBit debug native | 1 | 31356.73 | 0.397 | 0.577 | 0.814 | 10000 / —（max_unacked 17） |
| MoonBit release native | 1 | 30587.07 | 0.401 | 0.661 | 0.903 | 10000 / —（max_unacked 17） |
| Paho Python 2.1.0 / Python 3.13.5 | 1 | 5296.67 | 2.808 | 4.260 | 5.681 | 10000 / 10000 |
| MoonBit debug native | 2 | 20149.45 | 0.620 | 1.133 | 1.552 | 10000 / —（max_unacked 17） |
| MoonBit release native | 2 | 18039.77 | 0.672 | 1.094 | 10.534 | 10000 / —（max_unacked 17） |
| Paho Python 2.1.0 / Python 3.13.5 | 2 | 2424.60 | 5.960 | 9.598 | 16.561 | 10000 / 10000 |

完成判据（写进 `paho-qos-all.json` 每档 case 的 `completion` 字段）：QoS0 没有 MQTT ack，
判据是发送循环全部返回 + 等待/排空全部回声 PUBLISH，`acked` 固定为 `null`，不与 QoS1/2 的
已确认条数混报；QoS1 是全部回声 + 全部 PUBACK；QoS2 是全部回声 + 全部 PUBCOMP。

读数如实登记：本次 Paho 三档吞吐都低于同机 MoonBit debug/release 两档；不同语言与运行时，
可能原因包括 Python 解释执行、Paho 纯 Python 报文编解码与回调/线程队列调度、GIL 切换等。
没有调整任何参数去凑结果，也不据此写「谁更快」的结论。`scripts/compare_paho_qos1.py` 默认
仍是 QoS1 单档（`--qos 1`），`--qos 0|1|2|all` 可选；证据、日志与依赖见
`docs/evidence/2026-12-19-throughput/{paho-qos-all.json,04-paho-qos-all.log}` 与
`scripts/requirements-interop.txt`。
