///|
/// examples/bench-session — 会话保存 / 恢复 / 重放的延迟与峰值内存基线（native）
///
/// 三个测量块，全部在单进程内、无 broker、无网络：
///
/// 1. `snapshot_write`：`persistence/native.save_atomic` —— 写 `<path>.tmp`、
///    `sync=Full` 落盘、rename 覆盖正式文件，一次算一个样本。
/// 2. `snapshot_load`：`persistence/native.load_client` —— 读文件、解 JSON、
///    再做 MQTT 语义校验（packet-id / 在途 QoS 状态 / 订阅记录），一次算一个样本。
/// 3. `replay`：把上一次恢复出的客户端反复 `replay_bytes()`，一次算一个样本；
///    每个样本重放 N 条在途帧。
///
/// 输出每行一个 `PERF ...` 键值对；时间单位是微秒，取自进程内的单调时钟
/// （`bench_clock.c`），因为这三个动作都在毫秒以下，毫秒时钟量不出来。
/// 所有数字都是本机实测，没有估计值。

///|
extern "C" fn now_ns() -> UInt64 = "moon_mqtt_bench_now_ns"

///|
extern "C" fn peak_rss_kib() -> UInt64 = "moon_mqtt_bench_peak_rss_kib"

///|
/// 夹具规模：在途帧数 / 本地订阅数 / 入站 QoS2 去重集大小。
let inflight_frames : Int32 = 64

///|
let subscriptions : Int32 = 8

///|
let inbound_ids : Int32 = 16

///|
/// 每个测量块的样本数，以及不计入统计的预热轮数。
let samples : Int32 = 200

///|
let warmup : Int32 = 5

///|
fn connect_packet() -> @protocol.ConnectPacket {
  @protocol.ConnectPacket::new("bench-session").with_clean_session(false)
}

///|
/// 用真实 API 造一个「有内容」的会话：64 条在途 QoS1、8 条订阅、16 个入站 QoS2 去重 id。
fn build_snapshot() -> @core.ClientSessionSnapshot {
  let core = @core.ClientCore::new(connect_packet())
  // CONNACK，session_present = 0
  let _ = core.feed([0x20, 0x02, 0x00, 0x00])
  for i in 0..<inflight_frames {
    let topic = "bench/session/" + i.to_string()
    let payload : Array[Int32] = [0x5a, 0x5a, 0x5a, 0x5a]
    let _ = core.publish(topic, payload, @protocol.qos1())
  }
  for i in 0..<subscriptions {
    core.record_subscription(
      "bench/sub/" + i.to_string() + "/#",
      @protocol.qos1(),
    )
  }
  for i in 0..<inbound_ids {
    let incoming = @protocol.encode_publish(
      @protocol.PublishPacket::new(
        "bench/in/" + i.to_string(),
        [0x33],
        @protocol.qos2(),
        false,
        false,
        100 + i,
      ),
    )
    let _ = core.feed(incoming)
  }
  core.snapshot_session()
}

///|
fn micros(start : UInt64, end : UInt64) -> Double {
  (end - start).to_double() / 1000.0
}

///|
fn fmt2(value : Double) -> String {
  let scaled = (value * 100.0).to_int()
  (scaled / 100).to_string() +
  "." +
  (scaled % 100 + 100).to_string()[1:].to_owned()
}

///|
/// 打印一块的分布：min / median / p95 / max（微秒），以及总耗时和吞吐。
fn report(label : String, durations : Array[Double], unit_ops : Int64) -> Unit {
  durations.sort()
  let count = durations.length()
  if count == 0 {
    println("PERF kind=" + label + " samples=0")
    return
  }
  let mut total = 0.0
  for value in durations {
    total = total + value
  }
  let median = durations[count / 2]
  let p95 = durations[count * 95 / 100]
  let per_second = if total <= 0.0 {
    0.0
  } else {
    count.to_double() / (total / 1_000_000.0)
  }
  let ops_per_second = per_second * unit_ops.to_double()
  println(
    "PERF kind=" +
    label +
    " samples=" +
    count.to_string() +
    " total_ms=" +
    fmt2(total / 1000.0) +
    " min_us=" +
    fmt2(durations[0]) +
    " median_us=" +
    fmt2(median) +
    " p95_us=" +
    fmt2(p95) +
    " max_us=" +
    fmt2(durations[count - 1]) +
    " samples_per_s=" +
    fmt2(per_second) +
    " ops_per_s=" +
    fmt2(ops_per_second),
  )
}

///|
async fn main {
  let connect = connect_packet()
  let snapshot = build_snapshot()
  let json = @persistence.encode_json(snapshot)
  println(
    "PERF kind=fixture inflight=" +
    snapshot.outbound().length().to_string() +
    " subscriptions=" +
    snapshot.subscriptions().length().to_string() +
    " inbound_qos2=" +
    snapshot.inbound_qos2().length().to_string() +
    " json_bytes=" +
    json.length().to_string() +
    " samples=" +
    samples.to_string(),
  )
  let dir = @fs.tmpdir(prefix="moon-mqtt-bench-")
  let path = dir + "/session.json"

  // 写入：写临时文件 + sync=Full + rename。预热先把第一轮的目录项与页缓存
  // 建立起来，避免把建文件的开销算进第一个样本。
  for _ in 0..<warmup {
    @fs.write_text(path, json, sync=Full)
  }
  let write_samples : Array[Double] = []
  for _ in 0..<samples {
    let start = now_ns()
    @native.save_atomic(path, snapshot)
    let end = now_ns()
    write_samples.push(micros(start, end))
  }
  let size = @fs.file_size(path)
  report("snapshot_write", write_samples, 1L)
  println("PERF kind=snapshot_write file_bytes=" + size.to_string())

  // 读取 + 校验：load_client = 读文件 + JSON 解码 + MQTT 语义校验。
  for _ in 0..<warmup {
    match @native.load_client(path, connect) {
      Ok(_) => ()
      Err(reason) => {
        println("FAIL load_client: " + reason)
        @env.exit(1)
      }
    }
  }
  let load_samples : Array[Double] = []
  let mut restored : @core.ClientCore? = None
  for _ in 0..<samples {
    let start = now_ns()
    let outcome = @native.load_client(path, connect)
    let end = now_ns()
    match outcome {
      Ok(client) => restored = Some(client)
      Err(reason) => {
        println("FAIL load_client: " + reason)
        @env.exit(1)
      }
    }
    load_samples.push(micros(start, end))
  }
  report("snapshot_load", load_samples, 1L)

  // 重放：恢复一次，反复取 replay_bytes()。每个样本重放 inflight 条在途帧。
  let client = match restored {
    Some(value) => value
    None => {
      println("FAIL: no restored client")
      @env.exit(1)
      return
    }
  }
  let frames = client.replay_bytes()
  if frames.length() != inflight_frames {
    println(
      "FAIL: replay returned " +
      frames.length().to_string() +
      " frames, expected " +
      inflight_frames.to_string(),
    )
    @env.exit(1)
  }
  for _ in 0..<warmup {
    let _ = client.replay_bytes()
  }
  let replay_samples : Array[Double] = []
  for _ in 0..<samples {
    let start = now_ns()
    let batch = client.replay_bytes()
    let end = now_ns()
    if batch.length() != inflight_frames {
      println("FAIL: replay frame count drifted")
      @env.exit(1)
    }
    replay_samples.push(micros(start, end))
  }
  report("replay", replay_samples, inflight_frames.to_int64())
  println("PERF kind=replay frames_per_sample=" + inflight_frames.to_string())

  let peak = peak_rss_kib()
  if peak == 0UL {
    println("PERF kind=rss peak_kib=0 note=platform-without-rss-counter")
  } else {
    println("PERF kind=rss peak_kib=" + peak.to_string())
  }
  println("BENCH_SESSION done")
  @fs.remove(path) catch {
    _ => ()
  }
}
