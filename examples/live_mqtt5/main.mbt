///|
/// examples/live_mqtt5 — 对真实 broker 的 3.1.1 / 5.0 会话往返探针（M5.1/M5.2）。
///
/// 运行：
///   moon run examples/live_mqtt5 --target native -- 127.0.0.1 1883 5
/// 参数：host port level（level = 4 或 5，默认 5）。
///
/// 流程：CONNECT → CONNACK → SUBSCRIBE → SUBACK → PUBLISH(QoS1) → PUBACK →
/// 收回声 → 回 PUBACK → DISCONNECT。两步都走同一套代码，只把协议级别参数化：
///
/// - level = 4：所有 `*_at_level(…, 4)` 入口直接走 3.1.1 编解码，帧里没有属性段；
/// - level = 5：CONNECT/SUBSCRIBE/PUBLISH 带一个长度为 0 的 Properties 占位；
///   收到的 CONNACK/SUBACK/PUBLISH/PUBACK 里属性段只被**跳过**并把原始字节透传
///   出来（M5.2 不解释任何属性），日志打印被跳过的字节数与原始帧十六进制，
///   供外部工具独立复核两边算出来的长度是否一致。
///
/// 不模拟 broker：连不上或任何一步不符合预期都以退出码 1 结束，不打印 PASS。

///|
let topic : String = "moon/mqtt5/echo"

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
/// 尝试从缓冲区头部切出一个完整帧；数据不够时返回 None（继续读）。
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
/// 读一个完整 MQTT 帧（阻塞，最多等 5 秒）。返回后再调用会读到下一帧。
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
/// 打印一行属性统计。level = 5 时把属性段原始字节与整帧十六进制都打出来，
/// 便于外部独立复核 skipped 是否等于 broker 实际下发的属性字节数。
fn report_properties(
  what : String,
  level : Int32,
  frame : Array[Int32],
  properties : Array[Int32],
) -> Unit {
  if level == @protocol.MQTT_5_LEVEL {
    println(
      "PROPERTIES " +
      what +
      " skipped=" +
      properties.length().to_string() +
      " bytes=" +
      hex(properties) +
      " frame=" +
      hex(frame),
    )
  } else {
    println("PROPERTIES " + what + " skipped=0 (3.1.1: no properties field)")
  }
}

///|
fn run_session(
  client : @transport.TcpClient,
  host : String,
  port : Int32,
  level : Int32,
) -> Result[Unit, String] {
  let reader = FrameReader::new(client)
  let cid = "moon-mqtt5-" + level.to_string() + "-" + @env.now().to_string()
  let connect = @protocol.ConnectPacket::new(cid)
  let connect_bytes = @protocol.encode_connect_at_level(connect, level)
  match reader.send(connect_bytes) {
    Err(e) => return Err("send CONNECT: " + e)
    Ok(_) => ()
  }
  println(
    "CONNECT host=" +
    host +
    ":" +
    port.to_string() +
    " level=" +
    level.to_string() +
    " name=" +
    @protocol.protocol_level_name(level).unwrap_or("?"),
  )

  // CONNACK
  let connack_frame = match reader.next() {
    Err(e) => return Err("read CONNACK: " + e)
    Ok(f) => f
  }
  let (connack, connack_props) = match
    @protocol.decode_connack_at_level(connack_frame, level) {
    Err(e) => return Err("decode CONNACK: " + e)
    Ok(x) => x
  }
  report_properties("connack", level, connack_frame, connack_props)
  let negotiated = match @protocol.negotiate_protocol_level(level, connack) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  println(
    "CONNACK level=" +
    level.to_string() +
    " negotiated=" +
    negotiated.to_string() +
    " session_present=" +
    connack.session_present.to_string() +
    " properties_bytes=" +
    connack_props.length().to_string(),
  )

  // SUBSCRIBE（packet id 1）
  let subscribe = @protocol.SubscribePacket::new(1, [
    @protocol.Subscription::new(topic, @protocol.qos1()),
  ])
  match reader.send(@protocol.encode_subscribe_at_level(subscribe, level)) {
    Err(e) => return Err("send SUBSCRIBE: " + e)
    Ok(_) => ()
  }
  let suback_frame = match reader.next() {
    Err(e) => return Err("read SUBACK: " + e)
    Ok(f) => f
  }
  let (suback, suback_props) = match
    @protocol.decode_suback_at_level(suback_frame, level) {
    Err(e) => return Err("decode SUBACK: " + e)
    Ok(x) => x
  }
  report_properties("suback", level, suback_frame, suback_props)
  if !suback.all_accepted() {
    return Err("SUBACK rejected the subscription")
  }
  println(
    "SUBACK packet_id=" +
    suback.packet_id.to_string() +
    " accepted=true properties_bytes=" +
    suback_props.length().to_string(),
  )

  // PUBLISH QoS1（packet id 2）
  let payload = @protocol.utf8_encode("hello-mqtt5")
  let publish = @protocol.PublishPacket::new(
    topic,
    payload,
    @protocol.qos1(),
    false,
    false,
    2,
  )
  match reader.send(@protocol.encode_publish_at_level(publish, level)) {
    Err(e) => return Err("send PUBLISH: " + e)
    Ok(_) => ()
  }
  println(
    "PUBLISH packet_id=2 qos=1 payload_bytes=" + payload.length().to_string(),
  )

  // 等 PUBACK 与回声 PUBLISH（顺序由 broker 决定，最多读 10 帧）
  let mut got_puback = false
  let mut got_echo = false
  let mut frames_read = 0
  while !(got_puback && got_echo) && frames_read < 10 {
    let frame = match reader.next() {
      Err(e) => return Err("read after PUBLISH: " + e)
      Ok(f) => f
    }
    frames_read += 1
    let kind = frame[0] >> 4
    if kind == 4 {
      let (pid, reason, props) = match
        @protocol.decode_puback_at_level(frame, level) {
        Err(e) => return Err("decode PUBACK: " + e)
        Ok(x) => x
      }
      report_properties("puback", level, frame, props)
      if level == 5 {
        println(
          "PUBACK packet_id=" +
          pid.to_string() +
          " reason=" +
          reason.to_string() +
          " properties_bytes=" +
          props.length().to_string(),
        )
      } else {
        println("PUBACK packet_id=" + pid.to_string())
      }
      if pid != 2 {
        return Err("PUBACK for unexpected packet id " + pid.to_string())
      }
      got_puback = true
    } else if kind == 3 {
      let (incoming, props) = match
        @protocol.decode_publish_at_level(frame, level) {
        Err(e) => return Err("decode PUBLISH: " + e)
        Ok(x) => x
      }
      report_properties("publish", level, frame, props)
      if incoming.qos != @protocol.qos1() {
        return Err("unexpected echo QoS")
      }
      if incoming.topic != topic {
        return Err("unexpected echo topic: " + incoming.topic)
      }
      println(
        "ECHO topic=" +
        incoming.topic +
        " payload_bytes=" +
        incoming.payload.length().to_string() +
        " properties_bytes=" +
        props.length().to_string(),
      )
      // 收到的 QoS1 要回 PUBACK。5.0 里 RL=2 的 PUBACK 是合法的
      // （成功且无属性时 Reason Code 与 Property Length 可整体省略）。
      match reader.send(@protocol.encode_puback(incoming.packet_id)) {
        Err(e) => return Err("send PUBACK: " + e)
        Ok(_) => ()
      }
      got_echo = true
    } else {
      return Err("unexpected packet type " + kind.to_string())
    }
  }
  if !got_puback {
    return Err("no PUBACK from broker")
  }
  if !got_echo {
    return Err("no echoed PUBLISH from broker")
  }

  // DISCONNECT（RL = 0；5.0 里表示 Normal disconnection，不带原因码与属性）
  match reader.send([0xE0, 0x00]) {
    Err(e) => return Err("send DISCONNECT: " + e)
    Ok(_) => ()
  }
  println("DISCONNECT level=" + level.to_string())
  Ok(())
}

///|
fn main {
  let args = @env.args()
  if args.length() < 4 {
    println("usage: live_mqtt5 <host> <port> <level 4|5>")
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
  let level : Int32 = @string.parse_int(args[3]) catch {
    _ => {
      println("invalid level: " + args[3])
      @env.exit(2)
      0
    }
  }
  if !@protocol.is_negotiable_level(level) {
    println("level must be 4 (MQTT 3.1.1) or 5 (MQTT 5.0)")
    @env.exit(2)
  }
  let client = match @transport.connect(host, port) {
    Err(e) => {
      println("connect failed: " + e)
      @env.exit(1)
      return
    }
    Ok(c) => c
  }
  let outcome = run_session(client, host, port, level)
  client.close()
  match outcome {
    Err(e) => {
      println("FAILED level=" + level.to_string() + ": " + e)
      @env.exit(1)
    }
    Ok(_) => println("DONE level=" + level.to_string())
  }
}
