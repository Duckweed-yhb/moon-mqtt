# API 稳定性与版本兼容政策

这份政策说明：哪些 API 承诺稳定、什么改动算破坏性、版本号怎么走。它约束的是
`Duckweed/moon-mqtt` 在 mooncakes 上发布的包。

## 稳定等级

**稳定（Stable）**——破坏性变更必须走一次 minor（0.x 阶段，见下），并提供迁移说明：

| 包 | 承诺稳定的部分 |
| --- | --- |
| `protocol` | 报文类型与 `encode_*` / `decode_*` 函数的签名与语义；QoS 值的映射；主题名校验规则 |
| `session` | 包标识符、在途报文与持久会话状态机的公开语义 |
| `core` | `ClientCore` 的公开方法、快照导出/恢复的语义（`snapshot_session` / `restore_session`）、`CoreEvent` 变体 |
| `client` | 阻塞式 `MqttClient` 的公开方法与 `Conn` 接缝 |
| `browser` | 浏览器侧连接/订阅/发布/断开与回调注册接口 |
| `persistence` | 快照 JSON 的格式版本与解码拒绝规则 |
| `persistence/native` | `save_atomic` / `load` / `load_if_exists` / `load_client` / `load_or_new` 的签名与原子替换语义 |
| `transport` | `TcpClient` 与 `connect` / `write` / `read_some` / `wait_read` / `close` 的签名与行为 |
| `transport/tls` | `TlsConfig` 的三个 builder、`connect_tls`、`TlsConn` 的字节接缝 |
| `transport/mtls` | `MtlsConfig`、`ClientIdentity` 的加载错误分类、`connect_mtls`、`MtlsConn` 的字节接缝 |

**实验（Experimental）**——随 minor 变动，可能在没有弃用期的情况下改：

- `async` 包的状态机外观：`AsyncClient` 的 `feed_bytes` / `drain_pending` / `drain_events`
  与 `CoreEvent` 的公开导出方式。它已经稳定运行多轮，但形态仍在收敛，暂不进入 semver 承诺。
- 可观测性导出：`SnapshotSummary` / `RecoveryMetrics` 的 Prometheus exposition 文本与
  标签集合。计数含义稳定，文本格式可能随指标扩展调整。
- 各包的 `pkg.generated.mbti` 之外的内部白盒（`*_wbtest.mbt` 直接用到的私有符号）。

**不是 API**——任何版本都可能变，不通知：

- `examples/`、`cmd/`、`scripts/` 下的内容（包括它们的命令行参数与输出文本）；
- 错误文本的措辞。承诺的是**错误分类**（例如「私钥与证书不匹配」「握手失败」「连接失败」
  是三类不同前缀），不是逐字相同的字符串；
- 日志、诊断包、演示页面。

## 什么算破坏性变更

算：

- 删除或重命名任何稳定部分的公开符号；
- 改签名：参数顺序、类型、新增必填参数、把可选参数变成必填；
- 改语义：QoS 推进、重传与去重规则、快照恢复的分支、`Err` 与 `Ok` 的边界
  （例如「对端关闭」由返回空数组改成返回错误）；
- 改快照 JSON 格式，或让旧快照不再能恢复（含收紧校验导致既有快照被拒）；
- 抬高最低工具链版本，或提升依赖的最低版本导致下游无法解析；
- 移除一个 `supported_targets` 里的后端。

不算：

- 新增公开符号、新增带默认值的可选参数、新增枚举变体（下游 `match` 需写全时可能受影响，
  因此新增 `CoreEvent` 变体会在 CHANGELOG 显式标注）；
- 新增后端；
- 内部重构、性能改进、错误文本措辞调整、依赖的补丁级升级。

## 版本号怎么走

当前是 `0.y.z`（SemVer 的初始开发阶段），规则是：

- **`z`（patch）**：修 bug、内部重构、性能与文档改进，不改变稳定部分的行为；
- **`y`（minor）**：新能力，或**破坏性变更**。0.x 阶段破坏性变更走 minor 而不是 major，
  与 SemVer 对 0.x 的规定一致；破坏性变更必须在 `CHANGELOG.md` 的单列段落
  「从 x.y.z 升级必读（破坏性）」里逐条写明改法与迁移路径，并在 GitHub Release 正文里
  同样列出。
- **`x`（major）**：`1.0.0` 之后，破坏性变更只走 major。

弃用流程：先在一个 minor 里把符号标记为弃用、写进 CHANGELOG 并给出替代写法，至少保留
一个 minor 之后再删除。0.x 阶段允许例外，但同样必须写进 CHANGELOG 的破坏性段落。

版本一致性由 `scripts/check-release.ps1` 在 CI 里强制：`moon.mod` 的 `version`、
`CHANGELOG.md` 最新版本段标题、`README.md` / `README_EN.md` 里的 `moon add ...@x.y.z`
三处必须一致，不一致直接红。

## 支持窗口

- 只对**最新 minor** 的补丁版本提供修复；旧 minor 不单独回补，除非是本仓自己发现的
  安全或数据丢失问题。
- 工具链：最低测试版本是 `0.1.20261126`（CI 用 `hustcer/setup-moonbit@v1` 的 latest，
  与本机一致）。抬高最低版本算破坏性变更。
- 传输依赖（`moonbitstack/moontls` 等）在 `moon.mod` 里按精确版本固定，升级随本仓
  minor 发布，不静默跟随。

## 上游变更怎么处理

依赖或工具链的行为变化如果会让本仓的稳定承诺失效（例如某个后端不再接受某类证书），
处理顺序是：先在 `CHANGELOG.md` 记录现象与影响面，再决定是修补还是走破坏性变更流程。
不会用「文档里少写一句」的方式让承诺悄悄失效。
