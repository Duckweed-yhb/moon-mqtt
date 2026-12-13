# 外部采用证据与集成示例

本文把两件事分开写清楚：**外部采用证据**（截至 2026-12-13 实测为「暂无」）与
**本仓自带的集成示例**（能证明「另一个 MoonBit 项目能把它当依赖用起来」，但不能当成
采用案例）。

## 外部采用证据：暂无

2026-12-13 实测（数据来源写在每行后面，命令可复现）：

| 指标 | 读数 | 来源 |
| --- | --- | --- |
| GitHub stars | 0 | `GET /repos/Duckweed-yhb/moon-mqtt` → `stargazers_count` |
| GitHub forks | 0 | 同上 → `forks_count` |
| watchers | 0 | 同上 → `subscribers_count` |
| Issue / PR | 0（`state=all` 全量，无外部提单） | `GET /repos/Duckweed-yhb/moon-mqtt/issues?state=all` |
| mooncakes 下载 | 329（`Duckweed/moon-mqtt@0.4.0`） | `moon search Duckweed/moon-mqtt` |

关于这 329 次下载：它是注册表的拉取计数，包含本仓 CI、本机复现与镜像缓存，**不能**
换算成外部用户数，也没有任何外部项目在公开渠道说过「我在用它」。因此结论写在这里：
**外部采用证据暂无**。

没有为这份材料编造 Issue、PR、下载量、用户或案例。`docs/` 与 README 里也不出现
「已被 X 采用」这类说法。

## 集成示例：`examples/downstream-app`

> 与「外部采用」无关的另一条线：`examples/quickstart`（README 快速开始里那段）是给新用户
> 的 15 行上手路径，本机对 Mosquitto 2.1.4 实测跑通；它同样是本仓自带的示例，不构成外部采用。

`examples/downstream-app/` 是一个**只使用公开 API 的独立包**：它 import 的是
`Duckweed/moon-mqtt/core` 与 `Duckweed/moon-mqtt/protocol`，不碰任何 `*_wbtest` 私有符号，
也不读 `core/` 的内部状态。

这里写清它的局限：它**是同一模块里的包**，不是另一个 MoonBit 项目，因此它证明的是
「下游程序需要的公开 API 够用」，而不是「另一个项目能通过注册表把它解析成依赖」。
前一轮尝试过用带自己 `moon.mod` 的嵌套模块来做后者，但嵌套模块会让主模块的
`moon check` 在 CI 上失败（本地 moon 会忽略嵌套模块，runner 上的版本不会），已经把
它改成一个普通包——宁可把证据边界写小，也不接受一个在别人机器上跑不起来的构建。

它模拟的场景是「温室网关」：一个只拿得到公开 API 的下游程序，用 `protocol/` 拼报文、
用 `core/ClientCore` 跑会话状态机，走完一条六步时序——

```
CONNECT → CONNACK(rc=0) → SUBSCRIBE cmd/# → SUBACK
        → PUBLISH telemetry/temp (QoS1) → PUBACK
        → 收到下发 PUBLISH cmd/vent (QoS0) → DISCONNECT
```

运行（仓根目录，不需要 broker，也不需要网络）：

```sh
moon run examples/downstream-app --target native
```

实测输出（2026-12-11，Windows）：

```
→ CONNECT  10 1c 00 04 4d 51 54 54 04 02 00 3c 00 10 67 72 65 65 6e 68 6f 75 73 65 2d 67 77 2d 30 31
  state=Connecting
← CONNACK rc=ConnectionAccepted
  state=Connected
→ SUBSCRIBE 82 0a 00 01 00 05 63 6d 64 2f 23 01
← SUBACK
→ PUBLISH 32 16 00 0e 74 65 6c 65 6d 65 74 72 79 2f 74 65 6d 70 00 02 32 33 2e 35
← PUBLISH topic=cmd/vent payload_len=2
→ DISCONNECT e0 00
  state=Disconnecting
greenhouse-gw: 6 步时序跑完，只用 protocol/ 与 core/ 的公开 API
```

### 它证明了什么，没证明什么

证明了：

- 一个只 import 公开包的示例能编译并跑通一条完整的 MQTT 时序
  （`moon run examples/downstream-app --target native` 退出码 0）；
- 公开 API 的边界够用：报文编码、packet id 分配、订阅登记、在途表、状态查询都在
  `protocol/` 与 `core/` 的公开面里，不需要任何 `_wbtest` 私有符号。

没证明：

- **不代表外部采用**。它是本仓自己写的示例，作者与维护者同一个人，也没有第三方
  在生产或实验环境里用过它。材料里凡提到它，一律带「示例，非外部采用」标注。
- **不代表注册表消费链路**。它是同模块内的包，由本仓一起构建；「另一个项目
  `moon add Duckweed/moon-mqtt@0.4.0` 之后能不能用」没有独立证据，属于未验证。
- 它跑的是 native 单后端，不涉及 TLS / mTLS / 浏览器路径；那些路径的证据在
  `docs/TLS_SCOPE.md` 与 CI 里。
