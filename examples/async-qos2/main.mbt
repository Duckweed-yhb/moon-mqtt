///|
/// examples/async-qos2 — async/AsyncClient 真实明文 TCP QoS 2 端到端与重连
/// DUP 重放示例。
///
/// 运行：
///   moon run examples/async-qos2 --target native -- 127.0.0.1 <port>
///
/// 真实本机 Mosquitto 2.x（不使用桩）：用 moonbitlang/core/async/socket 的
/// Tcp 驱动 async.AsyncClient（调用方负责 socket，AsyncClient 只做非阻塞状态机）：
/// - 订阅方（clean_session=true）订阅 moon/async/qos2/# QoS2；
/// - 发布方（clean_session=false）先走一次正常 QoS2 往返：
///   PUBLISH(QoS2) → PUBREC → PUBREL → PUBCOMP；
///   订阅方收到入站 QoS2 PUBLISH 只派发一次并自动回 PUBREC → PUBREL → PUBCOMP；
/// - 再走一次重连 DUP 路径：发布方发 QoS2 PUBLISH 后不等 PUBREC 直接断开 TCP，
///   用同一 client id（clean_session=false）重连；CONNACK session_present=1 时
///   AsyncClient 自动重放 DUP=1 的 QoS2 PUBLISH，随后完成 PUBREC/PUBREL/PUBCOMP；
///   订阅方在发布方 PUBREL 之后收到该条 replay 消息。
///
/// 示例在线上逐帧打印 `WIRE_READ` / `WIRE_WRITE`，用于证明重连后确实发出了
/// `dup=true qos=2` 的 PUBLISH；broker 内部 QoS2 去重表与 session 状态不可观测，
/// 末尾打印 BOUNDARY 行。既有同步 API、协议编码与 3.1.1 默认路径未改。

///|
let sub_filter : String = "moon/async/qos2/#"

///|
let normal_topic : String = "moon/async/qos2/data"

///|
let normal_payload_text : String = "async-qos2-ok"

///|
let normal_payload : Array[Int32] = [
  97, 115, 121, 110, 99, 45, 113, 111, 115, 50, 45, 111, 107,
]

///|
let replay_topic : String = "moon/async/qos2/replay"

///|
let replay_payload_text : String = "async-qos2-replay"

///|
let replay_payload : Array[Int32] = [
  97, 115, 121, 110, 99, 45, 113, 111, 115, 50, 45, 114, 101, 112, 108, 97, 121,
]

///|
fn frame_type_name(type_code : Int32) -> String {
  match type_code {
    1 => "CONNECT"
    2 => "CONNACK"
    3 => "PUBLISH"
    4 => "PUBACK"
    5 => "PUBREC"
    6 => "PUBREL"
    7 => "PUBCOMP"
    8 => "SUBSCRIBE"
    9 => "SUBACK"
    10 => "UNSUBSCRIBE"
    11 => "UNSUBACK"
    12 => "PINGREQ"
    13 => "PINGRESP"
    14 => "DISCONNECT"
    _ => "UNKNOWN"
  }
}

///|
/// 把一条完整 MQTT 3.1.1 帧描述成一行日志（类型名 + 关键字段）。
fn describe_frame(frame : Array[Int32]) -> String {
  if frame.length() == 0 {
    return "EMPTY"
  }
  let first = frame[0]
  let type_code = first >> 4
  let name = frame_type_name(type_code)
  if type_code == 3 {
    match @mproto.decode_publish(frame) {
      Ok(p) =>
        return name +
          " qos=" +
          @mproto.qos_value(p.qos).to_string() +
          " dup=" +
          (if p.dup { "true" } else { "false" }) +
          " packet_id=" +
          p.packet_id.to_string()
      Err(_) => return name
    }
  }
  let pid_types = [4, 5, 6, 7, 8, 9, 10, 11]
  let mut has_pid = false
  for t in pid_types {
    if t == type_code {
      has_pid = true
    }
  }
  if has_pid {
    match @mproto.decode_remaining_length(frame, 1) {
      Ok((_, pos)) =>
        if pos + 1 < frame.length() {
          let pid = frame[pos] * 256 + frame[pos + 1]
          return name + " packet_id=" + pid.to_string()
        }
      Err(_) => ()
    }
  }
  name
}

///|
/// 从缓冲区中切出所有完整帧；不足一帧的尾巴留在 rest 返回给调用方。
fn split_frames(
  buffer : Array[Int32],
) -> Result[(Array[Array[Int32]], Array[Int32]), String] {
  let frames : Array[Array[Int32]] = []
  let mut i = 0
  while i < buffer.length() {
    if buffer.length() - i < 2 {
      break
    }
    match @mproto.decode_remaining_length(buffer, i + 1) {
      Err(msg) =>
        if msg.contains("truncated") {
          break
        } else {
          return Err(msg)
        }
      Ok((rlen, pos)) => {
        let total = pos - i + rlen
        if buffer.length() - i < total {
          break
        }
        let frame : Array[Int32] = []
        for j in 0..<total {
          frame.push(buffer[i + j])
        }
        frames.push(frame)
        i = i + total
      }
    }
  }
  let rest : Array[Int32] = []
  for j in i..<buffer.length() {
    rest.push(buffer[j])
  }
  Ok((frames, rest))
}

///|
/// 一条由 AsyncClient + Tcp 组成的连接，附带帧日志与重放观测缓存。
struct Conn {
  role : String
  tcp : @socket.Tcp
  client : @masync.AsyncClient
  mut in_buf : Array[Int32]
  /// 最近一次 flush_pending 实际写出的完整帧（用于观测 CONNACK 后的 DUP 重放）。
  mut last_written : Array[Array[Int32]]
}

///|
fn Conn::new(
  role : String,
  tcp : @socket.Tcp,
  client : @masync.AsyncClient,
) -> Conn {
  { role, tcp, client, in_buf: [], last_written: [], }
}

///|
async fn read_tcp_raw(tcp : @socket.Tcp) -> Result[Bytes?, String] {
  let chunk = tcp.read() catch {
    e => return Err("tcp read failed: " + @debug.to_string(e))
  }
  Ok(chunk)
}

///|
/// 把 AsyncClient 攒下的待发字节写回 Tcp，并逐帧打印 WIRE_WRITE 日志。
async fn Conn::flush_pending(
  self : Conn,
) -> Result[Array[Array[Int32]], String] {
  let pending = self.client.drain_pending()
  if pending.length() == 0 {
    self.last_written = []
    return Ok([])
  }
  let frames = match split_frames(pending) {
    Err(e) => return Err("split pending frames: " + e)
    Ok((fs, rest)) =>
      if rest.length() > 0 {
        return Err("pending bytes contain an incomplete frame")
      } else {
        fs
      }
  }
  for f in frames {
    println("WIRE_WRITE role=" + self.role + " " + describe_frame(f))
  }
  let buf = Bytes::from_array(pending.map(b => b.to_byte()))
  self.tcp.write(buf) catch {
    e => return Err("tcp write failed: " + @debug.to_string(e))
  }
  self.last_written = frames
  Ok(frames)
}

///|
/// 读一轮 TCP 字节 → 记 WIRE_READ 帧日志 → 喂 AsyncClient → 写回待发字节，
/// 返回本轮完整入站帧与本轮事件。
async fn Conn::pump(
  self : Conn,
  timeout_ms : Int32,
) -> Result[(Array[Array[Int32]], Array[@mcore.CoreEvent]), String] {
  let step : Result[Bytes?, String]? = @aio.with_timeout_opt(timeout_ms, () => {
    read_tcp_raw(self.tcp)
  })
  match step {
    None => return Err("timeout waiting for broker bytes")
    Some(Err(e)) => return Err(e)
    Some(Ok(None)) => return Err("peer closed connection")
    Some(Ok(Some(chunk))) => {
      let bytes : Array[Int32] = []
      for i = 0; i < chunk.length(); i = i + 1 {
        bytes.push(chunk[i].to_int())
      }
      for b in bytes {
        self.in_buf.push(b)
      }
      let frames = match split_frames(self.in_buf) {
        Err(e) => return Err("split inbound frames: " + e)
        Ok((fs, rest)) => {
          self.in_buf = rest
          fs
        }
      }
      for f in frames {
        println("WIRE_READ role=" + self.role + " " + describe_frame(f))
      }
      self.client.feed_bytes(bytes)
      let evs = self.client.drain_events()
      match self.flush_pending() {
        Err(e) => Err(e)
        Ok(_) => Ok((frames, evs))
      }
    }
  }
}

///|
/// 反复 pump 直到遇到指定报文类型或耗尽轮数。
async fn Conn::wait_type(
  self : Conn,
  rounds : Int32,
  timeout_ms : Int32,
  type_code : Int32,
) -> Result[Unit, String] {
  for i = 0; i < rounds; i = i + 1 {
    match self.pump(timeout_ms) {
      Err(e) => return Err(e)
      Ok((frames, _evs)) =>
        for f in frames {
          if f.length() > 0 && f[0] >> 4 == type_code {
            return Ok(())
          }
        }
    }
  }
  Err("timeout waiting frame " + frame_type_name(type_code))
}

///|
/// 反复 pump 直到 predicate 命中事件或耗尽轮数。
async fn Conn::wait_event(
  self : Conn,
  rounds : Int32,
  timeout_ms : Int32,
  hit : (@mcore.CoreEvent) -> Bool,
) -> Result[Bool, String] {
  for i = 0; i < rounds; i = i + 1 {
    match self.pump(timeout_ms) {
      Err(e) => return Err(e)
      Ok((_frames, evs)) =>
        for j = 0; j < evs.length(); j = j + 1 {
          if hit(evs[j]) {
            return Ok(true)
          }
        }
    }
  }
  Ok(false)
}

///|
/// 等 CONNACK，返回 (accepted, session_present)。
async fn Conn::wait_connack(
  self : Conn,
  rounds : Int32,
  timeout_ms : Int32,
) -> Result[(Bool, Bool), String] {
  for i = 0; i < rounds; i = i + 1 {
    match self.pump(timeout_ms) {
      Err(e) => return Err(e)
      Ok((frames, _evs)) =>
        for f in frames {
          if f.length() >= 4 && f[0] >> 4 == 2 {
            let session_present = (f[2] & 1) != 0
            let accepted = f[3] == 0
            return Ok((accepted, session_present))
          }
        }
    }
  }
  Err("timeout waiting CONNACK")
}

///|
/// 等 SUBACK 事件并返回是否全部接受。
async fn Conn::wait_suback(
  self : Conn,
  rounds : Int32,
  timeout_ms : Int32,
) -> Result[Bool, String] {
  for i = 0; i < rounds; i = i + 1 {
    match self.pump(timeout_ms) {
      Err(e) => return Err(e)
      Ok((_frames, evs)) =>
        for j = 0; j < evs.length(); j = j + 1 {
          match evs[j] {
            @mcore.SubackReceived(s) => return Ok(s.all_accepted())
            _ => ()
          }
        }
    }
  }
  Err("timeout waiting SUBACK")
}

///|
/// 在最近写出的帧里找到 DUP=1 的 QoS2 PUBLISH，返回描述文本（找不到为 None）。
fn find_dup_qos2_publish(frames : Array[Array[Int32]]) -> String? {
  for f in frames {
    if f.length() > 0 && f[0] >> 4 == 3 && (f[0] & 0x08) != 0 {
      match @mproto.decode_publish(f) {
        Ok(p) =>
          if @mproto.qos_value(p.qos) == 2 {
            return Some("dup=true qos=2 packet_id=" + p.packet_id.to_string())
          }
        Err(_) => ()
      }
    }
  }
  None
}

///|
async fn open_tcp(host : String, port : Int32) -> Result[@socket.Tcp, String] {
  let tcp = @socket.Tcp::connect_to_host(host, port=port.to_uint16()) catch {
    e => return Err("tcp connect failed: " + @debug.to_string(e))
  }
  Ok(tcp)
}

///|
async fn run_session(host : String, port : Int32) -> Result[Unit, String] {
  let stamp = @env.now().to_string()
  let cid_sub = "moon-async-qos2-sub-" + stamp
  let cid_pub = "moon-async-qos2-pub-" + stamp

  // ---- 订阅方：clean_session=true，订阅 filter QoS2 ----
  let sub_tcp = match open_tcp(host, port) {
    Err(e) => return Err("subscriber " + e)
    Ok(t) => t
  }
  let sub_client = @masync.AsyncClient::new(@mproto.ConnectPacket::new(cid_sub))
  let sub = Conn::new("subscriber", sub_tcp, sub_client)
  println(
    "CONNECT role=subscriber client_id=" +
    cid_sub +
    " host=" +
    host +
    ":" +
    port.to_string() +
    " level=4 clean_session=true",
  )
  match sub.flush_pending() {
    Err(e) => {
      sub.tcp.close()
      return Err("subscriber send CONNECT: " + e)
    }
    Ok(_) => ()
  }
  match sub.wait_connack(20, 5000) {
    Err(e) => {
      sub.tcp.close()
      return Err("subscriber " + e)
    }
    Ok((accepted, session_present)) => {
      if !accepted {
        sub.tcp.close()
        return Err("subscriber CONNACK rejected")
      }
      println(
        "CONNACK role=subscriber accepted=true session_present=" +
        (if session_present { "true" } else { "false" }),
      )
    }
  }
  sub.client.subscribe(sub_filter, @mproto.qos2())
  println("SUBSCRIBE role=subscriber filter=" + sub_filter + " qos=2")
  match sub.flush_pending() {
    Err(e) => {
      sub.tcp.close()
      return Err("subscriber send SUBSCRIBE: " + e)
    }
    Ok(_) => ()
  }
  match sub.wait_suback(20, 5000) {
    Err(e) => {
      sub.tcp.close()
      return Err("subscriber " + e)
    }
    Ok(accepted) =>
      if !accepted {
        sub.tcp.close()
        return Err("subscriber SUBACK rejected")
      } else {
        println("SUBACK role=subscriber accepted=true")
      }
  }

  // ---- 发布方：clean_session=false，保留会话用于重连 DUP 路径 ----
  let pub_tcp = match open_tcp(host, port) {
    Err(e) => {
      sub.tcp.close()
      return Err("publisher " + e)
    }
    Ok(t) => t
  }
  let pub_client = @masync.AsyncClient::new(
    @mproto.ConnectPacket::new(cid_pub).with_clean_session(false),
  )
  let publisher = Conn::new("publisher", pub_tcp, pub_client)
  println(
    "CONNECT role=publisher client_id=" +
    cid_pub +
    " host=" +
    host +
    ":" +
    port.to_string() +
    " level=4 clean_session=false",
  )
  match publisher.flush_pending() {
    Err(e) => {
      publisher.tcp.close()
      sub.tcp.close()
      return Err("publisher send CONNECT: " + e)
    }
    Ok(_) => ()
  }
  match publisher.wait_connack(20, 5000) {
    Err(e) => {
      publisher.tcp.close()
      sub.tcp.close()
      return Err("publisher " + e)
    }
    Ok((accepted, session_present)) => {
      if !accepted {
        publisher.tcp.close()
        sub.tcp.close()
        return Err("publisher CONNACK rejected")
      }
      println(
        "CONNACK role=publisher accepted=true session_present=" +
        (if session_present { "true" } else { "false" }),
      )
    }
  }

  // ---- 阶段 1：正常 QoS2 往返（出站 + 入站） ----
  publisher.client.publish(normal_topic, normal_payload, @mproto.qos2())
  println(
    "PUBLISH_SENT role=publisher phase=normal topic=" +
    normal_topic +
    " payload=" +
    normal_payload_text +
    " qos=2",
  )
  match publisher.flush_pending() {
    Err(e) => {
      publisher.tcp.close()
      sub.tcp.close()
      return Err("publisher send normal PUBLISH: " + e)
    }
    Ok(_) => ()
  }
  match publisher.wait_type(20, 5000, 5) {
    Err(e) => {
      publisher.tcp.close()
      sub.tcp.close()
      return Err("publisher normal PUBREC: " + e)
    }
    Ok(_) => println("PUBREC_RECV role=publisher phase=normal")
  }
  println("PUBREL_SENT role=publisher phase=normal")
  match publisher.wait_type(20, 5000, 7) {
    Err(e) => {
      publisher.tcp.close()
      sub.tcp.close()
      return Err("publisher normal PUBCOMP: " + e)
    }
    Ok(_) => println("PUBCOMP_RECV role=publisher phase=normal")
  }
  println("QOS2_NORMAL_PUBLISHER_COMPLETE")

  let sub_got_normal = match
    sub.wait_event(30, 5000, ev => {
      match ev {
        @mcore.PublishReceived(p) =>
          p.topic == normal_topic &&
          p.payload == normal_payload &&
          @mproto.qos_value(p.qos) == 2
        _ => false
      }
    }) {
    Err(e) => {
      publisher.tcp.close()
      sub.tcp.close()
      return Err("subscriber normal PUBLISH: " + e)
    }
    Ok(hit) => hit
  }
  if !sub_got_normal {
    publisher.tcp.close()
    sub.tcp.close()
    return Err("subscriber did not receive normal QoS2 PUBLISH")
  }
  println(
    "PUBLISH_RECEIVED role=subscriber phase=normal topic=" +
    normal_topic +
    " payload=" +
    normal_payload_text +
    " qos=2",
  )
  println("PUBREC_SENT role=subscriber phase=normal")
  match sub.wait_type(20, 5000, 6) {
    Err(e) => {
      publisher.tcp.close()
      sub.tcp.close()
      return Err("subscriber normal PUBREL: " + e)
    }
    Ok(_) => println("PUBREL_RECV role=subscriber phase=normal")
  }
  println("PUBCOMP_SENT role=subscriber phase=normal")
  println("QOS2_NORMAL_SUBSCRIBER_COMPLETE")

  // ---- 阶段 2：重连 DUP 路径（发 PUBLISH 后不等 PUBREC 直接断 TCP） ----
  publisher.client.publish(replay_topic, replay_payload, @mproto.qos2())
  println(
    "PUBLISH_SENT role=publisher phase=replay topic=" +
    replay_topic +
    " payload=" +
    replay_payload_text +
    " qos=2",
  )
  match publisher.flush_pending() {
    Err(e) => {
      publisher.tcp.close()
      sub.tcp.close()
      return Err("publisher send replay PUBLISH: " + e)
    }
    Ok(_) => ()
  }
  // 留出时间让真实 broker 收到 PUBLISH 并建立入站 QoS2 状态；随后不等 PUBREC
  // 直接断掉 TCP，使客户端状态保持在 WaitPubrec，供重连时 DUP 重放。
  @aio.sleep(200)
  publisher.client.on_transport_close()
  publisher.tcp.close()
  println(
    "DISCONNECT_ABRUPT role=publisher phase=replay note=closed_tcp_before_pubrec",
  )

  let pub_tcp2 = match open_tcp(host, port) {
    Err(e) => {
      sub.tcp.close()
      return Err("publisher reconnect " + e)
    }
    Ok(t) => t
  }
  publisher.client.reconnect()
  let publisher2 = Conn::new("publisher", pub_tcp2, publisher.client)
  println("RECONNECT role=publisher phase=replay attempt=1")
  match publisher2.flush_pending() {
    Err(e) => {
      publisher2.tcp.close()
      sub.tcp.close()
      return Err("publisher reconnect send CONNECT: " + e)
    }
    Ok(_) => ()
  }
  match publisher2.wait_connack(20, 5000) {
    Err(e) => {
      publisher2.tcp.close()
      sub.tcp.close()
      return Err("publisher reconnect " + e)
    }
    Ok((accepted, session_present)) => {
      if !accepted {
        publisher2.tcp.close()
        sub.tcp.close()
        return Err("publisher reconnect CONNACK rejected")
      }
      if !session_present {
        publisher2.tcp.close()
        sub.tcp.close()
        return Err("publisher reconnect expected session_present=true")
      }
      println(
        "CONNACK role=publisher phase=replay accepted=true session_present=true",
      )
    }
  }
  match find_dup_qos2_publish(publisher2.last_written) {
    Some(summary) =>
      println("REPLAY_DUP_PUBLISH role=publisher phase=replay " + summary)
    None => {
      publisher2.tcp.close()
      sub.tcp.close()
      return Err("expected DUP QoS2 PUBLISH replay after CONNACK")
    }
  }
  match publisher2.wait_type(20, 5000, 5) {
    Err(e) => {
      publisher2.tcp.close()
      sub.tcp.close()
      return Err("publisher replay PUBREC: " + e)
    }
    Ok(_) => println("PUBREC_RECV role=publisher phase=replay")
  }
  println("PUBREL_SENT role=publisher phase=replay")
  match publisher2.wait_type(20, 5000, 7) {
    Err(e) => {
      publisher2.tcp.close()
      sub.tcp.close()
      return Err("publisher replay PUBCOMP: " + e)
    }
    Ok(_) => println("PUBCOMP_RECV role=publisher phase=replay")
  }
  println("QOS2_REPLAY_PUBLISHER_COMPLETE")

  let sub_got_replay = match
    sub.wait_event(30, 5000, ev => {
      match ev {
        @mcore.PublishReceived(p) =>
          p.topic == replay_topic &&
          p.payload == replay_payload &&
          @mproto.qos_value(p.qos) == 2
        _ => false
      }
    }) {
    Err(e) => {
      publisher2.tcp.close()
      sub.tcp.close()
      return Err("subscriber replay PUBLISH: " + e)
    }
    Ok(hit) => hit
  }
  if !sub_got_replay {
    publisher2.tcp.close()
    sub.tcp.close()
    return Err("subscriber did not receive replay QoS2 PUBLISH")
  }
  println(
    "PUBLISH_RECEIVED role=subscriber phase=replay topic=" +
    replay_topic +
    " payload=" +
    replay_payload_text +
    " qos=2",
  )
  println("PUBREC_SENT role=subscriber phase=replay")
  match sub.wait_type(20, 5000, 6) {
    Err(e) => {
      publisher2.tcp.close()
      sub.tcp.close()
      return Err("subscriber replay PUBREL: " + e)
    }
    Ok(_) => println("PUBREL_RECV role=subscriber phase=replay")
  }
  println("PUBCOMP_SENT role=subscriber phase=replay")
  println("QOS2_REPLAY_SUBSCRIBER_COMPLETE")

  // ---- 正常断开 ----
  sub.client.disconnect()
  match sub.flush_pending() {
    Err(_) => ()
    Ok(_) => ()
  }
  sub.tcp.close()
  println("DISCONNECT role=subscriber")

  publisher2.client.disconnect()
  match publisher2.flush_pending() {
    Err(_) => ()
    Ok(_) => ()
  }
  publisher2.tcp.close()
  println("DISCONNECT role=publisher")
  println(
    "BOUNDARY broker_internal_qos2_state=not-observable note=only_wire_qos2_handshake_and_client_dup_replay_observed",
  )
  Ok(())
}

///|
async fn main {
  let args = @env.args()
  if args.length() < 3 {
    println("usage: async-qos2 <host> <port>")
    @env.exit(2)
  }
  let host = args[1]
  let port : Int32 = @string.parse_int(args[2]) catch {
    _ => {
      println("invalid port: " + args[2])
      @env.exit(2)
      0
    }
  }
  match run_session(host, port) {
    Err(e) => {
      println("FAILED: " + e)
      @env.exit(1)
    }
    Ok(_) => println("DONE async_qos2")
  }
}
