# tag、Release 与仓库 About 的对齐

本文记录 tag 与 GitHub Releases 的对应关系、缺口，以及补齐时该用的正文。**正文以
`CHANGELOG.md` 对应条目为准**，不改写、不追加未发生的变更。

## tag 清单（`git for-each-ref refs/tags`，2026-12-11 实测）

| tag | 类型 | 指向提交 | 在 origin | GitHub Release |
| --- | --- | --- | --- | --- |
| `v0.1.0` | lightweight | 4a8cfc2 | 是 | 有（`v0.1.0: initial release`） |
| `v0.3.3` | lightweight | 1520b57 | 是 | **无** |
| `v0.3.4` | annotated | 78bd526 | 是 | 有，**标题为空** |
| `v0.3.5` | lightweight | 26119b3 | **否** | 无（tag 未推送） |
| `v0.3.15` | annotated | 3c5a968 | **否** | 无（tag 未推送） |
| `v0.3.16` | annotated | c54b234 | **否** | 无（tag 未推送） |
| `v0.3.19` | annotated | de44584 | 是 | 有 |
| `v0.3.20` | annotated | a9b0972 | 是 | 有 |
| `v0.4.0` | annotated | 136bddc | 是 | 有 |

`v0.3.5` / `v0.3.15` / `v0.3.16` 只存在于本地：`git ls-remote --tags origin` 里没有它们，
Releases 页自然也没有。本轮**不补推这三个 tag**（推送 tag 属于发版动作，不在本任务范围），
它们留在本地作为历史标记；要发布时先确认 `CHANGELOG.md` 有对应段再推。

## 缺口：`v0.3.3`

origin 上有 `v0.3.3`（1520b57），Releases 页没有对应条目。补一条，标题与正文取
`CHANGELOG.md` 的 `## [0.3.3] - 2026-10-26` 段：

- 标题：`v0.3.3 — client 层 Conn 接缝与 22 条主路径单测、浏览器重连计数修正`
- 正文：

```markdown
## 新增

- `client/` 层引入 `Conn` 接缝（`impl Conn for @transport.TcpClient` 转发原实现）与脚本化假连接，补 22 条主路径单测：CONNECT/CONNACK 各分支、QoS0/1/2 发布握手、SUBACK、poll 派发与 QoS2 去重、自动心跳、断开、分帧上下限；`client_wbtest.mbt` 共 25 条。对外签名不变。

## 修复

- `browser/` 自动重连成功后没有归零失败计数，`MAX_RECONNECT=3` 实际退化为「整个页面生命周期总共 3 次」；`onopen` 先记录是否重连再归零，语义改为「连续失败最多 3 次」，`docs/demo/browser-demo.js` 同步重建。

## 变更

- 测试数 82/85 → 82/107；README / ROADMAP / `docs/ARCHITECTURE.md` 同步口径。
- 版本 0.3.2 → 0.3.3。
```

顺带把 `v0.3.4` 的空标题补上（条目已存在，只是没写标题），标题取同一段的口径：
`v0.3.4 — 会话恢复纯计算层、异步外观与浏览器保活`。

## 为什么本轮没有直接补

本机没有 `gh`（`gh.exe` 不在 PATH，常见安装目录也不存在），也没有 `GITHUB_TOKEN` /
`GH_TOKEN`，OpenSeek 侧未连接 GitHub 连接器。创建 Release 与修改仓库 About 都是
GitHub 元数据写入，必须有认证才能做，所以这两步**未执行**，留成下面可直接复制的命令。
`git push` 走的是本机已有的仓库凭据，不受影响。

## 待执行的命令（有认证的环境）

```sh
# 1. 补 v0.3.3 的 Release（正文用上面的 markdown）
gh release create v0.3.3 --repo Duckweed-yhb/moon-mqtt \
  --title "v0.3.3 — client 层 Conn 接缝与 22 条主路径单测、浏览器重连计数修正" \
  --notes-file docs/release-notes/v0.3.3.md

# 2. 补 v0.3.4 的空标题
gh release edit v0.3.4 --repo Duckweed-yhb/moon-mqtt \
  --title "v0.3.4 — 会话恢复纯计算层、异步外观与浏览器保活"

# 3. 仓库 About 补 TLS 能力（一句话，不贴 README 摘要）
gh api -X PATCH repos/Duckweed-yhb/moon-mqtt \
  -f description="MoonBit 的 MQTT 3.1.1 客户端：QoS 0/1/2 与会话恢复、Native TCP 与浏览器 WebSocket、TCP/TLS/双向 TLS 三条传输、四后端可测的协议状态机。"
```

第 3 条的句子也是 `moon.mod` 的 `description` 与 README 首段应当对齐的口径：一句话说清
「有 TLS，而且双向 TLS 也在里面」，不列举细节。

## 校验方式

有认证后按这个顺序核对，三步都要过：

```sh
gh release list --repo Duckweed-yhb/moon-mqtt        # 每个 origin 上的 tag 都有条目
gh api repos/Duckweed-yhb/moon-mqtt --jq .description # About 里出现「双向 TLS」
git ls-remote --tags origin                           # tag 集合没变（本轮不推新 tag）
```
