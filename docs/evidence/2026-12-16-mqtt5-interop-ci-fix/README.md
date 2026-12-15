# 2026-12-16 `mqtt5-interop` CI 修复证据（#170 红 → #173 绿）

本目录记录 0.7.2 的 `mqtt5-interop` job 从红到绿的完整链条。失败的原始日志来自
对应 run 的 `mqtt5-interop-logs` artifact（`mqtt5-interop.log`），逐字保留。

| run | 提交 | 结果 | 失败 step / 首条错误 |
| --- | --- | --- | --- |
| #170 | `2027c3b`（0.7.2） | failure | `Run MQTT 3.1.1 / 5.0 interop harness against Mosquitto` · `FAIL broker-started :: port=18830 log=…: Error: Unable to open config file /tmp/moon-mqtt5-9o33d6hx/mosquitto.conf.` |
| #171 | `572a5a7`（chmod 修复） | failure | 同一 step · `FAIL broker-started :: port=18830 exit=3 first=…: Error: Unable to open config file /tmp/moon-mqtt5-qc_llp_m/mosquitto.conf.` |
| #172 | `fc59f01`（AppArmor 回退） | failure | 同一 step · `FAIL broker-log-level4 :: mosquitto log has a p4 (MQTT 3.1.1, protocol level 4) client`，artifact 里 broker 实际打的是 `(p2, c1, k60)` |
| #173 | `028035e`（p2/p4 兼容） | **success** | 全部 job success；`MQTT 5.0 M5.1/M5.2 negotiation, properties and 3.1.1 fallback` job success |

## 根因与修复（按提交顺序）

1. **#170 root 掉权权限（`572a5a7`）**：runner 上 mosquitto 掉权后读不到
   `mkdtemp` 的 0700 目录与 0600 配置。harness 建目录后 `os.chmod(tmp, 0o755)`、
   写配置后 `os.chmod(conf, 0o644)`；broker 起不来时把 mosquitto 最后 10 行写进
   harness 输出（`02-run171-failed.log` 能看到 `---- mosquitto output (last 10 lines) ----`）。
   本机 Mosquitto 2.1.4 复跑 `MQTT5_INTEROP executed=23 passed=23 failed=0` 与
   `MQTT5_FALLBACK executed=19 passed=19 failed=0`。
2. **#171 AppArmor（`fc59f01`）**：chmod 之后仍 `Unable to open config file`。
   与仓内另外两个 Mosquitto harness 的记录一致：Ubuntu 的 AppArmor 策略不放行
   `/tmp` 配置。移植 `broker_sandboxed` / `place_config`（实测/扫描策略后把配置
   落到 `/etc/mosquitto` 并 `sudo -n rm -f` 清理），并给失败首行加 `::error::`
   注解（Actions 日志要认证，注解匿名可读）。#172 的 `03-run172-failed.log` 已显示
   `broker config path: policy dirs (sudo=yes, apparmor profiles=mosquitto)` 且
   `PASS broker-started`，说明 broker 起来了。
3. **#172 Mosquitto 日志记号（`028035e`）**：#172 artifact 首条失败为
   `FAIL broker-log-level4`；同文件 broker 日志行为
   `New client connected … as moon-mqtt5-4-… (p2, c1, k60).`。Mosquitto 2.0.x 把
   MQTT 3.1.1（协议级别 4）记作内部枚举 `p2`，2.1.4 记作 `p4`；5.0 两边都是 `p5`。
   检查改为按客户端 id 行匹配，3.1.1 接受 `(p2,` 或 `(p4,`，5.0 必须是 `(p5,`。
   #173 该 job success（12 个 job 全部 success）。

## 文件

| 文件 | 内容 |
| --- | --- |
| [`01-run170-failed.log`](./01-run170-failed.log) | run #170 的 `mqtt5-interop.log` artifact 原文（199 字节） |
| [`02-run171-failed.log`](./02-run171-failed.log) | run #171 的 `mqtt5-interop.log` artifact 原文（346 字节，含 mosquitto 最后 10 行输出） |
| [`03-run172-failed.log`](./03-run172-failed.log) | run #172 的 `mqtt5-interop.log` artifact 原文（2887 字节，首条失败 `broker-log-level4` 与 `(p2, c1, k60)` 证据） |

修复代码见 `scripts/check_mqtt5_interop.py`；run #173 的 job 列表（success）已在
2026-12-16 通过 GitHub Actions API 核对（workflow `CI`，head `028035e`）。
