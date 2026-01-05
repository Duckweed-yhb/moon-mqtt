///|
/// examples/live_mqtt5_qos2 — MQTT 5.0 QoS 2（PUBREC/PUBREL/PUBCOMP）真实
/// Mosquitto 探针（M5.3 第十一段，0.7.17）。
///
/// 运行：
///   moon run examples/live_mqtt5_qos2 --target native -- 127.0.0.1 <port>
///
/// 流程（真实 Mosquitto 2.1.4，不使用桩 broker）：
/// 1. 订阅方与发布方都以 5.0 CONNECT 连接并协商到级别 5；
/// 2. 订阅方以 QoS 2 订阅 moon/mqtt5/qos2/#；
/// 3. 第 1 次 QoS 2 往返（packet_id=1）：发布方 begin_publish → 收 broker 的
///    PUBREC 并回 PUBREL（随后调用 retransmit_pubrel 在线上再发一帧重复
///    PUBREL）→ 收 PUBCOMP 完成；订阅方收 broker 转发的 PUBLISH 交付一次并回
///    PUBREC → 收 PUBREL 并回 PUBCOMP。若 broker 对重复 PUBREL 回第二帧
///    PUBCOMP，发布方状态机按幂等 Ignored 处理并打印；
/// 4. 第 2 次 QoS 2 往返（packet_id 复用 1，前一次 PUBCOMP 已完成）：同样
///    完成 PUBLISH→PUBREC→PUBREL→PUBCOMP，验证 packet id 释放后可复用；
/// 5. 双方 DISCONNECT。
///
/// 观察记录：Mosquitto 2.1.4 在发布方 PUBREL 之前不向订阅方转发 QoS 2
/// PUBLISH（先回发布方 PUBREC，收到 PUBREL 后回 PUBCOMP 并转发），本示例按
/// 发布方半程→订阅方半程的顺序驱动，两个方向都真实走完线上握手。
///
/// 边界：本探针只观察线上 QoS 2 握手、重复 PUBREL 的 broker 响应与客户端状态机
/// 计数；broker 内部去重表、packet id 生命周期与重传策略不可观测，不宣称覆盖。

///|
let qos2_topic : String = "moon/mqtt5/qos2/data"

///|
let qos2_filter : String = "moon/mqtt5/qos2/#"

///|
fn hex(data : Array[Int32]) -> String {
  let digits = "0123456789abcdef"
  let sb = StringBuilder()
  for b in data {
    let value = if b < 0 { 0 } else if b > 255 { 255 } else { b }
    let hi = value >> 4
    let lo = value & 0x0F
    sb.write_string(digits[hi:hi + 1].to_owned())
    sb.write_string(digits[lo:lo + 1].to_owned())
  }
  sb.to_string()
}

///|
fn split_frame(buffer : Array[Int32]) -> Result[Array[Int32]?, String] {
  if buffer.length() < 2 {
    return Ok(None)
  }
  match @protocol.decode_remaining_length(buffer, 1) {
    Err(msg) => if msg.contains("truncated") { Ok(None) } else { Err(msg) }
    Ok((rlen, pos)) => {
      let total = pos + rlen
      if buffer.length() < total {
        return Ok(None)
      }
      let frame : Array[Int32] = []
      for i in 0..<total {
        frame.push(buffer[i])
      }
      Ok(Some(frame))
    }
  }
}

///|
struct FrameReader {
  client : @transport.TcpClient
  mut buffer : Array[Int32]
}

///|
fn FrameReader::new(client : @transport.TcpClient) -> FrameReader {
  { client, buffer: [], }
}

///|
fn FrameReader::take(self : FrameReader, frame : Array[Int32]) -> Unit {
  let rest : Array[Int32] = []
  for i in frame.length()..<self.buffer.length() {
    rest.push(self.buffer[i])
  }
  self.buffer = rest
}

///|
fn FrameReader::next(self : FrameReader) -> Result[Array[Int32], String] {
  while true {
    match split_frame(self.buffer) {
      Err(e) => return Err(e)
      Ok(Some(frame)) => {
        self.take(frame)
        return Ok(frame)
      }
      Ok(None) =>
        match self.client.wait_read(5000) {
          Err(e) => return Err(e)
          Ok(false) => return Err("timeout waiting for broker frame")
          Ok(true) =>
            match self.client.read_some(4096) {
              Err(e) => return Err(e)
              Ok(chunk) =>
                for b in chunk {
                  self.buffer.push(b)
                }
            }
        }
    }
  }
  Err("unreachable")
}

///|
fn FrameReader::try_frame(
  self : FrameReader,
  timeout_ms : Int32,
) -> Result[Array[Int32]?, String] {
  while true {
    match split_frame(self.buffer) {
      Err(e) => return Err(e)
      Ok(Some(frame)) => {
        self.take(frame)
        return Ok(Some(frame))
      }
      Ok(None) =>
        match self.client.wait_read(timeout_ms) {
          Err(e) => return Err(e)
          Ok(false) => return Ok(None)
          Ok(true) =>
            match self.client.read_some(4096) {
              Err(e) => return Err(e)
              Ok(chunk) =>
                for b in chunk {
                  self.buffer.push(b)
                }
            }
        }
    }
  }
  Err("unreachable")
}

///|
fn FrameReader::send(
  self : FrameReader,
  bytes : Array[Int32],
) -> Result[Unit, String] {
  self.client.write(bytes)
}

///|
fn payload_text(payload : Array[Int32]) -> String {
  match @protocol.utf8_decode(payload, 0, payload.length()) {
    Ok(s) => s
    Err(_) => "<binary>"
  }
}

///|
fn connect_client(
  host : String,
  port : Int32,
  cid : String,
  role : String,
) -> Result[(FrameReader, @transport.TcpClient), String] {
  let client = match @transport.connect(host, port) {
    Err(e) => return Err(role + " connect failed: " + e)
    Ok(c) => c
  }
  let reader = FrameReader::new(client)
  let pkt = @protocol.ConnectPacket::new(cid)
  let bytes = @protocol.encode_connect_at_level(pkt, 5)
  match reader.send(bytes) {
    Err(e) => return Err(role + " send CONNECT: " + e)
    Ok(_) => ()
  }
  let frame = match reader.next() {
    Err(e) => return Err(role + " read CONNACK: " + e)
    Ok(f) => f
  }
  let (connack, props) = match @protocol.decode_connack_at_level(frame, 5) {
    Err(e) => return Err(role + " decode CONNACK: " + e)
    Ok(x) => x
  }
  match @protocol.negotiate_protocol_level(5, connack) {
    Err(e) => return Err(role + " negotiate: " + e)
    Ok(level) =>
      if level != 5 {
        return Err(
          role + " expected negotiated level 5, got " + level.to_string(),
        )
      }
  }
  match connack.return_code {
    @protocol.ConnectReturnCode::ConnectionAccepted => ()
    _ => return Err(role + " CONNACK was not accepted")
  }
  println(
    "CONNECT role=" +
    role +
    " client_id=" +
    cid +
    " host=" +
    host +
    ":" +
    port.to_string() +
    " level=5",
  )
  println(
    "CONNACK role=" +
    role +
    " accepted=true props_bytes=" +
    props.length().to_string() +
    " props_hex=" +
    hex(props),
  )
  Ok((reader, client))
}

///|
fn event_state(event : @session.Qos2V5OutboundEvent) -> String {
  match event {
    @session.Qos2V5OutboundEvent::Completed => "completed"
    @session.Qos2V5OutboundEvent::Rejected(_) => "rejected"
    @session.Qos2V5OutboundEvent::Ignored => "ignored"
    @session.Qos2V5OutboundEvent::SendPubrel(_) => "send_pubrel"
  }
}

///|
fn exchange(
  sub_reader : FrameReader,
  pub_reader : FrameReader,
  sub_session : @session.Qos2V5Session,
  pub_session : @session.Qos2V5Session,
  seq : Int32,
  payload : String,
  pid : Int32,
  duplicate_pubrel : Bool,
) -> Result[Unit, String] {
  // 发布方半程：PUBLISH → 收 PUBREC → 发 PUBREL（+可选重复）→ 收 PUBCOMP
  let pkt = @protocol.PublishPacket::new(
    qos2_topic,
    @protocol.utf8_encode(payload),
    @protocol.qos2(),
    false,
    false,
    pid,
  )
  let publish_frame = match pub_session.begin_publish(pkt) {
    Err(e) => return Err("begin publish seq=" + seq.to_string() + ": " + e)
    Ok(f) => f
  }
  match pub_reader.send(publish_frame) {
    Err(e) => return Err("send PUBLISH: " + e)
    Ok(_) => ()
  }
  println(
    "PUBLISH_SENT seq=" +
    seq.to_string() +
    " topic=" +
    qos2_topic +
    " payload=" +
    payload +
    " qos=2 packet_id=" +
    pid.to_string() +
    " dup=false",
  )
  let pubrec_frame = match pub_reader.next() {
    Err(e) => return Err("read PUBREC: " + e)
    Ok(f) => f
  }
  if pubrec_frame[0] >> 4 != 5 {
    return Err(
      "expected PUBREC, got type " + (pubrec_frame[0] >> 4).to_string(),
    )
  }
  let (pubrec_pid, pubrec_reason, _) = match
    @protocol.decode_pubrec_v5(pubrec_frame) {
    Err(e) => return Err("decode PUBREC: " + e)
    Ok(x) => x
  }
  if pubrec_pid != pid || pubrec_reason != 0 {
    return Err(
      "unexpected PUBREC packet_id=" +
      pubrec_pid.to_string() +
      " reason=0x" +
      hex([pubrec_reason]),
    )
  }
  let pubrel_frame = match pub_session.on_pubrec(pubrec_pid, pubrec_reason) {
    Ok(@session.Qos2V5OutboundEvent::SendPubrel(f)) => f
    Ok(other) => return Err("unexpected pubrec event: " + event_state(other))
    Err(e) => return Err("on_pubrec: " + e)
  }
  match pub_reader.send(pubrel_frame) {
    Err(e) => return Err("send publisher PUBREL: " + e)
    Ok(_) => ()
  }
  println(
    "PUBREC_RECV role=publisher packet_id=" +
    pubrec_pid.to_string() +
    " reason=0x" +
    hex([pubrec_reason]),
  )
  println(
    "PUBREL_SENT role=publisher packet_id=" +
    pid.to_string() +
    " retransmit=false",
  )
  if duplicate_pubrel {
    let dup_frame = match pub_session.retransmit_pubrel(pid) {
      Err(e) => return Err("retransmit PUBREL: " + e)
      Ok(f) => f
    }
    match pub_reader.send(dup_frame) {
      Err(e) => return Err("send duplicate publisher PUBREL: " + e)
      Ok(_) => ()
    }
    println(
      "PUBREL_DUP_SENT role=publisher packet_id=" +
      pid.to_string() +
      " retransmit=true",
    )
  }
  let pubcomp_in = match pub_reader.next() {
    Err(e) => return Err("read PUBCOMP: " + e)
    Ok(f) => f
  }
  if pubcomp_in[0] >> 4 != 7 {
    return Err("expected PUBCOMP, got type " + (pubcomp_in[0] >> 4).to_string())
  }
  let (comp_pid, comp_reason, _) = match
    @protocol.decode_pubcomp_v5(pubcomp_in) {
    Err(e) => return Err("decode PUBCOMP: " + e)
    Ok(x) => x
  }
  if comp_pid != pid {
    return Err("unexpected PUBCOMP packet_id=" + comp_pid.to_string())
  }
  let comp_event = match pub_session.on_pubcomp(comp_pid, comp_reason) {
    Err(e) => return Err("on_pubcomp: " + e)
    Ok(ev) => ev
  }
  println(
    "PUBCOMP_RECV role=publisher packet_id=" +
    comp_pid.to_string() +
    " reason=0x" +
    hex([comp_reason]) +
    " state=" +
    event_state(comp_event),
  )
  if duplicate_pubrel {
    match pub_reader.try_frame(400) {
      Err(e) => return Err("probe duplicate PUBCOMP: " + e)
      Ok(Some(f)) =>
        if f[0] >> 4 == 7 {
          let (dpid, dreason, _) = match @protocol.decode_pubcomp_v5(f) {
            Err(e) => return Err("decode duplicate PUBCOMP: " + e)
            Ok(x) => x
          }
          let dev = match pub_session.on_pubcomp(dpid, dreason) {
            Err(e) => return Err("on duplicate pubcomp: " + e)
            Ok(ev) => ev
          }
          println(
            "PUBCOMP_DUP_RECV role=publisher packet_id=" +
            dpid.to_string() +
            " reason=0x" +
            hex([dreason]) +
            " state=" +
            event_state(dev) +
            " present=true",
          )
        } else {
          return Err(
            "unexpected frame after duplicate PUBREL: type " +
            (f[0] >> 4).to_string(),
          )
        }
      Ok(None) =>
        println(
          "PUBCOMP_DUP_RECV role=publisher packet_id=" +
          pid.to_string() +
          " present=false",
        )
    }
  }
  // 订阅方半程：收 broker 转发的 PUBLISH → 交付一次并回 PUBREC → 收 PUBREL → 回 PUBCOMP
  let recv_frame = match sub_reader.next() {
    Err(e) => return Err("read forwarded PUBLISH: " + e)
    Ok(f) => f
  }
  if recv_frame[0] >> 4 != 3 {
    return Err(
      "expected forwarded PUBLISH, got type " + (recv_frame[0] >> 4).to_string(),
    )
  }
  let (recv_pkt, recv_props) = match
    @protocol.decode_publish_at_level(recv_frame, 5) {
    Err(e) => return Err("decode forwarded PUBLISH: " + e)
    Ok(x) => x
  }
  if recv_pkt.topic != qos2_topic {
    return Err("unexpected forwarded topic: " + recv_pkt.topic)
  }
  let sub_pid = recv_pkt.packet_id
  if sub_pid < 1 || sub_pid > 65535 {
    return Err("forwarded packet id out of range: " + sub_pid.to_string())
  }
  let text = payload_text(recv_pkt.payload)
  if text != payload {
    return Err("unexpected forwarded payload: " + text)
  }
  let (delivered, pubrec_out) = match sub_session.on_publish(recv_pkt) {
    Err(e) => return Err("inbound qos2 publish: " + e)
    Ok(x) => x
  }
  if !delivered {
    return Err("subscriber must deliver first publish seq=" + seq.to_string())
  }
  match sub_reader.send(pubrec_out) {
    Err(e) => return Err("send subscriber PUBREC: " + e)
    Ok(_) => ()
  }
  println(
    "PUBLISH_RECV seq=" +
    seq.to_string() +
    " topic=" +
    recv_pkt.topic +
    " payload=" +
    text +
    " qos=2 packet_id=" +
    sub_pid.to_string() +
    " publisher_packet_id=" +
    pid.to_string() +
    " delivered=true props_bytes=" +
    recv_props.length().to_string(),
  )
  let (rec_pid, rec_reason, _) = match @protocol.decode_pubrec_v5(pubrec_out) {
    Err(e) => return Err("decode own PUBREC: " + e)
    Ok(x) => x
  }
  if rec_pid != sub_pid || rec_reason != 0 {
    return Err("subscriber PUBREC mismatch")
  }
  println(
    "PUBREC_SENT role=subscriber packet_id=" +
    rec_pid.to_string() +
    " reason=0x" +
    hex([rec_reason]) +
    " duplicate=false",
  )
  let pubrel_in = match sub_reader.next() {
    Err(e) => return Err("read PUBREL: " + e)
    Ok(f) => f
  }
  if pubrel_in[0] >> 4 != 6 {
    return Err("expected PUBREL, got type " + (pubrel_in[0] >> 4).to_string())
  }
  let (rel_pid, rel_reason, _) = match @protocol.decode_pubrel_v5(pubrel_in) {
    Err(e) => return Err("decode PUBREL: " + e)
    Ok(x) => x
  }
  if rel_pid != sub_pid {
    return Err(
      "unexpected PUBREL packet_id=" +
      rel_pid.to_string() +
      " expected " +
      sub_pid.to_string(),
    )
  }
  let pubcomp_out = match sub_session.on_pubrel(rel_pid, rel_reason) {
    Err(e) => return Err("on_pubrel: " + e)
    Ok(f) => f
  }
  match sub_reader.send(pubcomp_out) {
    Err(e) => return Err("send subscriber PUBCOMP: " + e)
    Ok(_) => ()
  }
  println(
    "PUBREL_RECV role=subscriber packet_id=" +
    rel_pid.to_string() +
    " reason=0x" +
    hex([rel_reason]),
  )
  println(
    "PUBCOMP_SENT role=subscriber packet_id=" +
    sub_pid.to_string() +
    " reason=0x00",
  )
  Ok(())
}

///|
fn run_session(host : String, port : Int32) -> Result[Unit, String] {
  let stamp = @env.now().to_string()
  let cid_sub = "moon-mqtt5-qos2-sub-" + stamp
  let cid_pub = "moon-mqtt5-qos2-pub-" + stamp
  let (sub_reader, sub_client) = match
    connect_client(host, port, cid_sub, "subscriber") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let sub_pkt = @protocol.SubscribePacket::new(1, [
    @protocol.Subscription::new(qos2_filter, @protocol.qos2()),
  ])
  match sub_reader.send(@protocol.encode_subscribe_at_level(sub_pkt, 5)) {
    Err(e) => return Err("send SUBSCRIBE: " + e)
    Ok(_) => ()
  }
  let suback_frame = match sub_reader.next() {
    Err(e) => return Err("read SUBACK: " + e)
    Ok(f) => f
  }
  let suback = match @protocol.decode_suback_at_level(suback_frame, 5) {
    Err(e) => return Err("decode SUBACK: " + e)
    Ok((s, _)) => s
  }
  if !suback.all_accepted() {
    return Err("SUBACK rejected")
  }
  println(
    "SUBSCRIBE filter=" +
    qos2_filter +
    " packet_id=" +
    suback.packet_id.to_string() +
    " qos=2 accepted=true",
  )
  let (pub_reader, pub_client) = match
    connect_client(host, port, cid_pub, "publisher") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let sub_session = @session.Qos2V5Session::new()
  let pub_session = @session.Qos2V5Session::new()
  // 第 1 次 QoS 2 往返 + 重复 PUBREL 重发场景
  match
    exchange(
      sub_reader, pub_reader, sub_session, pub_session, 1, "qos2-one", 1, true,
    ) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let completed_before_reuse = pub_session.outbound_completed_count()
  // 第 2 次 QoS 2 往返：复用 packet_id=1（前一次 PUBCOMP 已释放）
  match
    exchange(
      sub_reader, pub_reader, sub_session, pub_session, 2, "qos2-two", 1, false,
    ) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  println(
    "PACKET_ID_REUSED packet_id=1 seq=1_completed=true seq=2_completed=true" +
    " completed_after_seq1=" +
    completed_before_reuse.to_string(),
  )
  println(
    "QOS2_STATE pub_completed=" +
    pub_session.outbound_completed_count().to_string() +
    " pub_rejected=" +
    pub_session.outbound_rejected_count().to_string() +
    " pub_duplicate_pubrec=" +
    pub_session.duplicate_pubrec_count().to_string() +
    " sub_delivered=" +
    sub_session.inbound_delivered_count().to_string() +
    " sub_duplicate_publish=" +
    sub_session.duplicate_publish_count().to_string() +
    " sub_duplicate_pubrel=" +
    sub_session.duplicate_pubrel_count().to_string(),
  )
  match pub_reader.send([0xE0, 0x00]) {
    Err(e) => return Err("send publisher DISCONNECT: " + e)
    Ok(_) => ()
  }
  pub_client.close()
  match sub_reader.send([0xE0, 0x00]) {
    Err(e) => return Err("send subscriber DISCONNECT: " + e)
    Ok(_) => ()
  }
  sub_client.close()
  println("DISCONNECT level=5 reason=0x00")
  println(
    "BOUNDARY broker_internal_qos2_dedup_and_packet_id_state=not-observable" +
    " note=only_wire_qos2_handshakes_duplicate_pubrel_and_client_state_counters_verified",
  )
  Ok(())
}

///|
fn main {
  let args = @env.args()
  if args.length() < 3 {
    println("usage: live_mqtt5_qos2 <host> <port>")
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
    Ok(_) => println("DONE mqtt5_qos2")
  }
}
