# 会话快照与恢复

`moon-mqtt` 把 MQTT 会话状态与存储介质分开：核心只生成和校验快照，应用决定写入 JSON、SQLite、KV 或设备 NVRAM。这样 Native、JavaScript、Wasm 与 Wasm-GC 共用相同的 QoS 恢复语义。

需要记录恢复证据时，可调用 `@persistence.summarize(snapshot).to_log_line()`。日志只包含 packet-id 游标和出站在途、入站 QoS 2、订阅数量，不包含主题、过滤器或 payload，适合设备启动日志与监控面板。

## 快照内容

`ClientCore::snapshot_session()` 返回 `ClientSessionSnapshot`，包含：

- `next_id`：下一次 packet identifier 分配游标；
- `outbound`：出站 QoS 1/2 报文和握手阶段；
- `inbound_qos2`：已经投递、尚待 PUBREL 的入站 packet identifier；
- `subscriptions`：broker 已确认的 topic filter 与 QoS。

`InflightWire` 的 `stage()` 与 `wire()`、`SubscriptionWire` 的 `topic()` 与 `qos()` 都是稳定的存储边界。数组 getter 返回防御性拷贝，外部序列化代码不会意外改写核心状态。

官方 JSON 适配器位于 `persistence/`：

```moonbit
let text = @persistence.encode_json(core.snapshot_session())
let snapshot = @persistence.decode_json(text).unwrap()
let restored = @core.ClientCore::restore_session(connect_opts, snapshot).unwrap()
```

JSON 顶层带 `format` 版本号；解析器拒绝重复键和未知版本，避免新旧程序静默误读状态。

Native 应用还可使用官方原子文件适配器：

```moonbit
@native.save_atomic("device-a.session.json", core.snapshot_session())
let snapshot = @native.load("device-a.session.json").unwrap()
```

适配器把新内容以 `Full` 同步级别写入同目录临时文件，完成后再 rename 替换正式文件。测试通过“留下截断临时文件但不 rename”模拟崩溃，确认旧正式快照仍能完整恢复。它保证文件内容替换的原子性；需要跨断电保证目录项持久化的部署，仍应按目标文件系统补充目录同步或使用事务数据库。

阻塞式 `MqttClient`（`client/`，Native）在同一快照结构上提供接缝：

- `session_snapshot()`：从在途表、入站 QoS2 去重集与本地订阅表导出 `ClientSessionSnapshot`；
- `restore_session_snapshot(snapshot)`：复用 `SessionStore::restore` 与同样的 packet-id / 过滤器 / QoS 校验恢复，回调置空；
- `attach_handler_local(filter, qos, handler)`：只在本地注册表接回回调，不发送 SUBSCRIBE，供持久会话重启后挂回 broker 已保留的过滤器；
- `persistence/native.load_if_exists(path)`：文件不存在返回 `None`，存在则解码并做 JSON 层校验，坏文件仍以 `Err` 返回。

CLI `sub --snapshot <path>` 把这条链路接通：启动时加载并恢复快照，服务循环每轮与退出前落盘，重启后携带入站 QoS2 去重集继续去重。

## 建议保存时机

在这些状态变化之后覆盖写入同一个客户端会话记录：

1. QoS 1/2 PUBLISH 发出后；
2. 收到 PUBACK、PUBREC、PUBCOMP 后；
3. 首次收到入站 QoS 2 PUBLISH 或收到对应 PUBREL 后；
4. SUBACK 确认订阅或 UNSUBSCRIBE 生效后；
5. transport 关闭、应用退出或设备准备休眠前。

生产环境应使用临时文件加原子替换，或数据库事务，避免只写入半份快照。

## 恢复流程

1. 从外部存储解码四组字段，构造 `ClientSessionSnapshot::new(...)`；
2. 调用 `ClientCore::restore_session(connect_opts, snapshot)`；
3. 连接 broker，并读取 CONNACK：
   - `session_present = 1`：发送 `replay_bytes()` 里的报文；
   - `session_present = 0`：调用 `reset_session()`，不要重放旧在途报文，并用订阅列表重新订阅；
4. 每次状态推进后重新保存快照。

恢复采用全有或全无校验：损坏的 PUBLISH、握手阶段与 QoS 不匹配、越界或重复 packet identifier、非法或重复 topic filter、非法订阅 QoS 都会返回 `Err`。调用方应隔离坏记录并建立新会话，不应忽略错误继续重放。

## 测试证据

`core/session_snapshot_test.mbt` 覆盖完整往返、DUP 重放、packet-id 游标续接、跨重启入站 QoS 2 去重、订阅恢复、损坏状态拒绝和数组所有权。所有用例均在 Native、JavaScript、Wasm 与 Wasm-GC 后端运行。
