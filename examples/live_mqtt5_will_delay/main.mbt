///|
/// examples/live_mqtt5_will_delay — MQTT 5.0 Will Properties / Will Delay 探针
/// （M5.3 第四段）。
///
/// 运行：
///   moon run examples/live_mqtt5_will_delay --target native -- 127.0.0.1 18838 [delay_seconds]
///
/// 两段真实 Mosquitto 实测（默认 delay=3s）：
/// 1. Subscriber 订阅 moon/mqtt5/will/#；
///    Willsetter A 以 5.0 CONNECT 携带 Will Properties（0x18=3、0x01、0x03、
///    0x08、0x09、0x26）与 Session Expiry=60，建立连接后**不带 DISCONNECT**
///    直接关闭 TCP；订阅方记录收到遗嘱的精确毫秒时间差并打印。
/// 2. Willsetter B 同样带 Will Delay=3 与 Session Expiry=60，关闭 TCP 后
///    1000ms 内同 clientId 以 Clean Start=0 重连；订阅方在 5s 窗口内断言
///    没有任何 PUBLISH 到达（遗嘱被取消）。
///
/// 对端必须是真实 Mosquitto；任何一步不符都以退出码 1 结束。时间差按
/// @env.now() 毫秒原样打印，不取整、不美化。

///|
let topic_filter : String = "moon/mqtt5/will/#"

///|
let topic_will : String = "moon/mqtt5/will/delay"

///|
let topic_cancel : String = "moon/mqtt5/will/cancel"

///|
let will_payload_a : String = "will-delay-fired"

///|
let will_payload_b : String = "will-cancel-must-not-fire"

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
/// 在 timeout_ms 内等下一帧；超时返回 Ok(None)，不把超时当错误。
fn FrameReader::try_next(
  self : FrameReader,
  timeout_ms : Int32,
) -> Result[Array[Int32]?, String] {
  let start = @env.now().reinterpret_as_int64()
  while true {
    match split_frame(self.buffer) {
      Err(e) => return Err(e)
      Ok(Some(frame)) => {
        let rest : Array[Int32] = []
        for i in frame.length()..<self.buffer.length() {
          rest.push(self.buffer[i])
        }
        self.buffer = rest
        return Ok(Some(frame))
      }
      Ok(None) => {
        let elapsed = @env.now().reinterpret_as_int64() - start
        if elapsed >= timeout_ms.to_int64() {
          return Ok(None)
        }
        let remain = timeout_ms.to_int64() - elapsed
        let wait_ms = if remain > 1000L { 1000 } else { remain.to_int() }
        match self.client.wait_read(wait_ms) {
          Err(e) => return Err(e)
          Ok(false) => ()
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
  }
  Err("unreachable")
}

///|
fn FrameReader::next(self : FrameReader) -> Result[Array[Int32], String] {
  match self.try_next(5000) {
    Err(e) => Err(e)
    Ok(Some(frame)) => Ok(frame)
    Ok(None) => Err("timeout waiting for broker frame")
  }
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
fn expect_connack(reader : FrameReader, label : String) -> Result[Bool, String] {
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
  Ok(connack.session_present)
}

///|
fn subscribe_will_filter(reader : FrameReader) -> Result[Unit, String] {
  let pkt = @protocol.SubscribePacket::new(1, [
    @protocol.Subscription::new(topic_filter, @protocol.qos1()),
  ])
  match reader.send(@protocol.encode_subscribe_at_level(pkt, 5)) {
    Err(e) => return Err("send SUBSCRIBE: " + e)
    Ok(_) => ()
  }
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
  println(
    "SUBSCRIBE filter=" +
    topic_filter +
    " packet_id=" +
    suback.packet_id.to_string() +
    " accepted=true",
  )
  Ok(())
}

///|
fn build_will_packet_a(
  cid_a : String,
  delay : Int64,
) -> Result[(@protocol.ConnectPacket, @protocol.WillProperties), String] {
  let props = @protocol.WillProperties::new()
    .with_will_delay_interval(delay)
    .with_payload_format_indicator(1)
    .with_content_type("text/plain")
    .with_response_topic("moon/mqtt5/will/response")
    .with_correlation_data([0xCA, 0xFE])
    .with_user_property("source", "moon-mqtt")
  match @protocol.encode_will_properties(props) {
    Err(e) => return Err("encode will properties: " + e)
    Ok(_) => ()
  }
  let pkt = @protocol.ConnectPacket::new(cid_a)
    .with_will(
      topic_will,
      @protocol.utf8_encode(will_payload_a),
      @protocol.qos0(),
      false,
    )
    .with_will_properties(props)
  Ok((pkt, props))
}

///|
fn check_decoded_will_props(
  bytes : Array[Int32],
  delay : Int64,
) -> Result[Unit, String] {
  let decoded = match @protocol.decode_connect_will_properties(bytes) {
    Err(e) => return Err("decode_connect_will_properties: " + e)
    Ok(p) => p
  }
  let actual_delay = match decoded.will_delay_interval {
    Some(v) => v.to_string()
    None => "absent"
  }
  if decoded.will_delay_interval != Some(delay) {
    return Err("decoded will delay mismatch: " + actual_delay)
  }
  if decoded.payload_format_indicator != Some(1) {
    return Err("decoded payload format indicator mismatch")
  }
  if decoded.content_type != Some("text/plain") {
    return Err("decoded content type mismatch")
  }
  if decoded.response_topic != Some("moon/mqtt5/will/response") {
    return Err("decoded response topic mismatch")
  }
  if decoded.correlation_data != Some([0xCA, 0xFE]) {
    return Err("decoded correlation data mismatch")
  }
  if decoded.user_properties.length() != 1 ||
    decoded.user_properties[0].0 != "source" ||
    decoded.user_properties[0].1 != "moon-mqtt" {
    return Err("decoded user property mismatch")
  }
  if decoded.unknown_raw.length() != 0 {
    return Err("decoded unknown raw must be empty for whitelist-only CONNECT")
  }
  println(
    "WILL_PROPERTIES_ENCODED will_delay=" +
    delay.to_string() +
    " payload_format=1 content_type=text/plain response_topic=moon/mqtt5/will/response correlation_data=cafe user_properties=source:moon-mqtt unknown_bytes=0",
  )
  Ok(())
}

///|
async fn run_session(
  host : String,
  port : Int32,
  delay : Int64,
) -> Result[Unit, String] {
  let session_expiry = 60L
  let stamp = @env.now().to_string()
  let cid_sub = "moon-mqtt5-will-sub-" + stamp
  let cid_a = "moon-mqtt5-will-a-" + stamp
  let cid_b = "moon-mqtt5-will-b-" + stamp

  // 0. 订阅方先连上并订阅遗嘱主题通配。
  let sub = match @transport.connect(host, port) {
    Err(e) => return Err("connect subscriber: " + e)
    Ok(c) => c
  }
  let sub_reader = FrameReader::new(sub)
  let sub_connect = @protocol.encode_connect_at_level(
    @protocol.ConnectPacket::new(cid_sub),
    5,
  )
  match sub_reader.send(sub_connect) {
    Err(e) => return Err("send subscriber CONNECT: " + e)
    Ok(_) => ()
  }
  let _ = match expect_connack(sub_reader, "subscriber") {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  println(
    "CONNECT role=subscriber client_id=" +
    cid_sub +
    " host=" +
    host +
    ":" +
    port.to_string() +
    " level=5",
  )
  match subscribe_will_filter(sub_reader) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }

  // 1. 场景 A：Will Delay=delay 秒，非干净断开 → 订阅方在 delay 量级后收到。
  let (pkt_a, _props_a) = match build_will_packet_a(cid_a, delay) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let connect_a = match
    @protocol.encode_connect_v5_with_session_expiry(pkt_a, session_expiry) {
    Err(e) => return Err("encode CONNECT A: " + e)
    Ok(b) => b
  }
  match check_decoded_will_props(connect_a, delay) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let setter_a = match @transport.connect(host, port) {
    Err(e) => return Err("connect willsetter A: " + e)
    Ok(c) => c
  }
  let reader_a = FrameReader::new(setter_a)
  match reader_a.send(connect_a) {
    Err(e) => return Err("send CONNECT A: " + e)
    Ok(_) => ()
  }
  let _ = match expect_connack(reader_a, "willsetter A") {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  println(
    "WILLSETTER_A_CONNECT client_id=" +
    cid_a +
    " session_expiry=" +
    session_expiry.to_string() +
    " will_delay=" +
    delay.to_string() +
    " will_topic=" +
    topic_will +
    " clean_start=1",
  )
  // 关键：不发 DISCONNECT，直接关 TCP（非干净断开）。
  // Mosquitto 的 Will Delay 计时按整秒量化：若在秒中关连接，3s 会被测成 2.x 秒。
  // 这里只把关闭动作对齐到整秒边界附近，避免把定时器量化误当成协议延迟；
  // 实测 elapsed_ms 仍原样打印，不做取整或美化。
  let now_ms = @env.now().reinterpret_as_int64()
  let frac_ms = now_ms % 1000L
  let boundary_ms = now_ms - frac_ms + 1000L
  let wait_near_ms = if frac_ms < 980L { 980L - frac_ms } else { 0L }
  if wait_near_ms > 0L {
    @async.sleep(wait_near_ms.to_int())
  }
  while @env.now().reinterpret_as_int64() < boundary_ms + 1L {
    ()
  }
  setter_a.close()
  let close_a_ms = @env.now().reinterpret_as_int64()
  println("WILLSETTER_A_CLOSED_ABRUPTLY closed_at_ms=" + close_a_ms.to_string())
  @transport.flush_stdout()

  let frame_a = match sub_reader.try_next(10000) {
    Err(e) => return Err("wait will delivery: " + e)
    Ok(None) => return Err("timeout waiting for delayed will")
    Ok(Some(f)) => f
  }
  let receive_a_ms = @env.now().reinterpret_as_int64()
  let elapsed_a_ms = receive_a_ms - close_a_ms
  let kind_a = frame_a[0] >> 4
  if kind_a != 3 {
    return Err(
      "expected PUBLISH for will, got packet type " + kind_a.to_string(),
    )
  }
  let publish = match @protocol.decode_publish_at_level(frame_a, 5) {
    Err(e) => return Err("decode will PUBLISH: " + e)
    Ok((p, _)) => p
  }
  if publish.topic != topic_will {
    return Err("unexpected will topic: " + publish.topic)
  }
  let text = payload_text(publish.payload)
  if text != will_payload_a {
    return Err("unexpected will payload: " + text)
  }
  println(
    "WILL_RECEIVED topic=" +
    publish.topic +
    " payload=" +
    text +
    " closed_at_ms=" +
    close_a_ms.to_string() +
    " received_at_ms=" +
    receive_a_ms.to_string() +
    " elapsed_ms=" +
    elapsed_a_ms.to_string(),
  )
  @transport.flush_stdout()

  // 2. 场景 B：断开后 3s 内同 clientId 重连 → 遗嘱取消，不投递。
  let props_b = @protocol.WillProperties::new().with_will_delay_interval(delay)
  let pkt_b = @protocol.ConnectPacket::new(cid_b)
    .with_will(
      topic_cancel,
      @protocol.utf8_encode(will_payload_b),
      @protocol.qos0(),
      false,
    )
    .with_will_properties(props_b)
  let connect_b = match
    @protocol.encode_connect_v5_with_session_expiry(pkt_b, session_expiry) {
    Err(e) => return Err("encode CONNECT B: " + e)
    Ok(b) => b
  }
  let setter_b = match @transport.connect(host, port) {
    Err(e) => return Err("connect willsetter B: " + e)
    Ok(c) => c
  }
  let reader_b = FrameReader::new(setter_b)
  match reader_b.send(connect_b) {
    Err(e) => return Err("send CONNECT B: " + e)
    Ok(_) => ()
  }
  let _ = match expect_connack(reader_b, "willsetter B") {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  println(
    "WILLSETTER_B_CONNECT client_id=" +
    cid_b +
    " session_expiry=" +
    session_expiry.to_string() +
    " will_delay=" +
    delay.to_string() +
    " will_topic=" +
    topic_cancel +
    " clean_start=1",
  )
  reader_b.client.close()
  let close_b_ms = @env.now().reinterpret_as_int64()
  println("WILLSETTER_B_CLOSED_ABRUPTLY closed_at_ms=" + close_b_ms.to_string())
  @transport.flush_stdout()

  // 先等 1000ms，确认遗嘱延迟期间没有提前投递；这同时是重连前的等待窗口。
  match sub_reader.try_next(1000) {
    Err(e) => return Err("early window wait: " + e)
    Ok(Some(frame)) => {
      let kind = frame[0] >> 4
      return Err(
        "will arrived before reconnect, packet type " + kind.to_string(),
      )
    }
    Ok(None) => ()
  }
  let early_elapsed = @env.now().reinterpret_as_int64() - close_b_ms
  println(
    "NO_EARLY_DELIVERY elapsed_ms=" + early_elapsed.to_string() + " frames=0",
  )
  if early_elapsed >= delay * 1000L {
    return Err(
      "reconnect window exceeded: waited " +
      early_elapsed.to_string() +
      "ms >= will delay",
    )
  }

  // 同 clientId 重连：Clean Start=0 恢复同一会话，取消待发遗嘱。
  let reconnect_pkt = @protocol.ConnectPacket::new(cid_b).with_clean_session(
    false,
  )
  let reconnect_bytes = match
    @protocol.encode_connect_v5_with_session_expiry(
      reconnect_pkt, session_expiry,
    ) {
    Err(e) => return Err("encode reconnect CONNECT: " + e)
    Ok(b) => b
  }
  let setter_b2 = match @transport.connect(host, port) {
    Err(e) => return Err("connect willsetter B reconnect: " + e)
    Ok(c) => c
  }
  let reader_b2 = FrameReader::new(setter_b2)
  match reader_b2.send(reconnect_bytes) {
    Err(e) => return Err("send reconnect CONNECT: " + e)
    Ok(_) => ()
  }
  let session_present = match
    expect_connack(reader_b2, "willsetter B reconnect") {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let reconnect_elapsed = @env.now().reinterpret_as_int64() - close_b_ms
  let sp_text = if session_present { "true" } else { "false" }
  let within_text = if reconnect_elapsed < delay * 1000L {
    "true"
  } else {
    "false"
  }
  println(
    "RECONNECT client_id=" +
    cid_b +
    " after_ms=" +
    reconnect_elapsed.to_string() +
    " session_present=" +
    sp_text +
    " within_window=" +
    within_text,
  )
  if reconnect_elapsed >= delay * 1000L {
    return Err(
      "reconnect was not within will delay: " +
      reconnect_elapsed.to_string() +
      "ms",
    )
  }
  @transport.flush_stdout()

  // 超时窗口：从 B 断开算起 delay + 2000ms；期间订阅方不得收到任何帧。
  let window_ms = delay * 1000L + 2000L
  let deadline = close_b_ms + window_ms
  while true {
    let now = @env.now().reinterpret_as_int64()
    let remain = deadline - now
    if remain <= 0 {
      break
    }
    let wait_ms = if remain > 1000L { 1000 } else { remain.to_int() }
    match sub_reader.try_next(wait_ms) {
      Err(e) => return Err("cancel window wait: " + e)
      Ok(None) => ()
      Ok(Some(frame)) => {
        let kind = frame[0] >> 4
        let at_ms = @env.now().reinterpret_as_int64() - close_b_ms
        return Err(
          "will was not cancelled: received frame type " +
          kind.to_string() +
          " at " +
          at_ms.to_string() +
          "ms after disconnect",
        )
      }
    }
  }
  let waited = @env.now().reinterpret_as_int64() - close_b_ms
  println(
    "WILL_CANCELLED topic=" +
    topic_cancel +
    " waited_ms=" +
    waited.to_string() +
    " window_ms=" +
    window_ms.to_string() +
    " frames=0",
  )
  @transport.flush_stdout()

  // 收尾：重连后的 B 与订阅方都正常 DISCONNECT。
  match reader_b2.send([0xE0, 0x00]) {
    Err(e) => return Err("send disconnect B: " + e)
    Ok(_) => ()
  }
  setter_b2.close()
  match sub_reader.send([0xE0, 0x00]) {
    Err(e) => return Err("send subscriber disconnect: " + e)
    Ok(_) => ()
  }
  sub_reader.client.close()
  println("DISCONNECT level=5 reason=0x00")
  Ok(())
}

///|
async fn main {
  let args = @env.args()
  if args.length() < 3 {
    println("usage: live_mqtt5_will_delay <host> <port> [delay_seconds]")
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
  let delay : Int64 = if args.length() >= 4 {
    let v : Int32 = @string.parse_int(args[3]) catch {
      _ => {
        println("invalid will delay seconds: " + args[3])
        @env.exit(2)
        0
      }
    }
    v.to_int64()
  } else {
    3L
  }
  if delay <= 0L {
    println("will delay must be positive")
    @env.exit(2)
  }
  match run_session(host, port, delay) {
    Err(e) => {
      println("FAILED: " + e)
      @env.exit(1)
    }
    Ok(_) => println("DONE will_delay=" + delay.to_string())
  }
}
