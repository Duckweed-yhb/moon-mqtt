///|
/// examples/async-pubsub — async/AsyncClient 非阻塞外观的最小真实明文 TCP 示例。
///
/// 运行：
///   moon run examples/async-pubsub --target native -- 127.0.0.1 <port>
///
/// 真实本机 Mosquitto（不使用桩）：用 @socket.Tcp 做字节传输，由调用方把收到的
/// 字节喂给 `AsyncClient::feed_bytes`，再把 `drain_pending()` 的待发字节写回
/// socket；事件从 `drain_events()` 取出。流程：
///   CONNECT → CONNACK → SUBSCRIBE(moon/async/pubsub/#, QoS1) → SUBACK →
///   PUBLISH(moon/async/pubsub/data, "async-pubsub-ok", QoS1) →
///   收回声 PUBLISH（自动排队 PUBACK 写回）→ DISCONNECT。
///
/// QoS2 边界：AsyncClient 的 publish 接受 qos2 并透传 core 的 QoS2 状态机；
/// 白盒详见 `async/async_qos2_test.mbt`（PUBLISH→PUBREC→PUBREL→PUBCOMP、
/// 入站 PUBREC/PUBCOMP 与重连 DUP 重放）。本示例只跑 QoS1 真实链路，不冒充
/// QoS2 真实链路已验证。

///|
let filter : String = "moon/async/pubsub/#"

///|
let topic : String = "moon/async/pubsub/data"

///|
let payload_text : String = "async-pubsub-ok"

///|
/// "async-pubsub-ok" 的 UTF-8/ASCII 字节。
let payload : Array[Int32] = [
  97, 115, 121, 110, 99, 45, 112, 117, 98, 115, 117, 98, 45, 111, 107,
]

///|
/// 把 AsyncClient 攒下的出站字节全部写进 TCP 连接。
async fn flush_out(
  client : @masync.AsyncClient,
  tcp : @socket.Tcp,
) -> Result[Unit, String] {
  let pending = client.drain_pending()
  if pending.length() == 0 {
    return Ok(())
  }
  let buf = Bytes::from_array(pending.map(b => b.to_byte()))
  tcp.write(buf) catch {
    e => return Err("tcp write failed: " + @debug.to_string(e))
  }
  Ok(())
}

///|
/// 读一轮字节喂给 AsyncClient，并把这一轮产生的出站字节（如 PUBACK）写回
/// TCP；返回本轮事件。对端关闭按错误返回。
async fn pump_once(
  client : @masync.AsyncClient,
  tcp : @socket.Tcp,
) -> Result[Array[@mcore.CoreEvent], String] {
  let chunk = tcp.read() catch {
    e => return Err("tcp read failed: " + @debug.to_string(e))
  }
  match chunk {
    None => Err("peer closed connection")
    Some(b) => {
      let bytes : Array[Int32] = []
      for i = 0; i < b.length(); i = i + 1 {
        bytes.push(b[i].to_int())
      }
      client.feed_bytes(bytes)
      match flush_out(client, tcp) {
        Err(e) => Err(e)
        Ok(_) => Ok(client.drain_events())
      }
    }
  }
}

///|
/// 反复读并喂事件，直到 predicate 命中或超过轮数上限；每轮读套 5 秒超时，
/// broker 不回包时按「未命中」收敛，不让脚本挂死。
async fn await_event(
  client : @masync.AsyncClient,
  tcp : @socket.Tcp,
  rounds : Int32,
  hit : (@mcore.CoreEvent) -> Bool,
) -> Result[Bool, String] {
  for i = 0; i < rounds; i = i + 1 {
    let step : Result[Array[@mcore.CoreEvent], String]? = @aio.with_timeout_opt(
      5000,
      () => pump_once(client, tcp),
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
async fn run_session(host : String, port : Int32) -> Result[Unit, String] {
  let stamp = @env.now().to_string()
  let cid = "moon-async-pubsub-" + stamp
  let tcp = @socket.Tcp::connect_to_host(host, port=port.to_uint16()) catch {
    e => return Err("tcp connect failed: " + @debug.to_string(e))
  }
  let client = @masync.AsyncClient::new(@mproto.ConnectPacket::new(cid))
  println(
    "CONNECT role=client client_id=" +
    cid +
    " host=" +
    host +
    ":" +
    port.to_string() +
    " level=4",
  )
  match flush_out(client, tcp) {
    Err(e) => {
      tcp.close()
      return Err(e)
    }
    Ok(_) => ()
  }
  let connack = await_event(client, tcp, 20, ev => {
    match ev {
      @mcore.ConnackReceived(_) => true
      _ => false
    }
  })
  match connack {
    Err(e) => {
      tcp.close()
      return Err(e)
    }
    Ok(false) => {
      tcp.close()
      return Err("no CONNACK")
    }
    Ok(true) => ()
  }
  match client.state() {
    @mcore.CoreState::Connected => ()
    _ => {
      tcp.close()
      return Err("state is not Connected after CONNACK")
    }
  }
  match client.fatal() {
    Some(reason) => {
      tcp.close()
      return Err("fatal after CONNACK: " + reason)
    }
    None => ()
  }
  println("CONNACK accepted=true level=4")
  client.subscribe(filter, @mproto.qos1())
  println("SUBSCRIBE filter=" + filter + " qos=1")
  match flush_out(client, tcp) {
    Err(e) => {
      tcp.close()
      return Err(e)
    }
    Ok(_) => ()
  }
  let suback = await_event(client, tcp, 20, ev => {
    match ev {
      @mcore.SubackReceived(s) => s.all_accepted()
      _ => false
    }
  })
  match suback {
    Err(e) => {
      tcp.close()
      return Err(e)
    }
    Ok(false) => {
      tcp.close()
      return Err("no accepted SUBACK")
    }
    Ok(true) => ()
  }
  println("SUBACK accepted=true")
  client.publish(topic, payload, @mproto.qos1())
  println("PUBLISH_SENT topic=" + topic + " payload=" + payload_text + " qos=1")
  match flush_out(client, tcp) {
    Err(e) => {
      tcp.close()
      return Err(e)
    }
    Ok(_) => ()
  }
  let echoed = await_event(client, tcp, 30, ev => {
    match ev {
      @mcore.PublishReceived(p) =>
        p.topic == topic &&
        p.payload == payload &&
        @mproto.qos_value(p.qos) == 1
      _ => false
    }
  })
  match echoed {
    Err(e) => {
      tcp.close()
      return Err(e)
    }
    Ok(false) => {
      tcp.close()
      return Err("no echoed PUBLISH")
    }
    Ok(true) => ()
  }
  // 收到入站 QoS1 PUBLISH 时 core 已把 PUBACK 塞进 pending，pump_once 在
  // 返回事件前已 flush_out 写回 TCP。
  println(
    "PUBLISH_RECEIVED topic=" + topic + " payload=" + payload_text + " qos=1",
  )
  println("PUBACK_SENT role=client packet_id=inbound")
  client.disconnect()
  match flush_out(client, tcp) {
    Err(e) => {
      tcp.close()
      return Err(e)
    }
    Ok(_) => ()
  }
  tcp.close()
  println("DISCONNECT level=4")
  println(
    "BOUNDARY transport=plain-tcp no-tls note=real_local_mosquitto_qos1_echo_only",
  )
  Ok(())
}

///|
async fn main {
  let args = @env.args()
  if args.length() < 3 {
    println("usage: async-pubsub <host> <port>")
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
    Ok(_) => println("DONE async_pubsub")
  }
}
