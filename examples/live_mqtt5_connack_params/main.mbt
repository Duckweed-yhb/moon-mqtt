///|
/// examples/live_mqtt5_connack_params — MQTT 5.0 Assigned Client Identifier
/// （CONNACK 0x12）与 Server Keep Alive（CONNACK 0x13）真实 broker 探针。
///
/// 运行：
///   moon run examples/live_mqtt5_connack_params --target native -- 127.0.0.1 <port>
///
/// 对真实 Mosquitto 2.1.4（配置 `max_keepalive 10`、`allow_anonymous true`）：
/// 1. 以空 ClientID（Clean Start=1）+ Keep Alive=60 发 5.0 CONNECT；CONNACK
///    必须带 Assigned Client Identifier（0x12）并把 Keep Alive 覆盖为 0x13=10；
///    会话状态机把分配值采纳为当前 Client Identifier、把生效 Keep Alive 记为 10。
/// 2. 正常 PINGREQ/PINGRESP 后断开，用会话状态构造的重连 CONNECT（客户端 ID=
///    服务端分配值、Keep Alive=生效值 10）重新连接；此时 CONNACK 不再带 0x12，
///    也不再带 0x13（客户端本次请求的 Keep Alive=10 已不超过 max_keepalive）。
/// 3. 再走一次 PINGREQ/PINGRESP 与 DISCONNECT。
///
/// 不使用测试桩；不假设服务端分配 ID 的具体格式（只要求非空且后续重连复用）。

///|
let requested_keep_alive : Int32 = 60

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
  println("PINGRESP_OK " + label)
  Ok(())
}

///|
fn inspect_connack(
  reader : FrameReader,
  prefix : String,
) -> Result[
  (Array[Int32], @protocol.Connack, @protocol.ConnackAssignmentV5Properties),
  String,
] {
  let frame = match reader.next() {
    Err(e) => return Err(prefix + " read: " + e)
    Ok(f) => f
  }
  let (connack, raw_props) = match @protocol.decode_connack_at_level(frame, 5) {
    Err(e) => return Err(prefix + " decode: " + e)
    Ok(x) => x
  }
  match connack.return_code {
    @protocol.ConnectReturnCode::ConnectionAccepted => ()
    _ => return Err(prefix + " was not accepted")
  }
  let assignment = match @protocol.decode_connack_assignment_frame(frame) {
    Err(e) => return Err(prefix + " assignment decode: " + e)
    Ok(a) => a
  }
  let assigned_present = match assignment.assigned_client_identifier {
    Some(_) => true
    None => false
  }
  let assigned_text = match assignment.assigned_client_identifier {
    Some(id) => id
    None => "-"
  }
  let server_keep_present = match assignment.server_keep_alive {
    Some(_) => true
    None => false
  }
  let server_keep_text = match assignment.server_keep_alive {
    Some(v) => v.to_string()
    None => "-"
  }
  println(
    prefix +
    "_ACCEPTED props_bytes=" +
    raw_props.length().to_string() +
    " props_hex=" +
    hex(raw_props),
  )
  println(
    prefix +
    "_ASSIGNMENT assigned=" +
    assigned_text +
    " assigned_present=" +
    bool_text(assigned_present) +
    " server_keep_alive=" +
    server_keep_text +
    " server_keep_alive_present=" +
    bool_text(server_keep_present),
  )
  Ok((frame, connack, assignment))
}

///|
fn run_session(host : String, port : Int32) -> Result[Unit, String] {
  let base = @protocol.ConnectPacket::new("").with_keep_alive(
    requested_keep_alive,
  )
  let session = @session.ConnectParamsV5Session::from_connect_packet(base)
  let client = match @transport.connect(host, port) {
    Err(e) => return Err("connect failed: " + e)
    Ok(c) => c
  }
  let reader = FrameReader::new(client)
  let connect_bytes = @protocol.encode_connect_at_level(base, 5)
  match reader.send(connect_bytes) {
    Err(e) => return Err("send CONNECT: " + e)
    Ok(_) => ()
  }
  println(
    "CONNECT_SENT client_id=empty keep_alive=" +
    requested_keep_alive.to_string() +
    " level=5",
  )
  let (frame1, _, assignment1) = match inspect_connack(reader, "CONNACK") {
    Err(e) => {
      client.close()
      return Err(e)
    }
    Ok(x) => x
  }
  match session.on_connack_frame(frame1) {
    Ok(@session.ConnackParamsEvent::ConnackAccepted) => ()
    Ok(_) => {
      client.close()
      return Err("expected ConnackAccepted on initial connect")
    }
    Err(e) => {
      client.close()
      return Err("connack params state machine: " + e)
    }
  }
  // 空 ClientID 必须获得服务端分配值；不假设其格式，只要求非空。
  let assigned_id = match assignment1.assigned_client_identifier {
    Some(id) =>
      if id == "" {
        client.close()
        return Err("empty assigned client identifier")
      } else {
        id
      }
    None => {
      client.close()
      return Err("accepted CONNACK for empty ClientID omitted 0x12")
    }
  }
  if session.client_id() != assigned_id ||
    !session.uses_assigned_client_identifier() {
    client.close()
    return Err("session did not adopt assigned client identifier")
  }
  println(
    "PARAMS_ASSIGNED requested_client_id=empty effective_client_id=" +
    session.client_id() +
    " source=assigned_0x12",
  )
  let expected_keep = match assignment1.server_keep_alive {
    Some(v) => v
    None => requested_keep_alive
  }
  if session.effective_keep_alive() != expected_keep {
    client.close()
    return Err("session effective keep alive mismatch")
  }
  let keep_source = match assignment1.server_keep_alive {
    Some(_) => "server_keep_alive_0x13"
    None => "connect_request"
  }
  println(
    "KEEPALIVE requested=" +
    requested_keep_alive.to_string() +
    " effective=" +
    session.effective_keep_alive().to_string() +
    " source=" +
    keep_source +
    " ping_due_ms=" +
    session.ping_due_ms().to_string(),
  )
  match expect_pingresp(reader, "normal_flow=true") {
    Err(e) => {
      client.close()
      return Err(e)
    }
    Ok(_) => ()
  }
  // 结束第一条连接，构造重连 CONNECT。
  match reader.send([0xE0, 0x00]) {
    Err(e) => return Err("send DISCONNECT: " + e)
    Ok(_) => ()
  }
  client.close()
  println("DISCONNECT level=5 reason=0x00")
  match session.begin_reconnect() {
    Err(e) => return Err("begin_reconnect: " + e)
    Ok(_) => ()
  }
  let reconnect_pkt = match session.reconnect_packet(base) {
    Err(e) => return Err("reconnect_packet: " + e)
    Ok(p) => p
  }
  if reconnect_pkt.client_id != assigned_id {
    return Err("reconnect packet did not reuse assigned client id")
  }
  if reconnect_pkt.keep_alive != session.effective_keep_alive() {
    return Err("reconnect packet did not reuse effective keep alive")
  }
  let reconnect_bytes = @protocol.encode_connect_at_level(reconnect_pkt, 5)
  println(
    "RECONNECT_CONNECT_SENT client_id=" +
    reconnect_pkt.client_id +
    " keep_alive=" +
    reconnect_pkt.keep_alive.to_string() +
    " level=5",
  )
  let client2 = match @transport.connect(host, port) {
    Err(e) => return Err("reconnect connect failed: " + e)
    Ok(c) => c
  }
  let reader2 = FrameReader::new(client2)
  match reader2.send(reconnect_bytes) {
    Err(e) => {
      client2.close()
      return Err("send reconnect CONNECT: " + e)
    }
    Ok(_) => ()
  }
  let (frame2, _, assignment2) = match
    inspect_connack(reader2, "CONNACK_RECONNECT") {
    Err(e) => {
      client2.close()
      return Err(e)
    }
    Ok(x) => x
  }
  match session.on_connack_frame(frame2) {
    Ok(@session.ConnackParamsEvent::ConnackAccepted) => ()
    Ok(_) => {
      client2.close()
      return Err("expected ConnackAccepted on reconnect")
    }
    Err(e) => {
      client2.close()
      return Err("reconnect connack params state machine: " + e)
    }
  }
  let reconnect_source = match session.server_keep_alive() {
    Some(_) => "server_keep_alive_0x13"
    None => "connect_request"
  }
  println(
    "PARAMS_RECONNECT effective_client_id=" +
    session.client_id() +
    " assigned_client_id=" +
    assigned_id +
    " effective_keep_alive=" +
    session.effective_keep_alive().to_string() +
    " source=" +
    reconnect_source +
    " server_keep_alive_present=" +
    bool_text(
      match assignment2.server_keep_alive {
        Some(_) => true
        None => false
      },
    ),
  )
  if session.client_id() != assigned_id {
    client2.close()
    return Err("reconnect session changed assigned client id")
  }
  if session.effective_keep_alive() != expected_keep {
    client2.close()
    return Err("reconnect effective keep alive drifted")
  }
  match expect_pingresp(reader2, "reconnect_flow=true") {
    Err(e) => {
      client2.close()
      return Err(e)
    }
    Ok(_) => ()
  }
  match reader2.send([0xE0, 0x00]) {
    Err(e) => return Err("send DISCONNECT on reconnect: " + e)
    Ok(_) => ()
  }
  client2.close()
  println("DISCONNECT_RECONNECT level=5 reason=0x00")
  println(
    "BOUNDARY broker_allocated_client_id=observed assigned_format_not_assumed=true server_keep_alive_override_layer=session.ConnectParamsV5Session high_level_client_level4_unchanged=true",
  )
  println("DONE connack_params=assigned+server_keep_alive")
  Ok(())
}

///|
fn main {
  let args = @env.args()
  if args.length() < 3 {
    println("usage: live_mqtt5_connack_params <host> <port>")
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
