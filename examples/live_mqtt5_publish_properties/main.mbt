///|
/// examples/live_mqtt5_publish_properties — MQTT 5.0 PUBLISH 属性（0x01 / 0x03 /
/// 0x26，M5.3 第七段）探针。
///
/// 运行：
///   moon run examples/live_mqtt5_publish_properties --target native -- 127.0.0.1 <port>
///
/// 流程（真实 Mosquitto 2.x，不使用桩 broker）：
/// 1. 订阅方 5.0 CONNECT + SUBSCRIBE moon/mqtt5/pubprops/#；
/// 2. 发布方 5.0 发两条 PUBLISH：
///    - 带 Payload Format Indicator=1、Content Type 与 5 条 User Property
///      （含同名重复，顺序固定），并与 Response Topic / Correlation Data 同帧；
///    - 不带属性（三项默认缺席）；
/// 3. 订阅方解码两条 PUBLISH，逐项校验属性值与 User Property 顺序经 broker
///    转发后原样到达；
/// 4. 双方 DISCONNECT。

///|
let topic_with : String = "moon/mqtt5/pubprops/with"

///|
let topic_plain : String = "moon/mqtt5/pubprops/plain"

///|
let content_expected : String = "application/json;charset=utf-8"

///|
let reply_topic_expected : String = "moon/mqtt5/pubprops/reply/1"

///|
let correlation_expected : Array[Int32] = [0xCA, 0xFE, 0x01, 0x02]

///|
let user_props_expected : Array[(String, String)] = [
  ("trace-id", "abc-123"),
  ("seq", "1"),
  ("color", "red"),
  ("seq", "2"),
  ("color", "blue"),
]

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
fn format_user_properties(props : Array[(String, String)]) -> String {
  let sb = StringBuilder()
  for i, pair in props {
    if i > 0 {
      sb.write_string("|")
    }
    sb.write_string(pair.0)
    sb.write_string("=")
    sb.write_string(pair.1)
  }
  sb.to_string()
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
  let (connack, _props) = match @protocol.decode_connack_at_level(frame, 5) {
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
fn send_publish_with_props(
  reader : FrameReader,
  topic : String,
  payload : String,
) -> Result[Unit, String] {
  let mut pkt = @protocol.PublishPacket::new(
      topic,
      @protocol.utf8_encode(payload),
      @protocol.qos0(),
      false,
      false,
      0,
    )
    .with_payload_format_indicator(1)
    .with_content_type(content_expected)
    .with_response_topic(reply_topic_expected)
    .with_correlation_data(correlation_expected)
  for pair in user_props_expected {
    pkt = pkt.with_user_property(pair.0, pair.1)
  }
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
    " payload_format_indicator=1 content_type=" +
    content_expected +
    " user_properties=" +
    user_props_expected.length().to_string() +
    " response_topic=" +
    reply_topic_expected +
    " correlation_data=" +
    hex(correlation_expected),
  )
  Ok(())
}

///|
fn send_plain_publish(
  reader : FrameReader,
  topic : String,
  payload : String,
) -> Result[Unit, String] {
  let pkt = @protocol.PublishPacket::new(
    topic,
    @protocol.utf8_encode(payload),
    @protocol.qos0(),
    false,
    false,
    0,
  )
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
    " payload_format_indicator=absent content_type=absent user_properties=0" +
    " response_topic=absent correlation_data=absent",
  )
  Ok(())
}

///|
fn user_props_equal(
  actual : Array[(String, String)],
  expected : Array[(String, String)],
) -> Bool {
  if actual.length() != expected.length() {
    return false
  }
  for i in 0..<expected.length() {
    if actual[i].0 != expected[i].0 || actual[i].1 != expected[i].1 {
      return false
    }
  }
  true
}

///|
fn recv_and_check_with(
  reader : FrameReader,
  expected_topic : String,
  expected_payload : String,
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
  let pfi = match p.payload_format_indicator {
    Some(v) => v
    None => return Err("payload format indicator missing")
  }
  if pfi != 1 {
    return Err("payload format indicator mismatch: got " + pfi.to_string())
  }
  let ct = match p.content_type {
    Some(v) => v
    None => return Err("content type missing")
  }
  if ct != content_expected {
    return Err("content type mismatch: got " + ct)
  }
  if !user_props_equal(p.user_properties, user_props_expected) {
    return Err(
      "user properties mismatch: got " +
      format_user_properties(p.user_properties),
    )
  }
  let rt = match p.response_topic {
    Some(v) => v
    None => return Err("response topic missing")
  }
  if rt != reply_topic_expected {
    return Err("response topic mismatch: got " + rt)
  }
  let cd = match p.correlation_data {
    Some(v) => v
    None => return Err("correlation data missing")
  }
  if cd != correlation_expected {
    return Err("correlation data mismatch: got " + hex(cd))
  }
  if props.length() != 137 {
    return Err(
      "unexpected properties length: got " +
      props.length().to_string() +
      " expected 137",
    )
  }
  println(
    "RECV topic=" +
    p.topic +
    " payload=" +
    text +
    " payload_format_indicator=" +
    pfi.to_string() +
    " content_type=" +
    ct +
    " user_properties=" +
    p.user_properties.length().to_string() +
    " props_bytes=" +
    props.length().to_string(),
  )
  println("USER_PROPERTIES_ORDER " + format_user_properties(p.user_properties))
  println(
    "CHECK payload_format_indicator_exact=true content_type_exact=true " +
    "user_properties_order_exact=true response_topic_exact=true " +
    "correlation_data_exact=true",
  )
  Ok(())
}

///|
fn recv_and_check_plain(
  reader : FrameReader,
  expected_topic : String,
  expected_payload : String,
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
  match p.payload_format_indicator {
    Some(_) => return Err("plain publish must have no payload format indicator")
    None => ()
  }
  match p.content_type {
    Some(_) => return Err("plain publish must have no content type")
    None => ()
  }
  if p.user_properties.length() != 0 {
    return Err("plain publish must have no user properties")
  }
  match p.response_topic {
    Some(_) => return Err("plain publish must have no response topic")
    None => ()
  }
  match p.correlation_data {
    Some(_) => return Err("plain publish must have no correlation data")
    None => ()
  }
  if props.length() != 0 {
    return Err(
      "plain publish must have empty properties, got " +
      props.length().to_string() +
      " bytes",
    )
  }
  println(
    "RECV topic=" +
    p.topic +
    " payload=" +
    text +
    " payload_format_indicator=absent content_type=absent user_properties=0" +
    " props_bytes=0",
  )
  println(
    "ABSENT_CHECK payload_format_indicator_absent=true content_type_absent=true " +
    "user_properties_empty=true response_topic_absent=true " +
    "correlation_data_absent=true",
  )
  Ok(())
}

///|
fn run_session(host : String, port : Int32) -> Result[Unit, String] {
  let stamp = @env.now().to_string()
  let cid_sub = "moon-mqtt5-pubprops-sub-" + stamp
  let cid_pub = "moon-mqtt5-pubprops-pub-" + stamp
  let (sub_reader, sub_client) = match
    connect_client(host, port, cid_sub, "subscriber") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let sub_pkt = @protocol.SubscribePacket::new(1, [
    @protocol.Subscription::new("moon/mqtt5/pubprops/#", @protocol.qos1()),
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
  println("SUBSCRIBE filter=moon/mqtt5/pubprops/# packet_id=1 accepted=true")
  let (pub_reader, pub_client) = match
    connect_client(host, port, cid_pub, "publisher") {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  match send_publish_with_props(pub_reader, topic_with, "pubprops-payload") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match send_plain_publish(pub_reader, topic_plain, "pubprops-plain") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match recv_and_check_with(sub_reader, topic_with, "pubprops-payload") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match recv_and_check_plain(sub_reader, topic_plain, "pubprops-plain") {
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
  Ok(())
}

///|
fn main {
  let args = @env.args()
  if args.length() < 3 {
    println("usage: live_mqtt5_publish_properties <host> <port>")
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
    Ok(_) => println("DONE publish_properties")
  }
}
