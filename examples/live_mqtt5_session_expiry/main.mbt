///|
/// examples/live_mqtt5_session_expiry — MQTT 5.0 Session Expiry Interval 探针（M5.3）。
///
/// 运行：
///   moon run examples/live_mqtt5_session_expiry --target native -- 127.0.0.1 18832 60
///
/// 流程：
/// 1. 以级别 5 发 CONNECT，可变头 Properties 带 Session Expiry Interval（0x11）；
/// 2. 解 5.0 CONNACK：原因必须接受，属性段里的 0x11 必须回显同一个秒数；
/// 3. 以 5.0 走 SUBSCRIBE/SUBACK、PUBLISH(QoS1)/PUBACK、收回声并回 PUBACK；
/// 4. 发带 0x11 的 5.0 DISCONNECT（Normal disconnection，原因码 0x00）。
///
/// 对端是 scripts/stub_broker_311.py --v5-session-expiry（测试夹具，不是可互操作
/// 对端）；任何一步不符都以退出码 1 结束，不打印 PASS。

///|
let topic : String = "moon/mqtt5/session"

///|
let echo_payload : String = "expiry-ok"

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
fn run_session(
  client : @transport.TcpClient,
  host : String,
  port : Int32,
  seconds : Int64,
) -> Result[Unit, String] {
  let reader = FrameReader::new(client)
  let cid = "moon-mqtt5-se-" + @env.now().to_string()
  let connect = match
    @protocol.encode_connect_v5_with_session_expiry(
      @protocol.ConnectPacket::new(cid),
      seconds,
    ) {
    Err(e) => return Err("encode CONNECT: " + e)
    Ok(b) => b
  }
  match reader.send(connect) {
    Err(e) => return Err("send CONNECT: " + e)
    Ok(_) => ()
  }
  println(
    "CONNECT host=" +
    host +
    ":" +
    port.to_string() +
    " level=5 session_expiry=" +
    seconds.to_string(),
  )

  let connack_frame = match reader.next() {
    Err(e) => return Err("read CONNACK: " + e)
    Ok(f) => f
  }
  let (connack, connack_props) = match
    @protocol.decode_connack_at_level(connack_frame, 5) {
    Err(e) => return Err("decode CONNACK: " + e)
    Ok(x) => x
  }
  match @protocol.negotiate_protocol_level(5, connack) {
    Err(e) => return Err(e)
    Ok(level) =>
      if level != 5 {
        return Err("expected negotiated level 5, got " + level.to_string())
      }
  }
  match @protocol.decode_session_expiry_interval(connack_props) {
    Err(e) => return Err("decode CONNACK session expiry: " + e)
    Ok(Some(v)) =>
      if v != seconds {
        return Err(
          "CONNACK session expiry mismatch: expected " +
          seconds.to_string() +
          ", got " +
          v.to_string(),
        )
      }
    Ok(None) => return Err("CONNACK has no session expiry interval")
  }
  println(
    "CONNACK level=5 accepted=true session_expiry=" +
    seconds.to_string() +
    " properties_bytes=" +
    connack_props.length().to_string(),
  )

  let subscribe = @protocol.SubscribePacket::new(1, [
    @protocol.Subscription::new(topic, @protocol.qos1()),
  ])
  match reader.send(@protocol.encode_subscribe_at_level(subscribe, 5)) {
    Err(e) => return Err("send SUBSCRIBE: " + e)
    Ok(_) => ()
  }
  let suback_frame = match reader.next() {
    Err(e) => return Err("read SUBACK: " + e)
    Ok(f) => f
  }
  let suback = match @protocol.decode_suback_at_level(suback_frame, 5) {
    Err(e) => return Err("decode SUBACK: " + e)
    Ok((s, _)) => s
  }
  if !suback.all_accepted() {
    return Err("SUBACK rejected the subscription")
  }
  println("SUBACK packet_id=" + suback.packet_id.to_string() + " accepted=true")

  let payload = @protocol.utf8_encode(echo_payload)
  let publish = @protocol.PublishPacket::new(
    topic,
    payload,
    @protocol.qos1(),
    false,
    false,
    2,
  )
  match reader.send(@protocol.encode_publish_at_level(publish, 5)) {
    Err(e) => return Err("send PUBLISH: " + e)
    Ok(_) => ()
  }
  println(
    "PUBLISH packet_id=2 qos=1 payload_bytes=" + payload.length().to_string(),
  )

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
      let (pid, reason, _props) = match
        @protocol.decode_puback_at_level(frame, 5) {
        Err(e) => return Err("decode PUBACK: " + e)
        Ok(x) => x
      }
      if pid != 2 {
        return Err("PUBACK for unexpected packet id " + pid.to_string())
      }
      println(
        "PUBACK packet_id=" + pid.to_string() + " reason=" + reason.to_string(),
      )
      got_puback = true
    } else if kind == 3 {
      let incoming = match @protocol.decode_publish_at_level(frame, 5) {
        Err(e) => return Err("decode echo PUBLISH: " + e)
        Ok((p, _)) => p
      }
      if incoming.qos != @protocol.qos1() {
        return Err("unexpected echo QoS")
      }
      if incoming.topic != topic {
        return Err("unexpected echo topic: " + incoming.topic)
      }
      let text = match
        @protocol.utf8_decode(incoming.payload, 0, incoming.payload.length()) {
        Ok(s) => s
        Err(_) => "<binary>"
      }
      if text != echo_payload {
        return Err("unexpected echo payload: " + text)
      }
      println(
        "ECHO topic=" +
        incoming.topic +
        " payload=" +
        text +
        " payload_bytes=" +
        incoming.payload.length().to_string(),
      )
      match reader.send(@protocol.encode_puback(incoming.packet_id)) {
        Err(e) => return Err("send PUBACK for echo: " + e)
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

  let disconnect = match
    @protocol.encode_disconnect_v5_with_session_expiry(seconds) {
    Err(e) => return Err("encode DISCONNECT: " + e)
    Ok(b) => b
  }
  match reader.send(disconnect) {
    Err(e) => return Err("send DISCONNECT: " + e)
    Ok(_) => ()
  }
  println("DISCONNECT level=5 session_expiry=" + seconds.to_string())
  Ok(())
}

///|
fn main {
  let args = @env.args()
  if args.length() < 3 {
    println("usage: live_mqtt5_session_expiry <host> <port> [seconds]")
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
  let seconds : Int64 = if args.length() >= 4 {
    let v : Int32 = @string.parse_int(args[3]) catch {
      _ => {
        println("invalid session expiry seconds: " + args[3])
        @env.exit(2)
        0
      }
    }
    v.to_int64()
  } else {
    60L
  }
  let client = match @transport.connect(host, port) {
    Err(e) => {
      println("connect failed: " + e)
      @env.exit(1)
      return
    }
    Ok(c) => c
  }
  let outcome = run_session(client, host, port, seconds)
  client.close()
  match outcome {
    Err(e) => {
      println("FAILED: " + e)
      @env.exit(1)
    }
    Ok(_) => println("DONE session_expiry=" + seconds.to_string())
  }
}
