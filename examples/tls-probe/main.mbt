///|
/// examples/tls-probe — MQTT over TLS 的真实握手与证书负路径验收
///
/// 配套脚本：
///   python scripts/tls/make_certs.py
///   python scripts/tls/tls_broker.py --cert good     --port 18883
///   python scripts/tls/tls_broker.py --cert self     --port 18884
///   python scripts/tls/tls_broker.py --cert mismatch --port 18885
///   python scripts/tls/tls_broker.py --cert expired  --port 18886
///
/// 运行：moon run examples/tls-probe --target native
///
/// 六个场景逐条打印 PASS/FAIL，最后一行给出总结；任一 FAIL 时进程退出码为 1。
/// TLS 握手、证书链与主机名校验都由工具链 Schannel/OpenSSL 后端真实执行，
/// 没有 mock，也不存在「校验失败就退回明文」的分支。

///|
/// CA 证书路径。make_certs.py 生成在 scripts/tls/generated/ 下。
let ca_path : String = "scripts/tls/generated/ca.pem"

///|
/// 把 AsyncClient 攒下的出站字节全部写进 TLS 连接。
async fn flush_out(
  client : @masync.AsyncClient,
  conn : @mtls.TlsConn,
) -> Result[Unit, String] {
  let pending = client.drain_pending()
  if pending.length() == 0 {
    return Ok(())
  }
  conn.write(pending)
}

///|
/// 读一轮字节喂给状态机，返回本轮事件。读到空数组说明对端已关闭。
async fn pump_in(
  client : @masync.AsyncClient,
  conn : @mtls.TlsConn,
) -> Result[Array[@mcore.CoreEvent], String] {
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
}

///|
/// 反复读，直到 predicate 命中或超过轮数上限。每轮读都套 3 秒超时：
/// broker 不回包时按「未命中」收敛，不让验收脚本挂死。
async fn await_event(
  client : @masync.AsyncClient,
  conn : @mtls.TlsConn,
  rounds : Int32,
  hit : (@mcore.CoreEvent) -> Bool,
) -> Result[Bool, String] {
  for i = 0; i < rounds; i = i + 1 {
    let step : Result[Array[@mcore.CoreEvent], String]? = @aio.with_timeout_opt(
      3000,
      () => pump_in(client, conn),
    )
    match step {
      None => return Ok(false)
      Some(Err(e)) => return Err(e)
      Some(Ok(evs)) =>
        for j = 0; j < evs.length(); j = j + 1 {
          if hit(evs[j]) {
            return Ok(true)
          }
        }
    }
  }
  Ok(false)
}

///|
/// 正路径：握手成功后走完 CONNECT→CONNACK→SUBSCRIBE→SUBACK→
/// PUBLISH(QoS1)→PUBACK→收到自己订阅的回声→DISCONNECT。
async fn run_roundtrip(config : @mtls.TlsConfig) -> Result[String, String] {
  let conn = @mtls.connect_tls(config)
  match conn {
    Err(e) => Err(e)
    Ok(c) => {
      let client = @masync.AsyncClient::new(
        @mproto.ConnectPacket::new("moon-mqtt-tls-probe"),
      )
      let sent = flush_out(client, c)
      match sent {
        Err(e) => {
          c.close()
          return Err(e)
        }
        Ok(_) => ()
      }
      let connack = await_event(client, c, 20, ev => {
        match ev {
          @mcore.ConnackReceived(_) => true
          _ => false
        }
      })
      match connack {
        Err(e) => {
          c.close()
          return Err(e)
        }
        Ok(false) => {
          c.close()
          return Err("no CONNACK")
        }
        Ok(true) => ()
      }
      match client.fatal() {
        Some(reason) => {
          c.close()
          return Err("session fatal after CONNACK: " + reason)
        }
        None => ()
      }
      client.subscribe("moon/tls/echo", @mproto.qos1())
      let sub_sent = flush_out(client, c)
      match sub_sent {
        Err(e) => {
          c.close()
          return Err(e)
        }
        Ok(_) => ()
      }
      let suback = await_event(client, c, 20, ev => {
        match ev {
          @mcore.SubackReceived(_) => true
          _ => false
        }
      })
      match suback {
        Err(e) => {
          c.close()
          return Err(e)
        }
        Ok(false) => {
          c.close()
          return Err("no SUBACK")
        }
        Ok(true) => ()
      }
      let payload : Array[Int32] = [116, 108, 115, 45, 111, 107] // "tls-ok"
      client.publish("moon/tls/echo", payload, @mproto.qos1())
      let pub_sent = flush_out(client, c)
      match pub_sent {
        Err(e) => {
          c.close()
          return Err(e)
        }
        Ok(_) => ()
      }
      let echoed = await_event(client, c, 30, ev => {
        match ev {
          @mcore.PublishReceived(p) =>
            p.topic == "moon/tls/echo" && p.payload.length() == 6
          _ => false
        }
      })
      match echoed {
        Err(e) => {
          c.close()
          return Err(e)
        }
        Ok(false) => {
          c.close()
          return Err("no echoed PUBLISH")
        }
        Ok(true) => ()
      }
      // 收到 QoS1 下行后状态机会攒一个 PUBACK，先发出去再断开。
      let ack = flush_out(client, c)
      match ack {
        Err(_) => ()
        Ok(_) => ()
      }
      client.disconnect()
      let bye = flush_out(client, c)
      match bye {
        Err(_) => ()
        Ok(_) => ()
      }
      c.close()
      Ok(
        "handshake + CONNECT/CONNACK + SUBSCRIBE/SUBACK + PUBLISH/PUBACK + echo",
      )
    }
  }
}

///|
/// 只验证握手结果，不跑 MQTT 往返。负路径与免校验路径用它。
async fn run_handshake_only(config : @mtls.TlsConfig) -> Result[String, String] {
  let conn = @mtls.connect_tls(config)
  match conn {
    Err(e) => Err(e)
    Ok(c) => {
      c.close()
      Ok("handshake accepted")
    }
  }
}

///|
/// 一个验收场景：名字、配置、是否期望握手成功、是否跑完整往返。
struct Scenario {
  name : String
  config : @mtls.TlsConfig
  expect_ok : Bool
  roundtrip : Bool
}

///|
async fn main {
  let scenarios : Array[Scenario] = [
    {
      name: "good-cert-with-ca",
      config: @mtls.TlsConfig::new("localhost", 18883).with_ca(ca_path),
      expect_ok: true,
      roundtrip: true,
    },
    {
      name: "good-cert-no-verify",
      config: @mtls.TlsConfig::new("localhost", 18883).without_verification(),
      expect_ok: true,
      roundtrip: true,
    },
    {
      name: "good-cert-system-root",
      config: @mtls.TlsConfig::new("localhost", 18883),
      expect_ok: false,
      roundtrip: false,
    },
    {
      name: "self-signed-untrusted",
      config: @mtls.TlsConfig::new("localhost", 18884).with_ca(ca_path),
      expect_ok: false,
      roundtrip: false,
    },
    {
      name: "hostname-mismatch",
      config: @mtls.TlsConfig::new("127.0.0.1", 18885).with_ca(ca_path),
      expect_ok: false,
      roundtrip: false,
    },
    {
      name: "sni-mismatch",
      config: @mtls.TlsConfig::new("localhost", 18883)
      .with_ca(ca_path)
      .with_sni("wrong.example.invalid"),
      expect_ok: false,
      roundtrip: false,
    },
    {
      name: "expired-cert",
      config: @mtls.TlsConfig::new("localhost", 18886).with_ca(ca_path),
      expect_ok: false,
      roundtrip: false,
    },
  ]
  let mut failed = 0
  for i = 0; i < scenarios.length(); i = i + 1 {
    let s = scenarios[i]
    let outcome = if s.roundtrip {
      run_roundtrip(s.config)
    } else {
      run_handshake_only(s.config)
    }
    match outcome {
      Ok(detail) =>
        if s.expect_ok {
          println("PASS " + s.name + " :: " + detail)
        } else {
          failed = failed + 1
          println("FAIL " + s.name + " :: expected rejection but got " + detail)
        }
      Err(e) =>
        if s.expect_ok {
          failed = failed + 1
          println("FAIL " + s.name + " :: " + e)
        } else if e.has_prefix("tls: handshake failed") {
          println("PASS " + s.name + " :: rejected (" + e + ")")
        } else {
          // 连不上 broker 不算「证书校验拒绝」，否则负路径会被环境问题伪造成通过。
          failed = failed + 1
          println("FAIL " + s.name + " :: expected TLS rejection, got " + e)
        }
    }
  }
  println(
    "tls-probe: " +
    (scenarios.length() - failed).to_string() +
    "/" +
    scenarios.length().to_string() +
    " scenarios passed",
  )
  if failed > 0 {
    @env.exit(1)
  }
}
