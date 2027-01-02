# MQTT 3.1.1 interoperability matrix

The matrix separates automated wire-level evidence from API claims. Run the local row with:

```bash
python scripts/check_mosquitto_interop.py
```

| Peer / path | CONNECT | QoS 1 | QoS 2 exact-once flow | `+` wildcard | retained delivery | Will | Automation |
|---|---:|---:|---:|---:|---:|---:|---|
| Mosquitto CLI + local Mosquitto broker, native TCP | ✅ | ✅ bidirectional | core/session tests | ✅ | ✅ | — | CI, local and hermetic |
| MQTT.js 5.16.1 + local Mosquitto broker, native TCP | ✅ | ✅ bidirectional | ✅ bidirectional | — | — | — | CI, local and hermetic |
| Eclipse Paho 2.1.0 + local Mosquitto broker, native TCP | ✅ | ✅ bidirectional | ✅ Paho → MoonBit | — | — | ✅ subscriber | CI, local and hermetic |
| Will message, MoonBit client → local Mosquitto → Paho subscriber | ✅ | ✅ abnormal drop, QoS 1, QoS 0 retained and QoS 2 | — | — | ✅ retains across a new subscription (`retain=1`) | ✅ abnormal drop / retained / clean suppress / no-will / QoS2 end-to-end | CI, local and hermetic |
| Persistent session, MoonBit client ↔ local Mosquitto, native TCP | ✅ | ✅ queued QoS1 redelivered after abnormal drop + reconnect | ✅ queued QoS2 redelivered; cross-process snapshot dedup after PUBREC crash; persistence-on broker restart | — | — | — | ✅ `session_present=1`; broker restart without persistence degrades to `session_present=0`; `persistence true` restart restores `session_present=1` | CI, local and hermetic |
| Scripted Python peer, native TCP | ✅ | ✅ bidirectional | ✅ reconnect/replay | protocol tests | n/a | n/a | CI, loopback; also checks EOF and IPv6 |
| Headless browser WebSocket, local Mosquitto broker (`ws://`, random loopback port; public EMQX kept as `MOON_MQTT_E2E_BROKER=public` fallback) | ✅ | ✅ round trip | page self-check | topic used by test | n/a | n/a | CI `browser-e2e` job; local Windows verified against Mosquitto 2.1.4 |
| MQTT.js 5.16.1 + local Mosquitto broker, WebSocket (`ws://`, random loopback port) | ✅ | ✅ QoS 1 round trip between two peers | — | — | — | — | CI `websocket-interop` job; local Windows and Ubuntu 22.04 verified |

MQTT.js and Eclipse Paho are both design/behaviour references and automated tested peers. The matrix intentionally distinguishes complete bidirectional QoS 2 evidence from one-way evidence. MQTT 5.0 is staged and partially implemented: M5.1 version negotiation, M5.2 Properties framework and M5.3 items 1–16 have landed (explicit level-5 codecs/state machines for the listed properties, 5.0 QoS 2 handshake, UNSUBSCRIBE/UNSUBACK and AUTH), the remaining M5.3 items are pending, and only "the full 5.0 reason-code set in one go" and "the full 5.0 property set in one go" are Never (see the README "MQTT 5.0 boundary" and `docs/MQTT5_COVERAGE.md`). High-level clients still speak 3.1.1. DISCONNECT 5.0 full semantics (M5.3 item 16, 0.7.26) is verified against real Mosquitto 2.1.4 with four profiles (`E0 00`, `E0 01 04`, `E0 07 00 05 11 0000001E`, `E0 1B 00 19 ...`) and a local TCP wire capture asserting the exact client-to-broker frames, `MQTT5_DISCONNECT executed=65 passed=65 skipped=0 failed=0`, evidence `docs/evidence/2027-01-02-mqtt5-disconnect/`. The capture proxy is a local transparent forwarder to the real broker, not a stub peer; broker-internal recording or execution of reason codes/properties is not observable (the example prints a BOUNDARY line and no claim is made). AUTH (0xF0) is implemented only at explicit 5.0 codec/state-machine entry points: real Mosquitto 2.1.4 by default rejects CONNECT 0x15/0x16 with CONNACK 0x8C, and the full AUTH 0x18/0x19/0x00 exchange is verified only with a test fixture (not an interoperable peer); authentication algorithms and broker plugins are out of scope for this library. TLS is real: `transport/tls` completes genuine handshakes with certificate chain, hostname and SNI validation (7/7 scenarios against a local Python TLS broker), and mutual TLS also runs against a real broker — Mosquitto `mqtts` with `require_certificate true`. That harness has four cases, but only **three are real server-side interop** (trusted client certificate, missing certificate rejected with `certificate_required`, untrusted CA rejected with `unknown_ca`); the fourth (mismatched private key) is rejected client-side before any handshake and is therefore **not** interop evidence. See `scripts/check_mosquitto_tls_interop.py` and `docs/evidence/mosquitto-tls-interop.md`. The CLI `--tls` / `--mtls` switches shipped in 0.6.0 (M6 completed; `CLI_TLS executed=8 passed=8 failed=0`, evidence `docs/evidence/2026-12-14-cli-tls/`) — see `docs/TLS_SCOPE.md`.

The Will row covers five harness cases: (a1) the client process is killed without DISCONNECT and the broker publishes the Will with matching topic, QoS, payload and non-retained flag; (a2) a retained Will reaches the subscriber with the retain flag set; (b) a clean DISCONNECT suppresses the Will; (c) a client that configured no Will produces none; (d) a QoS 2 abnormal-drop Will reaches a QoS 2 subscriber end to end with QoS 2 preserved.

The persistent-session row covers four harness cases. In R2-A the persistent client drops abnormally against a live broker; Paho publishes QoS1/QoS2 while it is offline, and reconnecting with the same client id reports `session_present=1` and receives the queued messages. In R2-B the broker is killed and relaunched without disk persistence; the client reconnects with `session_present=0`, resubscribes, and receives a fresh probe. Mosquitto keeps sessions in memory unless `persistence true` is configured, so R2-B verifies the degraded reconnect path only — it does not claim broker-side session recovery across a restart. In R3-A the client answers PUBREC for an inbound QoS2 PUBLISH, exits before PUBREL, and reloads its on-disk session snapshot on restart; the broker's redelivered DUP PUBLISH is not dispatched a second time, the handshake converges, and the restored dedup set clears after PUBREL. In R2-C a separate broker runs with `persistence true` on an isolated directory and port; after the broker is restarted, the same client id reconnects with `session_present=1` and receives the queued QoS1/QoS2 messages from `mosquitto.db`.

The local Mosquitto job deliberately uses a fresh broker in Mosquitto 2.x local-only mode and a random loopback port. It therefore tests the client rather than depending on a public service or machine-wide broker state. The CLI accepts `--qos 0|1|2`; QoS 1 remains the backward-compatible default. The `sub` and `will` commands accept `--no-clean`, `--hold`, and `--client-id`; `sub` additionally accepts `--snapshot PATH` to load a session snapshot at startup and save it on exit; `will` additionally accepts `--will-qos` and `--will-retain`.

The harness records every executed scenario once and fails if the count or category split drifts from the expected baseline (19 scenarios: 10 core, 5 Will, 4 recovery); a duplicate or missing scenario exits non-zero. The summary also carries `skipped=N` for scenarios downgraded on environment capability; skipped scenarios are not counted as executed or as PASS, and a downgraded run exits non-zero. Its final line `MOSQUITTO_INTEROP executed=19 core=10 will=5 recovery=4` is grepped by CI, so the run log shows coverage directly instead of only a bare PASS. The broker endpoint is overridable through `MOON_MQTT_BROKER_HOST` (default `127.0.0.1`) and `MOON_MQTT_BROKER_PORT` (default a random free port); the MQTT.js peer reads the host from the same environment variable. No absolute machine paths are used.

Two platform details are handled explicitly rather than left to chance. Stopping a long-running CLI: the CLI now installs graceful exit for exit signals, so POSIX `terminate()` (SIGTERM) makes the serve loop finish its snapshot write and send `DISCONNECT` before exiting 0; the harness still keeps a SIGKILL escalation for a process that has not exited inside its wait window, and the abnormal-drop recovery scenario deliberately uses SIGKILL/TerminateProcess so the broker is not told about a clean disconnect. Windows `terminate()` is `TerminateProcess` and exits immediately, so a SIGTERM-only harness looks green locally and stalls on Linux. Persistence directories: the broker writes `mosquitto.db` under `persistence_location`, and the Windows build cannot open such a path when it contains non-ASCII characters. The failure is silent — a restart reports `session_present=false` instead of the broker refusing to start — so the harness keeps interop artifacts in the system temp directory, refuses a non-ASCII base and names `MOON_MQTT_INTEROP_TMP` as the override, and decodes broker logs as UTF-8 with replacement to keep the reader thread alive on non-UTF-8 console output. Both cases were reproduced and fixed against Ubuntu 22.04 (mosquitto 2.0.11) as well as Windows; the Ubuntu run reports the same 19-scenario summary.

A third platform detail is AppArmor. On the `ubuntu-latest` runner the `mosquitto` package ships an AppArmor profile that only lets the broker read its own policy directories (`/etc/mosquitto`) and write `/var/lib/mosquitto`. Configuration and persistence data under `/tmp` therefore fail with `Error: Unable to open config file /tmp/.../mosquitto.conf` and exit code 3, which is how both CI jobs went red: eighteen scenarios passed, and the disk-persistence scenario died while starting its second broker. The first fix assumed the profile was always named `/etc/apparmor.d/usr.sbin.mosquitto` and went red again with the config still under `/tmp`; the profile file name varies by release (`usr.sbin.mosquitto` on 24.04, `mosquitto` on 26.04, absent on 22.04). Detection is now empirical instead of name-based: scan `/etc/apparmor.d` for `*mosquitto*`, and if nothing matches, start the broker once against a throwaway `/tmp` config and treat an exit-3 `Unable to open config file` as "restricted". A restricted broker with a non-interactive `sudo` gets its config written to `/etc/mosquitto` (root-owned, mode 644; the broker still runs unprivileged) and its persistence directory created under `/var/lib/mosquitto` as a user-owned subdirectory, both removed afterwards. On machines without the profile — Windows, and Ubuntu 22.04 as packaged — nothing changes and the temp directory is still used. Each run prints one line, `broker config path: policy dirs|temp dir (sudo=..., apparmor profiles=...)`, so the chosen path is visible in CI logs. A second runner round then passed the WebSocket job (config read from `/etc/mosquitto`) but still failed the main job: the disk-persistence broker restarted and reported `session_present=false`, i.e. `mosquitto.db` was never written. Two fixes follow: the persistence directory owner now falls back to the uid's real user name instead of the literal `root` (a `run:` step does not guarantee `USER`, and a root-owned `700` directory leaves the unprivileged broker unable to create the database), and the scenario asserts that `mosquitto.db` exists before restarting the broker, raising with the broker log tail instead of degrading silently to `session_present=false`. Verified on Ubuntu: forcing the restricted path (`MOON_MQTT_APPMARMOR=force`) still yields 19/19 and leaves `/etc/mosquitto` and `/var/lib/mosquitto` clean; `config_rejected()` was also checked against a deliberately unreadable config to confirm it recognises the real failure instead of guessing.

Graceful exit has its own real-link check, `scripts/check_signal_graceful_exit.py`: it starts a local Mosquitto, holds a `sub --hold` native client, and runs two independent cases — one delivering POSIX SIGTERM, one delivering POSIX SIGINT, each against its own broker. Each case asserts two things from the broker's `-v` log and the exit status — an explicit `Received DISCONNECT from moon-sig-graceful` line (a bare drop only logs `closed its connection`) and exit code 0. On Linux the summary is `SIGNAL_GRACEFUL_EXIT executed=2 sigterm=1 sigint=1`. The runtime's global cancellation mask covers SIGINT, SIGTERM and SIGHUP, and the product layer routes both signals through the same cancellation branch; the script now proves that branch with a real SIGINT link instead of inferring it from SIGTERM. In the Ubuntu 22.04 run the two cases behaved identically: exit code 0 and an explicit DISCONNECT on both, with no divergence in exit code or disconnect path. On non-POSIX platforms the script skips with `skipped`: Windows `TerminateProcess` delivers no signal, and the agent/CI environments redirect stdin/stdout with no attached real console, so `CTRL_C_EVENT` cannot be stably injected into the child process group; the real-console Ctrl+C graceful-disconnect path has not been verified locally.

A separate script, `scripts/check_websocket_interop.py`, starts an independent Mosquitto `protocol websockets` listener on a random loopback port and round-trips one QoS 1 message between two MQTT.js peers over `ws://`, covering connect, subscribe, publish, receive, and disconnect. Its summary line is `WEBSOCKET_INTEROP executed=1 ws=1`. It deliberately does not share the main harness's count contract, so adding or removing a WS case cannot drift the 19-scenario baseline. The MQTT.js peer selects scheme through `MOON_MQTT_URL_SCHEME` (`mqtt` by default; `ws` for this script), leaving the native-TCP peer path unchanged. CI runs it in a dedicated `websocket-interop` job. The runner's mosquitto build does compile websockets support; the first red run of that job was the AppArmor restriction described above, not a missing feature, so the listener config now follows the same placement rule as the main harness. The same round trip passes on Windows (Mosquitto 2.1.4), on Ubuntu 22.04 (mosquitto 2.0.11, both temp-dir and forced `/etc/mosquitto` paths). The headless browser page over a local WS endpoint is covered separately by `scripts/check_browser_e2e.py`, which starts its own Mosquitto WS listener and passes locally on Windows; public EMQX remains only the `MOON_MQTT_E2E_BROKER=public` fallback.

### Linux 复现记录（2026-12-08，本轮实测）

在一台 Ubuntu 22.04.5 LTS（kernel 6.6.95，x86_64）云主机上独立复跑完整 harness，环境：mosquitto `2.0.11-1ubuntu1.2`，MoonBit `moon 0.1.20261207`，Node `v22.23.4`，Python `3.12.11`，paho-mqtt `2.1.0`，MQTT.js `5.16.1`。该主机无 AppArmor 内核支持（`/sys/kernel/security/apparmor` 不存在，`/etc/apparmor.d` 无 mosquitto 策略），broker 配置走临时目录路径。

本轮在该环境实测得到：

- 主 harness：`MOSQUITTO_INTEROP executed=19 core=10 will=5 recovery=4`，PASS，耗时约 60s；含持久化重启场景 R2-C（独立 `persistence true` broker 重启后 `session_present=1` 并送达排队 QoS1/QoS2），普通 Ubuntu 上为绿。
- 信号优雅退出：`SIGNAL_GRACEFUL_EXIT executed=1 sigterm=1`，broker 收到显式 `Received DISCONNECT from moon-sig-graceful`，退出码 0。
- 本地 WS 往返：`WEBSOCKET_INTEROP executed=1 ws=1`。
- 四后端测试：native `292/292`，js / wasm / wasm-gc 各 `230/230`；`moon fmt --check` 与四后端 `moon check --deny-warn` 通过。

普通 Ubuntu 22.04 上 persist 场景保持通过，与「CI 红点由 runner 专属受限环境触发」的判断一致；根因仍待下一次推送后的 runner 失败 artifact 取证。说明：本次 Linux 检出点为 `1d3208a`（origin/main），本地尚未推送的诊断 harness 增补与浏览器 E2E 本地端点改动不在该检出内。

### Linux 第二轮实测（2026-12-08，信号双用例 + 诊断包形态）

同一台 Ubuntu 22.04.5 LTS（kernel 6.6.95.bck.4-rc5-amd64，x86_64）云主机，mosquitto `2.0.11-1ubuntu1.2`（含 `mosquitto-clients`），MoonBit `moon 0.1.20261207` / `moonc v1.0.0-rc2+ca74ebe6d`，Node `v22.23.4`，Python `3.12.11`，paho-mqtt `2.1.0`，MQTT.js `5.16.1`。本轮把含诊断化改动的两个 harness 脚本经整包传输到该主机（路径无空格、非 ASCII），sha256 与 Windows 工作树逐字节一致后复测。

- 信号双用例真链路：`SIGNAL_GRACEFUL_EXIT executed=2 sigterm=1 sigint=1`，退出码 0；两条 broker 日志均为 `Received DISCONNECT from moon-sig-graceful`。SIGINT 与 SIGTERM 退出码、断连路径一致，未观察到差异；产品层同一取消分支覆盖两类信号的判断由此得到真链路证明。
- 主 harness 成功路径：`MOSQUITTO_INTEROP executed=19 core=10 will=5 recovery=4`，PASS，耗时 50.7s；R2-C 持久化重启为绿。成功路径下临时目录未生成任何 `moon-mqtt-interop-diag-*` 诊断目录。
- 诊断包 Linux 形态（一次性人为失败验证，未提交该改动）：临时把 R2-C 期望串 `session_present=true` 改为 `session_present=zzz` 制造失败，跑完立即还原脚本，sha256 回到改动前值。失败后两个诊断目录分别在「重连观察超时」分支与外层 `except` 兜底分支落盘，每个目录五项文件齐全：`facts.txt`、`config.conf`、`persist_dir_listing.txt`、`old_broker.log`、`new_broker.log`。`facts.txt` 含前后 broker PID、旧 broker 退出码、库文件存在性与采集时点字节数、目录清单、配置原文、重启后目录清单、等待窗口观察到的客户端行；目录前缀 `moon-mqtt-interop-diag-`，默认基目录为系统临时目录（可用 `MOON_MQTT_INTEROP_DIAG` 覆盖），与 CI 失败 artifact 上传 glob `/tmp/moon-mqtt-interop-diag-*` 对齐。
- 字节数口径说明：诊断包记录的 `mosquitto.db` 字节数是采集时点的 `stat().st_size`。本次人为失败现场记录为 429 字节；第二次 broker 启动后的 autosave 重写/压缩使最终落盘文件为 154 字节，这是 mosquitto 后续压缩所致，不是采集统计错误。诊断包用于定位「库文件有没有写、写在哪、日志怎么说」，不把采集时点字节数当作最终校验和。
- Windows 侧复跑：脚本在非 POSIX 平台按预期 skip，`SIGNAL_GRACEFUL_EXIT skipped=1 reason=windows-no-console-ctrlc`，退出码 0；四后端 native `292/292`，js / wasm / wasm-gc 各 `230/230`，`moon fmt --check` 与 `moon check` / `moon check --target js --deny-warn` 通过。

### Linux 第三轮实测（2026-12-08，受限持久化目录四种对照模拟）

同一台 Ubuntu 22.04.5 LTS（kernel 6.6.95.bck.4-rc5-amd64，x86_64）云主机，mosquitto `2.0.11-1ubuntu1.2`，MoonBit `moon 0.1.20261207`，Python `3.12.11`，paho-mqtt `2.1.0`。主机无 AppArmor 内核支持（`/sys/kernel/security/apparmor` 不存在）。本轮用独立探针 `scripts/check_persist_degraded.py` 跑 R2-C 最小流程：持久客户端离线 → 排队 QoS1/QoS2 → 关停 broker → 重启 → 同 id 重连，分别放在四种受控目录条件下，记录 broker 启动、db 落盘与字节数、退出码、`session_present`、排队送达条数与日志错误尾行。

| 用例 | 目录条件 | 关停后 db | broker1 退出码 | `session_present` | 排队送达 | broker 行为 |
|---|---|---|---:|---|---:|---|
| `rw-baseline` | 目录可读写（基线） | 369 B | 0 | true | 2 | 正常保存、重启读库恢复 |
| `dir-not-writable` | 目录存在，`chmod 500`，属主仍为当前用户 | 无（0 B） | 0 | false | 0 | 日志 `Error saving in-memory database ...mosquitto.db.new for writing` / `Error: Permission denied`；不退出、不拒服，静默以内存态继续 |
| `missing-parent-ro` | 目标目录缺失，父目录 `chmod 500` 不可写 | 无（0 B） | 0 | false | 0 | 日志 `Error: No such file or directory`；同样不退出、静默以内存态继续 |
| `existing-db-ro-file` | 旧库 root 拥有、`444`，目录粘滞位 `1755` | 369 B | 0 | true | 2 | 读到旧库正常复用；日志尾行未浮现写回错误 |

两种写受限情形下，mosquitto 既不拒绝启动也不退出；保存失败只出现在 `-v` 日志里，进程继续以内存会话运行，重启后会话丢失，同 id 重连报 `session_present=0`、排队消息一条未送达。这与 CI 红点的现象链吻合：持久化写路径被拒 → broker 静默降级为内存持久化 → 重启丢会话 → 重连 `session_present=false`。

口径边界：本主机无 AppArmor，模拟的是 Unix 权限拒绝，不能证明 runner 上的拒绝具体来自 AppArmor 策略还是目录属主/uid 不匹配；强制来源仍待下一次推送后的 runner 失败 artifact（broker `-v` 内部日志、库文件读写拒绝记录）取证。本轮不宣称 CI 红点已修复，也未放宽 `session_present=true` 断言。

fail-fast 覆盖判定：`e451aa5` 在首次关停之后、重启之前断言 `mosquitto.db` 存在，缺失则把 broker 日志尾带进 `RuntimeError`。据此对照——`dir-not-writable`、`missing-parent-ro` 两类被覆盖（db 缺失即抛错）；`existing-db-ro-file` 为 n/a；「db 存在但二次启动读库失败」的假设分支本轮未触发，现有 fail-fast 仍覆盖不到。探针面向 POSIX（`chmod` 与可选 `sudo`），Windows 上不适用。

### Linux 第四轮实测（2026-12-08，runner 注解实证 + 换目录主修法）

复核侧在 CI run `48044434676`（sha `7f60615`）取到本 job 的 broker 内部日志注解：

> `Error saving in-memory database, unable to open /var/lib/mosquitto/moon-mqtt-persist-4081-1796727309922//mosquitto.db.new for writing.` / `Error: Permission denied.`

由此坐实：broker 真的尝试写库，失败点是临时文件 `mosquitto.db.new` 的创建/写入被拒（EACCES）；不是没触发落盘，也不是版本回归。runner broker 为 2.0.22，本地 Ubuntu 22.04 为 2.0.11，普通环境本地绿与 runner 红可以同时成立。

本轮改动口径：

- 持久化目录选址改到 `RUNNER_TEMP`（未设置时退路 `/tmp/moon-mqtt-persist-<pid>-<ts>`），不再建在 `/var/lib/mosquitto` 下；一次绕开包默认 `0750 mosquitto:mosquitto`（other 无 x，runner 用户无法遍历父目录）与 AppArmor 路径规则两个雷，且不对共享系统目录做 `sudo chmod`。配置里 `persistence_location` 去掉尾斜杠，避免注解路径出现 `//mosquitto.db.new` 双斜杠。
- `ensure_traversal()` / `verify_writable()` / `sandbox_path_rules()` 保留为判据工具，执行顺序固定为：准备目录 → `ensure_traversal()` → `verify_writable()`（与 broker 同 uid 试写探针）→ 启动 broker。探针通过/失败各打一行：`persist-probe writable=true uid=... dir=...`；失败行带 errno 文本与祖先目录 mode 列表，形如 `persist-probe writable=false uid=1234 dir=... error=Permission denied (EACCES) ancestors: ...`。判据：探针可写而 broker 仍写不进，只能归因 LSM；探针与 broker 都写不进才是目录权限问题。
- fail-fast 补第二分支：库文件存在但二次启动打不开/不可读/损坏时抛出，异常带具体路径 + errno 文本（形如 `Permission denied (EACCES): <path>`）。该分支与「库根本没写成」（首次关停后 db 缺失）分支判据、异常文本分开，互不吞掉。
- 启动前探测不可写时，R2-C 走显式降级：`R2-C skipped=1 reason=persist-path-not-writable`；`skipped` 单列计数，不计入 executed 与通过数，降级退出非 0，不标 PASS。摘要行追加 `skipped=N` 字段，正常路径仍匹配 CI 的 `MOSQUITTO_INTEROP executed=19 core=10 will=5 recovery=4` 子串断言。

VM 复测（Ubuntu 22.04.5，mosquitto 2.0.11，无 AppArmor）：

- 主 harness：`MOSQUITTO_INTEROP executed=19 core=10 will=5 recovery=4 skipped=0`，PASS。
- 探针与环境诊断实测行：
  - `persist-probe writable=true uid=1234 dir=/tmp/moon-mqtt-persist-1115-1796729216436`
  - `persist diag: uid=1234 gid=1234 dir=/tmp/moon-mqtt-persist-1115-1796729216436 mode=0o700 access=rwx parent=/tmp mode=0o1777 access=rwx apparmor=kernel=no apparmor=unknown`
- 受限目录模拟（子目录 `chmod 500`）：`persist-probe writable=false uid=1234 dir=... error=Permission denied (EACCES) ancestors: ...`；`sandbox_path_rules()` 在无策略主机摘出 `none`。
- 纯函数单测 `scripts/test_persist_db_check.py` 8 条：Windows 2 条 POSIX-only 跳过，VM 8/8 通过。

### GitHub runner AppArmor 精确路径修复（2026-12-08）

后续 run `48055739632` 给出了决定性证据：`RUNNER_TEMP` 下目录为 uid/gid 1001、mode 0700，runner 写探针成功；Mosquitto 进程却处于 `mosquitto (enforce)`，策略摘录只允许 `/var/lib/mosquitto/mosquitto.db` 与 `.new`，broker 写 runner 临时目录的 `mosquitto.db.new` 仍被 EACCES 拒绝。因此“换到 runner 临时目录”只能排除 DAC，不能绕过 LSM。

当前修复按环境分流：普通系统继续用隔离临时目录；检测到受限 profile 时，R2-C 使用策略精确放行的 `/var/lib/mosquitto/mosquitto.db`，并通过 `sudo -u mosquitto` 让独立 broker 与包目录属主一致。场景启动前若 `mosquitto.db` 或 `.new` 已存在则拒绝执行，避免覆盖系统/用户数据；场景结束只删除这两个由测试创建的文件并恢复目录 mode，不递归删除 `/var/lib/mosquitto`。协议断言没有降级：仍要求首次关停生成数据库、重启后 `session_present=true` 且 QoS1/QoS2 排队消息完整送达。

最终口径：run `48055739632` 已区分 DAC 与 LSM，强制来源不再是未决项；当前代码修复仍需推送后的新 runner run 作为最终通过证据。本轮未把降级标成 PASS，也未放宽 `session_present=true` 断言。

## Performance regression baseline

`python scripts/check_codec_baseline.py` builds first, then measures 20,000 encode/decode round trips with a 1 KiB QoS 1 PUBLISH. CI uses a deliberately broad eight-second ceiling to detect accidental quadratic regressions on shared runners. The script prints elapsed time and throughput, but those machine-dependent numbers are not presented as a comparison with MQTT.js or Paho.
