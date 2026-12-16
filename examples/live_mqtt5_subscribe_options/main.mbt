///|
/// examples/live_mqtt5_subscribe_options — MQTT 5.0 SUBSCRIBE 订阅选项探针。
///
/// 运行：
///   moon run examples/live_mqtt5_subscribe_options --target native -- 127.0.0.1 18834
///
/// 流程（全部 5.0）：
/// 1. CONNECT → CONNACK；
/// 2. 发布三条带 retain=1 的消息（rh0/rh1/rh2 主题）让桩存为保留消息；
/// 3. 一次 SUBSCRIBE 三个订阅：RH0 / RH1 / RH2，验证收到 RH0、RH1 的保留消息，
///    RH2 不收（桩侧与客户端侧都按 `retain_handling_allows_retained` 判定）；
/// 4. 再订一次 rh0(RH0) 与 rh1(RH1)：RH0 再收到，RH1 因订阅已存在不再收到；
/// 5. 订阅 rap0(RAP=0) 与 rap1(RAP=1) 后发布带 retain=1 的消息，转发帧按 RAP
///    处理 RETAIN 标志（`retain_flag_on_forward`）；
/// 6. DISCONNECT。
///
/// 对端是 scripts/stub_broker_311.py --v5-subscribe-options（测试夹具，不是可
/// 互操作对端）；任何一步不符都以退出码 1 结束。

///|
let topic_rh0 : String = "moon/mqtt5/retained/rh0"

///|
let topic_rh1 : String = "moon/mqtt5/retained/rh1"

///|
let topic_rh2 : String = "moon/mqtt5/retained/rh2"

///|
let topic_rap0 : String = "moon/mqtt5/options/rap0"

///|
let topic_rap1 : String = "moon/mqtt5/options/rap1"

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
fn send_publish_qos1(
  reader : FrameReader,
  topic : String,
  payload : String,
  retain : Bool,
  packet_id : Int32,
) -> Result[Unit, String] {
  let pkt = @protocol.PublishPacket::new(
    topic,
    @protocol.utf8_encode(payload),
    @protocol.qos1(),
    retain,
    false,
    packet_id,
  )
  match reader.send(@protocol.encode_publish_at_level(pkt, 5)) {
    Err(e) => return Err("send PUBLISH: " + e)
    Ok(_) => ()
  }
  let frame = match reader.next() {
    Err(e) => return Err("read PUBACK: " + e)
    Ok(f) => f
  }
  let pid = match @protocol.decode_puback_at_level(frame, 5) {
    Err(e) => return Err("decode PUBACK: " + e)
    Ok((id, _, _)) => id
  }
  if pid != packet_id {
    return Err("PUBACK pid mismatch: " + pid.to_string())
  }
  Ok(())
}

///|
/// 发 PINGREQ 并读到 PINGRESP，返回途中收到的所有 5.0 PUBLISH。
fn read_until_pingresp(
  reader : FrameReader,
) -> Result[Array[@protocol.PublishPacket], String] {
  match reader.send(@protocol.encode_pingreq()) {
    Err(e) => return Err("send PINGREQ: " + e)
    Ok(_) => ()
  }
  let out : Array[@protocol.PublishPacket] = []
  while true {
    let frame = match reader.next() {
      Err(e) => return Err("read until PINGRESP: " + e)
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
    } else if kind == 4 {
      // 中途可能穿插 PUBACK；这里不期待，忽略
    } else {
      return Err("unexpected frame type " + kind.to_string())
    }
  }
  Err("unreachable")
}

///|
fn find_sub(
  subs : Array[@protocol.Subscription],
  topic : String,
) -> @protocol.Subscription? {
  for sub in subs {
    if @protocol.topic_matches(sub.topic, topic) {
      return Some(sub)
    }
  }
  None
}

///|
fn count_topic(
  publishes : Array[@protocol.PublishPacket],
  topic : String,
) -> Int32 {
  let mut n = 0
  for p in publishes {
    if p.topic == topic {
      n = n + 1
    }
  }
  n
}

///|
fn handle_retained(
  subs : Array[@protocol.Subscription],
  existed : Bool,
  publishes : Array[@protocol.PublishPacket],
) -> Result[Unit, String] {
  for p in publishes {
    let sub = match find_sub(subs, p.topic) {
      Some(s) => s
      None =>
        return Err("retained publish for unknown subscription: " + p.topic)
    }
    let deliver = @protocol.retain_handling_allows_retained(
      sub.retain_handling,
      existed,
    )
    if deliver {
      println(
        "RETAINED topic=" +
        p.topic +
        " retain=" +
        p.retain.to_string() +
        " payload=" +
        payload_text(p.payload) +
        " rh=" +
        @protocol.retain_handling_value(sub.retain_handling).to_string(),
      )
    } else {
      println("FILTER_DROP topic=" + p.topic)
    }
  }
  Ok(())
}

///|
fn send_subscribe(
  reader : FrameReader,
  packet_id : Int32,
  subs : Array[@protocol.Subscription],
) -> Result[Unit, String] {
  let pkt = @protocol.SubscribePacket::new(packet_id, subs)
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
    "SUBACK packet_id=" +
    suback.packet_id.to_string() +
    " accepted=true topics=" +
    subs.length().to_string(),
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
  let cid = "moon-mqtt5-subopt-" + @env.now().to_string()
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

  // 2. 先发布三条保留消息（QoS1 + retain=1），让桩存为 retained。
  let seeds = [
    (topic_rh0, "retained-rh0", 1),
    (topic_rh1, "retained-rh1", 2),
    (topic_rh2, "retained-rh2", 3),
  ]
  for seed in seeds {
    match send_publish_qos1(reader, seed.0, seed.1, true, seed.2) {
      Err(e) => return Err("seed retained: " + e)
      Ok(_) => ()
    }
    println(
      "RETAINED_PUBLISH topic=" + seed.0 + " retain=true payload=" + seed.1,
    )
  }

  // 3. 一次订阅三个 RH=0/1/2。
  let subs1 = [
    @protocol.Subscription::new(topic_rh0, @protocol.qos1()).with_retain_handling(
      @protocol.retain_handling0(),
    ),
    @protocol.Subscription::new(topic_rh1, @protocol.qos1()).with_retain_handling(
      @protocol.retain_handling1(),
    ),
    @protocol.Subscription::new(topic_rh2, @protocol.qos1()).with_retain_handling(
      @protocol.retain_handling2(),
    ),
  ]
  match send_subscribe(reader, 4, subs1) {
    Err(e) => return Err("subscribe rh: " + e)
    Ok(_) => ()
  }
  let first = match read_until_pingresp(reader) {
    Err(e) => return Err("collect rh: " + e)
    Ok(x) => x
  }
  match handle_retained(subs1, false, first) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let c0 = count_topic(first, topic_rh0)
  let c1 = count_topic(first, topic_rh1)
  let c2 = count_topic(first, topic_rh2)
  println(
    "RETAINED_COUNT rh0=" +
    c0.to_string() +
    " rh1=" +
    c1.to_string() +
    " rh2=" +
    c2.to_string(),
  )
  if c0 != 1 || c1 != 1 || c2 != 0 {
    return Err("retain handling 0/1/2 decision mismatch")
  }

  // 4. 重订 rh0(RH0) 与 rh1(RH1)：RH0 再发，RH1 因已存在不再发。
  let subs2 = [
    @protocol.Subscription::new(topic_rh0, @protocol.qos1()).with_retain_handling(
      @protocol.retain_handling0(),
    ),
    @protocol.Subscription::new(topic_rh1, @protocol.qos1()).with_retain_handling(
      @protocol.retain_handling1(),
    ),
  ]
  match send_subscribe(reader, 5, subs2) {
    Err(e) => return Err("resubscribe rh: " + e)
    Ok(_) => ()
  }
  let second = match read_until_pingresp(reader) {
    Err(e) => return Err("collect resub: " + e)
    Ok(x) => x
  }
  match handle_retained(subs2, true, second) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let r0 = count_topic(second, topic_rh0)
  let r1 = count_topic(second, topic_rh1)
  println("RESUBSCRIBE_COUNT rh0=" + r0.to_string() + " rh1=" + r1.to_string())
  if r0 != 1 || r1 != 0 {
    return Err("retain handling 0/1 repeat decision mismatch")
  }

  // 5. 订阅 RAP=0 与 RAP=1（RH=2 避免已有 retained 干扰），再发 retain=1。
  let subs3 = [
    @protocol.Subscription::new(topic_rap0, @protocol.qos1())
    .with_retain_as_published(false)
    .with_retain_handling(@protocol.retain_handling2()),
    @protocol.Subscription::new(topic_rap1, @protocol.qos1())
    .with_retain_as_published(true)
    .with_retain_handling(@protocol.retain_handling2()),
  ]
  match send_subscribe(reader, 6, subs3) {
    Err(e) => return Err("subscribe rap: " + e)
    Ok(_) => ()
  }
  let pre = match read_until_pingresp(reader) {
    Err(e) => return Err("collect rap pre: " + e)
    Ok(x) => x
  }
  if pre.length() != 0 {
    return Err("expected no retained messages before RAP publish")
  }

  let rap_seeds = [(topic_rap0, "rap0-ok", 7), (topic_rap1, "rap1-ok", 8)]
  for seed in rap_seeds {
    let pkt = @protocol.PublishPacket::new(
      seed.0,
      @protocol.utf8_encode(seed.1),
      @protocol.qos0(),
      true,
      false,
      0,
    )
    match reader.send(@protocol.encode_publish_at_level(pkt, 5)) {
      Err(e) => return Err("send RAP PUBLISH: " + e)
      Ok(_) => ()
    }
    println("RAP_PUBLISH topic=" + seed.0 + " retain=true payload=" + seed.1)
  }
  let mut forwarded = 0
  let mut got_rap0 = false
  let mut got_rap1 = false
  while forwarded < 2 {
    let frame = match reader.next() {
      Err(e) => return Err("read forwarded PUBLISH: " + e)
      Ok(f) => f
    }
    let kind = frame[0] >> 4
    if kind != 3 {
      return Err("expected forwarded PUBLISH, got type " + kind.to_string())
    }
    let p = match @protocol.decode_publish_at_level(frame, 5) {
      Err(e) => return Err("decode forwarded PUBLISH: " + e)
      Ok((pkt, _)) => pkt
    }
    let sub = match find_sub(subs3, p.topic) {
      Some(s) => s
      None => return Err("forward for unknown subscription: " + p.topic)
    }
    let effective = @protocol.retain_flag_on_forward(
      sub.retain_as_published,
      p.retain,
    )
    if effective != p.retain {
      return Err("forward RETAIN mismatch on " + p.topic)
    }
    println(
      "FORWARD topic=" +
      p.topic +
      " retain=" +
      effective.to_string() +
      " payload=" +
      payload_text(p.payload),
    )
    if p.topic == topic_rap0 {
      got_rap0 = true
    } else if p.topic == topic_rap1 {
      got_rap1 = true
    }
    forwarded += 1
  }
  if !(got_rap0 && got_rap1) {
    return Err("missing forwarded RAP publish")
  }

  match reader.send([0xE0, 0x00]) {
    Err(e) => return Err("send DISCONNECT: " + e)
    Ok(_) => ()
  }
  println("DISCONNECT level=5")
  Ok(())
}

///|
fn main {
  let args = @env.args()
  if args.length() < 3 {
    println("usage: live_mqtt5_subscribe_options <host> <port>")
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
    Ok(_) => println("DONE subscribe_options")
  }
}
