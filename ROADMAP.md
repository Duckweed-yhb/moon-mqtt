# moon-mqtt Roadmap

> 更新：2026-12-18
> 当前版本：0.7.10（Mooncakes latest，tag `v0.7.10` 与 `main` 同点）；本文其余条目描述 `main`
> 状态：MQTT 3.1.1 客户端、浏览器演示、互操作矩阵、跨进程会话持久化、TLS 与双向 TLS 库 API、命令行 TLS（M6）、会话基线均已发布；MQTT 5.0 已落地 M5.1（版本协商）、M5.2（Properties 框架）、M5.3 第一段（Session Expiry Interval，0x11）、第二段（SUBSCRIBE 订阅选项：No Local / Retain As Published / Retain Handling）、第三段（Subscription Identifier 0x0B + 14 条 reason code 增量白名单）、第四段（Will Properties 六项白名单：0x18/0x01/0x03/0x08/0x09/0x26 + Will Delay 真实 Mosquitto 2.1.4 验证）与第五段（Message Expiry Interval，PUBLISH 侧 0x02 + 真实 Mosquitto 2.1.4 属性读写）、第六段（请求/响应属性 CONNECT 0x19 / CONNACK 0x1A / PUBLISH 0x08 与 0x09 + 真实 Mosquitto 2.1.4 转发与 CONNACK 回读，broker 不下发 0x1A 已如实记录）、第七段（PUBLISH 侧 Payload Format Indicator 0x01 / Content Type 0x03 / User Property 0x26 + 真实 Mosquitto 2.1.4 转发与 User Property 顺序保持）、第八段（Topic Alias Maximum 0x22 / Topic Alias 0x23 + 真实 Mosquitto 2.1.4 双向别名与主题名还原）；M5.3 其余项（白名单之外的原因码与属性、其余属性（Request Problem Information 等）、AUTH、共享订阅、5.0 路径 QoS2、认证类属性）待补；对外受支持的协议版本仍只报 3.1.1，高层客户端仍只发 3.1.1

## 总评

结构已经稳定，后续以补边界和补生态为主，不再动分层。

现在的分层：

- 纯计算：`protocol/` `session/` `core/`，四后端可测
- 浏览器宿主：`browser/`（js 后端，WebSocket 胶水层）
- native 宿主：`client/` + `transport/`（C FFI TCP）

## 里程碑编号

本文与 README 里的 M 号只在这里定义，别处只引用，不再另起编号。

- **M5.x：MQTT 5.0 分阶段**（不是永久不做；顺序与判据见 [`docs/MQTT5_SCOPE.md`](./docs/MQTT5_SCOPE.md)）
  - **M5.1 版本协商**（2026-12-15 完成）：CONNECT 级别可配 4/5（`encode_connect_at_level`）、按 CONNACK 判版（`negotiate_protocol_level`）、`protocol_level_name(5)` 补「MQTT 5.0」；真链路 Mosquitto 2.1.4 上 5.0 会话退出码 0，证据 `docs/evidence/2026-12-15-mqtt5-properties/`。默认入口仍写 4，高层客户端仍只发 3.1.1。
  - **M5.2 Properties 框架**（2026-12-15 完成）：`protocol/properties.mbt` 只做属性长度的变长读取 / 跳过 / 透传，不解释任何属性；3.1.1 帧路径与公开 API 签名不变（新增 `*_at_level` 入口）；边界白盒 0 / 127 / 128 / 四字节 / 超长 / 截断在 `protocol/mqtt5_test.mbt`。
  - **M5.3 原因码、单属性与订阅会话语义**（部分落地）：**第一段 Session Expiry Interval（0x11）** 于 2026-12-16 随 0.7.3 落地——`protocol/session_expiry.mbt` 解释 CONNECT/CONNACK/DISCONNECT 的 0x11（4 字节大端秒数），白盒 10 条与桩真链路 `MQTT5_SESSION_EXPIRY executed=17 passed=17 failed=0`（`docs/evidence/2026-12-16-mqtt5-session-expiry/`）；**第二段 SUBSCRIBE 订阅选项（No Local / Retain As Published / Retain Handling）** 于 2026-12-16 随 0.7.4 落地——`protocol/subscribe_options.mbt` 编解码选项字节与属性式 id 0x04/0x08/0x09，白盒 13 条 + 桩真链路 `MQTT5_SUBSCRIBE_OPTIONS executed=30 passed=30 failed=0` + Mosquitto 2.1.4 最小往返退出码 0（`docs/evidence/2026-12-16-mqtt5-subscribe-options/`；No Local 仅编码，语义由对端处理）；**第三段 Subscription Identifier（0x0B）与 14 条 reason code 增量白名单** 于 2026-12-16 随 0.7.5 落地——`protocol/subscription_identifier.mbt`（白盒 12 条）+ `protocol/reason_codes.mbt`（SUBACK/PUBACK-PUBREC/DISCONNECT 共 14 条，未知码保留原始数值分类 Unknown），桩真链路 `MQTT5_SUBSCRIPTION_IDENTIFIER executed=28 passed=28 failed=0` + Mosquitto 2.1.4 最小往返退出码 0（`docs/evidence/2026-12-16-mqtt5-subscription-identifier/`）；**第四段 Will Properties 六项白名单（Will Delay Interval 0x18、Payload Format Indicator 0x01、Content Type 0x03、Response Topic 0x08、Correlation Data 0x09、User Property 0x26）与 Will Delay 真实 Mosquitto 2.1.4 验证** 于 2026-12-16 随 0.7.6 落地——`protocol/will_properties.mbt`（白盒 16 条，白名单外原样进 `unknown_raw` 不猜）+ `examples/live_mqtt5_will_delay` + `scripts/check_mqtt5_will_delay.py`，真实 broker 两段：延迟投递 `elapsed_ms=3025/3030`，同 clientId 重连取消 `5000ms 窗口 frames=0`（`docs/evidence/2026-12-16-mqtt5-will-delay/`，不使用桩）；**第五段 Message Expiry Interval（PUBLISH 侧 0x02）** 于 2026-12-17 随 0.7.7 落地——`protocol/message_expiry.mbt`（白盒 11 条）+ `examples/live_mqtt5_message_expiry` + `scripts/check_mqtt5_message_expiry.py`，真实 Mosquitto 2.1.4 属性读写：回读 0x02=120 与缺失时的 0，`MQTT5_MESSAGE_EXPIRY executed=15 passed=15 failed=0`（`docs/evidence/2026-12-17-message-expiry/`，不使用桩）；**第六段请求/响应属性（CONNECT 0x19 / CONNACK 0x1A / PUBLISH 0x08 与 0x09）** 于 2026-12-17 随 0.7.8 落地——`protocol/request_response.mbt`（白盒 18 条）+ `examples/live_mqtt5_request_response` + `scripts/check_mqtt5_request_response.py`，真实 Mosquitto 2.1.4：订阅方 CONNECT 带 0x19=1 被接受、CONNACK 属性段 11 字节不含 0x1A（客户端如实报 unparsed，broker 不下发 Response Information 已如实记录），带 0x08/0x09 的 PUBLISH 经 broker 转发后订阅端原样读回（`props_bytes=36`），`MQTT5_REQUEST_RESPONSE executed=17 passed=17 failed=0`（`docs/evidence/2026-12-17-request-response/`，不使用桩）；**第七段 PUBLISH 侧 Payload Format Indicator（0x01）/ Content Type（0x03）/ User Property（0x26）** 于 2026-12-18 随 0.7.9 落地——`protocol/publish_properties.mbt`（白盒 13 条）+ `examples/live_mqtt5_publish_properties` + `scripts/check_mqtt5_publish_properties.py`，按 §3.3.2.3.2 / §3.3.2.3.9 / §3.3.2.3.7 原文实现，真实 Mosquitto 2.1.4 转发三项原样到达、5 条 User Property 顺序保持（`props_bytes=137`），`MQTT5_PUBLISH_PROPS executed=14 passed=14 failed=0`（`docs/evidence/2026-12-18-publish-properties/`，不使用桩）；**第八段 Topic Alias Maximum（0x22）与 Topic Alias（0x23）** 于 2026-12-18 随 0.7.10 落地——`protocol/topic_alias.mbt`（白盒 13 条，按 §3.1.2.11.5 / §3.2.2.3.8 / §3.3.2.3.4 / §3.3.2.1，CONNECT/CONNACK 0x22 与 PUBLISH 0x23、映射表 `TopicAliasTable`/`TopicAliasState` 双向独立、零长度主题且无别名拒绝）+ `examples/live_mqtt5_topic_alias` + `scripts/check_mqtt5_topic_alias.py`，真实 Mosquitto 2.1.4 双向（客户端→服务端 4 帧还原 request/request/other/request；服务端→客户端 `wire_alias=1/1/2/1`、`wire_topic_omitted=false/true/false/true`），`MQTT5_TOPIC_ALIAS executed=20 passed=20 failed=0`（`docs/evidence/2026-12-18-topic-alias/`，不使用桩）；**其余待补**：白名单之外的原因码与属性（全量 reason code / 全量属性铺开永久不做）、其它逐属性（Request Problem Information / Receive Maximum / Maximum Packet Size / Reason String / 其余报文的 User Property 等）、AUTH 与 DISCONNECT 其余原因码、共享订阅、5.0 路径 QoS2、认证类属性。
- **M6 命令行 TLS**（2026-12-14 完成）：`cmd/moon-mqtt` 的 `--tls` / `--mtls` 开关，三个子命令共用一套参数校验与 TLS 会话；真链路 `CLI_TLS executed=8 passed=8 failed=0`（`TLSv1.3 / TLS_AES_256_GCM_SHA384`），证据 `docs/evidence/2026-12-14-cli-tls/`。
- **M7 发布双向 TLS**（2026-12-14 随 0.5.0 发布完成）：`transport/mtls` 与 `examples/mtls-interop` 已在 0.5.0 发布。

任何「待补」条目必须写出上述编号之一；没有编号的，要么已支持，要么在下面「不做」段里列明永久不做。

## 滚动台账

> 状态口径分两层，不混用：**对外能力**只取三态——`已支持` / `待补`（必须带里程碑编号，见上节）/ `永久不做`；**本表的台账项**只取 `已完成 / 进行中 / 未开始 / 阻塞`（阻塞须写明原因）。证据来源标注实测环境与 CI run；跑不了的项写明未执行与原因，不把计划写成现状。

| 条目 | 优先级 | 现状 | 验收标准 | 证据来源 | 状态 |
|---|---|---|---|---|---|
| CI Mosquitto persist 场景（R2-C） | P1 | run `48021802811`（head `1d3208a`，Ubuntu 26.04 / mosquitto 2.0.22）重连报 `session_present=false`；本地 Windows 2.1.4 完整 harness 19/19 过；云主机 Ubuntu 22.04 上 2.0.11 与源码编译 2.0.22 普通环境均恢复正常，已排除 broker 版本回归。2026-12-08 在 Ubuntu 22.04.5（mosquitto 2.0.11，无 AppArmor）装 MoonBit 工具链复跑完整 harness，`MOSQUITTO_INTEROP executed=19 core=10 will=5 recovery=4` PASS（约 60s），R2-C 持久化重启在普通 Ubuntu 上为绿；信号链路第 3 轮 `executed=1 sigterm=1`、第 4 轮扩为 `executed=2 sigterm=1 sigint=1`，WS 往返 `executed=1 ws=1` 同环境复测通过。根因未坐实，倾向 runner 强制 AppArmor 对策略目录库文件写/读受限。此前只补诊断证据采集（前后 PID、退出码、库文件存在性与字节数、目录清单、配置原文、两段 broker 日志、等待窗口逐轮观察行）与失败 artifact 上传，未宣称修复，未放宽 `session_present=true` 断言。2026-12-08 在 Ubuntu 22.04.5 验证诊断包在 Linux 路径下的形态：成功路径不落诊断目录；人为制造一次失败后，两个诊断目录各五项文件（`facts.txt`/`config.conf`/`persist_dir_listing.txt`/`old_broker.log`/`new_broker.log`）齐全，库文件字节数为采集时点口径，目录前缀与 CI 上传 glob 对齐；人为失败改动跑完即还原、未提交。2026-12-08 受控模拟四种受限持久化目录（探针 `scripts/check_persist_degraded.py`，Ubuntu 22.04.5 / mosquitto 2.0.11，主机无 AppArmor）：可读写基线 db 369B、`session_present=true`、排队送达 2；目录存在但 `chmod 500` 不可写 → 无 db、退出码 0、`session_present=false`、送达 0，日志 `Error saving in-memory database ...mosquitto.db.new for writing` / `Error: Permission denied`，broker 不退出不拒服、静默以内存态继续；目标目录缺失且父目录 500 不可写 → 无 db、退出码 0、`session_present=false`、送达 0，日志 `No such file or directory`，同样静默继续；旧库 root 拥有 444、目录 1755 → 读到旧库复用、`session_present=true`、送达 2，未浮现写回错误。机制在 Unix 权限拒绝模拟下坐实为：写路径被拒 → broker 仅在 `-v` 日志记保存错误、进程继续内存态 → 重启丢会话 → 重连 `session_present=false`，与 CI 现象链吻合；但本主机无 AppArmor，不能证明 runner 拒绝具体来自策略还是目录属主/uid，强制来源仍待 runner 失败 artifact 取证，本轮不宣称已修复。`e451aa5` 的 fail-fast（首次关停后 db 缺失即抛错）覆盖目录不可写、父目录不可写两类；旧库只读为 n/a；「db 存在但二次启动读库失败」的假设分支本轮未触发、仍未被覆盖。2026-12-08 第 6 轮：复核侧在 CI run `48044434676`（sha `7f60615`，除本 job 外 release metadata / ubuntu+windows build&test / local WS interop / browser WS E2E 全绿）注解里取到 broker 内部日志——`Error saving in-memory database, unable to open /var/lib/mosquitto/.../mosquitto.db.new for writing.` / `Error: Permission denied.`，确认写入动作本身被拒（EACCES），不是没触发落盘、不是版本回归；runner broker 为 2.0.22，本地 22.04 为 2.0.11，本地绿与 runner 红可同时成立。本轮主修法：持久化目录改到 `RUNNER_TEMP`（退路 `/tmp`），不再建在 `/var/lib/mosquitto` 下，一次绕开父目录 0750 与 AppArmor 路径规则两个雷，且不对共享系统目录做 `sudo chmod`。`ensure_traversal()`/`verify_writable()`/`sandbox_path_rules()` 保留为判据工具：启动前以 broker 同 uid 试写探针，通过/失败各打一行 `persist-probe writable=true|false uid=... dir=...`（失败带 errno 文本与祖先目录 mode 列表）；探针可写而 broker 仍写不进才能归因 LSM。fail-fast 补第二分支：库文件存在但二次启动打不开/不可读/损坏时抛出，异常带具体路径 + errno 文本（形如 `Permission denied (EACCES): <path>`），与「库根本没写成」分支判据、文本分开，互不吞掉。探测不可写时 R2-C 显式降级 `R2-C skipped=1 reason=persist-path-not-writable`，skipped 单列、不计入通过数，降级退出非 0，不标 PASS。VM Ubuntu 22.04.5（mosquitto 2.0.11，无 AppArmor）复跑完整 harness `MOSQUITTO_INTEROP executed=19 core=10 will=5 recovery=4 skipped=0` PASS；受限目录 `chmod 500` 模拟下探针失败句输出 `error=Permission denied (EACCES) ancestors: ...`，`sandbox_path_rules()` 摘出 `none`。单测 `scripts/test_persist_db_check.py` 8 条（Windows 2 条 POSIX-only skip，VM 8/8）。强制来源（AppArmor 策略 vs 目录属主/uid）仍需 runner 失败 artifact 复核；换目录是绕开两者，不证明 LSM 不存在，本轮不宣称已修复。 | 在等价受限环境复现 `session_present=false` 并定位到具体成因；或失败 artifact 给出 broker 拒绝写库/读库的直接日志；修复后 R2-C 在 CI 保持 `session_present=true` 通过。 | CI run `48021802811` job `147324454316`；CI run `48044434676` 注解实证 `mosquitto.db.new` 写 EACCES；本地 harness `MOSQUITTO_INTEROP executed=19 core=10 will=5 recovery=4`；Ubuntu 22.04.5 复测同串 + `skipped=0` 通过（moon 0.1.20261207、mosquitto 2.0.11、node v22.23.4、Python 3.12.11）；诊断包 Linux 形态一次性人为失败验证（五项文件齐全，字节数时点口径）；四受限对照探针 `scripts/check_persist_degraded.py`（vm 实测：rw-baseline 369B/true/2，dir-not-writable 无库/false/0 Permission denied，missing-parent-ro 无库/false/0 No such file or directory，existing-db-ro-file 369B/true/2）；fail-fast 第二分支单测 `scripts/test_persist_db_check.py`（8 条，VM 8/8）；CI 失败 artifact glob `/tmp/moon-mqtt-interop-diag-*`。 | 机制已坐实：runner 上 `mosquitto.db.new` 写 EACCES（复核侧注解实证）；主修法为换 runner 临时目录绕开系统目录权限与策略约束。强制来源（AppArmor 策略 vs 父目录属主/uid）仍待 runner 失败 artifact 复核；待下一次推送后观察 R2-C 是否转绿。 |
| Windows 真实控制台 Ctrl+C 优雅断连 | P2 | 已知限制（环境依赖）。2026-12-13 复测（首次 2026-12-12）：`scripts/check_windows_console_ctrlc.py` 给被测进程 `CREATE_NEW_CONSOLE`（并带 `CREATE_NEW_PROCESS_GROUP`），父进程无条件 `FreeConsole` 后 `AttachConsole(子进程)`，`SetConsoleCtrlHandler(NULL, TRUE)` 自保，再 `GenerateConsoleCtrlEvent(CTRL_C_EVENT, 0)` 投给该控制台上的全部进程——投递本身成功（日志 `delivered=True`）。最小探针 `examples/ctrlc-probe`（只等 `@async.is_being_cancelled()`）在 15 秒内没有观察到取消、进程仍在运行，说明运行时层没有把控制台事件映射成取消标记；因此 CLI 的 `sub --hold` 同样不会自己退出。摘要行 `WINDOWS_CONSOLE_CTRLC probe=0 cli=skipped reason=runtime-no-cancellation-in-15s`（退出码 0，记录限制而不是伪造通过）。POSIX 侧不受影响：`SIGNAL_GRACEFUL_EXIT executed=2 sigterm=1 sigint=1` 仍成立。 | 触发条件：Windows + native + 真实控制台按 Ctrl+C；POSIX 不受影响。运行时若把控制台事件接入取消掩码，脚本会自动从「记录限制」变成真断言（先跑探针再跑 CLI，两条都过才打 `executed=2 probe=1 cli=1`）。 | `scripts/check_windows_console_ctrlc.py`（新增）；`examples/ctrlc-probe/`（新增，退出码 2 = 60s 未观测到取消）；2026-12-12 本机 Windows 实测投递成功但 15s 未取消；README / README_EN「已知边界」同一口径。 | 已知限制（环境依赖）：运行时未把 Windows 控制台 Ctrl+C 映射到取消标记，产品层无法在该条件下优雅退出；已提供可重跑的判定脚本与探针。 |
| WS harness 进 CI | P1 | `check_websocket_interop.py` 本机 Windows（Mosquitto 2.1.4）与云主机 Ubuntu 22.04（mosquitto 2.0.11）实测 PASS；CI 单列 `websocket-interop` job，run `48021802811` 该 job success。 | 本地 ws 往返在 CI 持续通过；与主 19 场景计数契约保持分离，互不漂移。 | `.github/workflows/ci.yml` `websocket-interop`；run `48021802811`；README 本机 WS 小节。 | 已完成 |
| 浏览器 E2E 切本地端点 | P1 | `check_browser_e2e.py` 默认在回环随机端口起独立 Mosquitto WS listener，无头浏览器页面连本地 `ws://127.0.0.1:<port>`；公共 EMQX 保留为 `MOON_MQTT_E2E_BROKER=public` 兜底开关，`MOON_MQTT_WS_HOST`/`MOON_MQTT_WS_PORT` 可注入外部 broker。本机 Windows（Mosquitto 2.1.4）两轮实测 PASS，日志端点形如 `local 127.0.0.1:<port>`。CI `browser-e2e` job 已改为先装 mosquitto 再起本地 broker；runner 首跑待推送后由 CI 确认，本轮未在 runner 上执行。 | 无头浏览器页面链路走本地 Mosquitto WS 端点，移除对公共 EMQX 的网络依赖；本地往返在 CI 持续通过；公共端点仅作兜底。 | 本机两轮 E2E 日志 `browser E2E: PASS (local 127.0.0.1:52456 / :59482; connect, subscribe, publish, reconnect, resubscribe)`；`.github/workflows/ci.yml` `browser-e2e`；`scripts/check_browser_e2e.py`。 | 已完成：本机本地端点链路验证通过；CI runner 首跑待下一次推送。 |
| TLS 最小实现 | P3 | 2026-12-09 已落地 `transport/tls`（async）：复用工具链 `moonbitlang/core/async/tls`（Windows Schannel / POSIX OpenSSL），真实握手 + 证书链 / 主机名 / SNI 校验。本机 `scripts/tls/run_tls_probe.py` 拉起四个本地 TLS broker，`examples/tls-probe` 7/7 通过，协商 `TLSv1.3 / TLS_AES_256_GCM_SHA384`。同步占位骨架已删除，配置语义覆盖移植为 4 条白盒。 | 补 CLI `--tls` / `--mtls` 开关（M6，2026-12-14 已补：`pub` / `sub` / `will` 三个子命令，握手失败不回落明文，证据 `docs/evidence/2026-12-14-cli-tls/`）；与 Mosquitto 的 `mqtts://` 互操作已在 `main` 跑通（4 个用例中 3 个是真实服务端互操作，私钥不匹配那支是本地即拒、不计入），证据 `docs/evidence/mosquitto-tls-interop.md`；双向 TLS 库 API 已随 0.5.0 发布。 | `docs/TLS_SCOPE.md`；`cmd/moon-mqtt/`；`transport/tls/`；`transport/mtls/`；`examples/tls-probe/`；`examples/mtls-interop/`；`scripts/tls/`。 | 已完成（cli 与库 API 均可用：M6 / M7） |
| MQTT 5.0 M5.1/M5.2（版本协商 + Properties 框架） | P1 | 2026-12-15 落地：`encode_connect_at_level` / `decode_connack_at_level` / `negotiate_protocol_level` 与 `protocol/properties.mbt`（属性长度读 / 跳 / 透传，不解释属性）；`protocol_level_name(5)` = "MQTT 5.0"；默认入口与高层客户端仍只发 3.1.1。真链路：Mosquitto 2.1.4 上 3.1.1 与 5.0 各一次 CONNECT→CONNACK→SUBSCRIBE/SUBACK→PUBLISH(QoS1)/PUBACK→收回声→DISCONNECT，两级别退出码 0；5.0 的 CONNACK 实发 11 字节属性被跳过并由独立 Python 解析器核对一致，broker 日志认到 p4/p5 两种客户端。`MQTT5_INTEROP executed=23 passed=23 failed=0`（本机，未进 CI） | 按级别的 3.1.1 帧与旧入口逐字节相同（`protocol/mqtt5_test.mbt` 断言）；Properties 长度边界 0/127/128/四字节/超长/截断全部有白盒；真实 Mosquitto 两级别均退出码 0 | `protocol/version.mbt`、`protocol/properties.mbt`、`protocol/mqtt5_test.mbt`、`examples/live_mqtt5/`、`scripts/check_mqtt5_interop.py`、`docs/evidence/2026-12-15-mqtt5-properties/` | 已完成 |
| MQTT 5.0 降级真链路（桩 broker）+ CI 接线 | P2 | 0.7.2：新增只认级别 4 的桩 broker `scripts/stub_broker_311.py` 与 `examples/live_mqtt5_fallback`——发 5 收到 5.0 布局的 CONNACK `0x84`，`negotiate_protocol_level` 返回 4，以级别 4 重连走完 CONNECT→CONNACK→SUBSCRIBE/SUBACK→PUBLISH(QoS1)/PUBACK→收回声→回 PUBACK→DISCONNECT，进程退出码 0（本机 `MQTT5_FALLBACK executed=19 passed=19 failed=0`，证据 `docs/evidence/2026-12-16-mqtt5-fallback/`）；`scripts/check_mqtt5_interop.py` 与 `scripts/check_mqtt5_fallback.py` 接进 CI 新增的 `mqtt5-interop` job（apt 装 Mosquitto，固定端口 18830 真跑；装不上显式 `::error::SKIP` 并 exit 1，不用 `|| true`）。**桩是测试夹具不是可互操作对端**，真实 broker 证据仍是 Mosquitto 2.1.4 的 `MQTT5_INTEROP executed=23 passed=23 failed=0`（本机与固定端口复跑）。CI 侧从 run #170（`2027c3b`）的 `broker-started` 红修到 #173（`028035e`）全绿：chmod 755/644 + broker 失败打印最后 10 行（#171 仍因 AppArmor 红）→ 策略目录回退（#172 仍因 Mosquitto 2.0.x 把 3.1.1 记作 `p2` 红）→ 按客户端 id 接受 p2/p4（#173 12 个 job 全 success），artifact 原文见 `docs/evidence/2026-12-16-mqtt5-interop-ci-fix/` | 5.0 被拒时判版退回 4 并以 3.1.1 完成一次 QoS1 往返；发 4 收到 0x84 返回 Err（白盒）；CI 上两脚本真跑 | `scripts/stub_broker_311.py`、`examples/live_mqtt5_fallback/`、`scripts/check_mqtt5_fallback.py`、`protocol/mqtt5_test.mbt`、`.github/workflows/ci.yml` `mqtt5-interop`、`docs/evidence/2026-12-16-mqtt5-fallback/`、`docs/evidence/2026-12-16-mqtt5-interop-ci-fix/` | 已完成（CI run #173 success） |
| MQTT 5.0 M5.3 第一段（Session Expiry Interval） | P1 | 0.7.3：`protocol/session_expiry.mbt` 解释属性 0x11（4 字节大端无符号秒数，0..4294967295）；`encode_session_expiry_interval` / `decode_session_expiry_interval` 拒绝截断、重复、未知属性 id 并给精确错误文本；接入 CONNECT（`encode_connect_v5_with_session_expiry`）、CONNACK（`decode_connack_at_level(…,5)` + 属性解码）、DISCONNECT（`encode_disconnect_v5_with_session_expiry` / `decode_disconnect_v5_session_expiry`）；旧入口与 3.1.1 帧布局不变。白盒 10 条（`protocol/session_expiry_test.mbt`），四后端各 +10（340/266/255/255）。桩 `scripts/stub_broker_311.py --v5-session-expiry` 回显 CONNACK `20 08 00 00 05 11 00 00 00 3c` 并按 5.0 布局走通 QoS1；`examples/live_mqtt5_session_expiry` + `scripts/check_mqtt5_session_expiry.py` 本机 `MQTT5_SESSION_EXPIRY executed=17 passed=17 failed=0`。桩是夹具不是互操作对端 | 0x11 编码/解码边界与非法值精确拒绝；CONNECT/CONNACK/DISCONNECT 字节级断言；旧 3.1.1 不变；桩真链路退出码 0；CI `mqtt5-interop` 增加该 step | `protocol/session_expiry.mbt`、`protocol/session_expiry_test.mbt`、`scripts/stub_broker_311.py`、`scripts/check_mqtt5_session_expiry.py`、`examples/live_mqtt5_session_expiry/`、`docs/evidence/2026-12-16-mqtt5-session-expiry/` | 已完成 |
| MQTT 5.0 M5.3 第二段（SUBSCRIBE 订阅选项） | P1 | 0.7.4：`protocol/subscribe_options.mbt` 按 §3.8.3.1 编码/校验 SUBSCRIBE 选项字节（No Local 位 0x04、Retain As Published 位 0x08、Retain Handling 位 4-5 值 0/1/2）与属性式 id 0x04/0x08/0x09；0..2 之外、长度不是 1、重复 id、未知 id 均有精确错误文本；`Subscription` 增加选项字段与构造器，5.0 默认选项输出与 0.7.3 逐字节一致（白盒断言）；提供 `retain_handling_allows_retained`（RH 0/1/2）与 `retain_flag_on_forward`（RAP）客户端判定；No Local 仅编码，语义由对端处理。白盒 13 条（`protocol/subscribe_options_test.mbt`），四后端各 +13（353/279/268/268）。桩 `--v5-subscribe-options` 回 SUBACK 并对保留消息做 0/1/2 投递、按 RAP 置转发 RETAIN；`examples/live_mqtt5_subscribe_options` + `scripts/check_mqtt5_subscribe_options.py` 本机 `MQTT5_SUBSCRIBE_OPTIONS executed=30 passed=30 failed=0`，Mosquitto 2.1.4 最小往返退出码 0，证据 `docs/evidence/2026-12-16-mqtt5-subscribe-options/` | 选项字节与属性式接口的非法输入精确拒绝；带选项的 5.0 SUBSCRIBE 字节；不传选项与 0.7.3 逐字节一致；RH 0/1/2 与 RAP 判定矩阵；桩真链路退出码 0；CI `mqtt5-interop` 增加该 step | `protocol/subscribe_options.mbt`、`protocol/subscribe_options_test.mbt`、`protocol/subscribe.mbt`、`scripts/stub_broker_311.py`、`scripts/check_mqtt5_subscribe_options.py`、`examples/live_mqtt5_subscribe_options/`、`docs/evidence/2026-12-16-mqtt5-subscribe-options/` | 已完成 |
| MQTT 5.0 M5.3 第三段（Subscription Identifier + reason code 增量白名单） | P1 | 0.7.5：`protocol/subscription_identifier.mbt` 解释属性 0x0B（最小 varint，1..268435455，拒绝 0/超界/非最小/截断/超 4 字节/重复/未知 id，错误文本精确到值）；`SubscribePacket` 增加 `subscription_identifier : Int32?` 与 `with_subscription_identifier`，`encode_subscribe_at_level(…,5)` 写 `0x0B+varint`（不传时仍 `0x00`，与 0.7.4 逐字节一致）；`PublishPacket` 增加 `subscription_identifiers : Array[Int32]`，`decode_publish_at_level(…,5)` 在属性段以 0x0B 开头时严格解析并填入，其它保持 M5.2 透传；同 id 合并声明支持到「协议层按线上顺序保留、不去重；示例接受服务端 1 份或 2 份」这一层。`protocol/reason_codes.mbt` 14 条增量白名单（SUBACK 3、PUBACK/PUBREC 5、DISCONNECT 6；按实际链路增长不是全量表；未知码保留 raw、分类 Unknown、不猜名字）。白盒 12 条（`protocol/subscription_identifier_test.mbt`），四后端各 +12（365/291/280/280）。桩 `--v5-subscription-identifier` + `examples/live_mqtt5_subscription_identifier` + `scripts/check_mqtt5_subscription_identifier.py` 本机 `MQTT5_SUBSCRIPTION_IDENTIFIER executed=28 passed=28 failed=0`，Mosquitto 2.1.4 最小往返退出码 0，证据 `docs/evidence/2026-12-16-mqtt5-subscription-identifier/`（桩不是互操作对端）；CI `mqtt5-interop` 增加该 step | Subscription Identifier 0x0B 往返与非法输入精确拒绝；PUBLISH 暴露 ids；选项+0x0B 同帧字节；reason code 14 条白名单与未知码保留；桩真链路与 Mosquitto 最小往返退出码 0；CI `mqtt5-interop` 增加该 step | `protocol/subscription_identifier.mbt`、`protocol/subscription_identifier_test.mbt`、`protocol/reason_codes.mbt`、`protocol/subscribe.mbt`、`protocol/publish.mbt`、`scripts/stub_broker_311.py`、`scripts/check_mqtt5_subscription_identifier.py`、`examples/live_mqtt5_subscription_identifier/`、`docs/evidence/2026-12-16-mqtt5-subscription-identifier/` | 已完成 |
| MQTT 5.0 M5.3 第四段（Will Properties 白名单 + Will Delay） | P1 | 0.7.6：`protocol/will_properties.mbt` 六项白名单（0x18 Will Delay、0x01 Payload Format、0x03 Content Type、0x08 Response Topic、0x09 Correlation Data、0x26 User Property，可重复保序），白名单外原样进 `unknown_raw` 不猜；`ConnectPacket.will_properties` + `with_will_properties`，`encode_connect_at_level(…,5)` 在 will topic 前写完整 Will Properties（默认空仍 0x00，与 0.7.5 逐字节一致），`encode_connect_v5_with_session_expiry` 同时写 0x11 与 Will Properties，`decode_connect_will_properties(frame)` 从整帧取回；白盒 16 条，四后端各 +16（381/307/296/296）。真实 Mosquitto 2.1.4 两段（不用桩）：延迟投递 `elapsed_ms=3025/3030`；断开后 ~1s 同 clientId Clean Start=0 重连 `session_present=true`，5000ms 窗口 `frames=0`（`waited_ms=5007/5002`）；Mosquitto 整秒量化现象如实记录（不对齐 2169/2615ms，对齐后 3025/3030ms）；`examples/live_mqtt5_will_delay` + `scripts/check_mqtt5_will_delay.py` 本机 `MQTT5_WILL_DELAY executed=18 passed=18 failed=0`，证据 `docs/evidence/2026-12-16-mqtt5-will-delay/`；CI `mqtt5-interop` 增加该 step | Will Properties 白名单六项编码/解码与未知属性原样保留；Will Delay=3s 真实延迟投递；3s 内同 clientId 重连取消并断言超时窗口未收到；CI 增加 will delay step | `protocol/will_properties.mbt`、`protocol/will_properties_test.mbt`、`protocol/connect.mbt`、`protocol/session_expiry.mbt`、`examples/live_mqtt5_will_delay/`、`scripts/check_mqtt5_will_delay.py`、`docs/evidence/2026-12-16-mqtt5-will-delay/` | 已完成 |
| MQTT 5.0 M5.3 第五段（Message Expiry Interval，PUBLISH 侧 0x02） | P1 | 0.7.7：`protocol/message_expiry.mbt` 编解码 0x02（4 字节大端无符号秒数 0..4294967295）；`PublishPacket.message_expiry_interval : UInt32` 默认 0 表示不过期（编码不写属性）与 `with_message_expiry_interval`；`encode_publish_at_level(…,5)` 非零写 0x02、默认 0 仍空属性 0x00（与 0.7.6 逐字节相同），level 4 非零 abort；`decode_publish_at_level(…,5)` 暴露值并支持 0x02+0x0B 同帧，首位未知属性仍透传；§3.3.2.4 无专用 reason code：`message_expiry_expired` / `PublishPacket::is_expired` / `message_expiry_drop_reason`（`message expiry interval elapsed`）给本地缓存等待判定，白盒与示例覆盖过期/未过期/缺失三条路径（高层仍 3.1.1，无 5.0 缓存队列）。白盒 11 条（`protocol/message_expiry_test.mbt`），四后端各 +11（392/318/307/307）。真实 Mosquitto 2.1.4 属性读写（不用桩）：发布 0x02=120 与缺失两条，订阅端回读 `message_expiry_interval=120 props_bytes=5` / `=0 props_bytes=0`，`examples/live_mqtt5_message_expiry` + `scripts/check_mqtt5_message_expiry.py` 本机 `MQTT5_MESSAGE_EXPIRY executed=15 passed=15 failed=0`，证据 `docs/evidence/2026-12-17-message-expiry/`；只验证属性写入与回读，broker 端过期丢弃未构造；CI `mqtt5-interop` 增加该 step | 0x02 编码/解码边界与非法输入精确拒绝；PUBLISH 5.0 字节与默认不变；接收暴露值；本地过期/未过期/缺失判定；真实 Mosquitto 属性读写 exit 0；CI 增加 message expiry step | `protocol/message_expiry.mbt`、`protocol/message_expiry_test.mbt`、`protocol/publish.mbt`、`examples/live_mqtt5_message_expiry/`、`scripts/check_mqtt5_message_expiry.py`、`docs/evidence/2026-12-17-message-expiry/` | 已完成 |
| MQTT 5.0 M5.3 第六段（请求/响应属性：CONNECT 0x19 / CONNACK 0x1A / PUBLISH 0x08 与 0x09） | P1 | 0.7.8：`protocol/request_response.mbt` 编解码 CONNECT 0x19 Request Response Information（1 字节 0/1，含完整 5.0 CONNECT 帧取回）、CONNACK 0x1A Response Information（UTF-8）、PUBLISH 0x08 Response Topic（合法 topic name，拒绝通配符 `+`/`#`）与 0x09 Correlation Data（binary）；`ConnectPacket.request_response_information` 与 `with_request_response_information`（0x19 与 0x11 可同帧，默认 None 仍 0x00），`PublishPacket.response_topic`/`correlation_data` 与 `with_response_topic`/`with_correlation_data`；`encode_publish_at_level(…,5)` 按 0x02→0x08→0x09 写属性，默认全空仍 0x00（与 0.7.7 逐字节相同），`decode_publish_at_level(…,5)` 属性子集扩展为 0x02/0x0B/0x08/0x09。白盒 18 条（`protocol/request_response_test.mbt`），四后端各 +18（410/336/325/325）。真实 Mosquitto 2.1.4（不使用桩）：订阅方 CONNECT 带 0x19=1 被接受，CONNACK 属性段 11 字节 `22000a27001e8480210014`（0x22/0x27/0x21）不含 0x1A，客户端按设计如实报 `status=unparsed` 并打印原始字节（broker 不下发 Response Information 已如实记录；0x1A 编解码由白盒覆盖）；发布方带 0x08 Response Topic `moon/mqtt5/reqresp/reply/1` 与 0x09 Correlation Data `CA FE 01 02` 的 PUBLISH 经 broker 转发后订阅端原样读回（`props_bytes=36`），无属性消息两项缺失（`props_bytes=0`）；`examples/live_mqtt5_request_response` + `scripts/check_mqtt5_request_response.py` 本机 `MQTT5_REQUEST_RESPONSE executed=17 passed=17 failed=0`，证据 `docs/evidence/2026-12-17-request-response/`；CI `mqtt5-interop` 增加该 step | 四属性编码/解码边界与非法输入精确拒绝；CONNECT 5.0 字节与默认不变、0x11 同帧；CONNACK props 0x1A 白盒；PUBLISH 0x08/0x09 字节往返与 0x02/0x0B 同帧；真实 Mosquitto 转发原样到达（0x1A 缺失如实记录）；CI 增加 request/response step | `protocol/request_response.mbt`、`protocol/request_response_test.mbt`、`protocol/connect.mbt`、`protocol/publish.mbt`、`protocol/message_expiry.mbt`、`examples/live_mqtt5_request_response/`、`scripts/check_mqtt5_request_response.py`、`docs/evidence/2026-12-17-request-response/` | 已完成 |
| MQTT 5.0 M5.3 第七段（PUBLISH 侧 Payload Format Indicator 0x01 / Content Type 0x03 / User Property 0x26） | P1 | 0.7.9：`protocol/publish_properties.mbt` 按 §3.3.2.3.2 / §3.3.2.3.9 / §3.3.2.3.7（[MQTT-3.3.2-4] / [MQTT-3.3.2-17] / [MQTT-3.3.2-18] / [MQTT-3.3.2-19] / [MQTT-3.3.2-20]）实现三个属性：0x01 1 字节 0/1（其它值协议错误拒绝）、0x03 UTF-8 string（重复是 Protocol Error）、0x26 UTF-8 键值对（可重复且同名可重复、保序）；`encode/decode_payload_format_indicator`、`encode/decode_content_type`、`encode_user_property`/`decode_user_properties` 精确错误文本；`PublishPacket.payload_format_indicator`/`content_type`/`user_properties` 与 `with_payload_format_indicator`/`with_content_type`/`with_user_property`（追加保序），`with_packet_id`/`with_dup` 保留；`encode_publish_at_level(…,5)` 按 0x01→0x02→0x03→0x08→0x09→0x26 写（默认 None/None/[] 仍 0x00 与 0.7.8 逐字节相同，level 4 带新属性 abort）；`decode_publish_at_level(…,5)` 属性子集扩展为 0x01/0x02/0x03/0x08/0x09/0x0B/0x26，任意同帧（重复 0x01/0x03 拒绝，0x26 重复保序，首位未知仍透传）。白盒 13 条（`protocol/publish_properties_test.mbt`），四后端各 +13（423/349/338/338）。真实 Mosquitto 2.1.4（不使用桩）：发布 0x01=1、0x03=`application/json;charset=utf-8`、5 条 0x26（`trace-id=abc-123`、`seq=1`、`color=red`、`seq=2`、`color=blue`，含同名重复）并与 0x08/0x09 同帧，订阅端读回 `payload_format_indicator=1`、Content Type 原值、User Property 5 条且顺序 `trace-id=abc-123|seq=1|color=red|seq=2|color=blue` 原样（`props_bytes=137`），无属性 PUBLISH `props_bytes=0`；broker 对三项属性未丢弃/改写；`examples/live_mqtt5_publish_properties` + `scripts/check_mqtt5_publish_properties.py` 本机 `MQTT5_PUBLISH_PROPS executed=14 passed=14 failed=0`，证据 `docs/evidence/2026-12-18-publish-properties/`；CI `mqtt5-interop` 增加该 step | 三属性编码/解码边界与非法输入精确拒绝；0x26 重复与大量条目顺序保持；PUBLISH 5.0 字节与默认不变；七项同帧；真实 Mosquitto 转发三项原样到达与顺序保持；CI 增加 publish properties step | `protocol/publish_properties.mbt`、`protocol/publish_properties_test.mbt`、`protocol/publish.mbt`、`protocol/message_expiry.mbt`、`examples/live_mqtt5_publish_properties/`、`scripts/check_mqtt5_publish_properties.py`、`docs/evidence/2026-12-18-publish-properties/` | 已完成 |
| MQTT 5.0 M5.3 第八段（Topic Alias Maximum 0x22 / Topic Alias 0x23） | P1 | 0.7.10：`protocol/topic_alias.mbt` 按 §3.1.2.11.5 / §3.2.2.3.8 / §3.3.2.3.4 / §3.3.2.1（[MQTT-3.1.2-26] / [MQTT-3.1.2-27] / [MQTT-3.2.2-17] / [MQTT-3.2.2-18] / [MQTT-3.3.2-7..12] 与 §3.3.2.1）实现：0x22 Topic Alias Maximum（Two Byte Integer 0..65535，重复 Protocol Error，缺席默认 0；`encode/decode_topic_alias_maximum`、`decode_leading_topic_alias_maximum(props)` 只读混合属性段首位 0x22、`decode_connect_topic_alias_maximum` / `decode_connack_topic_alias_maximum` 单属性帧整帧取回）；0x23 Topic Alias（1..65535，0 非法 `topic alias out of range: 0 (expected 1..65535)`，重复 Protocol Error；`encode/decode_topic_alias`）；`TopicAliasTable` 单方向映射表（`plan_outgoing` 命中省略主题名/未命中带全名建立/到上限循环覆盖，`apply_incoming` 校验上限/首帧带名建立/仅别名还原/新主题名覆盖/未映射与空主题无别名报错）与 `TopicAliasState`（`client_to_server` 与 `server_to_client` 独立）；`ConnectPacket.topic_alias_maximum` + `with_topic_alias_maximum`，`encode_connect_at_level(…,5)` 写 0x22（与 0x11/0x19 同帧顺序 0x11→0x19→0x22；默认 None 仍 0x00 与 0.7.9 逐字节相同，level 4 abort）；`PublishPacket.topic_alias` + `with_topic_alias`（`with_packet_id`/`with_dup` 保留），`encode_publish_at_level(…,5)` 按 0x01→0x02→0x03→0x08→0x09→0x23→0x26 写，5.0 带别名允许零长度主题名（否则 `publish: empty topic`；level 4 带别名 abort）；`encode_publish_with_topic_alias` / `decode_publish_with_topic_alias` 状态化入口。白盒 13 条（`protocol/topic_alias_test.mbt`），四后端各 +13（436/362/351/351）。真实 Mosquitto 2.1.4（不使用桩）：双方 5.0 CONNECT 带 0x22（订阅方 5、发布方 3），CONNACK 首位 0x22=10；客户端→服务端 4 帧（A 建立 alias 1 → A 仅别名 → B 建立 alias 2 → A 复用 alias 1）broker 转发主题还原为 request/request/other/request，订阅端 `restored_topics_exact=true`；服务端→客户端 broker 实际下发别名 `wire_alias=1/1/2/1`、`wire_topic_omitted=false/true/false/true`、`props_bytes=3`，`SERVER_TO_CLIENT_ALIAS observed=true`（本机双向都有真实别名收发）；`examples/live_mqtt5_topic_alias` + `scripts/check_mqtt5_topic_alias.py` 本机 `MQTT5_TOPIC_ALIAS executed=20 passed=20 failed=0`，证据 `docs/evidence/2026-12-18-topic-alias/`；CI `mqtt5-interop` 增加该 step | 0x22/0x23 编码解码边界与非法输入精确拒绝；CONNECT/CONNACK 5.0 字节与默认不变、0x11/0x19 同帧；PUBLISH 5.0 字节、仅别名帧、零长度主题无别名拒绝；映射表建立/复用/覆盖与双向独立；真实 Mosquitto 双向别名与主题名还原；CI 增加 topic alias step | `protocol/topic_alias.mbt`、`protocol/topic_alias_test.mbt`、`protocol/connect.mbt`、`protocol/publish.mbt`、`protocol/message_expiry.mbt`、`protocol/publish_properties.mbt`、`examples/live_mqtt5_topic_alias/`、`scripts/check_mqtt5_topic_alias.py`、`docs/evidence/2026-12-18-topic-alias/` | 已完成 |
| 发布版本与源码分叉 | P2 | 2026-12-09 已发 `0.4.0`：`transport/tls` 真实握手落地，同步 TLS 占位骨架删除（破坏性，故次版本号递增）。`moon.mod` / CHANGELOG / README 中英 / DELIVERY 版本一致，annotated tag `v0.4.0` 指向发布提交。上一版 `0.3.20` 同日发出。 | 后续每轮发版前由 `check-release.ps1` 核对 `moon.mod` / CHANGELOG / README 中英版本一致；未发布改动并入下一版本号后再打 tag 与 publish。 | `moon.mod`；`CHANGELOG.md`；`scripts/check-release.ps1`。 | 已完成 |

## 已完成

### 0.1.x

- 报文编解码、QoS2 状态机、native TCP、阻塞式 client、CI、mooncakes 发布

### 0.2.x

- 出站 QoS1/2 在途追踪 + `replay()`
- `core/` 抽成纯计算连接状态机，浏览器路径由它驱动；native 仍由 `client/` 自持读帧与握手
- `docs/ARCHITECTURE.md`、测试矩阵、手动验证步骤、AI 工具说明

### 0.3.x（2026-10-22）

- `browser/` 高层 API：`connect` / `connect_opts` / `connect_persistent`，`on_connect` / `on_suback` / `on_message`，`subscribe` / `publish` / `disconnect`
- `browser.publish` 支持 QoS0/1/2，QoS1/2 走 `core.publish()`，握手由 `core.feed()` 推进
- `session_present=1` 时重放在途帧；浏览器 demo 实测 connect → suback → publish QoS1 → recv → 强制断开 → 重连
- `docs/demo/` 静态页面 + `scripts/build-demo.ps1` + GitHub Pages
- 架构图换成 SVG/PNG；README 改成浏览器优先，去掉竞品表
- 0.3.1 同步 README / CHANGELOG / `moon.mod`，修复 0.3.0 发布包内 README 仍写 `@0.2.1` 的问题

### 0.3.2（2026-10-22 修复）

- `client.poll_once` 入站 QoS2 不再嵌套阻塞等 PUBREL；PUBREL 由后续 poll 回 PUBCOMP
- 入站 QoS2 按 packet_id 去重（core + client），重复 PUBLISH 不重复派发
- CONNACK 拒绝码不再切 Connected；browser 的 `on_connect` 只在 Accepted 触发
- reconnect 在 `session_present=false` 时清空本地在途；重连前关闭旧 socket，避免 fd 泄漏
- 单次 socket 读加 5 秒超时；PUBLISH topic 按 UTF-8 字节长度校验；`decode_publish` 越界返回 Err
- SUBACK 0x80 返回 Err；`UnknownPacketType` 报真实类型；通配符不匹配 `$SYS`
- browser `disconnect` 不自动重连；发送前检查 `readyState`；subscribe packet_id 与 core 共享

### 当时工程质量基线（0.3.2）

- `moon test --target wasm-gc` 99/99
- `moon test --target native` 124/124
- `moon check --target js --deny-warn` 通过，0 警告
- CI：check + 四后端 build/test + 两个浏览器 demo 构建

### 0.3.3（2026-10-26）

- `client/` 层 `Conn` 接缝 + 脚本化假连接，补 22 条主路径单测（`client_wbtest.mbt` 共 25 条）
- `browser/` 自动重连成功后归零失败计数：原 `MAX_RECONNECT=3` 实为「整页共 3 次」，现为「连续失败最多 3 次」
- 测试数 82/85 → 82/107；README / `docs/ARCHITECTURE.md` 同步

### 0.3.4（2026-11-07）

- `core/` 会话恢复纯计算层、`async/` 非阻塞外观骨架、`browser/` JS 驱动保活 tick
- `client/` 握手等待期不再丢弃插帧 PUBLISH；`protocol/` 收紧 PUBLISH 畸形帧（QoS0 禁 DUP、QoS1/2 packet_id 非零）
- 测试数 wasm-gc 105/105、native 131/131；发布到 mooncakes `Duckweed/moon-mqtt@0.3.4`

### 当时未发布维护（2026-11-09，后续已发版）

- `client/` 补 2 条 QoS2 握手插帧回归用例：等 PUBREC 期间消化入站 QoS1 PUBLISH 并回 PUBACK；等 PUBCOMP 期间消化入站 PUBREL 并回 PUBCOMP；`client_wbtest.mbt` 共 27 条
- 本轮实测 wasm-gc 105/105、native 135/135；`moon check --target js --deny-warn` 0 警告；改动未发版，并入下一个版本号

### 当时未发布维护（2026-11-10，后续已发版）

- `async/AsyncClient::on_transport_close` 清空未落网待发字节，避免重连后与 DUP 重放重复出站；SessionStore 权威重发职责不变
- 补 2 条 `async/` 回归用例（Connected 出站 QoS1 排队；断线清队列且重连仅发新 CONNECT）
- 本轮实测 wasm-gc 107/107、native 137/137；`moon check --target js --deny-warn` 0 警告；改动未发版，并入下一个版本号

### 0.3.18（2026-12-05）

- 完整客户端会话快照覆盖出站 QoS 1/2、入站 QoS 2 去重、已确认订阅和 Packet ID 游标；坏快照按全有或全无语义拒绝。
- `persistence/` 提供四后端通用的版本化 JSON 编解码；`persistence/native/` 提供 Full-sync 临时文件加 rename 的原子文件存储。
- 故障注入验证 rename 前崩溃不会破坏上一份正式快照。
- Native 239/239，JavaScript、Wasm、Wasm-GC 各 187/187；本地 Mosquitto、MQTT.js、Paho 和浏览器 WebSocket 场景继续由 CI 验证。
- 发布至 Mooncakes：`Duckweed/moon-mqtt@0.3.18`。

### 0.3.19（2026-12-07）

- 会话恢复摘要新增 Prometheus exposition 与稳定 JSON，`recovery_records` / `requires_recovery` 可在不读主题与载荷的前提下判断待恢复状态。
- 恢复指标补齐 HELP/TYPE；失败原因按快照解码、出站在途、入站 QoS2、订阅、其它五类计数，标签只取固定枚举 token。
- 新增故障注入回归：packet-id 回绕、QoS 1/2 重传、重复 PUBACK/PUBREC/PUBREL/PUBCOMP、握手各阶段断线、Session Present 差异。
- MQTT 3.1.1 合规加固：严格帧长校验、UTF-8 禁用字符、畸形剩余长度、非法固定头 flags、主题名与过滤器长度边界。
- 固定版本锚点 `protocol/version.mbt`，新增 MQTT 5.0 扩展边界设计稿 `docs/MQTT5_SCOPE.md`（仅设计，未解析 5.0 报文）。
- Native 275/275，JavaScript、Wasm、Wasm-GC 各 219/219。
- 发布至 Mooncakes：`Duckweed/moon-mqtt@0.3.19`。

### 0.4.0（2026-12-09）

- `transport/tls` 子包落地真实 MQTT over TLS：复用工具链 `moonbitlang/core/async/tls`（Windows Schannel / POSIX OpenSSL），完成 TCP 连接 + 握手 + 证书链与主机名/SNI 校验，失败不回落明文。`protocol/`、`session/`、`core/` 零改动，TLS 直接驱动传输无关的 `async.AsyncClient`。
- 删除同步 TLS 占位骨架（`transport.TlsConfig` / `TlsClient` / `connect_tls` 及字节接缝占位）。这些入口从未工作过，删除属破坏性变更，故版本号从 0.3.20 递增到 0.4.0；双向 TLS 的 `cert_file` / `key_file` 预留字段一并删除，不留假装支持的配置项。
- `examples/tls-probe` 七场景 + `scripts/tls/`（证书生成、最小 TLS broker、harness）。本机 Windows/Schannel 实测 `7/7 scenarios passed`，broker 协商 `TLSv1.3 / TLS_AES_256_GCM_SHA384`，正路径走完 CONNECT→CONNACK→SUBSCRIBE/SUBACK→PUBLISH(QoS1)/PUBACK→回声→DISCONNECT。
- CI 新增 `tls-handshake` job（ubuntu + windows 双矩阵，覆盖 OpenSSL 与 Schannel 两个后端）。OpenSSL 侧本机未跑，以 CI 为准。
- 四后端：native 293、wasm 234、wasm-gc 230、js 230，失败 0。
- 仍缺：CLI `--tls` 开关、Mosquitto `mqtts://` 互操作、双向 TLS、OCSP、会话复用。
- 发布至 Mooncakes：`Duckweed/moon-mqtt@0.4.0`。

### 0.3.20（2026-12-09）

- 独立本机 WebSocket 互操作脚本：随机端口 + 临时目录起 Mosquitto WS listener，MQTT.js 双对端 `ws://` 往返；本机实跑 `WEBSOCKET_INTEROP executed=1 ws=1`，已进 CI 单列 `websocket-interop` job。
- TLS 设计稿 `docs/TLS_SCOPE.md` 与 `transport/` 最小骨架：配置结构与字节接缝就位，握手未验证；补 3 条骨架白盒回归，Native 282→285，JS/Wasm/Wasm-GC 各 223。
- 浏览器 E2E harness 默认起本地 Mosquitto WS listener，无头浏览器页面连本地端点；本机 Windows 两轮实测 PASS，公共 EMQX 保留为 `MOON_MQTT_E2E_BROKER=public` 兜底；CI `browser-e2e` job 同步改本地 broker，runner 首跑待推送后确认。
- Ubuntu 22.04.5 云主机装 MoonBit 工具链复跑完整互操作 harness：`MOSQUITTO_INTEROP executed=19 core=10 will=5 recovery=4` PASS（约 50.7s），R2-C 持久化重启普通 Ubuntu 上为绿；信号双用例 `SIGNAL_GRACEFUL_EXIT executed=2 sigterm=1 sigint=1`（SIGINT/SIGTERM 退出码与断连路径一致）、WS `executed=1 ws=1` 同环境复测通过；四后端 native 292/292、其余各 230/230。
- 诊断包 Linux 形态验证：成功路径不落诊断目录；人为制造一次失败后诊断目录五项文件齐全、目录前缀与 CI 上传 glob 对齐，库文件字节数为采集时点口径；人为失败改动跑完即还原、未进提交。
- 受限持久化目录对照探针 `scripts/check_persist_degraded.py`：四种情形（可读写基线 / 目录不可写 / 父目录不可写且目标缺失 / 旧库只读）跑 R2-C 最小流程，记录 broker 行为、db 落盘与字节数、`session_present` 与 fail-fast 覆盖判定；Ubuntu 22.04.5 实测两种写受限路径复现 `session_present=false`，机制与 CI 现象链吻合，强制来源待 runner artifact；四后端 native 292/292、其余各 230/230。
- CLI 优雅退出：`sub --hold` / `will --hold` 收到 SIGTERM / SIGINT 后走完快照落盘与 `DISCONNECT` 再以 0 退出；退出判定抽为纯计算 `core.serve_continue`，新增 `scripts/check_signal_graceful_exit.py` 真链路双信号验收。
- 修复 GitHub runner 上 Mosquitto 持久化互操作的 AppArmor 路径拒绝：受限环境改用策略放行的标准数据目录并以 `mosquitto` 账号启动该独立 broker，普通环境仍用隔离临时目录。
- 本机四后端复测（2026-12-09）：Native 292/292，JavaScript、Wasm、Wasm-GC 各 230/230；`moon check --target all --deny-warn` 与 `moon fmt --check` 均通过。
- 发布至 Mooncakes：`Duckweed/moon-mqtt@0.3.20`。

## 下一阶段（12 月起）

### MQTT 5.0：分阶段 M5.1 → M5.3（M5.1/M5.2 已落地，M5.3 第三、四、五、六、七、八段已落地、其余待补，逐项状态见 [`docs/MQTT5_COVERAGE.md`](docs/MQTT5_COVERAGE.md)）

下列仍未落地的 M5.3 条目在仓库里**没有实现代码**，对外不声明支持，状态一律是**待补（M5.3）**——分阶段里程碑，不是永久不做；M 号定义见上「里程碑编号」。已落地的 M5.1/M5.2 与 M5.3 第一、二、三、四、五、六、七、八段覆盖版本协商、属性长度跳读/透传、0x11、订阅选项、0x0B / 14 条 reason code 白名单、Will Properties 六项白名单、PUBLISH 0x02 Message Expiry Interval、请求/响应属性（0x19/0x1A/0x08/0x09）、PUBLISH 侧 0x01/0x03/0x26 与 Topic Alias Maximum / Topic Alias（0x22/0x23），其余 5.0 属性语义与原因码**仍未支持**。对接顺序与判据见
[`docs/MQTT5_SCOPE.md`](docs/MQTT5_SCOPE.md)，逐属性清单（含“为什么能说未支持”的证据位置）见
[`docs/MQTT5_COVERAGE.md`](docs/MQTT5_COVERAGE.md)。

- [x] 待补（M5.1）：版本协商（CONNECT 级别可配置、CONNACK 原因码判版、`protocol_level_name` 补 5.0）——2026-12-15 完成
- [x] 待补（M5.2）：Properties 框架（属性长度读取 / 跳过 / 透传，不解释具体属性）——2026-12-15 完成
- [x] 待补（M5.3）：reason code 增量白名单（SUBACK 0x00/0x01/0x02、PUBACK/PUBREC 0x10/0x80/0x83/0x87/0x97、DISCONNECT 0x00/0x8B/0x8D/0x93/0x9C/0x9D，共 14 条；未知码保留原始数值、分类 Unknown、不猜名字）——2026-12-16 随 0.7.5 完成（按实际链路增长，不是 5.0 全量表）
- 待补（M5.3）：其余 5.0 原因码（PUBACK / PUBREC / PUBREL / PUBCOMP / SUBACK / UNSUBACK / CONNACK 的完整表；全量一次性铺开永久不做）
- [x] 待补（M5.3）：Session Expiry Interval（0x11）——2026-12-16 随 0.7.3 完成
- 待补（M5.3）：Receive Maximum、Maximum Packet Size
- [x] 待补（M5.3）：Subscription Identifier（0x0B）——2026-12-16 随 0.7.5 完成（SUBSCRIBE 携带 → PUBLISH 回传解码；同 id 合并支持到协议层按线上顺序保留、示例接受服务端 1 份或 2 份）
- [x] 待补（M5.3）：Will Properties 六项白名单（Will Delay Interval 0x18、Payload Format Indicator 0x01、Content Type 0x03、Response Topic 0x08、Correlation Data 0x09、User Property 0x26）与 Will Delay 真实 Mosquitto 2.1.4 验证——2026-12-16 随 0.7.6 完成（白名单外原样不猜；Mosquitto 2.1.4 整秒量化现象见证据 README）
- 待补（M5.3）：Reason String、Request Problem Information 与其余报文（CONNECT/CONNACK/SUBSCRIBE/PUBACK 等）的 User Property
- 待补（M5.3）：Assigned Client Identifier、Server Keep Alive、Authentication Method / Data 等认证类属性、AUTH 报文
- [x] 待补（M5.3）：Message Expiry Interval（0x02，PUBLISH 侧）——2026-12-17 随 0.7.7 完成（PUBLISH 属性写入/读取暴露、本地过期判定辅助；真实 Mosquitto 2.1.4 属性读写，broker 端过期丢弃未构造）
- [x] 待补（M5.3）：请求/响应属性（CONNECT 0x19 Request Response Information、CONNACK 0x1A Response Information、PUBLISH 0x08 Response Topic 与 0x09 Correlation Data）——2026-12-17 随 0.7.8 完成（白盒 18 条 + 真实 Mosquitto 2.1.4 转发 0x08/0x09 原样到达；broker 不下发 0x1A 已如实记录）
- [x] 待补（M5.3）：PUBLISH 侧 Payload Format Indicator（0x01）、Content Type（0x03）与 User Property（0x26，可重复保序）——2026-12-18 随 0.7.9 完成（白盒 13 条 + 真实 Mosquitto 2.1.4 转发三项原样到达与 5 条 User Property 顺序保持；Will Properties 侧已于 0.7.6 完成）
- [x] 待补（M5.3）：Topic Alias Maximum（0x22）与 Topic Alias（0x23）——2026-12-18 随 0.7.10 完成（白盒 13 条 + 真实 Mosquitto 2.1.4 双向别名与主题名还原；非法场景未向真实 broker 构造）
- [x] 待补（M5.3）：Subscription Options（No Local / Retain As Published / Retain Handling）——2026-12-16 随 0.7.4 完成（No Local 仅编码，语义由对端处理）
- 待补（M5.3）：Shared Subscription（`$share/<group>/<topic>`）
- 待补（M5.3）：5.0 路径的 QoS2（3.1.1 既有 QoS2 保持不变）

- [x] TLS 收尾：CLI `--tls` / `--mtls` 开关已补（**M6 完成**，2026-12-14 真链路 `CLI_TLS executed=8 passed=8 failed=0`，证据 `docs/evidence/2026-12-14-cli-tls/`；握手失败只报错、不回落明文，harness 用首字节 0x16 断言）；双向 TLS 库 API 已随 0.5.0 发布（**M7 完成**）；与 Mosquitto 的 `mqtts://` 互操作已在 `main` 跑通（`scripts/check_mosquitto_tls_interop.py` 四个用例中 **3 个是真实服务端互操作**，私钥不匹配那支是本地即拒、不计入；证据 `docs/evidence/mosquitto-tls-interop.md`）。剩余：OCSP 与 TLS 会话复用本仓无实现、也未排期；CLI 层的 `--snapshot` 与 TLS 互斥（没有快照接缝）。
- [x] Will message 的端到端测试（异常断链 QoS1/QoS0 retained/QoS2 均由真实 broker 投递给独立订阅者）。
- [x] 会话快照、版本化 JSON 与 Native 原子文件落盘；恢复路径覆盖 QoS 1/2、入站去重、订阅和 Packet ID。
- [x] 真实 broker 崩溃/重启的端到端场景：客户端进程在 QoS2 PUBREC 后退出、重启加载文件快照对重发 DUP PUBLISH 去重（R3-A）；`persistence true` broker 重启后从落盘会话恢复并送达排队 QoS1/QoS2（R2-C）。
- [x] 本机独立 WebSocket broker harness：Mosquitto `protocol websockets` listener + MQTT.js 双对端 `ws://` 往返（`scripts/check_websocket_interop.py`），本机已验证，已接入 CI（`websocket-interop` job）。
- [x] 浏览器 E2E harness 改走本地 Mosquitto WS 端点（本机 Windows 实测 PASS），移除浏览器链路对公共 EMQX 的默认依赖；CI `browser-e2e` job 同步改为本地 broker，runner 首跑待推送后确认；公共 EMQX 仅保留兜底开关。
- [x] 会话保存、恢复、重放的延迟和内存基线：`examples/bench-session` 测 `save_atomic`（含 `sync=Full` + rename）、`load_client`（读 + JSON 解码 + MQTT 语义校验）与 64 条在途帧重放，每块 200 样本、单进程无网络，并读进程峰值 RSS。本机 5 轮（debug 构建、64 条在途、24534 B 快照）中位区间：写入 **1.84～2.19 ms**、读取+校验 **1.37～1.41 ms**、重放 **109～170 µs**（每帧 1.7～2.7 µs）、峰值 RSS **6996～7192 KiB**；文档 `docs/SESSION_BASELINE.md`，日志 `docs/evidence/2026-12-14-session-baseline/01-bench-session.log`。**与成熟客户端的可复现对照未做**：MQTT.js 自带的 `mqtt.Store()` 是内存实现、Paho Python 明说不落盘、Paho C 的落盘路径本机未构建也未核实，因此只给本库绝对值，不写跨实现比较。
- [x] 异步 / 回调封装（保持 native 阻塞式 API 不变，另起一层）：`async/` 的 `AsyncClient` + 待发/事件队列已接上真实异步 IO 运行时——`transport/tls`、`transport/mtls` 用 `@socket.Tcp` 读写，`examples/tls-probe`、`examples/mtls-probe` 用 `@async.with_timeout_opt` 套每轮超时（2026-12 实测 7/7 与 5/5）。明文 native 路径继续用阻塞 `transport/`，不在本项范围。
- [ ] 浏览器 demo 增加手动 publish 输入框（当前是 SUBACK 后自动发一条）

## 不做

- native `client/` 不做后台自动重连循环：调用方在 `poll_loop` 失败后自己调 `reconnect()`，避免黑盒
  - 浏览器 `browser/` 是高层的，内置最多 3 次、每次间隔 1 秒的自动重连
- native 不做异步 / 回调 IO：保持阻塞式，定位是 CLI 与边缘遥测
- **永久不做**：MQTT 5.0 的全量 reason code 一次性铺开（先把 3.1.1 打透）。5.0 的其余部分按 M5.1 → M5.3 分阶段做，见上「里程碑编号」。
- **永久不做**：MQTT 5.0 的全量属性一次性铺开（与全量 reason code 同理，只按白名单逐项接入）。

## 2026-12-08 runner 持久化修复补充

run `48055739632` 已把强制来源坐实为 AppArmor：runner 对 `RUNNER_TEMP` 的 DAC 写探针成功，Mosquitto profile 仍拒绝该目录的 `mosquitto.db.new`；策略仅放行 `/var/lib/mosquitto/mosquitto.db{,.new}`。当前实现改为：受限环境使用该精确路径并以 `mosquitto` 账号运行 R2-C broker，普通环境继续使用隔离临时目录。已有数据库会触发拒绝覆盖；清理只删除场景创建的两个固定文件并恢复目录 mode。状态：本地静态与 MoonBit 全目标回归完成，等待推送后的 GitHub runner 最终确认。

## 历史 bug 修复

- `set_session_store` 缺 `-> Unit`（wasm-gc 宽松没报，native 严格报）
- `qos != AtMostOnce` 不能直接比较 enum variant（要 match）
- `Array[Bool]` workaround 是因为 struct 字段不可变
- JS FFI 边界从 `Array[Int]` 改成 `FixedArray[Int]`，消除 3 条弃用警告


