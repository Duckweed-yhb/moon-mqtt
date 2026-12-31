///|
/// examples/live_mqtt5_auth — MQTT 5.0 AUTH（0xF0）与增强认证路径探针。
///
/// 运行：
///   moon run examples/live_mqtt5_auth --target native -- 127.0.0.1 <port>
///
/// 对真实 Mosquitto 2.1.4 默认配置：CONNECT 携带 Authentication Method / Data
/// 会被 CONNACK 0x8C（Bad authentication method）拒绝；探针打印 `CONNACK_RAW`
/// 与 `MOSQUITTO_REJECT reason=0x8c`，不宣称认证成功。
/// 对支持增强认证的测试夹具（scripts/stub_broker_311.py --v5-auth）：走完
/// AUTH 0x18 continue、CONNACK 成功、PINGRESP、AUTH 0x19 re-authenticate、
/// AUTH 0x18 exchange、AUTH 0x00 success 与再次 PINGRESP。

///|
let auth_method_name : String = "moon-auth-v1"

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
fn data_text(data : Array[Int32]?) -> String {
  match data {
    Some(bytes) =>
      match @protocol.utf8_decode(bytes, 0, bytes.length()) {
        Ok(s) => s
        Err(_) => "0x" + hex(bytes)
      }
    None => "-"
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
fn report_auth_frame(frame : Array[Int32]) -> Result[Int32, String] {
  let (reason, props) = match @protocol.decode_auth_v5(frame) {
    Err(e) => return Err("decode AUTH: " + e)
    Ok(x) => x
  }
  let reason_name = match @protocol.auth_reason_code_name(reason) {
    Some(name) => name
    None => "unknown"
  }
  let method_text = match props.authentication_method {
    Some(m) => m
    None => "-"
  }
  println(
    "AUTH_RECV reason=0x" +
    hex([reason]) +
    " name=" +
    reason_name +
    " method=" +
    method_text +
    " data=" +
    data_text(props.authentication_data),
  )
  Ok(reason)
}

///|
fn report_auth_sent(reason : Int32, data : String) -> Unit {
  let reason_name = match @protocol.auth_reason_code_name(reason) {
    Some(name) => name
    None => "unknown"
  }
  println(
    "AUTH_SENT reason=0x" +
    hex([reason]) +
    " name=" +
    reason_name +
    " method=" +
    auth_method_name +
    " data=" +
    data,
  )
}

///|
fn expect_pingresp(
  reader : FrameReader,
  label : String,
) -> Result[Unit, String] {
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
  println(label)
  Ok(())
}

///|
fn run_session(host : String, port : Int32) -> Result[Unit, String] {
  let client = match @transport.connect(host, port) {
    Err(e) => return Err("connect failed: " + e)
    Ok(c) => c
  }
  let reader = FrameReader::new(client)
  let cid = "moon-mqtt5-auth-" + @env.now().to_string()
  let initial_data = @protocol.utf8_encode("client-hello")
  let pkt = @protocol.ConnectPacket::new(cid)
    .with_authentication_method(auth_method_name)
    .with_authentication_data(initial_data)
  let bytes = @protocol.encode_connect_at_level(pkt, 5)
  // 自检编码能按 CONNECT 认证属性解码回来
  match @protocol.decode_connect_authentication_properties(bytes) {
    Ok((auth_method, auth_data)) =>
      if auth_method != Some(auth_method_name) ||
        auth_data != Some(initial_data) {
        return Err("CONNECT authentication properties roundtrip mismatch")
      }
    Err(e) => return Err("decode CONNECT auth props: " + e)
  }
  match reader.send(bytes) {
    Err(e) => return Err("send CONNECT: " + e)
    Ok(_) => ()
  }
  println(
    "CONNECT_SENT client_id=" +
    cid +
    " host=" +
    host +
    ":" +
    port.to_string() +
    " level=5 method=" +
    auth_method_name +
    " data=client-hello",
  )
  let first = match reader.next() {
    Err(e) => return Err("read first frame: " + e)
    Ok(f) => f
  }
  let first_kind = first[0] >> 4
  if first_kind == 2 {
    // 真实 Mosquitto 默认拒绝未知 auth method：如实解析 CONNACK 原始字节
    let (rlen, pos) = match @protocol.decode_remaining_length(first, 1) {
      Err(e) => return Err("decode CONNACK remaining length: " + e)
      Ok(x) => x
    }
    let reason = if rlen >= 2 { first[pos + 1] } else { -1 }
    println("CONNACK_RAW hex=" + hex(first))
    if reason == 0x8C {
      println("MOSQUITTO_REJECT reason=0x8c bad_authentication_method")
      println(
        "BOUNDARY real_broker_auth_method=rejected_0x8c broker_closes_connection=true",
      )
      println("DONE auth=rejected")
      client.close()
      return Ok(())
    } else if reason != 0 {
      println("BROKER_REJECT reason=0x" + hex([reason]))
      println("DONE auth=rejected")
      client.close()
      return Ok(())
    } else {
      client.close()
      return Err("broker accepted CONNECT auth method without AUTH exchange")
    }
  }
  if first_kind != 15 {
    client.close()
    return Err(
      "expected AUTH or CONNACK, got packet type " + first_kind.to_string(),
    )
  }
  // 增强认证流程（测试夹具）：CONNECT → AUTH 0x18 → 客户端 AUTH 0x18 → CONNACK
  let session = @session.AuthV5Session::new(auth_method_name)
  let responses : Array[String] = [
    "client-proof", "client-proof-2", "client-proof-3",
  ]
  let mut frame = first
  let mut got_connack = false
  let mut rounds = 0
  let mut response_index = 0
  while rounds < 8 && !got_connack {
    let kind = frame[0] >> 4
    if kind == 15 {
      let reason = match report_auth_frame(frame) {
        Err(e) => return Err(e)
        Ok(r) => r
      }
      let (_, props) = match @protocol.decode_auth_v5(frame) {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      let event = match session.on_auth(reason, props) {
        Err(e) => return Err("auth state machine: " + e)
        Ok(ev) => ev
      }
      match event {
        @session.AuthV5Event::ContinueAuthentication
        | @session.AuthV5Event::Reauthenticate => {
          let reply = if response_index < responses.length() {
            responses[response_index]
          } else {
            "client-proof-extra"
          }
          let out = match
            session.respond_continue(Some(@protocol.utf8_encode(reply))) {
            Err(e) => return Err("respond_continue: " + e)
            Ok(f) => f
          }
          report_auth_sent(0x18, reply)
          match reader.send(out) {
            Err(e) => return Err("send AUTH continue: " + e)
            Ok(_) => ()
          }
          response_index = response_index + 1
        }
        @session.AuthV5Event::Success =>
          println("AUTH_SUCCESS reason=0x00 name=Success")
        _ => return Err("unexpected auth event during connect")
      }
      frame = match reader.next() {
        Err(e) => return Err("read next frame: " + e)
        Ok(f) => f
      }
    } else if kind == 2 {
      let (connack, props) = match @protocol.decode_connack_at_level(frame, 5) {
        Err(e) => return Err("decode CONNACK: " + e)
        Ok(x) => x
      }
      match connack.return_code {
        @protocol.ConnectReturnCode::ConnectionAccepted => ()
        _ => return Err("CONNACK was not accepted")
      }
      let (received_method, received_data) = match
        @protocol.decode_connack_authentication_properties(props) {
        Err(e) => return Err("decode CONNACK auth props: " + e)
        Ok(x) => x
      }
      println(
        "CONNACK_ACCEPTED accepted=true props_bytes=" +
        props.length().to_string() +
        " props_hex=" +
        hex(props),
      )
      println(
        "CONNACK_AUTH method=" +
        (match received_method {
          Some(m) => m
          None => "-"
        }) +
        " data=" +
        data_text(received_data),
      )
      match session.on_connack(true, received_method, received_data) {
        Err(e) => return Err("connack auth state machine: " + e)
        Ok(@session.AuthV5Event::ConnackAccepted) => ()
        Ok(_) => return Err("unexpected connack auth event")
      }
      got_connack = true
    } else {
      return Err("unexpected packet type " + kind.to_string())
    }
    rounds = rounds + 1
  }
  if !got_connack {
    return Err("auth exchange did not reach CONNACK")
  }
  println("AUTH_STATE phase=Authenticated normal_flow=true")
  match expect_pingresp(reader, "PINGRESP_OK normal_flow=true") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  // 重新认证：AUTH 0x19 → AUTH 0x18 → 客户端 AUTH 0x18 → AUTH 0x00 Success
  let reauth_frame = match
    session.start_reauthentication(Some(@protocol.utf8_encode("reauth-start"))) {
    Err(e) => return Err("start reauthentication: " + e)
    Ok(f) => f
  }
  report_auth_sent(0x19, "reauth-start")
  match reader.send(reauth_frame) {
    Err(e) => return Err("send AUTH reauthenticate: " + e)
    Ok(_) => ()
  }
  let mut reauth_done = false
  let mut reauth_rounds = 0
  let mut reauth_proof_sent = false
  while reauth_rounds < 8 && !reauth_done {
    let next = match reader.next() {
      Err(e) => return Err("read reauth frame: " + e)
      Ok(f) => f
    }
    let kind = next[0] >> 4
    if kind != 15 {
      return Err("expected AUTH during reauth, got type " + kind.to_string())
    }
    let reason = match report_auth_frame(next) {
      Err(e) => return Err(e)
      Ok(r) => r
    }
    let (_, props) = match @protocol.decode_auth_v5(next) {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    let event = match session.on_auth(reason, props) {
      Err(e) => return Err("reauth state machine: " + e)
      Ok(ev) => ev
    }
    match event {
      @session.AuthV5Event::ContinueAuthentication
      | @session.AuthV5Event::Reauthenticate => {
        let proof = if reauth_proof_sent {
          "reauth-proof-2"
        } else {
          "reauth-proof"
        }
        let out = match
          session.respond_continue(Some(@protocol.utf8_encode(proof))) {
          Err(e) => return Err("reauth respond_continue: " + e)
          Ok(f) => f
        }
        report_auth_sent(0x18, proof)
        match reader.send(out) {
          Err(e) => return Err("send reauth AUTH continue: " + e)
          Ok(_) => ()
        }
        reauth_proof_sent = true
      }
      @session.AuthV5Event::Success => {
        println("AUTH_SUCCESS reason=0x00 name=Success")
        reauth_done = true
      }
      _ => return Err("unexpected auth event during reauth")
    }
    reauth_rounds = reauth_rounds + 1
  }
  if !reauth_done {
    return Err("re-authentication did not reach AUTH 0x00 Success")
  }
  println("REAUTH_SUCCESS phase=Authenticated normal_flow=true")
  match expect_pingresp(reader, "PINGRESP_AFTER_REAUTH_OK normal_flow=true") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match reader.send([0xE0, 0x00]) {
    Err(e) => return Err("send DISCONNECT: " + e)
    Ok(_) => ()
  }
  println("DISCONNECT level=5 reason=0x00")
  client.close()
  println(
    "BOUNDARY real_mosquitto_rejects_auth_method=0x8c stub_peer=not-interoperable-peer",
  )
  println("DONE auth=enhanced")
  Ok(())
}

///|
fn main {
  let args = @env.args()
  if args.length() < 3 {
    println("usage: live_mqtt5_auth <host> <port>")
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
