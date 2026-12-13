///|
/// 见 moon.pkg：一次双向 TLS 往返，参数走环境变量，结果用退出码表达。

///|
fn env_or(name : String, fallback : String) -> String {
  match @env.get_env_var(name) {
    Some(v) => if v.is_empty() { fallback } else { v }
    None => fallback
  }
}

///|
async fn flush_out(
  client : @masync.AsyncClient,
  conn : @mmtls.MtlsConn,
) -> Result[Unit, String] {
  let pending = client.drain_pending()
  if pending.length() == 0 {
    return Ok(())
  }
  conn.write(pending)
}

///|
/// 读一轮并返回事件；读到空数组表示对端关闭。每轮套 3 秒超时。
async fn pump(
  client : @masync.AsyncClient,
  conn : @mmtls.MtlsConn,
) -> Result[Array[@mcore.CoreEvent], String]? {
  let step = @aio.with_timeout_opt(3000, () => {
    let bytes = conn.read_some(4096)
    match bytes {
      Err(e) => Err(e)
      Ok(b) => {
        if b.length() > 0 {
          client.feed_bytes(b)
        }
        Ok(client.drain_events())
      }
    }
  })
  step
}

///|
async fn await_event(
  client : @masync.AsyncClient,
  conn : @mmtls.MtlsConn,
  hit : (@mcore.CoreEvent) -> Bool,
) -> Result[Bool, String] {
  for _ in 0..<20 {
    match pump(client, conn) {
      None => return Ok(false)
      Some(Err(e)) => return Err(e)
      Some(Ok(evs)) =>
        for ev in evs {
          if hit(ev) {
            return Ok(true)
          }
        }
    }
  }
  Ok(false)
}

///|
async fn roundtrip(
  config : @mmtls.MtlsConfig,
  topic : String,
) -> Result[String, String] {
  let conn = match @mmtls.connect_mtls(config) {
    Err(e) => return Err(e)
    Ok(c) => c
  }
  let version = conn.tls_version()
  let client = @masync.AsyncClient::new(
    @mproto.ConnectPacket::new("moon-mqtt-mosquitto-tls"),
  )
  match flush_out(client, conn) {
    Err(e) => {
      conn.close()
      return Err(e)
    }
    Ok(_) => ()
  }
  match
    await_event(client, conn, ev => {
      match ev {
        @mcore.ConnackReceived(_) => true
        _ => false
      }
    }) {
    Err(e) => {
      conn.close()
      return Err(e)
    }
    Ok(false) => {
      conn.close()
      return Err("no CONNACK")
    }
    Ok(true) => ()
  }
  client.subscribe(topic, @mproto.qos1())
  match flush_out(client, conn) {
    Err(e) => {
      conn.close()
      return Err(e)
    }
    Ok(_) => ()
  }
  match
    await_event(client, conn, ev => {
      match ev {
        @mcore.SubackReceived(_) => true
        _ => false
      }
    }) {
    Err(e) => {
      conn.close()
      return Err(e)
    }
    Ok(false) => {
      conn.close()
      return Err("no SUBACK")
    }
    Ok(true) => ()
  }
  let payload : Array[Int32] = [109, 113, 116, 116, 45, 111, 107] // "mqtt-ok"
  client.publish(topic, payload, @mproto.qos1())
  match flush_out(client, conn) {
    Err(e) => {
      conn.close()
      return Err(e)
    }
    Ok(_) => ()
  }
  let got = await_event(client, conn, ev => {
    match ev {
      @mcore.PublishReceived(p) => p.topic == topic && p.payload.length() == 7
      _ => false
    }
  })
  match got {
    Err(e) => {
      conn.close()
      return Err(e)
    }
    Ok(false) => {
      conn.close()
      return Err("no echoed PUBLISH")
    }
    Ok(true) => ()
  }
  let _ = flush_out(client, conn)
  client.disconnect()
  let _ = flush_out(client, conn)
  conn.close()
  Ok("CONNECT/CONNACK+SUBSCRIBE/SUBACK+PUBLISH/echo on " + version)
}

///|
async fn main {
  let host = env_or("MOON_MQTT_HOST", "127.0.0.1")
  let port : Int32 = @string.from_str(env_or("MOON_MQTT_PORT", "8883")) catch {
    _ => 8883
  }
  let ca = env_or("MOON_MQTT_CA", "")
  let cert = env_or("MOON_MQTT_CERT", "")
  let key = env_or("MOON_MQTT_KEY", "")
  let topic = env_or("MOON_MQTT_TOPIC", "interop/mtls")
  let base = @mmtls.MtlsConfig::new(host, port)
  let config = if ca.is_empty() { base } else { base.with_ca(ca) }
  let config = if cert.is_empty() {
    config
  } else {
    config.with_client_identity(cert, key)
  }
  match roundtrip(config, topic) {
    Ok(detail) => {
      println("OK " + detail)
      @env.exit(0)
    }
    Err(e) => {
      let one_line = match e.split("\n") {
        iter => {
          let mut first = ""
          let mut seen = false
          for piece in iter {
            if !seen {
              first = piece.to_owned()
              seen = true
            }
          }
          first
        }
      }
      if one_line.contains("no CONNACK") ||
        one_line.contains("no SUBACK") ||
        one_line.contains("no echoed PUBLISH") {
        println("TIMEOUT " + one_line)
        @env.exit(5)
      }
      println("ERROR " + one_line)
      @env.exit(3)
    }
  }
}
