///|
/// examples/mtls-probe — MQTT over 双向 TLS 的验收探针
///
/// 配套脚本（broker 侧要求客户端证书）：
///   python scripts/tls/make_certs.py
///   python scripts/tls/tls_broker.py --cert good --client-ca scripts/tls/generated/ca.pem --port 18901
///
/// 运行：moon run examples/mtls-probe --target native
///
/// 五个场景逐条打印 PASS/FAIL，最后一行给出总结；任一 FAIL 时退出码为 1。
/// 握手、记录层加解密与证书校验都由 `moonbitstack/moontls` 真实执行，
/// 没有 mock，也没有「校验失败就退回明文或退回不校验」的分支。
///
/// 三条失败路径在这里各有对应场景：
///   - missing-client-cert：受信客户端证书缺失；
///   - mismatched-key：私钥与证书不是一对（在发出任何字节前就失败）；
///   - untrusted-client-cert：客户端证书链不被 broker 信任。

///|
/// 测试材料目录。由 `scripts/tls/make_certs.py` 生成。
let cert_dir : String = "scripts/tls/generated"

///|
/// 把 AsyncClient 攒下的出站字节全部写进 mTLS 连接。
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
/// 读一轮字节喂给状态机，返回本轮事件。读到空数组说明对端已关闭。
async fn pump_in(
  client : @masync.AsyncClient,
  conn : @mmtls.MtlsConn,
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
  conn : @mmtls.MtlsConn,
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
async fn run_roundtrip(config : @mmtls.MtlsConfig) -> Result[String, String] {
  let conn = @mmtls.connect_mtls(config)
  match conn {
    Err(e) => Err(e)
    Ok(c) => {
      let version = c.tls_version()
      let client = @masync.AsyncClient::new(
        @mproto.ConnectPacket::new("moon-mqtt-mtls-probe"),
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
      client.subscribe("moon/mtls/echo", @mproto.qos1())
      match flush_out(client, c) {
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
      let payload : Array[Int32] = [109, 116, 108, 115, 45, 111, 107] // "mtls-ok"
      client.publish("moon/mtls/echo", payload, @mproto.qos1())
      match flush_out(client, c) {
        Err(e) => {
          c.close()
          return Err(e)
        }
        Ok(_) => ()
      }
      let echoed = await_event(client, c, 30, ev => {
        match ev {
          @mcore.PublishReceived(p) =>
            p.topic == "moon/mtls/echo" && p.payload.length() == 7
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
      let _ = flush_out(client, c)
      client.disconnect()
      let _ = flush_out(client, c)
      c.close()
      Ok(
        "handshake " +
        version +
        " + CONNECT/CONNACK + SUBSCRIBE/SUBACK + PUBLISH/PUBACK + echo",
      )
    }
  }
}

///|
/// 负路径：连接必须不可用。
///
/// TLS 1.3 里客户端的握手在收到 Finished 就结束了，broker 对客户端证书的
/// 判决（`certificate_required` / `unknown_ca`）**晚于**这一步到达。所以
/// 「`connect_mtls` 返回 Ok」不等于「对端接受了我」：真正的判据是第一次
/// 读写。这里先把 CONNECT 发出去再读一次，按实际结果分类：
///
/// - `connect_mtls` 直接 `Err`：握手期就拒绝（不受信服务端证书等）；
/// - 读回 `Err`：TLS 层拒绝（缺客户端证书、不受信客户端证书）；
/// - 读到 0 字节：对端直接关闭，同样不算可用；
/// - 读到字节：对端接受了这条连接，负路径场景到这里就是 FAIL。
async fn probe_rejection(config : @mmtls.MtlsConfig) -> Result[String, String] {
  let conn = @mmtls.connect_mtls(config)
  match conn {
    Err(e) => Err(e)
    Ok(c) => {
      let client = @masync.AsyncClient::new(
        @mproto.ConnectPacket::new("moon-mqtt-mtls-probe-probe"),
      )
      let sent = client.drain_pending()
      if sent.length() > 0 {
        match c.write(sent) {
          Err(e) => {
            c.close()
            return Err(e)
          }
          Ok(_) => ()
        }
      }
      let step : Result[Array[Int32], String]? = @aio.with_timeout_opt(3000, () => {
        c.read_some(256)
      })
      let outcome = match step {
        None => Err("超时：3 秒内既没有回包也没有断开")
        Some(Err(e)) => Err(e)
        Some(Ok(bytes)) =>
          if bytes.length() == 0 {
            Err("对端关闭连接，没有回包")
          } else {
            Ok("对端回包了 " + bytes.length().to_string() + " 字节")
          }
      }
      c.close()
      outcome
    }
  }
}

///|
/// 一个验收场景：名字、配置、是否期望握手成功、是否跑完整往返。
struct Scenario {
  name : String
  config : @mmtls.MtlsConfig
  expect_ok : Bool
  roundtrip : Bool
}

///|
/// 这条错误算不算「对端拒绝了这条 mTLS 连接」。TCP 连不上（"mtls: 连接失败"）
/// 不在里面：那是环境问题，不能当作证书校验的证据。
fn is_rejection(text : String) -> Bool {
  text.has_prefix("mtls: 握手失败") ||
  text.has_prefix("mtls: 私钥与证书不匹配") ||
  text.has_prefix("mtls: 读取失败") ||
  text.has_prefix("mtls: 写入失败") ||
  text.has_prefix("对端关闭连接")
}

///|
/// 只打印第一行，避免把多行错误文本拆散成多行输出。
fn one_line(text : String) -> String {
  let mut first = ""
  let mut seen = false
  for piece in text.split("\n") {
    if !seen {
      first = piece.to_owned()
      seen = true
    }
  }
  if seen {
    first
  } else {
    text
  }
}

///|
async fn main {
  let ca = cert_dir + "/ca.pem"
  let client_cert = cert_dir + "/client.pem"
  let client_key = cert_dir + "/client-key.pem"
  let other_key = cert_dir + "/client-other-key.pem"
  let rogue_cert = cert_dir + "/rogue-client.pem"
  let rogue_key = cert_dir + "/rogue-client-key.pem"
  let port = 18901
  let scenarios : Array[Scenario] = [
    {
      name: "good-client-cert",
      config: @mmtls.MtlsConfig::new("localhost", port)
      .with_ca(ca)
      .with_client_identity(client_cert, client_key),
      expect_ok: true,
      roundtrip: true,
    },
    {
      name: "missing-client-cert",
      config: @mmtls.MtlsConfig::new("localhost", port).with_ca(ca),
      expect_ok: false,
      roundtrip: false,
    },
    {
      name: "untrusted-client-cert",
      config: @mmtls.MtlsConfig::new("localhost", port)
      .with_ca(ca)
      .with_client_identity(rogue_cert, rogue_key),
      expect_ok: false,
      roundtrip: false,
    },
    {
      name: "mismatched-key",
      config: @mmtls.MtlsConfig::new("localhost", port)
      .with_ca(ca)
      .with_client_identity(client_cert, other_key),
      expect_ok: false,
      roundtrip: false,
    },
    {
      name: "untrusted-server-ca",
      config: @mmtls.MtlsConfig::new("localhost", port)
      .with_ca(cert_dir + "/rogue-ca.pem")
      .with_client_identity(client_cert, client_key),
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
      probe_rejection(s.config)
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
          println("FAIL " + s.name + " :: " + one_line(e))
        } else if is_rejection(e) {
          // 连不上 broker 属于环境问题（"mtls: 连接失败"），不能伪造成
          // 「证书被拒」。
          println(
            "REJECT " +
            s.name +
            " :: " +
            one_line(e) +
            " :: " +
            s.name +
            " rejected",
          )
        } else {
          failed = failed + 1
          println(
            "FAIL " +
            s.name +
            " :: expected a TLS rejection, got " +
            one_line(e),
          )
        }
    }
  }
  println(
    "mtls-probe: " +
    (scenarios.length() - failed).to_string() +
    "/" +
    scenarios.length().to_string() +
    " scenarios passed",
  )
  if failed > 0 {
    @env.exit(1)
  }
}
