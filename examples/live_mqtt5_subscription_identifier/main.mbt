///|
/// examples/live_mqtt5_subscription_identifier — MQTT 5.0 0x0B 探针（M5.3 第三段）。
///
/// 运行：
///   moon run examples/live_mqtt5_subscription_identifier --target native -- 127.0.0.1 18835
///
/// 流程（全部 5.0）：
/// 1. 单订阅带 Subscription Identifier=7 → 发布 → PUBLISH 回传 id=7；
/// 2. 多订阅不同 id：两个 SUBSCRIBE 分别带 11 / 12 → 各自 PUBLISH 回传对应 id；
/// 3. 多订阅同 id：同一 SUBSCRIBE 两个重叠过滤器共用 id=21 → 命中两个订阅的
///    发布按 id 合并为一份 PUBLISH（id=21 一次）；
/// 4. 不传 id 的订阅 → 回送 PUBLISH 不带 0x0B；
/// 5. DISCONNECT 用 reason code 白名单分类 0x00（Normal disconnection）。
///
/// 对端是 scripts/stub_broker_311.py --v5-subscription-identifier（测试夹具，不是
/// 可互操作对端）；任何一步不符都以退出码 1 结束。

///|
let topic_single : String = "moon/mqtt5/subid/single"

///|
let topic_multi_a : String = "moon/mqtt5/subid/multi/a"

///|
let topic_multi_b : String = "moon/mqtt5/subid/multi/b"

///|
let topic_same_hash : String = "moon/mqtt5/subid/same/#"

///|
let topic_same_exact : String = "moon/mqtt5/subid/same"

///|
let topic_none : String = "moon/mqtt5/subid/none"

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
fn ids_text(ids : Array[Int32]) -> String {
  if ids.length() == 0 {
    return "none"
  }
  let sb = StringBuilder()
  for i in 0..<ids.length() {
    if i > 0 {
      sb.write_string(",")
    }
    sb.write_string(ids[i].to_string())
  }
  sb.to_string()
}

///|
fn send_subscribe(
  reader : FrameReader,
  packet_id : Int32,
  subs : Array[@protocol.Subscription],
  identifier : Int32?,
) -> Result[Unit, String] {
  let pkt0 = @protocol.SubscribePacket::new(packet_id, subs)
  let pkt = match identifier {
    Some(id) => pkt0.with_subscription_identifier(id)
    None => pkt0
  }
  match reader.send(@protocol.encode_subscribe_at_level(pkt, 5)) {
    Err(e) => return Err("send SUBSCRIBE: " + e)
    Ok(_) => ()
  }
  let id_text = match identifier {
    Some(id) => id.to_string()
    None => "absent"
  }
  println(
    "SUBSCRIBE packet_id=" +
    packet_id.to_string() +
    " topics=" +
    subs.length().to_string() +
    " id=" +
    id_text,
  )
  let frame = match reader.next() {
    Err(e) => return Err("read SUBACK: " + e)
    Ok(f) => f
  }
  let suback = match @protocol.decode_suback_at_level(frame, 5) {
    Err(e) => return Err("decode SUBACK: " + e)
    Ok((s, _)) => s
  }
  if !suback.all_accepted() {
    return Err("SUBACK rejected")
  }
  println("SUBACK packet_id=" + suback.packet_id.to_string() + " accepted=true")
  Ok(())
}

///|
fn publish_and_collect(
  reader : FrameReader,
  topic : String,
  payload : String,
) -> Result[Array[@protocol.PublishPacket], String] {
  let pkt = @protocol.PublishPacket::new(
    topic,
    @protocol.utf8_encode(payload),
    @protocol.qos0(),
    false,
    false,
    0,
  )
  match reader.send(@protocol.encode_publish_at_level(pkt, 5)) {
    Err(e) => return Err("send PUBLISH: " + e)
    Ok(_) => ()
  }
  println("PUBLISH_SENT topic=" + topic + " payload=" + payload)
  match reader.send(@protocol.encode_pingreq()) {
    Err(e) => return Err("send PINGREQ: " + e)
    Ok(_) => ()
  }
  let out : Array[@protocol.PublishPacket] = []
  while true {
    let frame = match reader.next() {
      Err(e) => return Err("read forwarded PUBLISH: " + e)
      Ok(f) => f
    }
    let kind = frame[0] >> 4
    if kind == 13 {
      return Ok(out)
    } else if kind == 3 {
      match @protocol.decode_publish_at_level(frame, 5) {
        Err(e) => return Err("decode PUBLISH: " + e)
        Ok((p, _)) => out.push(p)
      }
    } else {
      return Err("unexpected frame type " + kind.to_string())
    }
  }
  Err("unreachable")
}

///|
fn ids_equal(a : Array[Int32], b : Array[Int32]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i in 0..<a.length() {
    if a[i] != b[i] {
      return false
    }
  }
  true
}

///|
fn expect_one(
  publishes : Array[@protocol.PublishPacket],
  topic : String,
  expected_ids : Array[Int32],
  expected_payload : String,
) -> Result[Unit, String] {
  if publishes.length() != 1 {
    return Err("expected 1 PUBLISH, got " + publishes.length().to_string())
  }
  let p = publishes[0]
  if p.topic != topic {
    return Err("unexpected topic: " + p.topic)
  }
  if !ids_equal(p.subscription_identifiers, expected_ids) {
    return Err(
      "ids mismatch: got " +
      ids_text(p.subscription_identifiers) +
      " expected " +
      ids_text(expected_ids),
    )
  }
  let text = payload_text(p.payload)
  if text != expected_payload {
    return Err("unexpected payload: " + text)
  }
  println(
    "MESSAGE topic=" +
    p.topic +
    " ids=" +
    ids_text(p.subscription_identifiers) +
    " payload=" +
    text,
  )
  Ok(())
}

///|
fn run_session(
  client : @transport.TcpClient,
  host : String,
  port : Int32,
) -> Result[Unit, String] {
  let reader = FrameReader::new(client)
  let cid = "moon-mqtt5-subid-" + @env.now().to_string()
  match
    reader.send(
      @protocol.encode_connect_at_level(@protocol.ConnectPacket::new(cid), 5),
    ) {
    Err(e) => return Err("send CONNECT: " + e)
    Ok(_) => ()
  }
  println("CONNECT host=" + host + ":" + port.to_string() + " level=5")
  let connack_frame = match reader.next() {
    Err(e) => return Err("read CONNACK: " + e)
    Ok(f) => f
  }
  let connack = match @protocol.decode_connack_at_level(connack_frame, 5) {
    Err(e) => return Err("decode CONNACK: " + e)
    Ok((c, _)) => c
  }
  match @protocol.negotiate_protocol_level(5, connack) {
    Err(e) => return Err(e)
    Ok(level) =>
      if level != 5 {
        return Err("expected negotiated level 5, got " + level.to_string())
      }
  }
  println("CONNACK level=5 accepted=true")

  // 1. 单订阅带 id 7。
  match
    send_subscribe(
      reader,
      1,
      [@protocol.Subscription::new(topic_single, @protocol.qos1())],
      Some(7),
    ) {
    Err(e) => return Err("single subscribe: " + e)
    Ok(_) => ()
  }
  let single = match publish_and_collect(reader, topic_single, "single-ok") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  match expect_one(single, topic_single, [7], "single-ok") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  println("SINGLE id=7")

  // 2. 多订阅不同 id（两个 SUBSCRIBE 报文分别带 11 / 12）。
  match
    send_subscribe(
      reader,
      2,
      [@protocol.Subscription::new(topic_multi_a, @protocol.qos1())],
      Some(11),
    ) {
    Err(e) => return Err("multi a subscribe: " + e)
    Ok(_) => ()
  }
  match
    send_subscribe(
      reader,
      3,
      [@protocol.Subscription::new(topic_multi_b, @protocol.qos1())],
      Some(12),
    ) {
    Err(e) => return Err("multi b subscribe: " + e)
    Ok(_) => ()
  }
  let ma = match publish_and_collect(reader, topic_multi_a, "multi-a-ok") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  match expect_one(ma, topic_multi_a, [11], "multi-a-ok") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let mb = match publish_and_collect(reader, topic_multi_b, "multi-b-ok") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  match expect_one(mb, topic_multi_b, [12], "multi-b-ok") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  println("MULTI_DIFFERENT ids=11,12")

  // 3. 多订阅同 id：同一 SUBSCRIBE 两个重叠过滤器共用 id=21，命中两个订阅的
  //    发布按 id 合并为一份 PUBLISH（id=21 只出现一次）。
  match
    send_subscribe(
      reader,
      4,
      [
        @protocol.Subscription::new(topic_same_hash, @protocol.qos1()),
        @protocol.Subscription::new(topic_same_exact, @protocol.qos1()),
      ],
      Some(21),
    ) {
    Err(e) => return Err("same id subscribe: " + e)
    Ok(_) => ()
  }
  let same = match publish_and_collect(reader, topic_same_exact, "same-ok") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  // 规范允许服务端对命中多个同 id 订阅的发布二选一：合并为 1 份（桩），
  // 或按订阅各发 1 份且每份都带同一 id（Mosquitto 2.1.4）。两种都接受。
  if same.length() < 1 || same.length() > 2 {
    return Err(
      "expected 1 or 2 PUBLISH for same-id overlap, got " +
      same.length().to_string(),
    )
  }
  for p in same {
    if p.topic != topic_same_exact {
      return Err("unexpected same-id topic: " + p.topic)
    }
    if !ids_equal(p.subscription_identifiers, [21]) {
      return Err(
        "same-id PUBLISH ids mismatch: " + ids_text(p.subscription_identifiers),
      )
    }
    let text = payload_text(p.payload)
    if text != "same-ok" {
      return Err("unexpected same-id payload: " + text)
    }
    println(
      "MESSAGE topic=" +
      p.topic +
      " ids=" +
      ids_text(p.subscription_identifiers) +
      " payload=" +
      text,
    )
  }
  println("GROUPED count=" + same.length().to_string() + " ids=21")

  // 4. 不传 id 的订阅：回送 PUBLISH 不带 0x0B。
  match
    send_subscribe(
      reader,
      5,
      [@protocol.Subscription::new(topic_none, @protocol.qos1())],
      None,
    ) {
    Err(e) => return Err("no-id subscribe: " + e)
    Ok(_) => ()
  }
  let none = match publish_and_collect(reader, topic_none, "none-ok") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  match expect_one(none, topic_none, [], "none-ok") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  println("NO_ID_PROPERTY ids=0")

  // 5. DISCONNECT 正常断开：用 reason code 白名单分类 0x00。
  let rc = @protocol.classify_disconnect_reason(0)
  if rc.is_unknown() || rc.raw() != 0 {
    return Err("reason code 0x00 must map to Normal disconnection")
  }
  let rc_name = match rc.name() {
    Some(n) => n
    None => return Err("reason code 0x00 has no name")
  }
  match reader.send([0xE0, 0x00]) {
    Err(e) => return Err("send DISCONNECT: " + e)
    Ok(_) => ()
  }
  println("DISCONNECT level=5 reason=0x00 name=" + rc_name)
  Ok(())
}

///|
fn main {
  let args = @env.args()
  if args.length() < 3 {
    println("usage: live_mqtt5_subscription_identifier <host> <port>")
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
  let client = match @transport.connect(host, port) {
    Err(e) => {
      println("connect failed: " + e)
      @env.exit(1)
      return
    }
    Ok(c) => c
  }
  let outcome = run_session(client, host, port)
  client.close()
  match outcome {
    Err(e) => {
      println("FAILED: " + e)
      @env.exit(1)
    }
    Ok(_) => println("DONE subscription_identifier")
  }
}
