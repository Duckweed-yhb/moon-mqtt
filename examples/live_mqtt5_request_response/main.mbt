///|
/// examples/live_mqtt5_request_response — MQTT 5.0 请求/响应属性（0x19/0x1A/
/// 0x08/0x09，M5.3 第六段）探针。
///
/// 运行：
///   moon run examples/live_mqtt5_request_response --target native -- 127.0.0.1 <port>
///
/// 流程（真实 Mosquitto 2.x，不使用桩 broker）：
/// 1. 订阅方以 5.0 CONNECT 携带 Request Response Information=1（0x19），
///    解码 CONNACK 属性段并尝试读出 Response Information（0x1A）；若 broker
///    未下发 0x1A 或 CONNACK 里先出现其它属性，如实打印状态与原始属性字节；
/// 2. 订阅 moon/mqtt5/reqresp/#；
/// 3. 发布方以 5.0 发两条 PUBLISH：
///    - 带 Response Topic（0x08）与 Correlation Data（0x09）；
///    - 不带属性（默认属性缺席）；
/// 4. 订阅方解码两条 PUBLISH，校验 Response Topic / Correlation Data 经 broker
///    转发后原样到达，无属性那条两项均为 None；
/// 5. 双方 DISCONNECT。

///|
let topic_request : String = "moon/mqtt5/reqresp/request"

///|
let topic_plain : String = "moon/mqtt5/reqresp/plain"

///|
let topic_reply : String = "moon/mqtt5/reqresp/reply/1"

///|
let correlation_expected : Array[Int32] = [0xCA, 0xFE, 0x01, 0x02]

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
fn report_response_information(
  role : String,
  props : Array[Int32],
) -> Result[Unit, String] {
  println(
    "CONNACK role=" +
    role +
    " props_bytes=" +
    props.length().to_string() +
    " props_hex=" +
    hex(props),
  )
  match @protocol.decode_response_information(props) {
    Ok(Some(v)) =>
      println(
        "RESPONSE_INFORMATION role=" + role + " status=present value=" + v,
      )
    Ok(None) => println("RESPONSE_INFORMATION role=" + role + " status=absent")
    Err(e) =>
      // CONNACK 属性段可能先出现其它 5.0 属性：单个属性解析器按设计拒绝未知
      // id，不猜测其长度；如实打印未解析原因与原始字节，不伪造 Response Information。
      println(
        "RESPONSE_INFORMATION role=" + role + " status=unparsed detail=" + e,
      )
  }
  Ok(())
}

///|
fn connect_client(
  host : String,
  port : Int32,
  cid : String,
  role : String,
  request_info : Bool,
) -> Result[(FrameReader, @transport.TcpClient), String] {
  let client = match @transport.connect(host, port) {
    Err(e) => return Err(role + " connect failed: " + e)
    Ok(c) => c
  }
  let reader = FrameReader::new(client)
  let base = @protocol.ConnectPacket::new(cid)
  let pkt = if request_info {
    base.with_request_response_information(1)
  } else {
    base
  }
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
  println(
    "CONNECT role=" +
    role +
    " client_id=" +
    cid +
    " host=" +
    host +
    ":" +
    port.to_string() +
    " level=5 request_response_information=" +
    (if request_info { "1" } else { "0" }),
  )
  match report_response_information(role, props) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  Ok((reader, client))
}

///|
fn send_request_publish(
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
    .with_response_topic(topic_reply)
    .with_correlation_data(correlation_expected)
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
    " response_topic=" +
    topic_reply +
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
    " response_topic=absent correlation_data=absent",
  )
  Ok(())
}

///|
fn recv_and_check_request(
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
  let rt = match p.response_topic {
    Some(v) => v
    None => return Err("response topic missing on forwarded publish")
  }
  if rt != topic_reply {
    return Err("response topic mismatch: got " + rt)
  }
  let cd = match p.correlation_data {
    Some(v) => v
    None => return Err("correlation data missing on forwarded publish")
  }
  if cd != correlation_expected {
    return Err("correlation data mismatch: got " + hex(cd))
  }
  println(
    "RECV topic=" +
    p.topic +
    " payload=" +
    text +
    " response_topic=" +
    rt +
    " correlation_data=" +
    hex(cd) +
    " props_bytes=" +
    props.length().to_string(),
  )
  println(
    "FORWARD_CHECK topic=" +
    p.topic +
    " response_topic_exact=true correlation_data_exact=true",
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
    " response_topic=absent correlation_data=absent props_bytes=0",
  )
  println(
    "ABSENT_CHECK topic=" +
    p.topic +
    " response_topic_absent=true correlation_data_absent=true",
  )
  Ok(())
}

///|
fn run_session(host : String, port : Int32) -> Result[Unit, String] {
  let stamp = @env.now().to_string()
  let cid_sub = "moon-mqtt5-reqresp-sub-" + stamp
  let cid_pub = "moon-mqtt5-reqresp-pub-" + stamp
  let (sub_reader, sub_client) = match
    connect_client(host, port, cid_sub, "subscriber", true) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let sub_pkt = @protocol.SubscribePacket::new(1, [
    @protocol.Subscription::new("moon/mqtt5/reqresp/#", @protocol.qos1()),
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
    "SUBSCRIBE filter=moon/mqtt5/reqresp/# packet_id=" +
    suback.packet_id.to_string() +
    " accepted=true",
  )
  let (pub_reader, pub_client) = match
    connect_client(host, port, cid_pub, "publisher", false) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  match send_request_publish(pub_reader, topic_request, "reqresp-request") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match send_plain_publish(pub_reader, topic_plain, "reqresp-plain") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match recv_and_check_request(sub_reader, topic_request, "reqresp-request") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match recv_and_check_plain(sub_reader, topic_plain, "reqresp-plain") {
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
    println("usage: live_mqtt5_request_response <host> <port>")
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
    Ok(_) => println("DONE request_response")
  }
}
