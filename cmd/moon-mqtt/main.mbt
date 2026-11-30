///|
let usage = "moon-mqtt pub HOST PORT TOPIC MESSAGE [--qos 0|1|2]\nmoon-mqtt sub HOST PORT FILTER [--once] [--qos 0|1|2]\nMQTT 3.1.1 / TCP / QoS 0/1/2（默认 QoS 1）"

///|
fn run(args : Array[String]) -> Result[Unit, String] {
  if args.length() == 2 && args[1] == "--help" {
    println(usage)
    return Ok(())
  }
  if args.length() < 5 {
    return Err(usage)
  }
  let is_pub = args[1] == "pub"
  let is_sub = args[1] == "sub"
  if !is_pub && !is_sub {
    return Err(usage)
  }
  let option_from = if is_pub { 6 } else { 5 }
  let mut once = false
  let mut qos = @protocol.qos1()
  let mut i = option_from
  while i < args.length() {
    if is_sub && args[i] == "--once" && !once {
      once = true
      i += 1
    } else if args[i] == "--qos" && i + 1 < args.length() {
      qos = match parse_qos(args[i + 1]) {
        Ok(value) => value
        Err(reason) => return Err(reason)
      }
      i += 2
    } else {
      return Err(usage)
    }
  }
  let port = @string.parse_int(args[3]) catch {
    _ => return Err("invalid port")
  }
  if port < 1 || port > 65535 {
    return Err("port must be in 1..65535")
  }
  let topic = args[4]
  let validation = if args[1] == "pub" {
    @client.validate_publish_topic(topic)
  } else {
    @protocol.validate_topic_filter(topic)
  }
  if validation is Err(reason) {
    return Err(reason)
  }
  let client = match
    @client.connect(args[2], port, "m" + @env.now().to_string() + args[1]) {
    Ok(client) => client
    Err(reason) => return Err(reason)
  }
  let result = if args[1] == "pub" {
    let result = client.publish(topic, @protocol.utf8_encode(args[5]), qos)
    if result is Ok(_) {
      println(
        "PUBLISHED " + topic + " QoS " + @protocol.qos_value(qos).to_string(),
      )
    }
    result
  } else {
    subscribe(client, topic, once, qos)
  }
  let closed = client.disconnect()
  match result {
    Err(_) => result
    Ok(_) => closed
  }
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
    println(name + " " + body)
    received = true
  })
  if result is Err(reason) {
    return Err(reason)
  }
  println("SUBACK " + topic + " QoS " + @protocol.qos_value(qos).to_string())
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
    println(reason)
    @env.exit(1)
  }
}
