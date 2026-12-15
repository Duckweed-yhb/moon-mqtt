///|
/// examples/live_mqtt5_fallback — MQTT 5.0 被拒后降级到 3.1.1 的真链路探针（M5.1）。
///
/// 运行：
///   moon run examples/live_mqtt5_fallback --target native -- 127.0.0.1 18831
///
/// 两步：
/// 1. 以协议级别 5 发 CONNECT，等 5.0 布局的 CONNACK。预期 reason = 132（0x84
///    Unsupported Protocol Version）——`decode_connack_at_level(…, 5)` 把它映射到
///    `UnacceptableProtocolVersion`，`negotiate_protocol_level(5, connack)` 返回 4。
/// 2. 关掉连接，以级别 4 重连，走完 CONNECT→CONNACK→SUBSCRIBE/SUBACK→
///    PUBLISH(QoS1)/PUBACK→收回声→回 PUBACK→DISCONNECT，进程退出码 0。
///
/// 不打印 PASS 也不接受「提前成功」：第 1 步没拿到 0x84、或第 2 步任何一步不符都以
/// 退出码 1 结束。它只验证降级链路，不是 5.0 客户端。

///|
let topic : String = "moon/mqtt5/echo"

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
    Ok(value) => value
    Err(_) => "<binary>"
  }
}

///|
/// 第 1 步：以级别 5 发 CONNECT，读 CONNACK，验证 reason=132 且判版返回 4。
fn probe_level5(host : String, port : Int32) -> Result[Unit, String] {
  let client = match @transport.connect(host, port) {
    Err(e) => return Err("connect for level 5 probe: " + e)
    Ok(c) => c
  }
  let reader = FrameReader::new(client)
  let cid = "moon-mqtt5-probe-" + @env.now().to_string()
  let connect = @protocol.encode_connect_at_level(
    @protocol.ConnectPacket::new(cid),
    @protocol.MQTT_5_LEVEL,
  )
  let outcome = {
    match reader.send(connect) {
      Err(e) => {
        client.close()
        return Err("send level-5 CONNECT: " + e)
      }
      Ok(_) => ()
    }
    println(
      "PROBE connect level=5 name=" +
      @protocol.protocol_level_name(5).unwrap_or("?"),
    )
    let frame = match reader.next() {
      Err(e) => {
        client.close()
        return Err("read CONNACK for level 5: " + e)
      }
      Ok(f) => f
    }
    client.close()
    let (connack, props) = match
      @protocol.decode_connack_at_level(frame, @protocol.MQTT_5_LEVEL) {
      Err(e) => return Err("decode 5.0 CONNACK: " + e)
      Ok(x) => x
    }
    let reason = if frame.length() > 3 { frame[3] } else { -1 }
    println(
      "PROBE connack reason=" +
      reason.to_string() +
      " properties_bytes=" +
      props.length().to_string() +
      " session_present=" +
      connack.session_present.to_string(),
    )
    if reason != 132 {
      return Err(
        "expected 0x84 (132) Unsupported Protocol Version, got " +
        reason.to_string(),
      )
    }
    let negotiated = match @protocol.negotiate_protocol_level(5, connack) {
      Err(e) => return Err("negotiate from 5.0 refusal: " + e)
      Ok(level) => level
    }
    if negotiated != 4 {
      return Err(
        "negotiate_protocol_level returned " +
        negotiated.to_string() +
        ", expected 4 (fallback to 3.1.1)",
      )
    }
    println("NEGOTIATED level=4 (fallback from 5)")
    Ok(())
  }
  outcome
}

///|
/// 第 2 步：以级别 4 重连，走完一次 QoS1 往返。
fn run_level4(host : String, port : Int32) -> Result[Unit, String] {
  let client = match @transport.connect(host, port) {
    Err(e) => return Err("reconnect at level 4: " + e)
    Ok(c) => c
  }
  let reader = FrameReader::new(client)
  let cid = "moon-mqtt5-311-" + @env.now().to_string()
  match
    reader.send(
      @protocol.encode_connect_at_level(
        @protocol.ConnectPacket::new(cid),
        @protocol.MQTT_311_LEVEL,
      ),
    ) {
    Err(e) => {
      client.close()
      return Err("send level-4 CONNECT: " + e)
    }
    Ok(_) => ()
  }
  println(
    "RECONNECT level=4 name=" + @protocol.protocol_level_name(4).unwrap_or("?"),
  )
  let connack_frame = match reader.next() {
    Err(e) => {
      client.close()
      return Err("read CONNACK for level 4: " + e)
    }
    Ok(f) => f
  }
  let (connack, _) = match
    @protocol.decode_connack_at_level(connack_frame, @protocol.MQTT_311_LEVEL) {
    Err(e) => {
      client.close()
      return Err("decode 3.1.1 CONNACK: " + e)
    }
    Ok(x) => x
  }
  let negotiated = match @protocol.negotiate_protocol_level(4, connack) {
    Err(e) => {
      client.close()
      return Err(e)
    }
    Ok(level) => level
  }
  if negotiated != 4 {
    client.close()
    return Err("level-4 handshake negotiated " + negotiated.to_string())
  }
  println(
    "CONNACK level=4 accepted=true session_present=" +
    connack.session_present.to_string(),
  )
  let subscribe = @protocol.SubscribePacket::new(1, [
    @protocol.Subscription::new(topic, @protocol.qos1()),
  ])
  match reader.send(@protocol.encode_subscribe_at_level(subscribe, 4)) {
    Err(e) => {
      client.close()
      return Err("send SUBSCRIBE: " + e)
    }
    Ok(_) => ()
  }
  let suback_frame = match reader.next() {
    Err(e) => {
      client.close()
      return Err("read SUBACK: " + e)
    }
    Ok(f) => f
  }
  let (suback, _) = match
    @protocol.decode_suback_at_level(suback_frame, @protocol.MQTT_311_LEVEL) {
    Err(e) => {
      client.close()
      return Err("decode SUBACK: " + e)
    }
    Ok(x) => x
  }
  if !suback.all_accepted() {
    client.close()
    return Err("SUBACK rejected the subscription")
  }
  println("SUBACK packet_id=1 accepted=true")
  let payload = @protocol.utf8_encode("fallback-ok")
  let publish = @protocol.PublishPacket::new(
    topic,
    payload,
    @protocol.qos1(),
    false,
    false,
    2,
  )
  match reader.send(@protocol.encode_publish_at_level(publish, 4)) {
    Err(e) => {
      client.close()
      return Err("send PUBLISH: " + e)
    }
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
      Err(e) => {
        client.close()
        return Err("read after PUBLISH: " + e)
      }
      Ok(f) => f
    }
    frames_read += 1
    let kind = frame[0] >> 4
    if kind == 4 {
      let (pid, _, _) = match @protocol.decode_puback_at_level(frame, 4) {
        Err(e) => {
          client.close()
          return Err("decode PUBACK: " + e)
        }
        Ok(x) => x
      }
      if pid != 2 {
        client.close()
        return Err("PUBACK for unexpected packet id " + pid.to_string())
      }
      println("PUBACK packet_id=2")
      got_puback = true
    } else if kind == 3 {
      let (incoming, _) = match @protocol.decode_publish_at_level(frame, 4) {
        Err(e) => {
          client.close()
          return Err("decode PUBLISH: " + e)
        }
        Ok(x) => x
      }
      println(
        "ECHO topic=" +
        incoming.topic +
        " payload=" +
        payload_text(incoming.payload) +
        " payload_bytes=" +
        incoming.payload.length().to_string(),
      )
      match reader.send(@protocol.encode_puback(incoming.packet_id)) {
        Err(e) => {
          client.close()
          return Err("send PUBACK: " + e)
        }
        Ok(_) => ()
      }
      got_echo = true
    } else {
      client.close()
      return Err("unexpected packet type " + kind.to_string())
    }
  }
  if !got_puback || !got_echo {
    client.close()
    return Err("missing PUBACK or echoed PUBLISH from broker")
  }
  match reader.send([0xE0, 0x00]) {
    Err(e) => {
      client.close()
      return Err("send DISCONNECT: " + e)
    }
    Ok(_) => ()
  }
  client.close()
  println("DISCONNECT level=4")
  Ok(())
}

///|
fn main {
  let args = @env.args()
  if args.length() < 3 {
    println("usage: live_mqtt5_fallback <host> <port>")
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
  match probe_level5(host, port) {
    Err(e) => {
      println("FAILED step1: " + e)
      @env.exit(1)
    }
    Ok(_) => ()
  }
  match run_level4(host, port) {
    Err(e) => {
      println("FAILED step2: " + e)
      @env.exit(1)
    }
    Ok(_) => println("DONE fallback=4")
  }
}
