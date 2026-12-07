///|
let usage = "moon-mqtt pub HOST PORT TOPIC MESSAGE [--qos 0|1|2]\nmoon-mqtt sub HOST PORT FILTER [--once] [--qos 0|1|2] [--no-clean] [--hold] [--client-id ID]\nmoon-mqtt will HOST PORT --will-topic T --will-message M [--will-qos 0|1|2] [--will-retain] [--no-clean] [--hold] [--client-id ID]\nMQTT 3.1.1 / TCP / QoS 0/1/2（默认 QoS 1）"

///|
/// 输出一行并立刻刷新 stdout。长驻进程的连接/订阅/收包标记行经管道给下游
/// 脚本读取，stdio 默认块缓冲，不 flush 对方会一直阻塞在 readline。
fn emit(line : String) -> Unit {
  println(line)
  @transport.flush_stdout()
}

///|
fn run(args : Array[String]) -> Result[Unit, String] {
  if args.length() == 2 && args[1] == "--help" {
    emit(usage)
    return Ok(())
  }
  let cmd = args[1]
  if cmd != "pub" && cmd != "sub" && cmd != "will" {
    return Err(usage)
  }
  if args.length() < 4 {
    return Err(usage)
  }
  let port = @string.parse_int(args[3]) catch {
    _ => return Err("invalid port")
  }
  if port < 1 || port > 65535 {
    return Err("port must be in 1..65535")
  }
  match cmd {
    "pub" => run_pub(args, port)
    "sub" => run_sub(args, port)
    _ => run_will(args, port)
  }
}

///|
fn run_pub(args : Array[String], port : Int32) -> Result[Unit, String] {
  if args.length() < 6 {
    return Err(usage)
  }
  let mut qos = @protocol.qos1()
  let mut i = 6
  while i < args.length() {
    if args[i] == "--qos" && i + 1 < args.length() {
      qos = match parse_qos(args[i + 1]) {
        Ok(value) => value
        Err(reason) => return Err(reason)
      }
      i += 2
    } else {
      return Err(usage)
    }
  }
  let topic = args[4]
  match @client.validate_publish_topic(topic) {
    Err(reason) => return Err(reason)
    Ok(_) => ()
  }
  let client = match
    @client.connect(args[2], port, "m" + @env.now().to_string() + "pub") {
    Ok(client) => client
    Err(reason) => return Err(reason)
  }
  let result = client.publish(topic, @protocol.utf8_encode(args[5]), qos)
  if result is Ok(_) {
    emit("PUBLISHED " + topic + " QoS " + @protocol.qos_value(qos).to_string())
  }
  let closed = client.disconnect()
  match result {
    Err(_) => result
    Ok(_) => closed
  }
}

///|
fn run_sub(args : Array[String], port : Int32) -> Result[Unit, String] {
  let mut once = false
  let mut qos = @protocol.qos1()
  let mut no_clean = false
  let mut hold = false
  let mut client_id : String? = None
  let mut i = 5
  while i < args.length() {
    if args[i] == "--once" && !once {
      once = true
      i += 1
    } else if args[i] == "--qos" && i + 1 < args.length() {
      qos = match parse_qos(args[i + 1]) {
        Ok(value) => value
        Err(reason) => return Err(reason)
      }
      i += 2
    } else if args[i] == "--no-clean" {
      no_clean = true
      i += 1
    } else if args[i] == "--hold" {
      hold = true
      i += 1
    } else if args[i] == "--client-id" && i + 1 < args.length() {
      client_id = Some(args[i + 1])
      i += 2
    } else {
      return Err(usage)
    }
  }
  let filter = args[4]
  match @protocol.validate_topic_filter(filter) {
    Err(reason) => return Err(reason)
    Ok(_) => ()
  }
  let cid = match client_id {
    Some(id) => id
    None => "m" + @env.now().to_string() + "sub"
  }
  let pkt = @protocol.ConnectPacket::new(cid).with_clean_session(!no_clean)
  let client = match @client.connect_opts(args[2], port, pkt) {
    Ok(client) => client
    Err(reason) => return Err(reason)
  }
  emit(
    "CONNECTED " +
    cid +
    " session_present=" +
    client.is_session_present().to_string(),
  )
  let result = subscribe(client, filter, once, qos)
  if result is Ok(_) && hold {
    return client.poll_loop(100000, 1000)
  }
  let closed = client.disconnect()
  match result {
    Err(_) => result
    Ok(_) => closed
  }
}

///|
fn run_will(args : Array[String], port : Int32) -> Result[Unit, String] {
  let mut will_topic : String? = None
  let mut will_message = ""
  let mut will_qos = @protocol.qos0()
  let mut will_retain = false
  let mut clean = true
  let mut hold = false
  let mut client_id : String? = None
  let mut i = 4
  while i < args.length() {
    match args[i] {
      "--will-topic" if i + 1 < args.length() => {
        will_topic = Some(args[i + 1])
        i += 2
      }
      "--will-message" if i + 1 < args.length() => {
        will_message = args[i + 1]
        i += 2
      }
      "--will-qos" if i + 1 < args.length() => {
        will_qos = match parse_qos(args[i + 1]) {
          Ok(value) => value
          Err(reason) => return Err(reason)
        }
        i += 2
      }
      "--will-retain" => {
        will_retain = true
        i += 1
      }
      "--no-clean" => {
        clean = false
        i += 1
      }
      "--hold" => {
        hold = true
        i += 1
      }
      "--client-id" if i + 1 < args.length() => {
        client_id = Some(args[i + 1])
        i += 2
      }
      _ => return Err(usage)
    }
  }
  let topic = match will_topic {
    Some(t) => t
    None => return Err("will command requires --will-topic")
  }
  match @protocol.validate_topic_name(topic) {
    Err(reason) => return Err(reason)
    Ok(_) => ()
  }
  let cid = match client_id {
    Some(id) => id
    None => "m" + @env.now().to_string() + "will"
  }
  let mut pkt = @protocol.ConnectPacket::new(cid).with_clean_session(clean)
  pkt = pkt.with_will(
    topic,
    @protocol.utf8_encode(will_message),
    will_qos,
    will_retain,
  )
  let client = match @client.connect_opts(args[2], port, pkt) {
    Ok(client) => client
    Err(reason) => return Err(reason)
  }
  emit(
    "CONNECTED " +
    cid +
    " session_present=" +
    client.is_session_present().to_string(),
  )
  if hold {
    // 保持连接，等待外部终止：被杀进程不会发 DISCONNECT，broker 据此发布遗嘱。
    return client.poll_loop(100000, 1000)
  }
  return client.disconnect()
}

///|
fn subscribe(
  client : @client.MqttClient,
  topic : String,
  once : Bool,
  qos : @protocol.QoS,
) -> Result[Unit, String] {
  let mut received = false
  let result = client.subscribe_with_handler(topic, qos, fn(name, payload) {
    let body = match @protocol.utf8_decode(payload, 0, payload.length()) {
      Ok(value) => value
      Err(_) => "<binary: " + payload.length().to_string() + " bytes>"
    }
    emit(name + " " + body)
    received = true
  })
  if result is Err(reason) {
    return Err(reason)
  }
  emit("SUBACK " + topic + " QoS " + @protocol.qos_value(qos).to_string())
  while !once || !received {
    if client.poll_loop(1, 1000) is Err(reason) {
      return Err(reason)
    }
  }
  Ok(())
}

///|
fn parse_qos(value : String) -> Result[@protocol.QoS, String] {
  match value {
    "0" => Ok(@protocol.qos0())
    "1" => Ok(@protocol.qos1())
    "2" => Ok(@protocol.qos2())
    _ => Err("QoS must be 0, 1 or 2")
  }
}

///|
fn main {
  if run(@env.args()) is Err(reason) {
    emit(reason)
    @env.exit(1)
  }
}
