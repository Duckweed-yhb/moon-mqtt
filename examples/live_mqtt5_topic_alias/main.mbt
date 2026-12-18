///|
/// examples/live_mqtt5_topic_alias — MQTT 5.0 Topic Alias（M5.3 第八段）探针。
///
/// 运行：
///   moon run examples/live_mqtt5_topic_alias --target native -- 127.0.0.1 <port>
///
/// 流程（真实 Mosquitto 2.x，不使用桩 broker）：
/// 1. 订阅方与发布方 5.0 CONNECT 均带 Topic Alias Maximum（0x22=5/3），
///    解码 CONNACK 原始属性段并读取首位 0x22（Mosquitto 2.1.4 实发 10）；
/// 2. 发布方用 client_to_server 映射表发送 4 条 PUBLISH：
///    - 第 1 条主题 A：未命中 → 带全名 + alias 1 建立映射；
///    - 第 2 条主题 A：命中 → 零长度主题名 + alias 1；
///    - 第 3 条主题 B：未命中 → 带全名 + alias 2；
///    - 第 4 条主题 A：命中 → 零长度主题名 + alias 1；
/// 3. 订阅方用 server_to_client 映射表解码 4 条 PUBLISH，验证主题名还原正确，
///    并打印每条线上是否带 alias（若 broker 不下发服务端→客户端别名，如实打印
///    wire_alias=absent）；
/// 4. 双方 DISCONNECT。

///|
let topic_a : String = "moon/mqtt5/topicalias/request"

///|
let topic_b : String = "moon/mqtt5/topicalias/other"

///|
let subscriber_alias_max : Int32 = 5

///|
let publisher_alias_max : Int32 = 3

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
fn connect_client(
  host : String,
  port : Int32,
  cid : String,
  role : String,
  local_alias_max : Int32,
) -> Result[(FrameReader, @transport.TcpClient, Int32), String] {
  let client = match @transport.connect(host, port) {
    Err(e) => return Err(role + " connect failed: " + e)
    Ok(c) => c
  }
  let reader = FrameReader::new(client)
  let pkt = @protocol.ConnectPacket::new(cid).with_topic_alias_maximum(
    local_alias_max,
  )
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
  let broker_max = match @protocol.decode_leading_topic_alias_maximum(props) {
    Err(e) => return Err(role + " decode leading 0x22: " + e)
    Ok(Some(v)) => v
    Ok(None) => 0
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
    " level=5 topic_alias_maximum=" +
    local_alias_max.to_string(),
  )
  println(
    "CONNACK role=" +
    role +
    " props_bytes=" +
    props.length().to_string() +
    " props_hex=" +
    hex(props) +
    " broker_topic_alias_maximum=" +
    broker_max.to_string(),
  )
  Ok((reader, client, broker_max))
}

///|
fn send_planned_publish(
  reader : FrameReader,
  outbound : @protocol.TopicAliasTable,
  topic : String,
  payload : String,
  seq : Int32,
  expected_omitted : Bool,
  expected_alias : Int32,
) -> Result[Unit, String] {
  let pkt = @protocol.PublishPacket::new(
    topic,
    @protocol.utf8_encode(payload),
    @protocol.qos0(),
    false,
    false,
    0,
  )
  let frame = match
    @protocol.encode_publish_with_topic_alias(pkt, 5, outbound) {
    Err(e) => return Err("plan/encode topic alias: " + e)
    Ok(f) => f
  }
  // 用无状态解码回看线上帧：确认是否省略主题名、别名号是否与规划一致
  let wire = match @protocol.decode_publish_at_level(frame, 5) {
    Err(e) => return Err("decode own PUBLISH: " + e)
    Ok((p, _)) => p
  }
  let omitted = wire.topic == ""
  if omitted != expected_omitted {
    return Err(
      "seq " +
      seq.to_string() +
      " topic_omitted mismatch: got " +
      (if omitted { "true" } else { "false" }),
    )
  }
  let alias_id = match wire.topic_alias {
    Some(a) => a
    None => 0
  }
  if alias_id != expected_alias {
    return Err(
      "seq " +
      seq.to_string() +
      " alias mismatch: got " +
      alias_id.to_string() +
      " expected " +
      expected_alias.to_string(),
    )
  }
  match reader.send(frame) {
    Err(e) => return Err("send PUBLISH: " + e)
    Ok(_) => ()
  }
  println(
    "PUBLISH_SENT seq=" +
    seq.to_string() +
    " topic=" +
    topic +
    " payload=" +
    payload +
    " alias=" +
    alias_id.to_string() +
    " topic_omitted=" +
    (if omitted { "true" } else { "false" }),
  )
  Ok(())
}

///|
fn recv_and_check(
  reader : FrameReader,
  inbound : @protocol.TopicAliasTable,
  seq : Int32,
  expected_topic : String,
  expected_payload : String,
  saw_server_alias : Int32,
) -> Result[Int32, String] {
  let frame = match reader.next() {
    Err(e) => return Err("read PUBLISH: " + e)
    Ok(f) => f
  }
  let kind = frame[0] >> 4
  if kind != 3 {
    return Err("expected PUBLISH, got packet type " + kind.to_string())
  }
  let wire_omitted = match @protocol.decode_publish_at_level(frame, 5) {
    Err(e) => return Err("stateless decode PUBLISH: " + e)
    Ok((wire, _)) => wire.topic == ""
  }
  let (p, props) = match
    @protocol.decode_publish_with_topic_alias(frame, 5, inbound) {
    Err(e) => return Err("decode PUBLISH with alias: " + e)
    Ok(x) => x
  }
  if p.topic != expected_topic {
    return Err(
      "seq " +
      seq.to_string() +
      " restored topic mismatch: got " +
      p.topic +
      " expected " +
      expected_topic,
    )
  }
  let text = payload_text(p.payload)
  if text != expected_payload {
    return Err("unexpected payload: " + text)
  }
  let wire_alias = match p.topic_alias {
    Some(a) => {
      println(
        "RECV seq=" +
        seq.to_string() +
        " topic=" +
        p.topic +
        " payload=" +
        text +
        " wire_alias=" +
        a.to_string() +
        " wire_topic_omitted=" +
        (if wire_omitted { "true" } else { "false" }) +
        " props_bytes=" +
        props.length().to_string(),
      )
      return Ok(if saw_server_alias == 0 { 1 } else { saw_server_alias })
    }
    None => {
      println(
        "RECV seq=" +
        seq.to_string() +
        " topic=" +
        p.topic +
        " payload=" +
        text +
        " wire_alias=absent wire_topic_omitted=" +
        (if wire_omitted { "true" } else { "false" }) +
        " props_bytes=" +
        props.length().to_string(),
      )
      saw_server_alias
    }
  }
  Ok(wire_alias)
}

///|
fn run_session(host : String, port : Int32) -> Result[Unit, String] {
  let stamp = @env.now().to_string()
  let cid_sub = "moon-mqtt5-topicalias-sub-" + stamp
  let cid_pub = "moon-mqtt5-topicalias-pub-" + stamp
  let (sub_reader, sub_client, _sub_broker_max) = match
    connect_client(host, port, cid_sub, "subscriber", subscriber_alias_max) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let inbound = match @protocol.TopicAliasTable::new(subscriber_alias_max) {
    Err(e) => return Err("inbound table: " + e)
    Ok(t) => t
  }
  let sub_pkt = @protocol.SubscribePacket::new(1, [
    @protocol.Subscription::new("moon/mqtt5/topicalias/#", @protocol.qos1()),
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
  println("SUBSCRIBE filter=moon/mqtt5/topicalias/# packet_id=1 accepted=true")
  let (pub_reader, pub_client, broker_max) = match
    connect_client(host, port, cid_pub, "publisher", publisher_alias_max) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  if broker_max == 0 {
    return Err("broker accepted no topic aliases (Topic Alias Maximum=0)")
  }
  let outbound = match @protocol.TopicAliasTable::new(broker_max) {
    Err(e) => return Err("outbound table: " + e)
    Ok(t) => t
  }
  // 4 条：A 建立 alias 1 → A 仅别名 → B 建立 alias 2 → A 仅别名
  match
    send_planned_publish(pub_reader, outbound, topic_a, "alias-1", 1, false, 1) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match
    send_planned_publish(pub_reader, outbound, topic_a, "alias-2", 2, true, 1) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match
    send_planned_publish(pub_reader, outbound, topic_b, "alias-3", 3, false, 2) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match
    send_planned_publish(pub_reader, outbound, topic_a, "alias-4", 4, true, 1) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let mut saw_server_alias = 0
  let expected : Array[(String, String)] = [
    (topic_a, "alias-1"),
    (topic_a, "alias-2"),
    (topic_b, "alias-3"),
    (topic_a, "alias-4"),
  ]
  for i in 0..<4 {
    let (t, p) = expected[i]
    match recv_and_check(sub_reader, inbound, i + 1, t, p, saw_server_alias) {
      Err(e) => return Err(e)
      Ok(updated) => saw_server_alias = updated
    }
  }
  println(
    "CLIENT_TO_SERVER_ALIAS_CHECK frames=4 established_aliases=2 " +
    "restored_topics_exact=true",
  )
  println(
    "SERVER_TO_CLIENT_ALIAS observed=" +
    (if saw_server_alias != 0 { "true" } else { "false" }),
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
  Ok(())
}

///|
fn main {
  let args = @env.args()
  if args.length() < 3 {
    println("usage: live_mqtt5_topic_alias <host> <port>")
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
    Ok(_) => println("DONE topic_alias")
  }
}
