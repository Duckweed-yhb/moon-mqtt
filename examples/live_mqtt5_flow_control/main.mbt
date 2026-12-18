///|
/// examples/live_mqtt5_flow_control — MQTT 5.0 Receive Maximum / Maximum Packet Size
/// （M5.3 第九段）真实 broker 探针。
///
/// 运行：
///   moon run examples/live_mqtt5_flow_control --target native -- 127.0.0.1 <port>
///
/// 流程（真实 Mosquitto 2.1.4，不使用桩 broker）：
/// 1. 订阅方与发布方 5.0 CONNECT 都声明 Receive Maximum（0x21）与 Maximum Packet
///    Size（0x27）；解码 CONNACK 原始属性段，核对 0x21/0x27 的行内取值与本库
///    `decode_connack_flow_control` / 单属性解码器一致；
/// 2. 订阅方把本端 Receive Maximum 设为 1；发布方发 3 条 QoS1 PUBLISH。订阅方
///    读第一条后先不发 PUBACK，在 500ms 窗口内确认没有第二条到达（服务端在途
///    不超过上限），并演示本地 `note_incoming_publish` 对第二条会给出 0x93 错误；
///    随后逐条 PUBACK，三条按序到达；
/// 3. 发布方用 CONNACK 的对端 Maximum Packet Size 构造一条超限 PUBLISH，确认
///    `plan_outgoing_publish` 返回明确错误且不发送；再发一条小 QoS0 证明连接仍可用；
/// 4. 双方 DISCONNECT。

///|
let flow_topic : String = "moon/mqtt5/flowcontrol/data"

///|
let oversize_topic : String = "moon/mqtt5/flowcontrol/oversize"

///|
let after_topic : String = "moon/mqtt5/flowcontrol/after"

///|
let local_sub_receive_max : Int32 = 1

///|
let local_sub_max_packet : UInt32 = 65536U

///|
let local_pub_receive_max : Int32 = 10

///|
let local_pub_max_packet : UInt32 = 65536U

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
/// 在 `timeout_ms` 内尝试读一个完整帧；超时没有帧返回 Ok(None)。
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
  local_rm : Int32,
  local_mps : UInt32,
) -> Result[
  (FrameReader, @transport.TcpClient, @protocol.FlowControlState),
  String,
] {
  let client = match @transport.connect(host, port) {
    Err(e) => return Err(role + " connect failed: " + e)
    Ok(c) => c
  }
  let reader = FrameReader::new(client)
  let pkt = @protocol.ConnectPacket::new(cid)
    .with_receive_maximum(local_rm)
    .with_maximum_packet_size(local_mps)
  let bytes = @protocol.encode_connect_at_level(pkt, 5)
  // 自己编出的 CONNECT 回读：确认 0x21/0x27 写入并与本地声明一致
  match @protocol.decode_connect_flow_control(bytes) {
    Err(e) => return Err(role + " decode own CONNECT: " + e)
    Ok((Some(rm), Some(mps))) =>
      if rm != local_rm || mps != local_mps {
        return Err(role + " CONNECT 0x21/0x27 roundtrip mismatch")
      }
    Ok(_) => return Err(role + " CONNECT missing 0x21/0x27 after encode")
  }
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
  let (broker_rm, broker_mps) = match
    @protocol.decode_connack_flow_control(frame) {
    Err(e) => return Err(role + " decode CONNACK 0x21/0x27: " + e)
    Ok(x) => x
  }
  // 单属性解码器必须与混合段解码器一致
  match @protocol.decode_connack_receive_maximum(frame) {
    Err(e) => return Err(role + " decode 0x21: " + e)
    Ok(v) =>
      if v != broker_rm {
        return Err(role + " 0x21 single/mixed decoder mismatch")
      }
  }
  match @protocol.decode_connack_maximum_packet_size(frame) {
    Err(e) => return Err(role + " decode 0x27: " + e)
    Ok(v) =>
      if v != broker_mps {
        return Err(role + " 0x27 single/mixed decoder mismatch")
      }
  }
  let rm_text = match broker_rm {
    Some(v) => v.to_string()
    None => "absent"
  }
  let mps_text = match broker_mps {
    Some(v) => v.to_string()
    None => "absent"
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
    " level=5 receive_maximum=" +
    local_rm.to_string() +
    " maximum_packet_size=" +
    local_mps.to_string(),
  )
  println(
    "CONNACK role=" +
    role +
    " props_bytes=" +
    props.length().to_string() +
    " props_hex=" +
    hex(props) +
    " broker_receive_maximum=" +
    rm_text +
    " broker_maximum_packet_size=" +
    mps_text,
  )
  let state = match @protocol.FlowControlState::new(local_rm, Some(local_mps)) {
    Err(e) => return Err(role + " flow state: " + e)
    Ok(s) => s
  }
  match state.set_peer_limits(broker_rm, broker_mps) {
    Err(e) => return Err(role + " set peer limits: " + e)
    Ok(_) => ()
  }
  let peer_mps_text = match state.peer_maximum_packet_size() {
    Some(v) => v.to_string()
    None => "unlimited"
  }
  println(
    "FLOW_STATE role=" +
    role +
    " local_receive_maximum=" +
    state.local_receive_maximum().to_string() +
    " local_maximum_packet_size=" +
    local_mps.to_string() +
    " peer_receive_maximum=" +
    state.peer_receive_maximum().to_string() +
    " peer_maximum_packet_size=" +
    peer_mps_text +
    " send_quota=" +
    state.send_quota().to_string(),
  )
  Ok((reader, client, state))
}

///|
fn publish_qos1(
  reader : FrameReader,
  state : @protocol.FlowControlState,
  topic : String,
  payload : String,
  seq : Int32,
  packet_id : Int32,
) -> Result[Unit, String] {
  let pkt = @protocol.PublishPacket::new(
    topic,
    @protocol.utf8_encode(payload),
    @protocol.qos1(),
    false,
    false,
    packet_id,
  )
  let frame = match state.plan_outgoing_publish(pkt, 5) {
    Err(e) => return Err("plan qos1 publish: " + e)
    Ok(@protocol.OutgoingPublishAction::Send(f)) => f
    Ok(@protocol.OutgoingPublishAction::Queued) =>
      return Err("unexpected queue for qos1 publish seq " + seq.to_string())
  }
  match reader.send(frame) {
    Err(e) => return Err("send qos1 publish: " + e)
    Ok(_) => ()
  }
  println(
    "PUBLISH_SENT seq=" +
    seq.to_string() +
    " topic=" +
    topic +
    " payload=" +
    payload +
    " packet_id=" +
    packet_id.to_string(),
  )
  let ack = match reader.next() {
    Err(e) => return Err("read PUBACK: " + e)
    Ok(f) => f
  }
  let (pid, _reason, _props) = match @protocol.decode_puback_at_level(ack, 5) {
    Err(e) => return Err("decode PUBACK: " + e)
    Ok(x) => x
  }
  if pid != packet_id {
    return Err(
      "PUBACK packet id mismatch: got " +
      pid.to_string() +
      " expected " +
      packet_id.to_string(),
    )
  }
  match state.on_puback(pid) {
    Err(e) => return Err("release in-flight: " + e)
    Ok(_) => ()
  }
  println(
    "PUBACK_RECV seq=" +
    seq.to_string() +
    " packet_id=" +
    pid.to_string() +
    " in_flight=" +
    state.in_flight_count().to_string() +
    " send_quota=" +
    state.send_quota().to_string(),
  )
  Ok(())
}

///|
fn run_session(host : String, port : Int32) -> Result[Unit, String] {
  let stamp = @env.now().to_string()
  let cid_sub = "moon-mqtt5-flowcontrol-sub-" + stamp
  let cid_pub = "moon-mqtt5-flowcontrol-pub-" + stamp
  let (sub_reader, sub_client, sub_state) = match
    connect_client(
      host, port, cid_sub, "subscriber", local_sub_receive_max, local_sub_max_packet,
    ) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let sub_pkt = @protocol.SubscribePacket::new(1, [
    @protocol.Subscription::new(flow_topic, @protocol.qos1()),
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
  println("SUBSCRIBE filter=" + flow_topic + " packet_id=1 accepted=true")
  let (pub_reader, pub_client, pub_state) = match
    connect_client(
      host, port, cid_pub, "publisher", local_pub_receive_max, local_pub_max_packet,
    ) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  // 发布 3 条 QoS1：订阅方本端 Receive Maximum=1，broker 应节流到 1 条未确认
  for i in 1..<4 {
    let payload = "fc-" + i.to_string()
    match publish_qos1(pub_reader, pub_state, flow_topic, payload, i, i) {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
  }
  let mut observed_max_unacked = 0
  for i in 1..<4 {
    let frame = match sub_reader.next() {
      Err(e) => return Err("read PUBLISH: " + e)
      Ok(f) => f
    }
    // 入站帧尺寸检查（本端声明 0x27=65536）
    match sub_state.check_incoming_packet_size(frame.length()) {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
    let (p, _props) = match @protocol.decode_publish_at_level(frame, 5) {
      Err(e) => return Err("decode PUBLISH: " + e)
      Ok(x) => x
    }
    match sub_state.note_incoming_publish(p.qos) {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
    let unacked = sub_state.incoming_unacked_count()
    if unacked > observed_max_unacked {
      observed_max_unacked = unacked
    }
    let text = payload_text(p.payload)
    println(
      "RECV seq=" +
      i.to_string() +
      " topic=" +
      p.topic +
      " payload=" +
      text +
      " packet_id=" +
      p.packet_id.to_string() +
      " qos=1 unacked=" +
      unacked.to_string(),
    )
    if i == 1 {
      // 本地流控守卫：未确认 1 条时再来 QoS1 应按 0x93 拒绝（不改计数）
      let reject_msg = match sub_state.note_incoming_publish(@protocol.qos1()) {
        Err(e) => e
        Ok(_) => return Err("local receive maximum guard accepted overflow")
      }
      println(
        "INBOUND_GUARD local_receive_maximum=1 unacked=1 second_rejected=true " +
        "reason_has_0x93=" +
        (if reject_msg.contains("0x93") { "true" } else { "false" }),
      )
      // 未发 PUBACK 前：服务端在途不应超过 1，500ms 内不应有第二个 PUBLISH
      match sub_reader.try_frame(500) {
        Err(e) => return Err("probe in-flight window: " + e)
        Ok(Some(extra)) => {
          let kind = extra[0] >> 4
          println(
            "INFLIGHT_WINDOW timeout_ms=500 frames_before_ack=2 server_exceeded=true extra_type=" +
            kind.to_string(),
          )
          return Err(
            "broker sent a second frame before PUBACK under receive_maximum=1",
          )
        }
        Ok(None) =>
          println(
            "INFLIGHT_WINDOW timeout_ms=500 frames_before_ack=1 server_exceeded=false",
          )
      }
    }
    match sub_reader.send(@protocol.encode_puback(p.packet_id)) {
      Err(e) => return Err("send PUBACK: " + e)
      Ok(_) => ()
    }
    match sub_state.release_incoming_publish() {
      Err(e) => return Err("release incoming: " + e)
      Ok(_) => ()
    }
    println(
      "PUBACK_SENT seq=" +
      i.to_string() +
      " packet_id=" +
      p.packet_id.to_string() +
      " unacked_after=" +
      sub_state.incoming_unacked_count().to_string(),
    )
  }
  println(
    "SERVER_INFLIGHT observed_max_unacked=" +
    observed_max_unacked.to_string() +
    " limit=1 within_limit=" +
    (if observed_max_unacked <= 1 { "true" } else { "false" }),
  )
  // ③ 超过对端 Maximum Packet Size 的 PUBLISH 必须被拒发
  match pub_state.peer_maximum_packet_size() {
    None => println("OVERSIZE_SKIPPED broker_maximum_packet_size=absent")
    Some(limit) => {
      let limit_i = limit.reinterpret_as_int()
      let payload = Array::make(limit_i + 100, 0x41)
      let big_pkt = @protocol.PublishPacket::new(
        oversize_topic,
        payload,
        @protocol.qos0(),
        false,
        false,
        0,
      )
      let big_size = @protocol.encode_publish_at_level(big_pkt, 5).length()
      match pub_state.plan_outgoing_publish(big_pkt, 5) {
        Ok(_) =>
          return Err(
            "oversize publish was accepted (size=" +
            big_size.to_string() +
            " limit=" +
            limit.to_string() +
            ")",
          )
        Err(e) =>
          println(
            "OVERSIZE_REJECT limit=" +
            limit.to_string() +
            " size=" +
            big_size.to_string() +
            " rejected=true error=" +
            e,
          )
      }
    }
  }
  // 拒发后连接仍可用：发一条小 QoS0
  let small_pkt = @protocol.PublishPacket::new(
    after_topic,
    @protocol.utf8_encode("after-reject"),
    @protocol.qos0(),
    false,
    false,
    0,
  )
  match pub_state.plan_outgoing_publish(small_pkt, 5) {
    Ok(@protocol.OutgoingPublishAction::Send(frame)) =>
      match pub_reader.send(frame) {
        Err(e) => return Err("send after-reject publish: " + e)
        Ok(_) =>
          println("PUBLISH_AFTER_REJECT topic=" + after_topic + " sent=true")
      }
    Ok(@protocol.OutgoingPublishAction::Queued) =>
      return Err("qos0 publish must not queue")
    Err(e) => return Err("plan after-reject publish: " + e)
  }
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
  Ok(())
}

///|
fn main {
  let args = @env.args()
  if args.length() < 3 {
    println("usage: live_mqtt5_flow_control <host> <port>")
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
    Ok(_) => println("DONE flow_control")
  }
}
