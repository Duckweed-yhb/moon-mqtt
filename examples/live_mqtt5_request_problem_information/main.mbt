///|
/// examples/live_mqtt5_request_problem_information — MQTT 5.0 Request Problem
/// Information（CONNECT 0x17，M5.3 第十段）真实 Mosquitto 探针。
///
/// 运行：
///   moon run examples/live_mqtt5_request_problem_information --target native -- 127.0.0.1 <port>
///
/// 流程（真实 Mosquitto 2.x，不使用桩 broker）：
/// 1. 订阅方 5.0 CONNECT 携带 Request Problem Information=0（0x17），
///    发布方携带 Request Problem Information=1（0x17），各自解码 CONNACK
///    并核对协议级别协商到 5、返回码为 ConnectionAccepted；
/// 2. 订阅方订阅 moon/mqtt5/rpi/#（QoS1），发布方发一条 QoS1 PUBLISH；
/// 3. 订阅方收到转发后的 PUBLISH 并回 PUBACK，发布方收到 broker 的 PUBACK；
/// 4. 双方 DISCONNECT。
///
/// 边界：本探针只证明 Mosquitto 2.1.4 接受 CONNECT 里的 0x17=0 与 0x17=1 并完成
/// 一次 QoS1 往返；「值为 0 时 Server 不在 PUBLISH/CONNACK/DISCONNECT 之外发
/// Reason String/User Property」的抑制语义在本地链路不可观测，不宣称已覆盖。

///|
let rpi_topic : String = "moon/mqtt5/rpi/data"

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
  rpi : Int32,
) -> Result[(FrameReader, @transport.TcpClient), String] {
  let client = match @transport.connect(host, port) {
    Err(e) => return Err(role + " connect failed: " + e)
    Ok(c) => c
  }
  let reader = FrameReader::new(client)
  let pkt = @protocol.ConnectPacket::new(cid).with_request_problem_information(
    rpi,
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
    " level=5 request_problem_information=" +
    rpi.to_string(),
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
fn run_session(host : String, port : Int32) -> Result[Unit, String] {
  let stamp = @env.now().to_string()
  let cid_sub = "moon-mqtt5-rpi-sub-" + stamp
  let cid_pub = "moon-mqtt5-rpi-pub-" + stamp
  let (sub_reader, sub_client) = match
    connect_client(host, port, cid_sub, "subscriber", 0) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let sub_pkt = @protocol.SubscribePacket::new(1, [
    @protocol.Subscription::new("moon/mqtt5/rpi/#", @protocol.qos1()),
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
    "SUBSCRIBE filter=moon/mqtt5/rpi/# packet_id=" +
    suback.packet_id.to_string() +
    " accepted=true",
  )
  let (pub_reader, pub_client) = match
    connect_client(host, port, cid_pub, "publisher", 1) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let payload_text_expected = "rpi-qos1"
  let pub_pkt = @protocol.PublishPacket::new(
    rpi_topic,
    @protocol.utf8_encode(payload_text_expected),
    @protocol.qos1(),
    false,
    false,
    1,
  )
  match pub_reader.send(@protocol.encode_publish_at_level(pub_pkt, 5)) {
    Err(e) => return Err("send PUBLISH: " + e)
    Ok(_) => ()
  }
  println(
    "PUBLISH_SENT topic=" +
    rpi_topic +
    " payload=" +
    payload_text_expected +
    " qos=1 packet_id=1",
  )
  let recv_frame = match sub_reader.next() {
    Err(e) => return Err("read forwarded PUBLISH: " + e)
    Ok(f) => f
  }
  let kind = recv_frame[0] >> 4
  if kind != 3 {
    return Err("expected PUBLISH, got packet type " + kind.to_string())
  }
  let (p, props) = match @protocol.decode_publish_at_level(recv_frame, 5) {
    Err(e) => return Err("decode PUBLISH: " + e)
    Ok(x) => x
  }
  if p.topic != rpi_topic {
    return Err("unexpected topic: " + p.topic)
  }
  let text = payload_text(p.payload)
  if text != payload_text_expected {
    return Err("unexpected payload: " + text)
  }
  match p.qos {
    @protocol.QoS::AtLeastOnce => {
      match sub_reader.send(@protocol.encode_puback(p.packet_id)) {
        Err(e) => return Err("send subscriber PUBACK: " + e)
        Ok(_) => ()
      }
      println(
        "PUBACK_SENT role=subscriber packet_id=" + p.packet_id.to_string(),
      )
    }
    _ => return Err("expected QoS1 PUBLISH at subscriber")
  }
  println(
    "RECV topic=" +
    p.topic +
    " payload=" +
    text +
    " qos=1 props_bytes=" +
    props.length().to_string(),
  )
  let puback_frame = match pub_reader.next() {
    Err(e) => return Err("read PUBACK: " + e)
    Ok(f) => f
  }
  let ack_kind = puback_frame[0] >> 4
  if ack_kind != 4 {
    return Err("expected PUBACK, got packet type " + ack_kind.to_string())
  }
  match @protocol.decode_puback_at_level(puback_frame, 5) {
    Err(e) => return Err("decode PUBACK: " + e)
    Ok((pid, reason, ack_props)) => {
      if pid != 1 || reason != 0 {
        return Err(
          "unexpected PUBACK packet_id=" +
          pid.to_string() +
          " reason=" +
          reason.to_string(),
        )
      }
      println(
        "PUBACK_RECEIVED role=publisher packet_id=1 reason=0x00 props_bytes=" +
        ack_props.length().to_string(),
      )
    }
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
    "BOUNDARY broker_problem_info_suppression=not-observable note=only_connect_0x17_acceptance_and_qos1_roundtrip_verified",
  )
  Ok(())
}

///|
fn main {
  let args = @env.args()
  if args.length() < 3 {
    println("usage: live_mqtt5_request_problem_information <host> <port>")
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
    Ok(_) => println("DONE request_problem_information")
  }
}
