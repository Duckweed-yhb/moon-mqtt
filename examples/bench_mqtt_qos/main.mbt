///|
/// examples/bench_mqtt_qos — 真实 broker 上的 QoS 0/1/2 吞吐与端到端时延基线。
///
/// 用法：
///   moon run examples/bench_mqtt_qos --target native -- bench <host> <port> <qos> <count> <payload_bytes> [window]
///   moon run examples/bench_mqtt_qos --target native -- probe <host> <port> <payload_bytes>
///
/// `bench` 模式：
/// - 以 MQTT 3.1.1（高层 `core/` 与 `client/` 的默认版本）连真实 broker，
///   `@core.ClientCore` 负责 CONNECT/SUBSCRIBE/PUBLISH/收包与 QoS 握手，
///   `@transport.TcpClient` 只搬字节；
/// - 订阅同一主题并发布 N 条（载荷前 4 字节大端序号 + 固定填充字节），
///   收到 broker 回声即算一条端到端完成；
/// - 在途窗口默认 64（QoS 0 按未收回声计，QoS 1/2 按库内 `SessionStore`
///   未确认出站 PUBLISH 计），输出单行 JSON：
///   qos / payload_bytes / count / completed / window / throughput_msg_per_s /
///   latency_ms.{p50,p95,p99} / max_unacked / peer_size_rejected。
///
/// `probe` 模式：
/// - 以 MQTT 5.0 CONNECT 连 broker，读 CONNACK 的 0x21 Receive Maximum 与
///   0x27 Maximum Packet Size；用 5.0 PUBLISH 帧长度与 `FlowControlState`
///   判断该载荷是否触发对端尺寸拒绝，输出单行 JSON。
///
/// 所有数字都是本机实测，不含时间戳或随机量；只作为同机同提交的纵向基线，
/// 不是与其他客户端实现的横向性能结论。

///|
extern "C" fn now_ns() -> UInt64 = "moon_mqtt_bench_qos_now_ns"

///|
let default_window : Int32 = 64

///|
let bench_topic : String = "moon/bench/qos"

///|
fn fail(message : String) -> Unit {
  println("BENCH_ERROR " + message)
  @env.exit(1)
}

///|
fn parse_i32(text : String, what : String) -> Int32 {
  @string.parse_int(text) catch {
    _ => {
      fail("invalid " + what + ": " + text)
      0
    }
  }
}

///|
/// 固定小数位格式（截断）：吞吐保留 2 位，时延毫秒保留 3 位（微秒精度）。
fn fmt_fixed(value : Double, digits : Int32) -> String {
  let scale_int = if digits == 3 { 1000 } else { 100 }
  let scaled = (value * scale_int.to_double()).to_int()
  let whole = scaled / scale_int
  let frac = scaled % scale_int
  let frac_text = frac.to_string()
  let pad = digits - frac_text.length()
  let sb = StringBuilder()
  sb.write_string(whole.to_string())
  sb.write_string(".")
  for _ in 0..<pad {
    sb.write_string("0")
  }
  sb.write_string(frac_text)
  sb.to_string()
}

///|
fn set_seq(payload : Array[Int32], seq : Int32) -> Unit {
  payload[0] = (seq >> 24) & 0xFF
  payload[1] = (seq >> 16) & 0xFF
  payload[2] = (seq >> 8) & 0xFF
  payload[3] = seq & 0xFF
}

///|
fn payload_seq(payload : Array[Int32]) -> Int32 {
  if payload.length() < 4 {
    return -1
  }
  ((payload[0] & 0xFF) << 24) |
  ((payload[1] & 0xFF) << 16) |
  ((payload[2] & 0xFF) << 8) |
  (payload[3] & 0xFF)
}

///|
fn percentile(sorted : Array[Double], p : Int32) -> Double {
  let n = sorted.length()
  if n == 0 {
    return 0.0
  }
  let idx = n * p / 100
  let clamped = if idx < 0 { 0 } else if idx >= n { n - 1 } else { idx }
  sorted[clamped]
}

///|
/// 一次 read_some + feed：把 read 到的字节喂给核心，写出核心要求的控制帧
/// （PUBACK/PUBREC/PUBREL/PUBCOMP），返回本次事件。
fn pump(
  tcp : @transport.TcpClient,
  core : @core.ClientCore,
  max_bytes : Int32,
) -> Result[Array[@core.CoreEvent], String] {
  match tcp.read_some(max_bytes) {
    Err(e) => Err(e)
    Ok(chunk) => {
      let (events, outgoing) = core.feed(chunk)
      if outgoing.length() > 0 {
        match tcp.write(outgoing) {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
      }
      Ok(events)
    }
  }
}

///|
/// 建立 3.1.1 连接并等 CONNACK（最多等 10 秒）。
fn connect_core(
  host : String,
  port : Int32,
  cid : String,
) -> Result[(@transport.TcpClient, @core.ClientCore), String] {
  let tcp = match @transport.connect(host, port) {
    Err(e) => return Err("connect failed: " + e)
    Ok(t) => t
  }
  let opts = @protocol.ConnectPacket::new(cid).with_keep_alive(60)
  let core = @core.ClientCore::new(opts)
  let start = core.start()
  match tcp.write(start) {
    Err(e) => return Err("write CONNECT: " + e)
    Ok(_) => ()
  }
  let deadline = now_ns() + 10_000_000_000UL
  while !(core.state() is @core.Connected) {
    if now_ns() > deadline {
      return Err("timeout waiting for CONNACK")
    }
    match tcp.wait_read(100) {
      Err(e) => return Err(e)
      Ok(false) => ()
      Ok(true) =>
        match pump(tcp, core, 65536) {
          Err(e) => return Err("read CONNACK: " + e)
          Ok(events) =>
            for ev in events {
              match ev {
                @core.CoreEvent::MalformedFrame(kind, reason) =>
                  return Err(
                    "malformed CONNACK frame " +
                    kind.to_string() +
                    ": " +
                    reason,
                  )
                @core.CoreEvent::FramerError(reason) =>
                  return Err("framer error: " + reason)
                _ => ()
              }
            }
        }
    }
  }
  Ok((tcp, core))
}

///|
/// 订阅主题并等 SUBACK；成功后记录订阅。
fn subscribe_core(
  tcp : @transport.TcpClient,
  core : @core.ClientCore,
  topic : String,
  qos : @protocol.QoS,
) -> Result[Unit, String] {
  let pid = core.allocate_control_packet_id()
  if pid == 0 {
    return Err("out of control packet ids")
  }
  let subs : Array[@protocol.Subscription] = [
    @protocol.Subscription::new(topic, qos),
  ]
  core.record_outbound_subscribe(pid, subs)
  let frame = @protocol.encode_subscribe(
    @protocol.SubscribePacket::new(pid, subs),
  )
  match tcp.write(frame) {
    Err(e) => return Err("write SUBSCRIBE: " + e)
    Ok(_) => ()
  }
  let deadline = now_ns() + 10_000_000_000UL
  let mut accepted = false
  while !accepted {
    if now_ns() > deadline {
      return Err("timeout waiting for SUBACK")
    }
    match tcp.wait_read(100) {
      Err(e) => return Err(e)
      Ok(false) => ()
      Ok(true) =>
        match pump(tcp, core, 65536) {
          Err(e) => return Err("read SUBACK: " + e)
          Ok(events) =>
            for ev in events {
              match ev {
                @core.CoreEvent::SubackReceived(suback) =>
                  if suback.all_accepted() {
                    accepted = true
                  } else {
                    return Err("SUBACK rejected")
                  }
                @core.CoreEvent::MalformedFrame(kind, reason) =>
                  return Err(
                    "malformed frame " + kind.to_string() + ": " + reason,
                  )
                @core.CoreEvent::FramerError(reason) =>
                  return Err("framer error: " + reason)
                _ => ()
              }
            }
        }
    }
  }
  Ok(())
}

///|
/// 运行一个吞吐/时延用例，打印单行 JSON。`peer_size_rejected` 由 probe 结果
/// 通过环境参数传入（0/1），默认 0；脚本在调用 bench 前用 probe 判定。
fn run_bench(
  host : String,
  port : Int32,
  qos_int : Int32,
  count : Int32,
  payload_bytes : Int32,
  window : Int32,
  peer_size_rejected : Bool,
) -> Result[Unit, String] {
  if count <= 0 {
    return Err("count must be positive")
  }
  if payload_bytes < 4 {
    return Err("payload_bytes must be >= 4 (4-byte sequence prefix)")
  }
  if window <= 0 {
    return Err("window must be positive")
  }
  let qos = match @protocol.qos_from_int(qos_int) {
    Some(q) => q
    None => return Err("qos must be 0, 1 or 2")
  }
  let cid = "moon-bench-qos-" +
    qos_int.to_string() +
    "-" +
    payload_bytes.to_string()
  let (tcp, core) = match connect_core(host, port, cid) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  match subscribe_core(tcp, core, bench_topic, qos) {
    Err(e) => {
      tcp.close()
      return Err(e)
    }
    Ok(_) => ()
  }
  let payload = Array::make(payload_bytes, 0x5A)
  let sent_at = Array::make(count, 0UL)
  let latencies = Array::make(count, 0.0)
  let seen = Array::make(count, false)
  let mut seq = 0
  let mut completed = 0
  let mut max_unacked = 0
  let start_ns = now_ns()
  while completed < count {
    // 填满端到端在途窗口（已发未收到回声）：既限制内存与 broker 回声队列
    // 积压（默认 max_queued_messages=1000），也保证 QoS 1/2 的在途上限
    // 能真正达到 window。
    while seq < count {
      let inflight = seq - completed
      if inflight >= window {
        break
      }
      set_seq(payload, seq)
      let ts = now_ns()
      let frame = core.publish(bench_topic, payload, qos)
      if frame.length() == 0 {
        tcp.close()
        return Err(
          "core.publish returned empty frame at seq " + seq.to_string(),
        )
      }
      match tcp.write(frame) {
        Err(e) => {
          tcp.close()
          return Err("write PUBLISH at seq " + seq.to_string() + ": " + e)
        }
        Ok(_) => ()
      }
      sent_at[seq] = ts
      seq += 1
      if qos_int != 0 {
        let cur = core.session().inflight_count()
        if cur > max_unacked {
          max_unacked = cur
        }
      }
    }
    match pump(tcp, core, 65536) {
      Err(e) => {
        tcp.close()
        return Err(
          "read echo at seq=" +
          seq.to_string() +
          " completed=" +
          completed.to_string() +
          " inflight=" +
          core.session().inflight_count().to_string() +
          " inbound_qos2=" +
          core.snapshot_session().inbound_qos2().length().to_string() +
          ": " +
          e,
        )
      }
      Ok(events) => {
        let now = now_ns()
        for ev in events {
          match ev {
            @core.CoreEvent::PublishReceived(p) => {
              let n = payload_seq(p.payload)
              if n >= 0 && n < count && !seen[n] {
                seen[n] = true
                let elapsed = now - sent_at[n]
                latencies[n] = elapsed.to_double() / 1_000_000.0
                completed += 1
              }
            }
            @core.CoreEvent::MalformedFrame(kind, reason) => {
              tcp.close()
              return Err("malformed frame " + kind.to_string() + ": " + reason)
            }
            @core.CoreEvent::FramerError(reason) => {
              tcp.close()
              return Err("framer error: " + reason)
            }
            _ => ()
          }
        }
        if qos_int != 0 {
          let cur = core.session().inflight_count()
          if cur > max_unacked {
            max_unacked = cur
          }
        }
      }
    }
  }
  // 等所有出站确认与入站 QoS2 握手收尾（不算新的回声时延）。
  if qos_int != 0 {
    let deadline = now_ns() + 20_000_000_000UL
    while core.session().inflight_count() > 0 ||
          core.snapshot_session().inbound_qos2().length() > 0 {
      if now_ns() > deadline {
        tcp.close()
        return Err(
          "timeout draining handshakes: inflight=" +
          core.session().inflight_count().to_string() +
          " inbound_qos2=" +
          core.snapshot_session().inbound_qos2().length().to_string(),
        )
      }
      match pump(tcp, core, 65536) {
        Err(e) => {
          tcp.close()
          return Err("drain read: " + e)
        }
        Ok(_events) => ()
      }
    }
  }
  let end_ns = now_ns()
  let elapsed_ns = end_ns - start_ns
  let elapsed_seconds = if elapsed_ns > 0UL {
    elapsed_ns.to_double() / 1_000_000_000.0
  } else {
    0.000000001
  }
  let throughput = count.to_double() / elapsed_seconds
  latencies.sort()
  let p50 = percentile(latencies, 50)
  let p95 = percentile(latencies, 95)
  let p99 = percentile(latencies, 99)
  match tcp.write([0xE0, 0x00]) {
    Err(_) => ()
    Ok(_) => ()
  }
  tcp.close()
  println(
    "{\"qos\":" +
    qos_int.to_string() +
    ",\"payload_bytes\":" +
    payload_bytes.to_string() +
    ",\"count\":" +
    count.to_string() +
    ",\"completed\":" +
    completed.to_string() +
    ",\"window\":" +
    window.to_string() +
    ",\"throughput_msg_per_s\":" +
    fmt_fixed(throughput, 2) +
    ",\"latency_ms\":{\"p50\":" +
    fmt_fixed(p50, 3) +
    ",\"p95\":" +
    fmt_fixed(p95, 3) +
    ",\"p99\":" +
    fmt_fixed(p99, 3) +
    "},\"max_unacked\":" +
    max_unacked.to_string() +
    ",\"peer_size_rejected\":" +
    (if peer_size_rejected { "true" } else { "false" }) +
    "}",
  )
  Ok(())
}

///|
/// MQTT 5.0 探测：读 CONNACK 的 0x21 Receive Maximum 与 0x27 Maximum Packet
/// Size，并用 5.0 PUBLISH 帧长度判断指定载荷是否超过对端上限。
fn run_probe(
  host : String,
  port : Int32,
  payload_bytes : Int32,
) -> Result[Unit, String] {
  if payload_bytes < 1 {
    return Err("payload_bytes must be positive")
  }
  let tcp = match @transport.connect(host, port) {
    Err(e) => return Err("probe connect failed: " + e)
    Ok(t) => t
  }
  let cid = "moon-bench-probe-" + payload_bytes.to_string()
  let opts = @protocol.ConnectPacket::new(cid)
    .with_receive_maximum(10)
    .with_maximum_packet_size(65536U)
  let bytes = @protocol.encode_connect_at_level(opts, 5)
  match tcp.write(bytes) {
    Err(e) => {
      tcp.close()
      return Err("probe write CONNECT: " + e)
    }
    Ok(_) => ()
  }
  // 读一个完整 CONNACK 帧（最多 10 秒）
  let buf : Array[Int32] = []
  let deadline = now_ns() + 10_000_000_000UL
  let mut frame : Array[Int32]? = None
  while frame is None {
    if now_ns() > deadline {
      tcp.close()
      return Err("probe timeout waiting for CONNACK")
    }
    match tcp.wait_read(100) {
      Err(e) => {
        tcp.close()
        return Err(e)
      }
      Ok(false) => ()
      Ok(true) =>
        match tcp.read_some(4096) {
          Err(e) => {
            tcp.close()
            return Err("probe read CONNACK: " + e)
          }
          Ok(chunk) => {
            for b in chunk {
              buf.push(b)
            }
            if buf.length() >= 2 {
              match @protocol.decode_remaining_length(buf, 1) {
                Err(_) => ()
                Ok((rlen, pos)) => {
                  let total = pos + rlen
                  if buf.length() >= total {
                    let out : Array[Int32] = []
                    for i in 0..<total {
                      out.push(buf[i])
                    }
                    frame = Some(out)
                  }
                }
              }
            }
          }
        }
    }
  }
  let connack_frame = match frame {
    Some(f) => f
    None => return Err("unreachable: no CONNACK frame")
  }
  let (broker_rm, broker_mps) = match
    @protocol.decode_connack_flow_control(connack_frame) {
    Err(e) => {
      tcp.close()
      return Err("probe decode CONNACK flow control: " + e)
    }
    Ok(x) => x
  }
  let state = match @protocol.FlowControlState::new(10, Some(65536U)) {
    Err(e) => {
      tcp.close()
      return Err(e)
    }
    Ok(s) => s
  }
  match state.set_peer_limits(broker_rm, broker_mps) {
    Err(e) => {
      tcp.close()
      return Err(e)
    }
    Ok(_) => ()
  }
  let payload = Array::make(payload_bytes, 0x5A)
  let pkt = @protocol.PublishPacket::new(
    bench_topic,
    payload,
    @protocol.qos1(),
    false,
    false,
    1,
  )
  let frame5 = @protocol.encode_publish_at_level(pkt, 5)
  let frame_bytes = frame5.length()
  let rejected = match state.check_outgoing_packet_size(frame_bytes) {
    Ok(_) => false
    Err(_) => true
  }
  let rm_text = match broker_rm {
    Some(v) => v.to_string()
    None => "null"
  }
  let mps_text = match broker_mps {
    Some(v) => v.to_string()
    None => "null"
  }
  match tcp.write([0xE0, 0x00]) {
    Err(_) => ()
    Ok(_) => ()
  }
  tcp.close()
  println(
    "{\"payload_bytes\":" +
    payload_bytes.to_string() +
    ",\"frame_bytes\":" +
    frame_bytes.to_string() +
    ",\"peer_receive_maximum\":" +
    rm_text +
    ",\"peer_maximum_packet_size\":" +
    mps_text +
    ",\"peer_size_rejected\":" +
    (if rejected { "true" } else { "false" }) +
    "}",
  )
  Ok(())
}

///|
fn main {
  let args = @env.args()
  if args.length() < 2 {
    fail("usage: bench_mqtt_qos bench|probe ...")
  }
  let mode = args[1]
  if mode == "bench" {
    if args.length() < 7 {
      fail(
        "usage: bench_mqtt_qos bench <host> <port> <qos> <count> <payload_bytes> [window|--rejected]",
      )
    }
    let host = args[2]
    let port = parse_i32(args[3], "port")
    let qos = parse_i32(args[4], "qos")
    let count = parse_i32(args[5], "count")
    let payload_bytes = parse_i32(args[6], "payload_bytes")
    let mut window = default_window
    let mut rejected = false
    for i in 7..<args.length() {
      if args[i] == "--rejected" {
        rejected = true
      } else {
        window = parse_i32(args[i], "window")
      }
    }
    match run_bench(host, port, qos, count, payload_bytes, window, rejected) {
      Err(e) => fail(e)
      Ok(_) => ()
    }
  } else if mode == "probe" {
    if args.length() < 5 {
      fail("usage: bench_mqtt_qos probe <host> <port> <payload_bytes>")
    }
    let host = args[2]
    let port = parse_i32(args[3], "port")
    let payload_bytes = parse_i32(args[4], "payload_bytes")
    match run_probe(host, port, payload_bytes) {
      Err(e) => fail(e)
      Ok(_) => ()
    }
  } else {
    fail("unknown mode: " + mode)
  }
}
