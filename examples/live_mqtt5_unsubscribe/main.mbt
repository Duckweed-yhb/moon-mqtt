///|
/// examples/live_mqtt5_unsubscribe — MQTT 5.0 UNSUBSCRIBE / UNSUBACK 真实
/// Mosquitto 探针（M5.3 第十二段，0.7.18）。
///
/// 运行：
///   moon run examples/live_mqtt5_unsubscribe --target native -- 127.0.0.1 <port>
///
/// 流程（真实 Mosquitto 2.1.4，不使用桩 broker）：
/// 1. 订阅方与发布方 5.0 CONNECT 协商 level 5；订阅方以 QoS 1 订阅
///    moon/mqtt5/unsubscribe/#；
/// 2. 发布方发一条 QoS 1 PUBLISH，订阅方收到一次并回 PUBACK；
/// 3. 订阅方发 5.0 UNSUBSCRIBE（packet_id=2，携带 0x26 User Property），
///    读 broker 的 5.0 UNSUBACK 并解析 Reason Code / 属性；
/// 4. 发布方再发一条 QoS 1 PUBLISH，订阅方在 500ms 窗口内确认没有收到，
///    发布方读回 PUBACK（打印 broker 实际 Reason Code，不预设）；
/// 5. 订阅方对从未订阅过的过滤器发 5.0 UNSUBSCRIBE（packet_id=3），读
///    UNSUBACK 并如实打印 Mosquitto 返回的 Reason Code（不预设）；
/// 6. 双方 DISCONNECT。
///
/// 边界：本探针只观察线上 UNSUBACK Reason Code、属性与退订后无投递；
/// broker 内部订阅表状态不可观测，末尾打印 BOUNDARY 行。UNSUBACK 的其它
/// 拒绝原因码（0x80/0x83/0x87/0x8F/0x91）未在真实链路上构造，由白盒覆盖。

///|
let unsub_filter : String = "moon/mqtt5/unsubscribe/#"

///|
let unsub_topic : String = "moon/mqtt5/unsubscribe/data"

///|
let unsub_missing_filter : String = "moon/mqtt5/unsubscribe/never-subscribed"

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
fn publish_qos1(
  reader : FrameReader,
  topic : String,
  payload : String,
  phase : String,
  pid : Int32,
) -> Result[Unit, String] {
  let pkt = @protocol.PublishPacket::new(
    topic,
    @protocol.utf8_encode(payload),
    @protocol.qos1(),
    false,
    false,
    pid,
  )
  match reader.send(@protocol.encode_publish_at_level(pkt, 5)) {
    Err(e) => return Err("send PUBLISH: " + e)
    Ok(_) => ()
  }
  println(
    "PUBLISH_SENT phase=" +
    phase +
    " topic=" +
    topic +
    " payload=" +
    payload +
    " qos=1 packet_id=" +
    pid.to_string(),
  )
  let ack = match reader.next() {
    Err(e) => return Err("read PUBACK: " + e)
    Ok(f) => f
  }
  if ack[0] >> 4 != 4 {
    return Err("expected PUBACK, got type " + (ack[0] >> 4).to_string())
  }
  match @protocol.decode_puback_at_level(ack, 5) {
    Err(e) => return Err("decode PUBACK: " + e)
    Ok((ack_pid, reason, props)) => {
      if ack_pid != pid {
        return Err(
          "PUBACK packet id mismatch: got " +
          ack_pid.to_string() +
          " expected " +
          pid.to_string(),
        )
      }
      println(
        "PUBACK_RECV role=publisher phase=" +
        phase +
        " packet_id=" +
        ack_pid.to_string() +
        " reason=0x" +
        hex([reason]) +
        " props_bytes=" +
        props.length().to_string(),
      )
    }
  }
  Ok(())
}

///|
fn recv_qos1(
  reader : FrameReader,
  expected_topic : String,
  expected_payload : String,
  phase : String,
) -> Result[Unit, String] {
  let frame = match reader.next() {
    Err(e) => return Err("read forwarded PUBLISH: " + e)
    Ok(f) => f
  }
  if frame[0] >> 4 != 3 {
    return Err(
      "expected forwarded PUBLISH, got type " + (frame[0] >> 4).to_string(),
    )
  }
  let (pkt, props) = match @protocol.decode_publish_at_level(frame, 5) {
    Err(e) => return Err("decode forwarded PUBLISH: " + e)
    Ok(x) => x
  }
  if pkt.topic != expected_topic {
    return Err("unexpected forwarded topic: " + pkt.topic)
  }
  let text = payload_text(pkt.payload)
  if text != expected_payload {
    return Err("unexpected forwarded payload: " + text)
  }
  match reader.send(@protocol.encode_puback(pkt.packet_id)) {
    Err(e) => return Err("send subscriber PUBACK: " + e)
    Ok(_) => ()
  }
  println(
    "RECV phase=" +
    phase +
    " topic=" +
    pkt.topic +
    " payload=" +
    text +
    " qos=1 props_bytes=" +
    props.length().to_string(),
  )
  println(
    "PUBACK_SENT role=subscriber phase=" +
    phase +
    " packet_id=" +
    pkt.packet_id.to_string(),
  )
  Ok(())
}

///|
fn send_unsubscribe(
  reader : FrameReader,
  packet_id : Int32,
  filter : String,
  with_property : Bool,
) -> Result[Unit, String] {
  let mut pkt = @protocol.UnsubscribePacket::new(packet_id, [filter])
  if with_property {
    pkt = pkt.with_user_property("trace", "unsub-" + packet_id.to_string())
  }
  let frame = match @protocol.encode_unsubscribe_at_level(pkt, 5) {
    Err(e) => return Err("encode UNSUBSCRIBE: " + e)
    Ok(f) => f
  }
  match reader.send(frame) {
    Err(e) => return Err("send UNSUBSCRIBE: " + e)
    Ok(_) => ()
  }
  println(
    "UNSUBSCRIBE_SENT role=subscriber packet_id=" +
    packet_id.to_string() +
    " filter=" +
    filter +
    " user_properties=" +
    (if with_property { "1" } else { "0" }),
  )
  let ack_frame = match reader.next() {
    Err(e) => return Err("read UNSUBACK: " + e)
    Ok(f) => f
  }
  if ack_frame[0] >> 4 != 11 {
    return Err("expected UNSUBACK, got type " + (ack_frame[0] >> 4).to_string())
  }
  let ack = match @protocol.decode_unsuback_at_level(ack_frame, 5) {
    Err(e) => return Err("decode UNSUBACK: " + e)
    Ok(x) => x
  }
  if ack.packet_id != packet_id {
    return Err(
      "UNSUBACK packet id mismatch: got " +
      ack.packet_id.to_string() +
      " expected " +
      packet_id.to_string(),
    )
  }
  if ack.reason_codes.length() != 1 {
    return Err(
      "expected one UNSUBACK reason code, got " +
      ack.reason_codes.length().to_string(),
    )
  }
  let reason = ack.reason_codes[0]
  let reason_string = match ack.properties.reason_string {
    Some(s) => s
    None => "absent"
  }
  println(
    "UNSUBACK_RECV role=subscriber packet_id=" +
    ack.packet_id.to_string() +
    " reason=0x" +
    hex([reason]) +
    " reason_codes=1 reason_string=" +
    reason_string +
    " user_properties=" +
    ack.properties.user_properties.length().to_string(),
  )
  Ok(())
}

///|
fn run_session(host : String, port : Int32) -> Result[Unit, String] {
  let stamp = @env.now().to_string()
  let cid_sub = "moon-mqtt5-unsub-sub-" + stamp
  let cid_pub = "moon-mqtt5-unsub-pub-" + stamp
  let (sub_reader, sub_client) = match
    connect_client(host, port, cid_sub, "subscriber") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let sub_pkt = @protocol.SubscribePacket::new(1, [
    @protocol.Subscription::new(unsub_filter, @protocol.qos1()),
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
    unsub_filter +
    " packet_id=" +
    suback.packet_id.to_string() +
    " accepted=true",
  )
  let (pub_reader, pub_client) = match
    connect_client(host, port, cid_pub, "publisher") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  // 1. 订阅后先收到一次
  match publish_qos1(pub_reader, unsub_topic, "before-unsub", "before", 1) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match recv_qos1(sub_reader, unsub_topic, "before-unsub", "before") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  // 2. 退订已订阅的过滤器（带 0x26 User Property）
  match send_unsubscribe(sub_reader, 2, unsub_filter, true) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  // 3. 再发布，确认订阅方不再收到；发布方读 broker 的 PUBACK（打印实际 reason）
  match publish_qos1(pub_reader, unsub_topic, "after-unsub", "after", 2) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match sub_reader.try_frame(500) {
    Err(e) => return Err("probe after unsubscribe: " + e)
    Ok(Some(frame)) =>
      return Err(
        "received frame after unsubscribe, type=" + (frame[0] >> 4).to_string(),
      )
    Ok(None) =>
      println("NO_DELIVERY_AFTER_UNSUBSCRIBE timeout_ms=500 received=false")
  }
  // 4. 退订从未订阅过的过滤器：Reason Code 以 Mosquitto 实测为准（不预设）
  match send_unsubscribe(sub_reader, 3, unsub_missing_filter, false) {
    Err(e) => return Err(e)
    Ok(_) => ()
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
  println(
    "BOUNDARY broker_internal_subscription_state=not-observable note=only_unsuback_reason_properties_and_post_unsubscribe_no_delivery_observed",
  )
  Ok(())
}

///|
fn main {
  let args = @env.args()
  if args.length() < 3 {
    println("usage: live_mqtt5_unsubscribe <host> <port>")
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
    Ok(_) => println("DONE mqtt5_unsubscribe")
  }
}
