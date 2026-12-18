# 2026-12-19 浏览器 demo 手动 publish 输入框真实浏览器证据（0.7.14）

本目录记录 `docs/demo/`（源码 `examples/browser-demo/main.mbt` + `docs/demo/index.html`）
在**真实无头 Chrome** 上经本地 Mosquitto WebSocket 端点完成连接、订阅、自动发布、强制
断开、重连、自动重订与**手动 publish 输入框点击**的验收证据。

文件：

| 文件 | 内容 |
| --- | --- |
| [`screenshot.png`](./screenshot.png) | 无头 Chrome 渲染的完整页面截图：手动 publish 输入框（topic/payload/QoS 1/「发布」按钮）、消息列表里的 `sensors/manual`、控制台日志里的 `[demo] manual publish ...` / `[demo] recv topic=sensors/manual` 与底部 `AUTOTEST: PASS` |
| [`autotest-dom.html`](./autotest-dom.html) | 同一次运行的 `--dump-dom` 输出（含 `AUTOTEST: PASS` 与全部 `[OK]` 步骤） |
| [`01-browser-e2e.log`](./01-browser-e2e.log) | `python scripts/check_browser_e2e.py` 的退出码、标准输出与从 DOM 提取的步骤结果 |

## 复现

```sh
# 脚本自己起本地 Mosquitto WebSocket listener + HTTP 服务 + 无头 Chrome，
# 并要求 AUTOTEST PASS、手动发布输入步骤与手动发布回声步骤都在 DOM 里。
MOON_MQTT_E2E_DUMP_DOM=.../autotest-dom.html \
MOON_MQTT_E2E_SCREENSHOT=.../screenshot.png \
python scripts/check_browser_e2e.py
```

本机实测输出：

```text
browser E2E: PASS (local 127.0.0.1:54797; connect, subscribe, publish, reconnect, resubscribe, manual publish input)
```

DOM 里的步骤结果：

```text
[OK] connect + subscribe
[OK] receive PUBLISH — 1 msg(s)
[OK] force disconnect
[OK] reconnect
[OK] resubscribe after reconnect — 2 suback(s)
[OK] manual publish input — clicked publish button
[OK] receive manual publish — sensors/manual
AUTOTEST: PASS
```

## 顺带修掉的浏览器链路问题（真实浏览器暴露的）

- `browser/browser.mbt` 的 JS 胶水此前把 `Array[Int32]` 当普通 JS 数组传/取：
  - `ws.onmessage` 传 `arr` 给 `browser_on_message`，而 MoonBit JS 后端 `Array` 是
    `{buf, len}`，`core.feed` 读 `bytes.len/bytes.buf` 直接失败；现改为传
    `{buf: arr, len: arr.length}`。
  - 重连时 `browser_reconnect_bytes()` 返回 `{buf, len}` 而 `onopen` 读 `.length`；
    现统一按两种表示取长度与缓冲。
  - `open_ws_ffi` 在 `let keepAliveTimer` 声明前调用 `stopKeepAlive()`，TDZ
    `ReferenceError` 会让连接根本起不来；已把调用移到声明之后。
- 浏览器 demo 在 Mosquitto 2.1.4 的 WS listener 下直接 `ws.close()` 会停在 CLOSING
  （该 broker 不回 WebSocket close frame），「强制断开」改为先发送 MQTT `DISCONNECT`
  `[0xE0, 0x00]` 让 broker 关 TCP，再 `ws.close()`，`onclose` 随后正常触发 1 秒重连。
- `scripts/check_browser_e2e.py` 此前用 `--virtual-time-budget=60000` 把计时器快进完就
  退出，WebSocket 的 CONNACK 来不及处理就 dump；且仅检查字面量 `"AUTOTEST: PASS"`
  （页面脚本源码里自带该字符串）导致无论页面成功失败都算过。现改为用一张延迟 9 秒的
  1x1 图片把 load 事件拖住、真实时间跑完自检，并检查 DOM 结果块 `>AUTOTEST: PASS</div>`
  与两个手动发布 `[OK]` 步骤；本地 Mosquitto 发现也支持 Windows 常见安装路径。
- `examples/browser-demo/main.mbt` 新增 `manual_publish(topic, payload, qos)` 与
  `globalThis.moonDemoPublish` JS hook（`docs/demo/index.html` 输入框点击/回车调用）；
  示例里用运行期几乎不成立的分支保住 `manual_publish` 符号，避免 JS 后端 DCE 删掉。
