///|
let usage = "moon-mqtt pub HOST PORT TOPIC MESSAGE [--qos 0|1|2] [TLS]\nmoon-mqtt sub HOST PORT FILTER [--once] [--qos 0|1|2] [--no-clean] [--hold] [--client-id ID] [--snapshot PATH] [TLS]\nmoon-mqtt will HOST PORT --will-topic T --will-message M [--will-qos 0|1|2] [--will-retain] [--no-clean] [--hold] [--client-id ID] [TLS]\nTLS := --tls --ca CA.pem [--sni NAME] | --mtls --cert CLIENT.pem --key CLIENT-KEY.pem [--ca CA.pem] [--sni NAME]\nMQTT 3.1.1 / TCP / QoS 0/1/2（默认 QoS 1）；--tls / --mtls 握手失败直接报错，不回落明文"

///|
/// 输出一行并立刻刷新 stdout。长驻进程的连接/订阅/收包标记行经管道给下游
/// 脚本读取，stdio 默认块缓冲，不 flush 对方会一直阻塞在 readline。
fn emit(line : String) -> Unit {
  println(line)
  @transport.flush_stdout()
}

///|
async fn run(args : Array[String]) -> Result[Unit, String] {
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
async fn run_pub(args : Array[String], port : Int32) -> Result[Unit, String] {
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
    } else if tls_flag(args[i]) {
      i += if tls_flag_takes_value(args[i]) { 2 } else { 1 }
    } else {
      return Err(usage)
    }
  }
  let topic = args[4]
  match @client.validate_publish_topic(topic) {
    Err(reason) => return Err(reason)
    Ok(_) => ()
  }
  let tls = match parse_tls_options(args, 6) {
    Err(reason) => return Err(reason)
    Ok(value) => value
  }
  if tls.is_tls() {
    match verify_tls_material(tls) {
      Err(reason) => return Err(reason)
      Ok(_) => ()
    }
    return run_tls_pub(args[2], port, topic, args[5], qos, tls)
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
async fn run_sub(args : Array[String], port : Int32) -> Result[Unit, String] {
  let mut once = false
  let mut qos = @protocol.qos1()
  let mut no_clean = false
  let mut hold = false
  let mut client_id : String? = None
  let mut snapshot_path : String? = None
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
    } else if args[i] == "--snapshot" && i + 1 < args.length() {
      snapshot_path = Some(args[i + 1])
      i += 2
    } else if tls_flag(args[i]) {
      i += if tls_flag_takes_value(args[i]) { 2 } else { 1 }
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
  let tls = match parse_tls_options(args, 5) {
    Err(reason) => return Err(reason)
    Ok(value) => value
  }
  if tls.is_tls() {
    match snapshot_path {
      Some(_) =>
        return Err(
          "--snapshot is not supported with --tls / --mtls（TLS 会话暂无快照接缝）",
        )
      None => ()
    }
    match verify_tls_material(tls) {
      Err(reason) => return Err(reason)
      Ok(_) => ()
    }
    return run_tls_sub(
      args[2],
      port,
      filter,
      qos,
      once,
      hold,
      no_clean,
      cid,
      tls,
    )
  }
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
  let received = [false]
  let handler = fn(name : String, payload : Array[Int32]) {
    let body = match @protocol.utf8_decode(payload, 0, payload.length()) {
      Ok(value) => value
      Err(_) => "<binary: " + payload.length().to_string() + " bytes>"
    }
    emit(name + " " + body)
    received[0] = true
  }
  // 快照恢复优先：文件存在则恢复在途表、入站 QoS2 去重集与本地订阅，
  // 不再重发 SUBSCRIBE（broker 端持久会话已保留该过滤器）。
  let restored = match snapshot_path {
    Some(path) =>
      match @native.load_if_exists(path) {
        Err(reason) => return Err("snapshot: " + reason)
        Ok(None) => false
        Ok(Some(snap)) =>
          match client.restore_session_snapshot(snap) {
            Err(reason) => return Err("snapshot restore: " + reason)
            Ok(_) => {
              client.attach_handler_local(filter, qos, handler)
              emit(
                "RESTORED " +
                cid +
                " inbound=" +
                snap.inbound_qos2().length().to_string() +
                " outbound=" +
                snap.outbound().length().to_string(),
              )
              true
            }
          }
      }
    None => false
  }
  if !restored {
    match client.subscribe_with_handler(filter, qos, handler) {
      Err(reason) => return Err(reason)
      Ok(_) => ()
    }
    emit("SUBACK " + filter + " QoS " + @protocol.qos_value(qos).to_string())
  }
  // handle_cancellation 把服务循环内部的取消信号拦截成 None，不让它在
  // 下一轮挂起点直接 unwind 掉下面的清理段。拿到 None 说明是被退出信号
  // 打断的，仍要走完快照落盘与 DISCONNECT。
  let served = @async.handle_cancellation(() => {
    serve(client, hold, once, received, snapshot_path)
  })
  let signalled = served is None
  let result = match served {
    Some(value) => value
    None => Ok(())
  }
  // 退出前再落一次快照；被杀进程走不到这里，最后一次保存由服务循环兜底。
  match snapshot_path {
    Some(path) => @native.save_atomic(path, client.session_snapshot())
    None => ()
  }
  let closed = client.disconnect()
  // 被信号打断时，运行时收尾会按 KilledBySignal 重新抛出信号（退出码 143）。
  // 清理已完成，这里显式以 0 退出，跳过那段重抛。
  if signalled {
    @env.exit(0)
  }
  match result {
    Err(_) => result
    Ok(_) => closed
  }
}

///|
/// 服务循环：`--once` 收到一条即退出；`--hold` 持续运行。每处理一帧入站
/// 数据后刷新一次快照，保证进程被杀时落盘状态已经包含最近一次 QoS2
/// PUBREC / QoS1 PUBACK 后的在途与去重记录。
async fn serve(
  client : @client.MqttClient,
  hold : Bool,
  once : Bool,
  received : Array[Bool],
  snapshot_path : String?,
) -> Result[Unit, String] {
  while @core.serve_continue(
          hold,
          once,
          received[0],
          @async.is_being_cancelled(),
        ) {
    match client.poll_loop(1, 1000) {
      Ok(_) =>
        match snapshot_path {
          Some(path) => {
            let snap = client.session_snapshot()
            @native.save_atomic(path, snap)
            emit(
              "SNAPSHOT inbound=" +
              snap.inbound_qos2().length().to_string() +
              " outbound=" +
              snap.outbound().length().to_string(),
            )
          }
          None => ()
        }
      Err(reason) => return Err(reason)
    }
    // poll_loop 是同步 native 调用，占住主线程；事件循环只在协程挂起点
    // 处理信号总线。每轮让出一次，退出信号的取消标记才能被设置，下一轮
    // 顶部的 is_being_cancelled() 才读得到。
    @async.pause()
  }
  Ok(())
}

///|
async fn run_will(args : Array[String], port : Int32) -> Result[Unit, String] {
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
      flag if tls_flag(flag) =>
        i += if tls_flag_takes_value(flag) { 2 } else { 1 }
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
  let tls = match parse_tls_options(args, 4) {
    Err(reason) => return Err(reason)
    Ok(value) => value
  }
  if tls.is_tls() {
    match verify_tls_material(tls) {
      Err(reason) => return Err(reason)
      Ok(_) => ()
    }
    return run_tls_will(args[2], port, pkt, cid, hold, tls)
  }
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
    // 保持连接等待外部终止。收到 SIGTERM / Ctrl+C 时优雅退出：发 DISCONNECT，
    // 遗嘱不再发布；被硬终止（SIGKILL / taskkill /F）走不到这里，broker 据此
    // 发布遗嘱。
    while !@async.is_being_cancelled() {
      match client.poll_loop(1, 1000) {
        Ok(_) => ()
        Err(reason) => return Err(reason)
      }
      // 同 serve：每轮挂起一次，让事件循环处理信号总线。
      @async.pause()
    }
  }
  let signalled = @async.is_being_cancelled()
  let closed = client.disconnect()
  if signalled {
    @env.exit(0)
  }
  return closed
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
async fn main {
  if run(@env.args()) is Err(reason) {
    emit(reason)
    @env.exit(1)
  }
}
