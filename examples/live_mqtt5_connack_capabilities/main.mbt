///|
/// examples/live_mqtt5_connack_capabilities — MQTT 5.0 CONNACK 服务器能力标志
/// （Maximum QoS 0x24、Retain Available 0x25、Wildcard Subscription Available
/// 0x28、Subscription Identifiers Available 0x29、Shared Subscription Available
/// 0x2A）真实 broker 探针。
///
/// 运行：
///   moon run examples/live_mqtt5_connack_capabilities --target native -- 127.0.0.1 <port>
///
/// 流程：5.0 CONNECT → CONNACK → 解码属性段与五个能力标志 → 构造
/// `ConnackCapabilitiesV5` 策略 → 打印各 PUBLISH / SUBSCRIBE 检查结果 →
/// PINGREQ/PINGRESP → DISCONNECT。真实 Mosquitto 2.1.4 的 `max_qos` 与
/// `retain_available` 配置可真实构造 0x24 / 0x25；0x28/0x29/0x2A 的 0 值在
/// Mosquitto 2.1.4 没有配置项可构造，由白盒测试覆盖（边界行如实标注）。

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
fn bool_text(v : Bool) -> String {
  if v {
    "true"
  } else {
    "false"
  }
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
fn FrameReader::send(
  self : FrameReader,
  bytes : Array[Int32],
) -> Result[Unit, String] {
  self.client.write(bytes)
}

///|
fn expect_pingresp(reader : FrameReader) -> Result[Unit, String] {
  match reader.send([0xC0, 0x00]) {
    Err(e) => return Err("send PINGREQ: " + e)
    Ok(_) => ()
  }
  let frame = match reader.next() {
    Err(e) => return Err("read PINGRESP: " + e)
    Ok(f) => f
  }
  if frame.length() != 2 || frame[0] != 0xD0 || frame[1] != 0x00 {
    return Err("expected PINGRESP D0 00, got " + hex(frame))
  }
  println("PINGRESP_OK")
  Ok(())
}

///|
fn report_policy(name : String, result : Result[Unit, String]) -> Unit {
  match result {
    Ok(_) => println("POLICY " + name + " allowed")
    Err(e) => println("POLICY " + name + " rejected error=\"" + e + "\"")
  }
}

///|
fn run_session(host : String, port : Int32) -> Result[Unit, String] {
  let pkt = @protocol.ConnectPacket::new("moon-mqtt5-cap-probe").with_keep_alive(
    30,
  )
  let client = match @transport.connect(host, port) {
    Err(e) => return Err("connect failed: " + e)
    Ok(c) => c
  }
  let reader = FrameReader::new(client)
  match reader.send(@protocol.encode_connect_at_level(pkt, 5)) {
    Err(e) => {
      client.close()
      return Err("send CONNECT: " + e)
    }
    Ok(_) => ()
  }
  println("CONNECT_SENT client_id=moon-mqtt5-cap-probe level=5")
  let frame = match reader.next() {
    Err(e) => {
      client.close()
      return Err("read CONNACK: " + e)
    }
    Ok(f) => f
  }
  let (connack, raw_props) = match @protocol.decode_connack_at_level(frame, 5) {
    Err(e) => {
      client.close()
      return Err("decode CONNACK: " + e)
    }
    Ok(x) => x
  }
  match connack.return_code {
    @protocol.ConnectReturnCode::ConnectionAccepted => ()
    _ => {
      client.close()
      return Err("CONNACK was not accepted")
    }
  }
  let props = match @protocol.decode_connack_capabilities_frame(frame) {
    Err(e) => {
      client.close()
      return Err("decode CONNACK capabilities: " + e)
    }
    Ok(p) => p
  }
  let caps = match @session.ConnackCapabilitiesV5::from_properties(props) {
    Err(e) => {
      client.close()
      return Err("capability policy: " + e)
    }
    Ok(c) => c
  }
  let max_present = match props.maximum_qos {
    Some(_) => true
    None => false
  }
  let retain_present = match props.retain_available {
    Some(_) => true
    None => false
  }
  let wildcard_present = match props.wildcard_subscription_available {
    Some(_) => true
    None => false
  }
  let subid_present = match props.subscription_identifier_available {
    Some(_) => true
    None => false
  }
  let shared_present = match props.shared_subscription_available {
    Some(_) => true
    None => false
  }
  println(
    "CONNACK_ACCEPTED props_bytes=" +
    raw_props.length().to_string() +
    " props_hex=" +
    hex(raw_props),
  )
  println(
    "CONNACK_CAPABILITIES_PRESENT maximum_qos=" +
    bool_text(max_present) +
    " retain_available=" +
    bool_text(retain_present) +
    " wildcard_subscription_available=" +
    bool_text(wildcard_present) +
    " subscription_identifier_available=" +
    bool_text(subid_present) +
    " shared_subscription_available=" +
    bool_text(shared_present),
  )
  println(
    "CAPABILITIES maximum_qos=" +
    caps.maximum_qos().to_string() +
    " retain_available=" +
    bool_text(caps.retain_available()) +
    " wildcard_subscription_available=" +
    bool_text(caps.wildcard_subscription_available()) +
    " subscription_identifier_available=" +
    bool_text(caps.subscription_identifier_available()) +
    " shared_subscription_available=" +
    bool_text(caps.shared_subscription_available()),
  )
  report_policy("publish_qos0_retain0", caps.check_publish(0, false))
  report_policy("publish_qos1_retain0", caps.check_publish(1, false))
  report_policy("publish_qos2_retain0", caps.check_publish(2, false))
  report_policy("publish_qos1_retain1", caps.check_publish(1, true))
  report_policy(
    "subscribe_wildcard_subid7",
    caps.check_subscribe("moon/mqtt5/capabilities/+/data", Some(7)),
  )
  report_policy(
    "subscribe_shared",
    caps.check_subscribe("$share/group/moon/mqtt5/capabilities/data", None),
  )
  report_policy(
    "subscribe_plain",
    caps.check_subscribe("moon/mqtt5/capabilities/plain", None),
  )
  match expect_pingresp(reader) {
    Err(e) => {
      client.close()
      return Err(e)
    }
    Ok(_) => ()
  }
  match reader.send([0xE0, 0x00]) {
    Err(e) => return Err("send DISCONNECT: " + e)
    Ok(_) => ()
  }
  client.close()
  println("DISCONNECT level=5 reason=0x00")
  println(
    "BOUNDARY mosquitto_2_1_4_constructible_capabilities=0x24,0x25 real_0x28_0x29_0x2A_zero_constructed=false covered_by=whitebox",
  )
  println("DONE connack_capabilities")
  Ok(())
}

///|
fn main {
  let args = @env.args()
  if args.length() < 3 {
    println("usage: live_mqtt5_connack_capabilities <host> <port>")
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
    Ok(_) => ()
  }
}
