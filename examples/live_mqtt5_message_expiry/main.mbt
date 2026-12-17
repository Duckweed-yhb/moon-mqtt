///|
/// examples/live_mqtt5_message_expiry — MQTT 5.0 Message Expiry Interval（0x02，
/// PUBLISH 侧，M5.3 第五段）探针。
///
/// 运行：
///   moon run examples/live_mqtt5_message_expiry --target native -- 127.0.0.1 <port>
///
/// 流程（真实 Mosquitto 2.x，不使用桩 broker）：
/// 1. 订阅方以 5.0 CONNECT 并订阅 moon/mqtt5/expiry/#；
/// 2. 发布方以 5.0 发两条 PUBLISH：
///    - 带 Message Expiry Interval=120（属性 0x02 写入 PUBLISH Properties）；
///    - 不带 0x02（属性缺失，默认不过期）；
/// 3. 订阅方解码两条 PUBLISH，暴露 message_expiry_interval 并打印回读值；
/// 4. 本地投递判定演示（MQTT 5 §3.3.2.4）：
///    - 带 120 的消息：等待 0/119 秒 → DELIVER，等待 120 秒 → DROP 并打印原因；
///    - 无 0x02 的消息：等待 4294967295 秒仍 DELIVER（默认不过期）；
/// 5. 双方 DISCONNECT。

///|
let topic_with : String = "moon/mqtt5/expiry/with"

///|
let topic_none : String = "moon/mqtt5/expiry/none"

///|
let payload_with : String = "expiry-120"

///|
let payload_none : String = "expiry-absent"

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
fn FrameReader::next(self : FrameReader) -> Result[Array[Int32], String] {
  while true {
    match split_frame(self.buffer) {
      Err(e) => return Err(e)
      Ok(Some(frame)) => {
        let rest : Array[Int32] = []
        for i in frame.length()..<self.buffer.length() {
          rest.push(self.buffer[i])
        }
        self.buffer = rest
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
fn expect_connack(reader : FrameReader, label : String) -> Result[Unit, String] {
  let frame = match reader.next() {
    Err(e) => return Err(label + " read CONNACK: " + e)
    Ok(f) => f
  }
  let (connack, _props) = match @protocol.decode_connack_at_level(frame, 5) {
    Err(e) => return Err(label + " decode CONNACK: " + e)
    Ok(x) => x
  }
  match @protocol.negotiate_protocol_level(5, connack) {
    Err(e) => return Err(label + " negotiate: " + e)
    Ok(level) =>
      if level != 5 {
        return Err(
          label + " expected negotiated level 5, got " + level.to_string(),
        )
      }
  }
  Ok(())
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
  let bytes = @protocol.encode_connect_at_level(
    @protocol.ConnectPacket::new(cid),
    5,
  )
  match reader.send(bytes) {
    Err(e) => return Err(role + " send CONNECT: " + e)
    Ok(_) => ()
  }
  match expect_connack(reader, role) {
    Err(e) => return Err(e)
    Ok(_) => ()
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
  Ok((reader, client))
}

///|
fn send_probe_publish(
  reader : FrameReader,
  topic : String,
  payload : String,
  expiry : UInt32,
) -> Result[Unit, String] {
  let pkt = @protocol.PublishPacket::new(
    topic,
    @protocol.utf8_encode(payload),
    @protocol.qos0(),
    false,
    false,
    0,
  ).with_message_expiry_interval(expiry)
  let bytes = @protocol.encode_publish_at_level(pkt, 5)
  match reader.send(bytes) {
    Err(e) => return Err("send PUBLISH: " + e)
    Ok(_) => ()
  }
  println(
    "PUBLISH_SENT topic=" +
    topic +
    " payload=" +
    payload +
    " message_expiry_interval=" +
    expiry.to_string(),
  )
  Ok(())
}

///|
fn recv_and_check(
  reader : FrameReader,
  expected_topic : String,
  expected_payload : String,
  expected_expiry : UInt32,
) -> Result[Unit, String] {
  let frame = match reader.next() {
    Err(e) => return Err("read PUBLISH: " + e)
    Ok(f) => f
  }
  let kind = frame[0] >> 4
  if kind != 3 {
    return Err("expected PUBLISH, got packet type " + kind.to_string())
  }
  let (p, props) = match @protocol.decode_publish_at_level(frame, 5) {
    Err(e) => return Err("decode PUBLISH: " + e)
    Ok(x) => x
  }
  if p.topic != expected_topic {
    return Err("unexpected topic: " + p.topic)
  }
  let text = payload_text(p.payload)
  if text != expected_payload {
    return Err("unexpected payload: " + text)
  }
  let parsed_expiry = match @protocol.decode_message_expiry_interval(props) {
    Err(e) => return Err("decode 0x02 from props: " + e)
    Ok(None) => 0U
    Ok(Some(v)) => v
  }
  if parsed_expiry != expected_expiry {
    return Err(
      "property parser mismatch: got " +
      parsed_expiry.to_string() +
      " expected " +
      expected_expiry.to_string(),
    )
  }
  if p.message_expiry_interval != expected_expiry {
    return Err(
      "publish field mismatch: got " +
      p.message_expiry_interval.to_string() +
      " expected " +
      expected_expiry.to_string(),
    )
  }
  println(
    "RECV topic=" +
    p.topic +
    " payload=" +
    text +
    " message_expiry_interval=" +
    p.message_expiry_interval.to_string() +
    " props_bytes=" +
    props.length().to_string(),
  )
  // 本地缓存等待时间 = 0：未过期 → 投递
  if p.is_expired(0U) {
    return Err("freshly received message must not be expired")
  }
  match p.message_expiry_drop_reason(0U) {
    Some(_) => return Err("fresh message must have no drop reason")
    None => ()
  }
  println(
    "DELIVER topic=" +
    p.topic +
    " payload=" +
    text +
    " elapsed_seconds=0 reason=not_expired",
  )
  if expected_expiry == 120U {
    // 等待 119 秒：仍未到 120 秒 → 投递
    if p.is_expired(119U) {
      return Err("elapsed 119s must still be deliverable")
    }
    println(
      "DELIVER topic=" +
      p.topic +
      " payload=" +
      text +
      " elapsed_seconds=119 reason=not_expired",
    )
    // 等待 120 秒：达到剩余寿命 → 按 §3.3.2.4 不投递，记录原因
    let reason = match p.message_expiry_drop_reason(120U) {
      Some(r) => r
      None => return Err("elapsed 120s must be expired")
    }
    println(
      "DROP topic=" +
      p.topic +
      " payload=" +
      text +
      " elapsed_seconds=120 reason=" +
      reason,
    )
  } else {
    // 0 / 缺失：默认不过期，等待任意长也不丢弃
    if p.is_expired(4294967295U) {
      return Err("absent expiry must never expire")
    }
    match p.message_expiry_drop_reason(4294967295U) {
      Some(_) => return Err("absent expiry must have no drop reason")
      None => ()
    }
    println(
      "DELIVER topic=" +
      p.topic +
      " payload=" +
      text +
      " elapsed_seconds=4294967295 reason=no_expiry",
    )
  }
  Ok(())
}

///|
fn run_session(host : String, port : Int32) -> Result[Unit, String] {
  let stamp = @env.now().to_string()
  let cid_sub = "moon-mqtt5-expiry-sub-" + stamp
  let cid_pub = "moon-mqtt5-expiry-pub-" + stamp
  let (sub_reader, sub_client) = match
    connect_client(host, port, cid_sub, "subscriber") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  // 订阅通配过滤器
  let sub_pkt = @protocol.SubscribePacket::new(1, [
    @protocol.Subscription::new("moon/mqtt5/expiry/#", @protocol.qos1()),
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
    "SUBSCRIBE filter=moon/mqtt5/expiry/# packet_id=" +
    suback.packet_id.to_string() +
    " accepted=true",
  )
  let (pub_reader, pub_client) = match
    connect_client(host, port, cid_pub, "publisher") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  match send_probe_publish(pub_reader, topic_with, payload_with, 120U) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match send_probe_publish(pub_reader, topic_none, payload_none, 0U) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match recv_and_check(sub_reader, topic_with, payload_with, 120U) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match recv_and_check(sub_reader, topic_none, payload_none, 0U) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  // 收尾：双方正常 DISCONNECT（5.0：RL=0 的 Normal disconnection）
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
    println("usage: live_mqtt5_message_expiry <host> <port>")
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
    Ok(_) => println("DONE message_expiry")
  }
}
