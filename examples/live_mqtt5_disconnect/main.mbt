///|
/// examples/live_mqtt5_disconnect — MQTT 5.0 DISCONNECT（0xE0）完整语义
/// （M5.3 第十六段）真实 Mosquitto 2.1.4 探针。
///
/// 运行：
///   moon run examples/live_mqtt5_disconnect --target native -- 127.0.0.1 <port> <profile>
///
/// profile：
/// - minimal：CONNECT 5.0 → CONNACK → `E0 00`（RL=0 最小形态）
/// - reason_only_will：`E0 01 04`（RL=1，仅 Client 可发的 0x04 Disconnect with Will Message）
/// - session_expiry：CONNECT 带 Session Expiry Interval=60 → `E0 07 00 05 11 0000001e`
/// - full_props：CONNECT SEI=60 → DISCONNECT 0x00 + 0x11=30 + 0x1F="bye" +
///   两条 0x26 User Property（顺序保持）
///
/// 每个 profile 都发送 5.0 CONNECT 读 CONNACK 接受，再发送编码后的 DISCONNECT，
/// 等待真实 broker 关闭 TCP（EOF）后关闭本地 socket。broker 内部是否记录/执行
/// 某个原因码或属性不可观测，由 BOUNDARY 行如实标注；Server Reference（0x1C）
/// 按规范只能由 Server 在 0x9C/0x9D 时发送，作为 Client 探针不向真实 broker
/// 发送，只在本地编码断言中给出精确字节。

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
fn hex_byte(b : Int32) -> String {
  hex([b])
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
fn profile_config(
  profile : String,
) -> Result[(Int32, Int64?, @protocol.DisconnectV5Properties), String] {
  let empty = @protocol.DisconnectV5Properties::new()
  match profile {
    "minimal" => Ok((0x00, None, empty))
    "reason_only_will" => Ok((0x04, None, empty))
    "session_expiry" =>
      Ok((0x00, Some(60L), empty.with_session_expiry_interval(30L)))
    "full_props" =>
      Ok(
        (
          0x00,
          Some(60L),
          empty
          .with_session_expiry_interval(30L)
          .with_reason_string("bye")
          .with_user_property("k", "1")
          .with_user_property("k", "2"),
        ),
      )
    _ => Err("unknown profile: " + profile)
  }
}

///|
fn opt_int64_text(v : Int64?) -> String {
  match v {
    Some(x) => x.to_string()
    None => "-"
  }
}

///|
fn opt_string_text(v : String?) -> String {
  match v {
    Some(s) => s
    None => "-"
  }
}

///|
fn user_props_text(props : Array[(String, String)]) -> String {
  if props.length() == 0 {
    return "-"
  }
  let parts : Array[String] = []
  for p in props {
    parts.push(p.0 + ":" + p.1)
  }
  parts.join(",")
}

///|
fn sender_text(reason : Int32) -> String {
  match @protocol.disconnect_reason_sender(reason) {
    Some(@protocol.DisconnectReasonSender::ClientOrServer) => "client_or_server"
    Some(@protocol.DisconnectReasonSender::ClientOnly) => "client_only"
    Some(@protocol.DisconnectReasonSender::ServerOnly) => "server_only"
    None => "unknown"
  }
}

///|
fn report_direction(name : String, result : Result[Unit, String]) -> Unit {
  match result {
    Ok(_) => println("DIRECTION " + name + " allowed")
    Err(e) => println("DIRECTION " + name + " rejected error=\"" + e + "\"")
  }
}

///|
fn expect_broker_eof(client : @transport.TcpClient) -> Result[Unit, String] {
  match client.wait_read(5000) {
    Err(e) => Err("wait for broker close: " + e)
    Ok(false) => Err("broker did not close connection within 5000ms")
    Ok(true) =>
      match client.read_some(4096) {
        Err(e) =>
          if e == "TCP read: EOF" {
            Ok(())
          } else {
            Err("expected broker EOF, got error: " + e)
          }
        Ok(bytes) => Err("expected broker EOF, got bytes: " + hex(bytes))
      }
  }
}

///|
fn run_profile(
  host : String,
  port : Int32,
  profile : String,
) -> Result[Unit, String] {
  let (reason, connect_sei, props) = match profile_config(profile) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let client_id = "moon-mqtt5-disc-" + profile
  let pkt = @protocol.ConnectPacket::new(client_id).with_keep_alive(30)
  let connect_frame = match connect_sei {
    Some(seconds) =>
      match @protocol.encode_connect_v5_with_session_expiry(pkt, seconds) {
        Err(e) => return Err("encode CONNECT: " + e)
        Ok(f) => f
      }
    None => @protocol.encode_connect_at_level(pkt, 5)
  }
  let client = match @transport.connect(host, port) {
    Err(e) => return Err("connect failed: " + e)
    Ok(c) => c
  }
  let reader = FrameReader::new(client)
  match reader.send(connect_frame) {
    Err(e) => {
      client.close()
      return Err("send CONNECT: " + e)
    }
    Ok(_) => ()
  }
  println(
    "PROFILE " +
    profile +
    " CONNECT_SENT client_id=" +
    client_id +
    " level=5 session_expiry=" +
    opt_int64_text(connect_sei),
  )
  let frame = match reader.next() {
    Err(e) => {
      client.close()
      return Err("read CONNACK: " + e)
    }
    Ok(f) => f
  }
  let (connack, _raw_props) = match
    @protocol.decode_connack_at_level(frame, 5) {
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
  println("CONNACK_ACCEPTED profile=" + profile)
  let reason_name = match @protocol.disconnect_reason_code_name(reason) {
    Some(n) => n
    None => "unknown"
  }
  println(
    "DISCONNECT_REASON code=0x" +
    hex_byte(reason) +
    " name=\"" +
    reason_name +
    "\" sender=" +
    sender_text(reason),
  )
  let disconnect_frame = match
    @protocol.encode_disconnect_v5_for(
      @protocol.DisconnectSender::Client,
      reason,
      props,
      connect_sei,
    ) {
    Err(e) => {
      client.close()
      return Err("encode DISCONNECT: " + e)
    }
    Ok(f) => f
  }
  println(
    "DISCONNECT_FRAME profile=" +
    profile +
    " bytes=" +
    disconnect_frame.length().to_string() +
    " hex=" +
    hex(disconnect_frame),
  )
  let decoded = match
    @protocol.decode_disconnect_v5_for(
      disconnect_frame,
      @protocol.DisconnectSender::Client,
      connect_sei,
    ) {
    Err(e) => {
      client.close()
      return Err("decode DISCONNECT: " + e)
    }
    Ok((decoded_reason, decoded_props)) => {
      if decoded_reason != reason {
        client.close()
        return Err("decoded DISCONNECT reason mismatch")
      }
      decoded_props
    }
  }
  println(
    "DISCONNECT_DECODED profile=" +
    profile +
    " reason=0x" +
    hex_byte(reason) +
    " session_expiry=" +
    opt_int64_text(decoded.session_expiry_interval) +
    " reason_string=" +
    opt_string_text(decoded.reason_string) +
    " user_properties=" +
    user_props_text(decoded.user_properties),
  )
  match reader.send(disconnect_frame) {
    Err(e) => {
      client.close()
      return Err("send DISCONNECT: " + e)
    }
    Ok(_) => ()
  }
  println(
    "DISCONNECT_SENT profile=" +
    profile +
    " bytes=" +
    disconnect_frame.length().to_string() +
    " hex=" +
    hex(disconnect_frame),
  )
  match expect_broker_eof(client) {
    Err(e) => {
      client.close()
      return Err("broker close check: " + e)
    }
    Ok(_) => ()
  }
  client.close()
  println("BROKER_CLOSED profile=" + profile + " eof=true")
  Ok(())
}

///|
fn print_direction_checks() -> Unit {
  let empty = @protocol.DisconnectV5Properties::new()
  let sei = empty.with_session_expiry_interval(30L)
  let ref_props = empty.with_server_reference("bak")
  report_direction(
    "reason_0x04_from_server",
    @protocol.validate_disconnect_reason_for_sender(
      0x04,
      @protocol.DisconnectSender::Server,
    ),
  )
  report_direction(
    "reason_0x8b_from_client",
    @protocol.validate_disconnect_reason_for_sender(
      0x8B,
      @protocol.DisconnectSender::Client,
    ),
  )
  report_direction(
    "session_expiry_from_server",
    @protocol.validate_disconnect_properties_for_sender(
      0x00,
      sei,
      @protocol.DisconnectSender::Server,
      None,
    ),
  )
  report_direction(
    "server_reference_from_client",
    @protocol.validate_disconnect_properties_for_sender(
      0x00,
      ref_props,
      @protocol.DisconnectSender::Client,
      None,
    ),
  )
  report_direction(
    "server_reference_wrong_reason",
    @protocol.validate_disconnect_properties_for_sender(
      0x00,
      ref_props,
      @protocol.DisconnectSender::Server,
      None,
    ),
  )
  report_direction(
    "client_session_expiry_after_zero_connect",
    @protocol.validate_disconnect_properties_for_sender(
      0x00,
      sei,
      @protocol.DisconnectSender::Client,
      Some(0L),
    ),
  )
  report_direction(
    "server_reference_use_another_server",
    @protocol.validate_disconnect_properties_for_sender(
      0x9C,
      ref_props,
      @protocol.DisconnectSender::Server,
      None,
    ),
  )
  report_direction(
    "client_session_expiry_with_matching_connect",
    @protocol.validate_disconnect_properties_for_sender(
      0x00,
      sei,
      @protocol.DisconnectSender::Client,
      Some(60L),
    ),
  )
  let server_frame = match
    @protocol.encode_disconnect_v5_for(
      @protocol.DisconnectSender::Server,
      0x9C,
      ref_props,
      None,
    ) {
    Ok(f) => f
    Err(e) => {
      println("SERVER_REDIRECT_FRAME error=\"" + e + "\"")
      return
    }
  }
  println(
    "SERVER_REDIRECT_FRAME hex=" +
    hex(server_frame) +
    " covered_by=whitebox sandbox_only=true",
  )
}

///|
fn main {
  let args = @env.args()
  if args.length() < 4 {
    println(
      "usage: live_mqtt5_disconnect <host> <port> <minimal|reason_only_will|session_expiry|full_props>",
    )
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
  let profile = args[3]
  match run_profile(host, port, profile) {
    Err(e) => {
      println("FAILED: " + e)
      @env.exit(1)
    }
    Ok(_) => ()
  }
  print_direction_checks()
  println(
    "BOUNDARY real_broker_records_disconnect_reason_or_properties=false server_redirect_frame_sent_to_broker=false covered_by=whitebox",
  )
  println("DONE disconnect profile=" + profile)
}
