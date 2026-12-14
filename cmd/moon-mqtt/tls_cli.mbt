///|
/// 一条已建立的 TLS 链路。单向与双向的 read/write/close 形状一致，
/// 差异收在这个枚举里，三个子命令不必各写一遍。
enum TlsLink {
  OneWay(@tls.TlsConn)
  Mutual(@mtls.MtlsConn)
}

///|
async fn link_write(
  link : TlsLink,
  bytes : Array[Int32],
) -> Result[Unit, String] {
  match link {
    OneWay(conn) => conn.write(bytes)
    Mutual(conn) => conn.write(bytes)
  }
}

///|
async fn link_read(link : TlsLink, max : Int32) -> Result[Array[Int32], String] {
  match link {
    OneWay(conn) => conn.read_some(max)
    Mutual(conn) => conn.read_some(max)
  }
}

///|
fn link_close(link : TlsLink) -> Unit {
  match link {
    OneWay(conn) => conn.close()
    Mutual(conn) => conn.close()
  }
}

///|
/// 协商出的 TLS 版本。mTLS 连接自己能读；单向 TLS 的工具链接口没有暴露
/// 版本读取，这里如实标「未读到」，不拿 broker 日志冒充客户端自读。
fn link_version(link : TlsLink) -> String {
  match link {
    OneWay(_) =>
      "version=未读到（transport/tls 未暴露版本读取，以 broker 日志为准）"
    Mutual(conn) => "version=" + conn.tls_version()
  }
}

///|
/// 建立 TLS 连接。失败一律返回 Err——这里没有「握手失败就退回明文再连一次」
/// 的分支，`OpenTls` 与明文 `@client.connect` 在调用图上互不可达。
async fn open_link(
  opts : TlsOptions,
  host : String,
  port : Int32,
) -> Result[TlsLink, String] {
  match opts.mode {
    PlainText => Err("internal: no TLS transport selected")
    Tls => {
      let mut config = @tls.TlsConfig::new(host, port)
      match opts.ca_file {
        Some(path) => config = config.with_ca(path)
        None => ()
      }
      match opts.sni {
        Some(name) => config = config.with_sni(name)
        None => ()
      }
      match @tls.connect_tls(config) {
        Ok(conn) => Ok(OneWay(conn))
        Err(reason) => Err("tls: " + reason)
      }
    }
    MutualTls => {
      let cert = match opts.cert_file {
        Some(value) => value
        None => return Err("--mtls requires --cert")
      }
      let key = match opts.key_file {
        Some(value) => value
        None => return Err("--mtls requires --key")
      }
      let mut config = @mtls.MtlsConfig::new(host, port).with_client_identity(
        cert, key,
      )
      match opts.ca_file {
        Some(path) => config = config.with_ca(path)
        None => ()
      }
      match @mtls.connect_mtls(config) {
        Ok(conn) => Ok(Mutual(conn))
        Err(reason) => Err("mtls: " + reason)
      }
    }
  }
}

///|
struct TlsSession {
  client : @masync.AsyncClient
  link : TlsLink
}

///|
async fn session_flush(session : TlsSession) -> Result[Unit, String] {
  let pending = session.client.drain_pending()
  if pending.length() == 0 {
    Ok(())
  } else {
    link_write(session.link, pending)
  }
}

///|
/// 读一轮：原始字节与状态机事件一起返回。原始字节用于核对固定头
/// （PUBACK 是 0x40、PUBLISH 是 0x30），事件用于命令层推进。
async fn session_pump(
  session : TlsSession,
) -> Result[(Array[Int32], Array[@core.CoreEvent]), String] {
  let bytes = match link_read(session.link, 4096) {
    Err(reason) => return Err(reason)
    Ok(value) => value
  }
  if bytes.length() > 0 {
    session.client.feed_bytes(bytes)
  }
  Ok((bytes, session.client.drain_events()))
}

///|
/// 带超时的一轮读：broker 不回包时按「未读到」收敛，不让 CLI 挂死。
async fn session_pump_with_timeout(
  session : TlsSession,
  millis : Int32,
) -> Result[(Array[Int32], Array[@core.CoreEvent]), String]? {
  @async.with_timeout_opt(millis, () => session_pump(session))
}

///|
async fn open_session(
  opts : TlsOptions,
  host : String,
  port : Int32,
  packet : @protocol.ConnectPacket,
) -> Result[TlsSession, String] {
  let link = match open_link(opts, host, port) {
    Err(reason) => return Err(reason)
    Ok(value) => value
  }
  let session = { client: @masync.AsyncClient::new(packet), link, }
  match session_flush(session) {
    Err(reason) => {
      link_close(session.link)
      Err(reason)
    }
    Ok(_) => Ok(session)
  }
}

///|
/// 收尾：先攒 DISCONNECT 发出去再关链路；关闭失败不掩盖前一步的错误。
async fn close_session(session : TlsSession) -> Result[Unit, String] {
  session.client.disconnect()
  let flushed = session_flush(session)
  link_close(session.link)
  flushed
}

///|
async fn await_connack(
  session : TlsSession,
) -> Result[@protocol.Connack, String] {
  for _ in 0..<20 {
    match session_pump_with_timeout(session, 3000) {
      None => return Err("no CONNACK")
      Some(Err(reason)) => return Err(reason)
      Some(Ok((_, events))) =>
        for event in events {
          if event is @core.ConnackReceived(connack) {
            return Ok(connack)
          }
        }
    }
  }
  Err("no CONNACK")
}

///|
fn payload_text(payload : Array[Int32]) -> String {
  match @protocol.utf8_decode(payload, 0, payload.length()) {
    Ok(value) => value
    Err(_) => "<binary: " + payload.length().to_string() + " bytes>"
  }
}

///|
fn accepted(connack : @protocol.Connack) -> Result[Unit, String] {
  if @core.return_code_byte(connack.return_code) == 0 {
    Ok(())
  } else {
    Err("CONNECT rejected: " + @core.return_code_name(connack.return_code))
  }
}

///|
async fn run_tls_pub(
  host : String,
  port : Int32,
  topic : String,
  message : String,
  qos : @protocol.QoS,
  opts : TlsOptions,
) -> Result[Unit, String] {
  let cid = "m" + @env.now().to_string() + "pub"
  let session = match
    open_session(opts, host, port, @protocol.ConnectPacket::new(cid)) {
    Err(reason) => return Err(reason)
    Ok(value) => value
  }
  emit("TLS " + link_version(session.link))
  let connack = match await_connack(session) {
    Err(reason) => {
      let _ = close_session(session)
      return Err(reason)
    }
    Ok(value) => value
  }
  match accepted(connack) {
    Err(reason) => {
      let _ = close_session(session)
      return Err(reason)
    }
    Ok(_) => ()
  }
  emit(
    "CONNECTED " +
    cid +
    " session_present=" +
    connack.session_present.to_string(),
  )
  session.client.publish(topic, @protocol.utf8_encode(message), qos)
  match session_flush(session) {
    Err(reason) => {
      let _ = close_session(session)
      return Err(reason)
    }
    Ok(_) => ()
  }
  if @protocol.qos_value(qos) == 1 {
    // QoS1 的完成判据是 broker 回 PUBACK：固定头 0x40。只等「有字节回来」
    // 不够——那可能是一条下行 PUBLISH。
    match session_pump_with_timeout(session, 5000) {
      None => {
        let _ = close_session(session)
        return Err("no PUBACK")
      }
      Some(Err(reason)) => {
        let _ = close_session(session)
        return Err(reason)
      }
      Some(Ok((raw, _))) =>
        if raw.length() == 0 || raw[0] != 0x40 {
          let _ = close_session(session)
          return Err(
            "expected PUBACK (0x40), got " +
            (if raw.length() == 0 {
              "no bytes"
            } else {
              "0x" + raw[0].to_string()
            }),
          )
        }
    }
    emit("PUBACK received")
  }
  emit("PUBLISHED " + topic + " QoS " + @protocol.qos_value(qos).to_string())
  let _ = close_session(session)
  Ok(())
}

///|
async fn run_tls_sub(
  host : String,
  port : Int32,
  filter : String,
  qos : @protocol.QoS,
  once : Bool,
  hold : Bool,
  no_clean : Bool,
  cid : String,
  opts : TlsOptions,
) -> Result[Unit, String] {
  let packet = @protocol.ConnectPacket::new(cid).with_clean_session(!no_clean)
  let session = match open_session(opts, host, port, packet) {
    Err(reason) => return Err(reason)
    Ok(value) => value
  }
  emit("TLS " + link_version(session.link))
  let connack = match await_connack(session) {
    Err(reason) => {
      let _ = close_session(session)
      return Err(reason)
    }
    Ok(value) => value
  }
  match accepted(connack) {
    Err(reason) => {
      let _ = close_session(session)
      return Err(reason)
    }
    Ok(_) => ()
  }
  emit(
    "CONNECTED " +
    cid +
    " session_present=" +
    connack.session_present.to_string(),
  )
  session.client.subscribe(filter, qos)
  match session_flush(session) {
    Err(reason) => {
      let _ = close_session(session)
      return Err(reason)
    }
    Ok(_) => ()
  }
  let mut subacked = false
  for _ in 0..<20 {
    match session_pump_with_timeout(session, 3000) {
      None => break
      Some(Err(reason)) => {
        let _ = close_session(session)
        return Err(reason)
      }
      Some(Ok((_, events))) =>
        for event in events {
          if event is @core.SubackReceived(_) {
            subacked = true
          }
        }
    }
    if subacked {
      break
    }
  }
  if !subacked {
    let _ = close_session(session)
    return Err("no SUBACK")
  }
  emit("SUBACK " + filter + " QoS " + @protocol.qos_value(qos).to_string())
  if !once && !hold {
    // 与明文 sub 的默认语义一致：订阅完就断开。
    let _ = close_session(session)
    return Ok(())
  }
  let mut delivered = 0
  while true {
    if @async.is_being_cancelled() {
      break
    }
    if once && delivered > 0 {
      break
    }
    match session_pump_with_timeout(session, 1000) {
      None => @async.pause()
      Some(Err(reason)) => {
        let _ = close_session(session)
        return Err(reason)
      }
      Some(Ok((_, events))) =>
        for event in events {
          match event {
            @core.PublishReceived(publish) => {
              emit(publish.topic + " " + payload_text(publish.payload))
              delivered = delivered + 1
            }
            _ => ()
          }
        }
    }
    // 收到 QoS1 下行后状态机会攒一个 PUBACK，立即发出去。
    match session_flush(session) {
      Err(reason) => {
        let _ = close_session(session)
        return Err(reason)
      }
      Ok(_) => ()
    }
  }
  let _ = close_session(session)
  Ok(())
}

///|
async fn run_tls_will(
  host : String,
  port : Int32,
  packet : @protocol.ConnectPacket,
  cid : String,
  hold : Bool,
  opts : TlsOptions,
) -> Result[Unit, String] {
  let session = match open_session(opts, host, port, packet) {
    Err(reason) => return Err(reason)
    Ok(value) => value
  }
  emit("TLS " + link_version(session.link))
  let connack = match await_connack(session) {
    Err(reason) => {
      let _ = close_session(session)
      return Err(reason)
    }
    Ok(value) => value
  }
  match accepted(connack) {
    Err(reason) => {
      let _ = close_session(session)
      return Err(reason)
    }
    Ok(_) => ()
  }
  emit(
    "CONNECTED " +
    cid +
    " session_present=" +
    connack.session_present.to_string(),
  )
  let signalled = if hold {
    while !@async.is_being_cancelled() {
      match session_pump_with_timeout(session, 1000) {
        None => @async.pause()
        Some(Err(reason)) => {
          let _ = close_session(session)
          return Err(reason)
        }
        Some(Ok(_)) => ()
      }
    }
    true
  } else {
    false
  }
  let _ = close_session(session)
  if signalled {
    // 与明文 will 一致：被信号打断时清理已做完，显式以 0 退出。
    @env.exit(0)
  }
  Ok(())
}
