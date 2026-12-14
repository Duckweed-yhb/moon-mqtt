# TLS 与双向 TLS（mTLS）

本仓有两条 TLS 路径，对端认证的强度不同，后端也不同。两份证据分别写在本文件与
`docs/PERFORMANCE_BASELINE.md`，结论都以能指到实现文件、自动测试或真实链路为准。

| 路径 | 包 | 对端认证 | TLS 后端 | 目标 |
| --- | --- | --- | --- | --- |
| 服务端认证 TLS | `transport/tls` | 校验 broker 证书链与主机名/SNI | 工具链 `moonbitlang/core/async/tls`（Windows Schannel / POSIX OpenSSL） | `native` / `wasm` |
| 双向 TLS | `transport/mtls` | 上面全部 + 向 broker 出示客户端证书，由 broker 校验链 | 纯 MoonBit `moonbitstack/moontls`（TLS 1.3 / 1.2 状态机） | `native` / `wasm` |

`protocol/`、`session/`、`core/` 两条路径都不改：加密只存在于 socket 边界，上层继续只看
明文 MQTT 字节，字节接缝仍是全仓统一的 `Array[Int32]`。

## 为什么 mTLS 要另起一条路径

工具链 TLS 的客户端入口没有「注入客户端证书」这个参数。`moon version` = 0.1.20261126
上实测到的签名是：

```
pub async fn[Inner : BinaryReader + BinaryWriter] Tls::client(
  Inner, host? : String, sni? : Bool, require_shutdown? : Bool, trust? : TrustedRoot) -> Self
```

`TrustedRoot` 只有 `CustomPemFile` / `NoVerification` / `SystemRoot` 三个构造子，全部是
「信任谁」，没有「我是谁」。也就是说：用这条路径能做到「确认对面是它自称的那台 broker」，
做不到「让 broker 确认我是谁」。双向认证因此改由 `moonbitstack/moontls` 驱动——它是
sans-IO 的 TLS 状态机（`take` / `receive` / `read` / `write`），客户端配置里有
`cert : Array[Bytes]` 与 `cert_key : PrivateKey`，服务端的 `certificate_request` 能被正常应答。

代价是引入了依赖：`moonbitstack/moontls@0.10.5`、`moonbitstack/mooncred@0.8.2`（X.509 与
PEM）、`moonbitstack/moonseed@0.2.2`（系统熵源），见 `moon.mod`。这不是「自研密码学」，
方向与 `docs/TLS_SCOPE.md` 一贯的取舍一致：密码学交给被审过的实现，本仓只做配置语义、
字节接缝和 MQTT 侧的接线。

## transport/mtls 的公开 API

```moonbit
// 校验 broker 的受信根；不给就受信根为空（fail-closed，不会退化成不校验）
let config = @mtls.MtlsConfig::new("broker.example.com", 8883)
  .with_ca("ca.pem")
  .with_client_identity("client.pem", "client-key.pem")   // 客户端证书链 + 私钥

let conn = @mtls.connect_mtls(config)   // async，Err 表示连接/握手/校验失败，不回落明文
conn.write(bytes)                        // Array[Int32]，每项 0-255
conn.read_some(4096)                     // 按 max 截断；对端关闭返回空数组
conn.tls_version()                       // "TLSv1.3" / "TLSv1.2" / ...
conn.close()
```

加载不是「把两个文件读进来」就算完：`ClientIdentity::from_pem` / `ClientIdentity::load`
在发出任何字节之前就校验私钥是不是叶子证书对应的那把（`@x509.Cert::spki.holds`）。
只配证书或只配私钥、证书链为空、PEM 坏掉，都以 `Err` 返回。

### TLS 1.3 下的时序：握手成功 ≠ 对端接受了你

TLS 1.3 的客户端在收到服务端 Finished 时握手就完成了，`is_connected()` 立刻为真；
而 broker 对客户端证书的判决（`certificate_required` / `unknown_ca`）是以 alert 记
录的形式**后到**的。所以正确用法是「连上之后第一次读写才是判决」：

- `connect_mtls` 返回 `Err`：握手期就失败（例如不受信的服务端证书、TCP 不可达）；
- `connect_mtls` 返回 `Ok`、第一次读返回 `Err`：broker 拒了客户端证书，错误文本里带
  alert 名字（`certificate_required`、`unknown_ca` 等）；
- 第一次读拿到明文：对端接受了这条连接。

`examples/mtls-probe` 的三条失败路径就是按这个模型断言的，不把「握手返回 Ok」当成功。

## 三条失败路径与断言

| 失败路径 | 触发方式 | 断言位置 | 本机实测输出 |
| --- | --- | --- | --- |
| 客户端证书缺失 | 配置不给 `with_client_identity`，broker 要求客户端证书 | `examples/mtls-probe` 的 `missing-client-cert`；broker 日志 | `mtls: 读取失败: certificate_required`；broker 记 `PEER_DID_NOT_RETURN_A_CERTIFICATE` |
| 私钥与证书不匹配 | `ClientIdentity::load(cert, other_key)` | `transport/mtls/mtls_wbtest.mbt` 白盒 + 探针的 `mismatched-key` | `mtls: 私钥与证书不匹配`（未发出任何字节） |
| 对端拒绝不受信客户端证书 | 客户端出示另一条自签 CA 签发的证书，broker 只信任测试 CA | `examples/mtls-probe` 的 `untrusted-client-cert`；broker 日志 | `mtls: 读取失败: unknown_ca`；broker 记 `CERTIFICATE_VERIFY_FAILED: unable to get local issuer certificate` |

另加两个场景，用来证明这条路径上没有「降级」：`good-client-cert` 走完
CONNECT → CONNACK → SUBSCRIBE/SUBACK → PUBLISH(QoS1)/PUBACK → 回声，`untrusted-server-ca`
（客户端拿错 CA）在握手期被拒。

## 本机实测（2026-12-11，Windows / Schannel 侧无 TLS 依赖）

```
python scripts/tls/run_mtls_probe.py
```

```
PASS good-client-cert :: handshake TLSv1.3 + CONNECT/CONNACK + SUBSCRIBE/SUBACK + PUBLISH/PUBACK + echo
REJECT missing-client-cert :: mtls: 读取失败: certificate_required
REJECT untrusted-client-cert :: mtls: 读取失败: unknown_ca
REJECT mismatched-key :: mtls: 私钥与证书不匹配
REJECT untrusted-server-ca :: mtls: 握手失败: unknown_ca
mtls-probe: 5/5 scenarios passed
MTLS_PROBE executed=5 passed=5
```

broker 侧（Python `ssl`，OpenSSL）同一轮日志：

```
handshake ok: version=TLSv1.3 cipher=TLS_AES_256_GCM_SHA384 client=commonName=moon-mqtt-client
handshake rejected: SSLError: [SSL: PEER_DID_NOT_RETURN_A_CERTIFICATE] peer did not return a certificate
handshake rejected: SSLCertVerificationError: [SSL: CERTIFICATE_VERIFY_FAILED] certificate verify failed: unable to get local issuer certificate
handshake rejected: SSLError: [SSL: TLSV1_ALERT_UNKNOWN_CA] tlsv1 alert unknown ca
```

harness 断言的不只是客户端自报：成功握手必须**恰好一次**、必须带着
`CN=moon-mqtt-client`、必须是 TLSv1.3，两条拒绝必须分别命中 broker 侧的
「没给证书」与「链不受信」原因。客户端连不上 broker 只会得到 `mtls: 连接失败`，
不会被算成拒绝。

## 可复现性：证书从哪来

`scripts/tls/make_certs.py` 现场生成全部材料，写进 `scripts/tls/generated/`
（`.gitignore` 已排除，不入库）：

- 测试 CA：`ca.pem` / `ca-key.pem`；
- 服务端证书四套：`good`（SAN 含 IP + DNS localhost）、`self`（自签）、`mismatch`
  （SAN 只有 DNS localhost）、`expired`；
- 客户端凭据：`client.pem` / `client-key.pem`（测试 CA 签发，EKU 只有 clientAuth）、
  `client-other-key.pem`（与 client.pem 不是一对的私钥）、`rogue-ca.pem` 及其签发的
  `rogue-client.pem` / `rogue-client-key.pem`（不受 broker 信任的链）。

clone 下来执行 `python scripts/tls/run_mtls_probe.py` 即可复现，不依赖任何本机已有的
证书文件。`transport/mtls/testdata/` 里另存了一份客户端证书、私钥、CA 与服务端证书，
只供 `moon test` 使用（`moon test` 环境没有 Python），它们是自签测试材料，不对应任何
真实服务，也没有保密价值。注意本仓自 `0.4.0` 之后有注册表依赖（`moonbitstack/moontls` 等），
干净环境里第一次构建前要先跑 `moon update` 同步索引，否则 `moon check` / `moon run` 会在
依赖解析阶段失败——CI 里每个构建 job 都显式加了这一步。

## 真实 broker 互操作：Mosquitto `mqtts` + 双向 TLS（2026-12-13）

本文件只写细节与证据；「库 API / 示例程序 / CLI 开关」的三层边界定义在 README 的
「TLS 的三层说法」一节，这里不另写一种说法。

前面的验收用的是本仓自写的 Python TLS broker；本节是**真实 broker**：Mosquitto 2.1.4
的 `mqtts` 监听 + `require_certificate true`，对端是 Mosquitto 的 OpenSSL 实现。

跑法（仓根目录，本机需装 mosquitto 与 python `cryptography`）：

```sh
python scripts/check_mosquitto_tls_interop.py
```

harness 自己用 `scripts/tls/make_certs.py` 生成自签 CA / 服务端证书 / 客户端证书 /
不受信 CA 链，写一份只开 `listener <port>` 的 mosquitto 配置，然后分四次调用
`examples/mtls-interop`（参数走环境变量，退出码 0 成功 / 3 连接或握手失败 / 5 超时）：

| 用例 | 结果 | 对端（mosquitto 日志） |
| --- | --- | --- |
| `ok`（CA + 客户端证书） | CONNECT/CONNACK → SUBSCRIBE/SUBACK → PUBLISH(QoS1)/PUBACK → 收到回声，`TLSv1.3` | `negotiated TLSv1.3 cipher TLS_AES_256_GCM_SHA384` |
| `missing-client-cert` | `ERROR mtls: 读取失败: certificate_required` | `peer did not return a certificate` |
| `mismatched-key` | `ERROR mtls: 私钥与证书不匹配`（本地就拒绝，没有连上去） | — |
| `untrusted-client-cert` | `ERROR mtls: 读取失败: unknown_ca` | `certificate verify failed` |

摘要行：`MOSQUITTO_TLS_INTEROP executed=4 ok=1 missing=1 mismatch=1 untrusted=1`。
**4 个用例里只有 3 个是真实服务端互操作**（`ok` / `missing-client-cert` / `untrusted-client-cert`），
`mismatched-key` 在客户端加载私钥时就失败、根本没连出去，因此**不计入互操作证据**。
完整日志（含 mosquitto 自己的逐条记录）存在
[`docs/evidence/mosquitto-tls-interop.md`](./evidence/mosquitto-tls-interop.md)，每次跑都会重写。

判定口径：探针用**退出码**分类（不靠猜文本），harness 再核对 broker 侧日志里的
三种不同原因（协商成功 / 没给证书 / 链不受信），两侧都成立才算过；TCP 层连不上会被
单独判失败，不会被算成「证书被拒」。

CI：`mqtts mutual TLS with Mosquitto` job（ubuntu-latest）装 mosquitto 后跑同一条命令，证书现场生成，
不依赖本机材料。首次通过是 run **49110570538**（提交 `1cab121`），摘要行
`MOSQUITTO_TLS_INTEROP executed=4 ok=1 missing=1 mismatch=1 untrusted=1`。
中间修过三处环境差异，都记在这个 job 的 commit 里：配置不能放 `/tmp`（Ubuntu 的 mosquitto 带
AppArmor 描述文件，只放行 `/etc/mosquitto/**`）、Linux 改走 `log_dest stdout` 后 `wait_port`
要同时盯两份日志、以及 Ubuntu 自带 mosquitto 2.0.x 不逐连接记协商版本（版本断言改为弱断言，
真正硬的是两条拒绝原因）。

## 回归覆盖

- `transport/mtls/mtls_wbtest.mbt`：7 条白盒，覆盖证书/私钥加载成功、私钥与证书不匹配、
  证书链为空、私钥无法解析、配置 builder 语义。进 `moon test`，不需要 broker，
  `native` 与 `wasm` 两个后端各跑一遍。
- `examples/mtls-probe` + `scripts/tls/run_mtls_probe.py`：五个真实链路场景，见上。

## CI 证据

2026-12-11 的几轮 CI（同一份 workflow，提交见每行）：

| job 名 | 最后一次 success 的 run id | 覆盖的后端/路径 |
| --- | --- | --- |
| `TLS handshake (ubuntu-latest)` | 48799294542（提交 `c393e40`） | OpenSSL 后端，`7/7` |
| `TLS handshake (windows-latest)` | 48794442060（提交 `417352c`） | Schannel 后端，`7/7` |
| `mTLS handshake (ubuntu-latest)` | 48799294542（提交 `c393e40`） | OpenSSL 上的 Python broker，`5/5` |
| `mTLS handshake (windows-latest)` | 48794442060（提交 `417352c`） | Windows 上的 Python broker，`5/5` |
| `build & test (ubuntu-latest)` | 48799294542（提交 `c393e40`） | 四后端构建与测试 |
| `build & test (windows-latest)` | 48794442060（提交 `417352c`） | 四后端构建与测试 |
| `local Mosquitto interoperability` | 48796979774（提交 `9df9e90`） | 19 场景互操作 |
| `mqtts mutual TLS with Mosquitto` | 49110570538（提交 `1cab121`） | 真实 broker 的 mqtts 双向 TLS：4 用例中 3 个为服务端互操作 |

run `48794442060` 是十个作业里九个 success 的一轮（当时 `local Mosquitto interoperability`
因为 10 分钟超时被取消，随后把该作业的超时改到 15 分钟并在后续 run 中转绿）。

**2026-12-11 当天后续的 Windows 作业状态**：`48796979774` 与 `48799294542` 两轮里，三个
Windows 作业都卡在 `Setup MoonBit`（已加重试与 30 秒间隔，两次尝试都失败），而同轮 ubuntu
作业全绿。这是 `hustcer/setup-moonbit@v1` 拉工具链的外部失败，与本仓代码无关；本文的 Windows
证据因此引用两次尝试都成功的那一轮 `48794442060`。

关于「job 结论 = success」能推出什么：两个 harness 在场景数不足、失败路径没被拒、或 broker
侧日志缺少对应拒绝原因时都以非零退出码结束，所以 success 等价于「本轮 `7/7` 与 `5/5`
全部命中」。裸的探针打印行需要认证才能下载作业日志，本机没有 `gh`，因此这里引用的是公开的
job 结论，而不是摘录的日志文本。

本机只跑过 Windows（Schannel 与 moontls 两条），**Linux / macOS 的 OpenSSL 后端本机未跑，
以 CI 为准**；这一条不改口。

## 仍然没做

- **CLI 的 `--tls` / `--mtls` 开关**：已支持（**M6 完成**，随 0.6.0 发布）——`cmd/moon-mqtt`
  的 `pub` / `sub` / `will` 都能走 TLS，真链路 `CLI_TLS executed=8 passed=8 failed=0`，
  证据 `docs/evidence/2026-12-14-cli-tls/`。仍未覆盖的是它与 Mosquitto `mqtts://` 端点的
  互操作（未验证）、`will --tls` 与 `sub --hold --tls` 未进证据、验收脚本未串进 CI。
- **与 Mosquitto 的 `mqtts://` 互操作的范围**：2026-12-13 已跑通（见上节）——4 个用例中
  3 个是真实服务端互操作，私钥不匹配那支是客户端本地即拒、不计入。覆盖仍窄：一次一跳往返
  加三条失败路径，Mosquitto 侧更完整的订阅与会话语义没有覆盖。
- **OCSP、吊销检查、会话复用、密码套件白名单**：均未做，交给各后端的默认行为。
- **客户端证书的私钥口令**：`mooncrypt` 提供 `PrivateKey::pem_encrypted`，但本仓没有
  暴露带口令的加载入口，加密私钥当前会以「无法解析」失败。
- **客户端证书轮换与热加载**：每次 `connect_mtls` 重新读文件，没有缓存或监视。
