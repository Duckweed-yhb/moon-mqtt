/// MQTT 高层客户端（阻塞式，native）。
///
/// 用 `protocol`（报文编解码）+ `session`（QoS2 状态机 + 持久会话在途存储）
/// + `transport`（原生 TCP）组装：`connect` → `publish` / `subscribe` /
/// `ping` → `disconnect`。单线程阻塞式，适合 CLI / 边缘遥测上报等确定性场景。
///
/// 会话状态：`store` 是 `Array[SessionStore]` 单元素 workaround。每个
/// publish 都会在 store 里记录在途 QoS1/2 PUBLISH，等 PUBACK/PUBREC/
/// PUBCOMP 后推进状态；断线后调用 `replay_frames()` 可拿到待重放帧序列，
/// 用于实现 clean_session=false 的会话恢复。

///|
/// 单次 socket 读的默认超时（毫秒）。覆盖 CONNACK/PUBACK/PINGRESP 等
/// 同步等待，避免 broker 不回包时永久挂起。
fn read_timeout_ms() -> Int32 {
  5000
}

///|
/// 连接抽象：`client` 只依赖这四个动作，不直接依赖具体 socket 实现。
///
/// 生产路径由 `@transport.TcpClient` 实现（真实 TCP）；单测由
/// `client_wbtest.mbt` 里的脚本化假连接实现，用来驱动 connect / publish /
/// subscribe / poll_once 的完整报文交接，不需要真实 broker。
///
/// 之所以是 `pub`：`MqttClient` 是 pub 类型，它的字段类型不能引用 priv
/// trait。这是内部接缝，不打算让使用者自己实现；对外 API 仍是
/// `connect_opts` / `publish` / `subscribe` / `poll_loop` 这一套。
pub(open) trait Conn {
  fn write(Self, Array[Int32]) -> Result[Unit, String]
  fn read_some(Self, Int32) -> Result[Array[Int32], String]
  fn wait_read(Self, Int32) -> Result[Bool, String]
  fn close(Self) -> Unit
}

///|
impl Conn for @transport.TcpClient with fn write(self, bytes) {
  @transport.TcpClient::write(self, bytes)
}

///|
impl Conn for @transport.TcpClient with fn read_some(self, max) {
  @transport.TcpClient::read_some(self, max)
}

///|
impl Conn for @transport.TcpClient with fn wait_read(self, timeout_ms) {
  @transport.TcpClient::wait_read(self, timeout_ms)
}

///|
impl Conn for @transport.TcpClient with fn close(self) {
  @transport.TcpClient::close(self)
}

///|
/// 一条本地订阅注册：topic filter + 收到 PUBLISH 时的回调。
/// 回调参数是 (topic, payload)，QoS 由入站 PUBLISH 帧自带。
type SubHandler = (String, Array[Int32]) -> Unit

///|
struct SubscriptionReg {
  filter : String
  qos : @protocol.QoS
  handler : SubHandler
}

///|
/// MQTT 客户端。
pub struct MqttClient {
  tcp : &Conn
  host : String
  port : Int32
  opts : @protocol.ConnectPacket
  client_id : String
  keep_alive : Int32
  store : Array[@session.SessionStore]
  /// CONNACK 返回的 session_present 标志（MQTT §3.2.2.3）。
  /// false 表示 broker 上没有保留的会话，本地 inflight 已被清空。
  session_present : Array[Bool]
  /// 本地订阅注册表：poll() 收到 PUBLISH 时按 topic filter 匹配并派发。
  subs : Array[SubscriptionReg]
  /// 上次发出 PINGREQ 至今的毫秒数（用于 poll_loop 自动心跳）。
  last_ping_ms : Array[Int32]
  /// 入站 QoS2 尚未收到 PUBREL 的 packet_id，用于重复 PUBLISH 去重。
  mut inbound_qos2 : Array[Int32]
  /// 读了一半就失败（超时 / 对端关闭）：帧边界已丢，这条连接不能再用。
  /// 继续读只会把后续字节当成报文头解出垃圾。调用方必须重连。
  mut closed : Bool
  mut desynced : Bool
  /// 单次 socket 读的超时（毫秒）。默认 5 秒，可由 connect_opts_with_timeout 覆盖。
  read_timeout_ms : Int32
}

///|
/// 用默认参数连接（keep_alive=60、clean_session=true、无认证）。
pub fn connect(
  host : String,
  port : Int32,
  client_id : String,
) -> Result[MqttClient, String] {
  connect_opts(host, port, @protocol.ConnectPacket::new(client_id))
}

///|
/// 用自定义 CONNECT 参数连接，握手 CONNACK 通过后返回已连接客户端。
/// 任何失败路径都会关闭已建立的 TCP 连接，避免 fd 泄漏。
pub fn connect_opts(
  host : String,
  port : Int32,
  pkt : @protocol.ConnectPacket,
) -> Result[MqttClient, String] {
  let tcp = match @transport.connect(host, port) {
    Ok(t) => t
    Err(e) => return Err(e)
  }
  handshake(tcp, host, port, pkt, read_timeout_ms())
}

///|
/// 同 `connect_opts`，但可指定单次 socket 读的超时（毫秒）。
///
/// 默认 5 秒对局域网足够；跨公网、大报文体、或 broker 回包慢的场景需要放宽。
/// `timeout_ms <= 0` 时回退到默认值。
pub fn connect_opts_with_timeout(
  host : String,
  port : Int32,
  pkt : @protocol.ConnectPacket,
  timeout_ms : Int32,
) -> Result[MqttClient, String] {
  let tcp = match @transport.connect(host, port) {
    Ok(t) => t
    Err(e) => return Err(e)
  }
  handshake(tcp, host, port, pkt, timeout_ms)
}

///|
/// 当前连接使用的读超时（毫秒），供调用方核对与日志。
pub fn MqttClient::read_timeout(self : MqttClient) -> Int32 {
  self.read_timeout_ms
}

///|
/// 用外部提供的连接建立客户端：给「自己管传输层」的调用方留的接缝。
///
/// 生产路径是 `connect_opts`（真实 TCP）；这个入口用于 QUIC / 串口 / 进程内
/// 回环等自定义传输，也用于不依赖网络的可跑示例与集成测试。握手语义与
/// `connect_opts` 完全一致（任何失败都会关闭连接）。
pub fn connect_with_conn(
  tcp : &Conn,
  host : String,
  port : Int32,
  pkt : @protocol.ConnectPacket,
) -> Result[MqttClient, String] {
  handshake(tcp, host, port, pkt, read_timeout_ms())
}

///|
/// CONNECT/CONNACK 握手：在已建立的连接上发 CONNECT、等 CONNACK。
///
/// 从 `connect_opts` 抽出来，是为了让单测能注入假连接而不改公开 API；
/// 生产路径仍由 `connect_opts` 用真实 TCP 调进来。任何失败路径都会
/// 关闭连接，避免 fd 泄漏。
fn handshake(
  tcp : &Conn,
  host : String,
  port : Int32,
  pkt : @protocol.ConnectPacket,
  timeout_ms : Int32,
) -> Result[MqttClient, String] {
  // 非正超时回退默认值，避免每次读立刻超时。
  let timeout_ms = if timeout_ms > 0 { timeout_ms } else { read_timeout_ms() }
  // 发 CONNECT
  match tcp.write(@protocol.encode_connect(pkt)) {
    Err(e) => {
      tcp.close()
      return Err(e)
    }
    Ok(_) => ()
  }
  // 读 CONNACK
  let poison = [false]
  let connack = match read_frame(tcp, timeout_ms, poison) {
    Ok(bytes) =>
      match @protocol.decode_packet(bytes) {
        Ok(@protocol.IncomingPacket::Connack(c)) => c
        Ok(_) => {
          tcp.close()
          return Err("expected CONNACK")
        }
        Err(e) => {
          tcp.close()
          return Err(e)
        }
      }
    Err(e) => {
      tcp.close()
      return Err(e)
    }
  }
  match connack.return_code {
    @protocol.ConnectReturnCode::ConnectionAccepted => ()
    code => {
      tcp.close()
      return Err("CONNACK refused: " + return_code_desc(code))
    }
  }
  // MQTT §3.2.2.3：session_present=false 表示 broker 没有保留会话。
  // 首次连接 store 本来就是空；重连场景下调用方应在重连前用
  // set_session_store() 把旧 store 塞回来，再依据 is_session_present()
  // 决定是否 replay()。
  return Ok({
    tcp,
    host,
    port,
    opts: pkt,
    client_id: pkt.client_id,
    keep_alive: pkt.keep_alive,
    read_timeout_ms: timeout_ms,
    store: [@session.SessionStore::new()],
    session_present: [connack.session_present],
    subs: [],
    last_ping_ms: [0],
    inbound_qos2: [],
    closed: false,
    desynced: false,
  })
}

///|
/// 返回上次 CONNACK 的 session_present 标志（MQTT §3.2.2.3）。
/// true = broker 保留了同名 client_id 的会话，可调用 `replay_frames()`
/// 重发在途报文；false = broker 上无保留会话，replay 无意义。
pub fn MqttClient::is_session_present(self : MqttClient) -> Bool {
  return self.session_present[0]
}

///|
/// 替换内部 SessionStore（用于断线重连场景：把旧 client 的 store
/// 快照塞回新建的 client，再依据 `is_session_present()` 决定是否 replay）。
pub fn MqttClient::set_session_store(
  self : MqttClient,
  store : @session.SessionStore,
) -> Unit {
  self.store[0] = store
}

///|
/// 导出当前会话快照：packet-id 游标、出站 QoS1/2 在途、入站 QoS2 去重集、
/// 本地订阅过滤器。快照不绑定文件系统，可交给 persistence 层落盘。
///
/// 回调闭包不可序列化；恢复后调用方需把 handler 重新挂回对应过滤器。
pub fn MqttClient::session_snapshot(
  self : MqttClient,
) -> @core.ClientSessionSnapshot {
  let (next_id, outbound) = self.store[0].snapshot()
  let subscriptions : Array[@core.SubscriptionWire] = []
  for reg in self.subs {
    subscriptions.push(
      @core.SubscriptionWire::new(reg.filter, @protocol.qos_value(reg.qos)),
    )
  }
  return @core.ClientSessionSnapshot::new(
    next_id,
    outbound,
    self.inbound_qos2,
    subscriptions,
  )
}

///|
/// 从快照恢复会话状态：在途表、入站 QoS2 去重集、订阅过滤器。
///
/// 与 `ClientCore::restore_session` 同一套语义校验：packet-id 范围/重复、
/// 在途报文字节、QoS 与阶段一致性、过滤器合法性。回调不随快照恢复，
/// 恢复后用 `attach_handler_local` 把回调接回已保留的过滤器。
pub fn MqttClient::restore_session_snapshot(
  self : MqttClient,
  snapshot : @core.ClientSessionSnapshot,
) -> Result[Unit, String] {
  let store = match
    @session.SessionStore::restore(snapshot.next_id(), snapshot.outbound()) {
    Ok(value) => value
    Err(e) => return Err("outbound: " + e)
  }
  let seen : Map[Int32, Unit] = Map([])
  let inbound : Array[Int32] = []
  for i in 0..<snapshot.inbound_qos2.length() {
    let pid = snapshot.inbound_qos2[i]
    if pid <= 0 || pid > 0xFFFF {
      return Err("inbound_qos2 item " + i.to_string() + ": bad packet id")
    }
    if seen.contains(pid) {
      return Err("inbound_qos2 item " + i.to_string() + ": duplicate packet id")
    }
    seen[pid] = ()
    inbound.push(pid)
  }
  let topics : Map[String, Unit] = Map([])
  let restored_subs : Array[SubscriptionReg] = []
  for i in 0..<snapshot.subscriptions.length() {
    let item = snapshot.subscriptions[i]
    match @protocol.validate_topic_filter(item.topic()) {
      Err(e) => return Err("subscription item " + i.to_string() + ": " + e)
      Ok(_) => ()
    }
    if topics.contains(item.topic()) {
      return Err("subscription item " + i.to_string() + ": duplicate topic")
    }
    let qos = match @protocol.qos_from_int(item.qos()) {
      Some(value) => value
      None => return Err("subscription item " + i.to_string() + ": bad QoS")
    }
    topics[item.topic()] = ()
    restored_subs.push({ filter: item.topic(), qos, handler: fn(_, _) {  }, })
  }
  self.store[0] = store
  self.inbound_qos2 = inbound
  self.subs.clear()
  for reg in restored_subs {
    self.subs.push(reg)
  }
  return Ok(())
}

///|
/// 仅在本地注册表挂回调，不发送 SUBSCRIBE。
///
/// 用于持久会话重启恢复：broker 端订阅已保留，重连后只需把回调接回
/// 本地过滤器；再走 `subscribe_with_handler` 会重复发 SUBSCRIBE。
pub fn MqttClient::attach_handler_local(
  self : MqttClient,
  topic : String,
  qos : @protocol.QoS,
  handler : SubHandler,
) -> Unit {
  for i in 0..<self.subs.length() {
    if self.subs[i].filter == topic {
      self.subs[i] = { filter: topic, qos, handler, }
      return
    }
  }
  self.subs.push({ filter: topic, qos, handler, })
}

///|
/// 发送 PUBLISH。QoS 语义：
/// - QoS0：直发；
/// - QoS1：记录在途 → 发 PUBLISH → 等 PUBACK → 从在途清除；
/// - QoS2：记录在途 → 发 PUBLISH → 等 PUBREC（推进到 WaitPubcomp）→
///   发 PUBREL → 等 PUBCOMP → 从在途清除（exactly-once）。
///
/// 在途报文由 `store` 持久化；断线后 `replay_frames()` 可拿到待重放帧。
pub fn MqttClient::publish(
  self : MqttClient,
  topic : String,
  payload : Array[Int32],
  qos : @protocol.QoS,
) -> Result[Unit, String] {
  if self.closed {
    return Err("connection closed")
  }
  // MQTT §3.3.1-3.3.2：PUBLISH topic 是 UTF-8 字符串，长度 1-65535，
  // 不能含 U+0000。payload 任意长度但 ≤268435455（剩余长度上限）。
  match validate_publish_topic(topic) {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  if payload.length() > 268435455 {
    return Err("publish: payload too large (>256MB)")
  }
  // 用不带 pid 的种子报文让 store 分配并记录在途
  let seed = @protocol.PublishPacket::new(topic, payload, qos, false, false, 0)
  let (s0, pid) = @session.record_outbound(self.store[0], seed)
  self.store[0] = s0
  let need_id = match qos {
    @protocol.QoS::AtMostOnce => false
    _ => true
  }
  if pid == 0 && need_id {
    return Err("out of packet ids")
  }
  let pkt = if pid == 0 { seed } else { seed.with_packet_id(pid) }
  match self.write_frame(@protocol.encode_publish(pkt)) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match qos {
    @protocol.QoS::AtMostOnce => return Ok(())
    @protocol.QoS::AtLeastOnce =>
      match self.read_control() {
        Ok(@protocol.IncomingPacket::Puback(id)) if id == pid => {
          self.store[0] = @session.on_puback(self.store[0], pid)
          Ok(())
        }
        Ok(@protocol.IncomingPacket::Puback(_)) => Err("PUBACK id mismatch")
        Ok(_) => Err("expected PUBACK")
        Err(e) => Err(e)
      }
    @protocol.QoS::ExactlyOnce => {
      match self.read_control() {
        Ok(@protocol.IncomingPacket::Pubrec(id)) if id == pid => {
          let (s1, pubrel) = @session.on_pubrec(self.store[0], pid)
          self.store[0] = s1
          match self.write_frame(pubrel) {
            Err(e) => return Err(e)
            Ok(_) => ()
          }
        }
        Ok(@protocol.IncomingPacket::Pubrec(_)) =>
          return Err("PUBREC id mismatch")
        Ok(_) => return Err("expected PUBREC")
        Err(e) => return Err(e)
      }
      match self.read_control() {
        Ok(@protocol.IncomingPacket::Pubcomp(id)) if id == pid => {
          self.store[0] = @session.on_pubcomp(self.store[0], pid)
          Ok(())
        }
        Ok(@protocol.IncomingPacket::Pubcomp(_)) => Err("PUBCOMP id mismatch")
        Ok(_) => Err("expected PUBCOMP")
        Err(e) => Err(e)
      }
    }
  }
}

///|
/// 订阅一个主题过滤器，等 SUBACK 确认。SUBSCRIBE 的 packet_id 从 store
/// 分配（与 PUBLISH 共享 id 空间），但不入 inflight（同步握手完成即释放）。
pub fn MqttClient::subscribe(
  self : MqttClient,
  topic : String,
  qos : @protocol.QoS,
) -> Result[Unit, String] {
  if self.closed {
    return Err("connection closed")
  }
  // 订阅的是「过滤器」，通配符合法；规则与 publish 的 topic name 不同。
  match @protocol.validate_topic_filter(topic) {
    Ok(_) => ()
    Err(e) => return Err("subscribe: " + e)
  }
  let (s0, pid) = @session.alloc_control_packet_id(self.store[0])
  self.store[0] = s0
  if pid == 0 {
    return Err("out of packet ids")
  }
  let subs = [@protocol.Subscription::new(topic, qos)]
  let pkt = @protocol.SubscribePacket::new(pid, subs)
  match self.write_frame(@protocol.encode_subscribe(pkt)) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match self.read_control() {
    Ok(@protocol.IncomingPacket::Suback(s)) if s.packet_id == pid =>
      if s.all_accepted() {
        Ok(())
      } else {
        Err("SUBACK rejected")
      }
    Ok(@protocol.IncomingPacket::Suback(_)) => Err("SUBACK id mismatch")
    Ok(_) => Err("expected SUBACK")
    Err(e) => Err(e)
  }
}

///|
/// 退订一个主题过滤器，等 UNSUBACK 确认，成功后才删本地 handler。
///
/// 顺序有意如此：先发帧、等确认，再删本地注册表。先删的话 UNSUBACK 失败
/// （或超时）会让本地少了 handler、broker 那头却还在推消息——两边状态不一致，
/// 而且从本地看不出来。
pub fn MqttClient::unsubscribe(
  self : MqttClient,
  topic : String,
) -> Result[Unit, String] {
  if self.closed {
    return Err("connection closed")
  }
  match @protocol.validate_topic_filter(topic) {
    Ok(_) => ()
    Err(e) => return Err("unsubscribe: " + e)
  }
  let (s0, pid) = @session.alloc_control_packet_id(self.store[0])
  self.store[0] = s0
  if pid == 0 {
    return Err("out of packet ids")
  }
  let pkt = @protocol.UnsubscribePacket::new(pid, [topic])
  match self.write_frame(@protocol.encode_unsubscribe(pkt)) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match self.read_control() {
    Ok(@protocol.IncomingPacket::Unsuback(id)) if id == pid => {
      self.forget_handler(topic)
      Ok(())
    }
    Ok(@protocol.IncomingPacket::Unsuback(_)) => Err("UNSUBACK id mismatch")
    Ok(_) => Err("expected UNSUBACK")
    Err(e) => Err(e)
  }
}

///|
/// 从本地注册表删掉某个 filter 的 handler（退订成功后调用）。
fn MqttClient::forget_handler(self : MqttClient, topic : String) -> Unit {
  let kept : Array[SubscriptionReg] = []
  for reg in self.subs {
    if reg.filter != topic {
      kept.push(reg)
    }
  }
  // `subs` 字段本身不可重绑（它是引用语义的数组），原地改写。
  self.subs.clear()
  for reg in kept {
    self.subs.push(reg)
  }
}

///|
/// 新过滤器的回调可在 SUBACK 前收到消息；订阅失败会撤销注册。
/// 更新已有过滤器时，收到成功确认前仍使用原回调。之后调 `poll_once()` 收到匹配的 PUBLISH 时会逐个调用
/// handler(topic, payload)。同一个 filter 重复订阅会覆盖旧 handler。
pub fn MqttClient::subscribe_with_handler(
  self : MqttClient,
  topic : String,
  qos : @protocol.QoS,
  handler : SubHandler,
) -> Result[Unit, String] {
  let reg : SubscriptionReg = { filter: topic, qos, handler, }
  for i in 0..<self.subs.length() {
    if self.subs[i].filter == topic {
      // An existing subscription stays active until its replacement is accepted.
      match self.subscribe(topic, qos) {
        Ok(_) => {
          self.forget_handler(topic)
          self.subs.push(reg)
          return Ok(())
        }
        Err(e) => return Err(e)
      }
    }
  }
  // The first matching PUBLISH may arrive before SUBACK on a new filter.
  self.subs.push(reg)
  match self.subscribe(topic, qos) {
    Ok(_) => Ok(())
    Err(e) => {
      self.forget_handler(topic)
      Err(e)
    }
  }
}

///|
/// 入站 QoS2 去重辅助。
fn pid_contains(pids : Array[Int32], pid : Int32) -> Bool {
  for p in pids {
    if p == pid {
      return true
    }
  }
  return false
}

///|
fn pid_without(pids : Array[Int32], pid : Int32) -> Array[Int32] {
  let kept : Array[Int32] = []
  for p in pids {
    if p != pid {
      kept.push(p)
    }
  }
  return kept
}

///|
/// 派发一条入站 PUBLISH：QoS1/2 先回 ACK，再按本地订阅表调 handler。
///
/// `poll_once` 与同步握手等待共用这一条路径。握手往返期间 broker 完全
/// 可能插业务消息（订阅主题下的推送、别的 QoS 流），把「不是目标报文」
/// 直接当错误返回，等于把这条消息从 socket 里读走丢掉，后续 poll 也补不
/// 回来——这是 10 月轮验收被拒的那条缺陷。
fn MqttClient::dispatch_publish(
  self : MqttClient,
  p : @protocol.PublishPacket,
) -> Result[Unit, String] {
  // QoS1/2 先回 ACK，再调用户回调。QoS2 不在这里等 PUBREL：
  // PUBREL 由 read_control / poll_once 的独立分支回 PUBCOMP，避免插帧丢消息。
  let mut deliver = true
  match p.qos {
    @protocol.QoS::AtLeastOnce =>
      match self.write_frame(@protocol.encode_puback(p.packet_id)) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
    @protocol.QoS::ExactlyOnce => {
      if pid_contains(self.inbound_qos2, p.packet_id) {
        deliver = false
      } else {
        self.inbound_qos2.push(p.packet_id)
      }
      match self.write_frame(@protocol.encode_pubrec(p.packet_id)) {
        Ok(_) => ()
        Err(e) => return Err(e)
      }
    }
    @protocol.QoS::AtMostOnce => ()
  }
  if deliver {
    for reg in self.subs {
      if @protocol.topic_matches(reg.filter, p.topic) {
        (reg.handler)(p.topic, p.payload)
      }
    }
  }
  Ok(())
}

///|
/// 读下一条控制应答报文，途中消化业务 PUBLISH 与入站 PUBREL 握手。
///
/// `publish` 等 PUBACK/PUBREC/PUBCOMP、`subscribe` 等 SUBACK、`ping` 等
/// PINGRESP 都必须走这里：这些同步等待期间到达的 PUBLISH 要照常派发给
/// handler，不能因为「不是期待的目标包」就丢掉。入站 PUBREL 也一并回
/// PUBCOMP，否则双向 QoS2 会在握手途中卡住。
fn MqttClient::read_control(
  self : MqttClient,
) -> Result[@protocol.IncomingPacket, String] {
  let mut result : Result[@protocol.IncomingPacket, String] = Err("unreachable")
  while true {
    let pkt = match self.read_packet() {
      Ok(p) => p
      Err(e) => return Err(e)
    }
    match pkt {
      @protocol.IncomingPacket::Publish(p) => {
        match self.dispatch_publish(p) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
        continue
      }
      @protocol.IncomingPacket::Pubrel(id) => {
        self.inbound_qos2 = pid_without(self.inbound_qos2, id)
        match self.write_frame(@protocol.encode_pubcomp(id)) {
          Ok(_) => ()
          Err(e) => return Err(e)
        }
        continue
      }
      _ => {
        result = Ok(pkt)
        break
      }
    }
  }
  result
}

///|
/// 阻塞读一帧入站报文并派发：
/// - PUBLISH：按 topic filter 匹配本地订阅表，调对应 handler；
///   QoS1/2 的 PUBLISH 会自动回 PUBACK / PUBREC+PUBREL；
/// - PUBACK/PUBREC/PUBCOMP：推进在途 store（publish 同步路径通常已处理，
///   这里兜底）；
/// - PINGRESP/SUBACK/UNSUBACK：静默消化；
/// - PUBREL：兜底静默。
///
/// 返回 `Ok(true)` 表示处理了一帧；`Ok(false)` 表示 timeout_ms 内无数据
/// （调用方可借此检查是否该发 PINGREQ 保活）；`Err` 表示读错误。
pub fn MqttClient::poll_once(
  self : MqttClient,
  timeout_ms : Int32,
) -> Result[Bool, String] {
  if timeout_ms < 0 {
    return Err("poll timeout must be non-negative")
  }
  // 帧边界已丢的连接不许假装「没数据」：否则调用方会一直 poll 下去，
  // 以为只是空闲，实际上每次读出来的都是垃圾。
  if self.desynced {
    return Err(
      "connection desynchronised after a partial read, reconnect required",
    )
  }
  if self.closed {
    return Err("connection closed")
  }
  match self.tcp.wait_read(timeout_ms) {
    Ok(false) => return Ok(false)
    Ok(true) => ()
    Err(e) => return Err(e)
  }
  let pkt = match self.read_packet() {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  match pkt {
    @protocol.IncomingPacket::Publish(p) =>
      match self.dispatch_publish(p) {
        Ok(_) => Ok(true)
        Err(e) => Err(e)
      }
    @protocol.IncomingPacket::Puback(id) => {
      self.store[0] = @session.on_puback(self.store[0], id)
      Ok(true)
    }
    @protocol.IncomingPacket::Pubrec(id) => {
      let (s1, pubrel) = @session.on_pubrec(self.store[0], id)
      self.store[0] = s1
      match self.write_frame(pubrel) {
        Ok(_) => Ok(true)
        Err(e) => Err(e)
      }
    }
    @protocol.IncomingPacket::Pubcomp(id) => {
      self.store[0] = @session.on_pubcomp(self.store[0], id)
      Ok(true)
    }
    @protocol.IncomingPacket::Pubrel(id) => {
      // 入站 QoS2 的第三步：清去重表并回 PUBCOMP。
      self.inbound_qos2 = pid_without(self.inbound_qos2, id)
      match self.write_frame(@protocol.encode_pubcomp(id)) {
        Ok(_) => Ok(true)
        Err(e) => Err(e)
      }
    }
    // SUBACK/UNSUBACK/PINGRESP：同步握手已消化，静默
    @protocol.IncomingPacket::Suback(_) => Ok(true)
    @protocol.IncomingPacket::Unsuback(_) => Ok(true)
    @protocol.IncomingPacket::PingResp => Ok(true)
    // CONNACK 不会在 poll 阶段出现
    @protocol.IncomingPacket::Connack(_) => Ok(true)
  }
}

///|
/// 发送 PINGREQ 并等 PINGRESP（保活）。
pub fn MqttClient::ping(self : MqttClient) -> Result[Unit, String] {
  if self.closed {
    return Err("connection closed")
  }
  match self.write_frame(@protocol.encode_pingreq()) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match self.read_control() {
    Ok(@protocol.IncomingPacket::PingResp) => Ok(())
    Ok(_) => Err("expected PINGRESP")
    Err(e) => Err(e)
  }
}

///|
/// 持续服务循环：连调 `poll_once(timeout_ms)` 共 `rounds` 轮。
///
/// 每轮内部自动心跳：累计等待时长达到 keep_alive 秒时，自动发一次 PINGREQ
/// 并等 PINGRESP。keep_alive=0 表示不发心跳（CONNECT 时已声明）。
///
/// 用法：在主线程里 `client.poll_loop(1000, 1000)` 跑 1000 秒，每
/// 秒 poll 一次；收到 PUBLISH 会在 subscribe_with_handler 注册的回调里
/// 派发。任何读/写错误会立刻返回 Err，调用方据此决定是否 reconnect。
pub fn MqttClient::poll_loop(
  self : MqttClient,
  rounds : Int32,
  timeout_ms : Int32,
) -> Result[Unit, String] {
  if rounds < 0 {
    return Err("poll rounds must be non-negative")
  }
  if timeout_ms < 0 {
    return Err("poll timeout must be non-negative")
  }
  let keep_ms = self.keep_alive * 1000
  let mut remaining = rounds
  while remaining > 0 {
    remaining = remaining - 1
    // 到点先 ping（保证即使没入站数据也能保活）
    if keep_ms > 0 && self.last_ping_ms[0] >= keep_ms {
      match self.ping() {
        Ok(_) => self.last_ping_ms[0] = 0
        Err(e) => return Err(e)
      }
    }
    match self.poll_once(timeout_ms) {
      // 只有「真的等满超时、没有任何入站数据」的轮次才算时间流逝。
      // 一有数据 poll_once 立刻返回，那轮几乎不耗时；把它也按 timeout_ms
      // 累加，会让 busy 连接上的 PINGREQ 提前几倍发出。
      Ok(false) => self.last_ping_ms[0] = self.last_ping_ms[0] + timeout_ms
      Ok(true) => ()
      Err(e) => return Err(e)
    }
  }
  Ok(())
}

///|
/// 断线后重连：用原 host/port/opts 重新 CONNECT，把旧 store 带过去，
/// 再依据新 CONNACK 的 session_present 决定是否 replay 在途帧。
///
/// 返回新连接。调用方应把旧 client 丢弃，用返回的新 client 继续。
/// 典型用法：
/// ```
/// match client.poll_loop(...) {
///   Ok(_) => ()
///   Err(_) => {
///     client = match client.reconnect() {
///       Ok(c) => c
///       Err(e) => panic("reconnect failed: " + e)
///     }
///   }
/// }
/// ```
/// 重连时的会话语义决策（纯计算，便于单测）。
///
/// MQTT §3.1.2.4：`session_present=1` 说明 broker 保留了会话，客户端应重放在途
/// 报文、不必重订；`session_present=0` 说明会话已丢，本地在途要清空、订阅要
/// 重发。把这段判断从 IO 里拆出来，重连路径就不必依赖真实 TCP 才能验证。
pub struct ResumePlan {
  /// 是否清空本地在途与入站 QoS2 去重表。
  reset_session : Bool
  /// 是否重放出站 QoS1/2 在途帧。
  replay : Bool
  /// 是否重发 SUBSCRIBE。
  resubscribe : Bool
}

///|
pub fn plan_resume(session_present : Bool) -> ResumePlan {
  if session_present {
    { reset_session: false, replay: true, resubscribe: false, }
  } else {
    { reset_session: true, replay: false, resubscribe: true, }
  }
}

///|
pub fn MqttClient::reconnect(self : MqttClient) -> Result[MqttClient, String] {
  let old_store = self.store[0]
  let old_subs = self.subs
  let old_inbound = self.inbound_qos2
  // 先关旧 socket，避免每次重连泄漏一个 fd。
  self.close_once()
  let c = match connect_opts(self.host, self.port, self.opts) {
    Ok(c) => c
    Err(e) => return Err(e)
  }
  c.set_session_store(old_store)
  let plan = plan_resume(c.is_session_present())
  // session_present=false 时 broker 已丢会话，本地在途表必须清空，
  // 否则僵尸条目会在下一次重连被当作待重放帧发给 broker。
  if plan.reset_session {
    c.store[0] = @session.SessionStore::new()
    c.inbound_qos2 = []
  }
  if plan.replay {
    // 保留旧客户端的入站 QoS2 去重表：重连后 broker 仍可能重发
    // 已派发、但 PUBREL 还没走完的 PUBLISH；丢掉这张表就会重复派发。
    c.inbound_qos2 = old_inbound
    let frames = c.replay_frames()
    for f in frames {
      match c.write_frame(f) {
        Ok(_) => ()
        Err(e) => return Err("replay write failed: " + e)
      }
    }
  }
  // 把本地订阅表搬过去；回调先恢复，后续 PUBLISH 才有地方派发。
  for reg in old_subs {
    c.subs.push(reg)
  }
  // broker 丢了会话（clean_session=true 或 session_present=false）时，本地
  // 回调还在但 broker 端订阅已经没了，必须重发 SUBSCRIBE，否则重连后一条
  // 消息都收不到。重订帧发出去即可，SUBACK 由后续 poll 消化。
  if plan.resubscribe {
    for reg in old_subs {
      let (s0, pid) = @session.alloc_control_packet_id(c.store[0])
      c.store[0] = s0
      if pid != 0 {
        let sub = @protocol.Subscription::new(reg.filter, reg.qos)
        let pkt = @protocol.SubscribePacket::new(pid, [sub])
        match c.write_frame(@protocol.encode_subscribe(pkt)) {
          Ok(_) => ()
          Err(e) => return Err("resubscribe write failed: " + e)
        }
      }
    }
  }
  Ok(c)
}

///|
/// A transport error can follow a partial write. Discard the socket so the
/// next packet cannot be interpreted as the rest of the interrupted frame.
fn MqttClient::write_frame(
  self : MqttClient,
  frame : Array[Int32],
) -> Result[Unit, String] {
  match self.tcp.write(frame) {
    Ok(_) => Ok(())
    Err(e) => {
      self.close_once()
      Err(e)
    }
  }
}

///|
fn MqttClient::close_once(self : MqttClient) -> Unit {
  if !self.closed {
    self.closed = true
    self.tcp.close()
  }
}

///|
/// 发送 DISCONNECT 并关闭连接。写失败时也强制关闭 socket，避免 fd 泄漏。
pub fn MqttClient::disconnect(self : MqttClient) -> Result[Unit, String] {
  if self.closed {
    return Ok(())
  }
  let res = self.write_frame(@protocol.encode_disconnect())
  self.close_once()
  return res
}

///|
/// 返回当前在途（尚未完成握手）的 QoS1/2 PUBLISH 的待重放帧序列。
/// 用于 clean_session=false 的会话恢复：调用方重新建立 TCP + CONNECT 后，
/// 依次 write 这些帧（QoS1/2 在途 PUBLISH 带 DUP=1），再继续等
/// PUBACK/PUBREC/PUBCOMP。
///
/// 帧顺序与在途表插入顺序一致；WaitPubcomp 状态的条目会产出 PUBREL 而非
/// DUP PUBLISH（见 `session.persistent.replay`）。
pub fn MqttClient::replay_frames(self : MqttClient) -> Array[Array[Int32]] {
  return @session.replay(self.store[0])
}

///|
/// 读一个入站报文并解码。
///
/// 一旦上次读帧读到一半失败（超时 / 对端关闭），这条连接就**不可再用**：
/// 帧边界已经丢了，继续读会把后续字节当报文头解出垃圾。这里直接报错，
/// 让调用方重建连接；`reconnect()` 产出的新客户端从干净状态开始。
pub fn MqttClient::read_packet(
  self : MqttClient,
) -> Result[@protocol.IncomingPacket, String] {
  if self.desynced {
    return Err(
      "connection desynchronised after a partial read, reconnect required",
    )
  }
  if self.closed {
    return Err("connection closed")
  }
  let poison = [false]
  match read_frame(self.tcp, self.read_timeout_ms, poison) {
    Ok(bytes) => @protocol.decode_packet(bytes)
    Err(e) => {
      if poison[0] {
        self.desynced = true
        self.close_once()
      }
      Err(e)
    }
  }
}

// ---------- 内部 ----------

///|
/// CONNACK 返回码的人类可读描述。
fn return_code_desc(code : @protocol.ConnectReturnCode) -> String {
  match code {
    @protocol.ConnectReturnCode::ConnectionAccepted => "accepted"
    @protocol.ConnectReturnCode::UnacceptableProtocolVersion =>
      "unacceptable protocol version"
    @protocol.ConnectReturnCode::IdentifierRejected => "identifier rejected"
    @protocol.ConnectReturnCode::ServerUnavailable => "server unavailable"
    @protocol.ConnectReturnCode::BadUsernameOrPassword =>
      "bad username or password"
    @protocol.ConnectReturnCode::NotAuthorized => "not authorized"
  }
}

///|
/// 从 TCP 读一帧 MQTT 报文：首字节 + 剩余长度变长 + 剩余字节。
fn read_frame(
  tcp : &Conn,
  timeout_ms : Int32,
  poison : Array[Bool],
) -> Result[Array[Int32], String] {
  let frame : Array[Int32] = []
  // 首字节
  match read_byte(tcp, timeout_ms) {
    Ok(b) => frame.push(b)
    Err(e) => return Err(e)
  }
  // 剩余长度（最多 4 字节）
  let mut rlen = 0
  let mut mult = 1
  let mut cont = true
  while cont {
    let b = match read_byte(tcp, timeout_ms) {
      Ok(x) => x
      Err(e) => {
        // 已经吃掉了首字节，帧边界丢失。
        poison[0] = true
        return Err(e)
      }
    }
    frame.push(b)
    rlen = rlen + (b & 0x7F) * mult
    if (b & 0x80) == 0 {
      cont = false
    } else {
      mult = mult * 128
      if mult > 128 * 128 * 128 {
        // 已经吃掉了首字节与若干长度字节，帧边界必然丢失：必须作废这条连接，
        // 否则下一次读会把载荷当报文头解出垃圾帧（此前这里没置 poison）。
        poison[0] = true
        return Err("remaining length overflow")
      }
    }
  }
  // 读够 rlen 字节。软上限 16MB，挡住恶意/错误 broker 发的超大帧，
  // 避免 Array[Int] 直接撑爆内存。MQTT 协议硬上限是 268435455（256MB）。
  if rlen > 16 * 1024 * 1024 {
    // 固定头已读完、载荷一个字节没读：下一次读必然把载荷首字节当成报文头，
    // 所以这条连接和「读到一半失败」一样不可再用。
    poison[0] = true
    return Err("frame too large (>16MB)")
  }
  let mut got = 0
  while got < rlen {
    let need = rlen - got
    match tcp.wait_read(timeout_ms) {
      Ok(false) => {
        poison[0] = true
        return Err("read timeout")
      }
      Ok(true) => ()
      Err(e) => {
        poison[0] = true
        return Err(e)
      }
    }
    // The native transport allocates the requested capacity before recv.
    let chunk_size = if need > 16384 { 16384 } else { need }
    match tcp.read_some(chunk_size) {
      Ok(chunk) if chunk.length() > 0 => {
        for b in chunk {
          frame.push(b)
        }
        got = got + chunk.length()
      }
      Ok(_) => {
        poison[0] = true
        return Err("EOF in payload")
      }
      Err(e) => {
        poison[0] = true
        return Err(e)
      }
    }
  }
  return Ok(frame)
}

///|
/// 读单字节。
fn read_byte(tcp : &Conn, timeout_ms : Int32) -> Result[Int32, String] {
  match tcp.wait_read(timeout_ms) {
    Ok(false) => return Err("read timeout")
    Ok(true) => ()
    Err(e) => return Err(e)
  }
  match tcp.read_some(1) {
    Ok(b) if b.length() > 0 => Ok(b[0])
    Ok(_) => Err("EOF")
    Err(e) => Err(e)
  }
}

///|
/// 校验 PUBLISH topic 是否符合 MQTT §3.3.1-3.3.2：
/// 非空、UTF-8 字节长度 ≤65535、不含 U+0000、不含通配符。
///
/// 规则本体在 `@protocol.validate_topic_name`，core / browser / async 共用
/// 同一份；这里保留旧名字只为不改公共 API。
pub fn validate_publish_topic(topic : String) -> Result[Unit, String] {
  @protocol.validate_topic_name(topic)
}

///|
test "validate_publish_topic: rejects wildcards" {
  match validate_publish_topic("sensors/+") {
    Ok(_) => fail("wildcard topic should be rejected")
    Err(_) => ()
  }
  match validate_publish_topic("#") {
    Ok(_) => fail("wildcard topic should be rejected")
    Err(_) => ()
  }
}

///|
test "validate_publish_topic: accepts normal topics" {
  match validate_publish_topic("sensors/temp") {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  match validate_publish_topic("a") {
    Ok(_) => ()
    Err(e) => fail(e)
  }
}

///|
test "validate_publish_topic: rejects empty" {
  match validate_publish_topic("") {
    Ok(_) => fail("expected Err for empty topic")
    Err(_) => ()
  }
}

///|
test "validate_publish_topic: rejects NUL" {
  match validate_publish_topic("abc\u{0000}def") {
    Ok(_) => fail("expected Err for NUL topic")
    Err(_) => ()
  }
}
