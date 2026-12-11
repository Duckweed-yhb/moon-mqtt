///|
/// examples/perf-baseline — 编解码吞吐、TLS 记录层开销与峰值内存的基线读。
///
/// 三个测量块：
///
/// 1. `codec`：载荷 32 / 256 / 1024 B × QoS 0 / 1 的编码-解码往返，
///    单进程、无 socket、无 TLS。条件是固定的：迭代 20000 次。
/// 2. `record`：同一批 256 B 的 PUBLISH 帧，一次直接搬运（tls=off），
///    一次经过 mTLS 记录层（tls=on，客户端证书 + TLS 1.3）。两边都在
///    进程内跑，连接数 1，排除内核拷贝与网络抖动，差值就是记录层加解密
///    的代价。
/// 3. `rss`：进程峰值常驻内存，由被测进程自己读操作系统计数器。
///
/// 输出每行一个 `PERF ...` 键值对，便于存档与人工比对；所有数字都是本机
/// 实测，没有估计值。

///|
extern "C" fn peak_rss_kib_ffi() -> UInt64 = "moon_mqtt_peak_rss_kib"

///|
/// 测试凭据：一次性自签材料，只用于本仓基线与回归。
let testdata : String = "transport/mtls/testdata"

///|
/// 编解码往返的迭代次数。
let codec_iterations : Int32 = 20000

///|
/// 记录层对比的迭代次数。
let record_iterations : Int32 = 20000

///|
/// 记录层对比的载荷大小（字节）。
let record_payload : Int32 = 256

///|
fn rand_bytes(n : Int32) -> Bytes {
  @moonseed.bytes(n, @system.source) catch {
    _ => abort("perf-baseline: 系统熵源不可用")
  }
}

///|
/// 每秒消息数与每秒 MiB。耗时按毫秒计，至少按 1 ms 算，避免除零。
fn rates(count : Int32, bytes_each : Int32, ms : Int64) -> (Double, Double) {
  let seconds = (if ms < 1L { 1L } else { ms }).to_double() / 1000.0
  let per_second = count.to_double() / seconds
  let mib = per_second * bytes_each.to_double() / (1024.0 * 1024.0)
  (per_second, mib)
}

///|
/// 保留两位小数，避免不同平台浮点打印格式带来的噪声。
fn fmt2(value : Double) -> String {
  let scaled = (value * 100.0).to_int()
  (scaled / 100).to_string() +
  "." +
  (scaled % 100 + 100).to_string()[1:].to_owned()
}

///|
fn version_name(v : @tls.Version?) -> String {
  match v {
    Some(@tls.Tls13) => "TLSv1.3"
    Some(@tls.Tls12) => "TLSv1.2"
    Some(@tls.Tls11) => "TLSv1.1"
    Some(@tls.Tls10) => "TLSv1.0"
    None => "unknown"
  }
}

///|
/// 编解码往返：编码一条 PUBLISH 再解回来，校验载荷长度。
fn bench_codec(qos : @protocol.QoS, payload_size : Int32) -> Unit {
  let payload = Array::make(payload_size, 0x5a)
  let packet = @protocol.PublishPacket::new(
    "benchmark/perf", payload, qos, false, false, 7,
  )
  let start = @async.now()
  let mut checksum = 0
  for _ in 0..<codec_iterations {
    let frame = @protocol.encode_publish(packet)
    match @protocol.decode_publish(frame) {
      Ok(decoded) => checksum = checksum + decoded.payload.length()
      Err(reason) => {
        println("FAIL decode: " + reason)
        return
      }
    }
  }
  let elapsed = @async.now() - start
  let (per_second, mib) = rates(codec_iterations, payload_size, elapsed)
  println(
    "PERF kind=codec qos=" +
    @protocol.qos_value(qos).to_string() +
    " payload=" +
    payload_size.to_string() +
    " iterations=" +
    codec_iterations.to_string() +
    " ms=" +
    elapsed.to_string() +
    " msg_per_s=" +
    fmt2(per_second) +
    " mib_per_s=" +
    fmt2(mib) +
    " checksum=" +
    checksum.to_string(),
  )
}

///|
/// 进程内的一对 mTLS 端点：sans-IO 状态机之间直接搬字节，不经过 socket。
struct Pair {
  client : @tls.Conn
  server : @tls.Conn
}

///|
/// 两端把出站字节交给对方，直到双方都完成握手（含客户端证书认证）。
fn Pair::handshake(self : Pair) -> Result[Unit, String] {
  let mut rounds = 0
  while !(self.client.is_connected() && self.server.is_connected()) {
    if rounds >= 16 {
      return Err("进程内握手 16 轮未收敛")
    }
    rounds = rounds + 1
    let a = self.client.take()
    if a.length() > 0 {
      self.server.receive(a) catch {
        @alert.Alert(kind~, ..) =>
          return Err("服务端握手失败: " + kind.name())
      }
    }
    let b = self.server.take()
    if b.length() > 0 {
      self.client.receive(b) catch {
        @alert.Alert(kind~, ..) =>
          return Err("客户端握手失败: " + kind.name())
      }
    }
  }
  Ok(())
}

///|
/// 写一帧过记录层，返回服务端解出的明文字节数。
fn Pair::roundtrip(self : Pair, wire : Bytes) -> Result[Int32, String] {
  self.client.write(wire) catch {
    @alert.Alert(kind~, ..) => return Err("写入失败: " + kind.name())
  }
  let encrypted = self.client.take()
  self.server.receive(encrypted) catch {
    @alert.Alert(kind~, ..) =>
      return Err("服务端接收失败: " + kind.name())
  }
  Ok(self.server.read().length())
}

///|
/// 建立进程内的 mTLS 连接：客户端出示客户端证书，服务端要求它。
async fn make_pair() -> Result[Pair, String] {
  let ca_pem = @fs.read_text(testdata + "/ca.pem") catch {
    e => return Err("读取 CA 失败: " + @debug.to_string(e))
  }
  let server_pem = @fs.read_text(testdata + "/server.pem") catch {
    e => return Err("读取服务端证书失败: " + @debug.to_string(e))
  }
  let server_key_pem = @fs.read_text(testdata + "/server-key.pem") catch {
    e => return Err("读取服务端私钥失败: " + @debug.to_string(e))
  }
  let client_pem = @fs.read_text(testdata + "/client-leaf.pem") catch {
    e => return Err("读取客户端证书失败: " + @debug.to_string(e))
  }
  let client_key_pem = @fs.read_text(testdata + "/client-leaf-key.pem") catch {
    e => return Err("读取客户端私钥失败: " + @debug.to_string(e))
  }
  let roots = @x509.Roots::pem(ca_pem) catch {
    e => return Err("解析 CA 失败: " + e.to_string())
  }
  let server_chain = @x509.pems(server_pem) catch {
    e => return Err("解析服务端证书失败: " + e.to_string())
  }
  let server_key = @x509.PrivateKey::pem(server_key_pem) catch {
    e => return Err("解析服务端私钥失败: " + e.to_string())
  }
  let client_chain = @x509.pems(client_pem) catch {
    e => return Err("解析客户端证书失败: " + e.to_string())
  }
  let client_key = @x509.PrivateKey::pem(client_key_pem) catch {
    e => return Err("解析客户端私钥失败: " + e.to_string())
  }
  let client_cfg = @tls.Client::new(
    roots,
    cert=client_chain,
    cert_key=client_key,
  )
  let server_cfg = @tls.Server::new(
    server_chain,
    server_key,
    client_auth=@tls.ClientAuth::new(mode=@tls.Required, roots~),
  ) catch {
    e => return Err("服务端配置无效: " + e.to_string())
  }
  let now = @async.now() / 1000L
  let server = @tls.Conn::server(server_cfg, rand=rand_bytes, now~)
  let client = @tls.Conn::client(client_cfg, "localhost", rand=rand_bytes, now~) catch {
    @alert.Alert(kind~, ..) =>
      return Err("客户端配置无效: " + kind.name())
  }
  Ok({ client, server, })
}

///|
/// 记录层开销：同一批帧，一次直接算字节数，一次走 mTLS 记录层。
async fn bench_record() -> Result[Unit, String] {
  let payload = Array::make(record_payload, 0x5a)
  let packet = @protocol.PublishPacket::new(
    "benchmark/record",
    payload,
    @protocol.qos1(),
    false,
    false,
    7,
  )
  let frame = @protocol.encode_publish(packet)
  let wire = Bytes::from_array(frame.map(b => b.to_byte()))

  // memref：不加密、不分配，只按帧长累加，代表无加密时的搬运上限。
  // 它不是「TLS 关的真实链路」，只用来把一个上界摆在同一张表里。
  let off_start = @async.now()
  let mut off_bytes = 0
  for _ in 0..<record_iterations {
    off_bytes = off_bytes + frame.length()
  }
  let off_ms = @async.now() - off_start
  let (off_per_s, off_mib) = rates(record_iterations, record_payload, off_ms)
  println(
    "PERF kind=memref payload=" +
    record_payload.to_string() +
    " iterations=" +
    record_iterations.to_string() +
    " ms=" +
    off_ms.to_string() +
    " msg_per_s=" +
    fmt2(off_per_s) +
    " mib_per_s=" +
    fmt2(off_mib) +
    " bytes=" +
    off_bytes.to_string(),
  )

  // tls=on：同一批帧过一遍 mTLS 记录层（客户端证书握手一次）。
  let pair = match make_pair() {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  let handshake_start = @async.now()
  match pair.handshake() {
    Ok(_) => ()
    Err(e) => return Err(e)
  }
  let handshake_ms = @async.now() - handshake_start
  println(
    "PERF kind=mtls_handshake payload=" +
    record_payload.to_string() +
    " ms=" +
    handshake_ms.to_string() +
    " version=" +
    version_name(pair.client.version()),
  )
  let on_start = @async.now()
  let mut on_bytes = 0
  for _ in 0..<record_iterations {
    match pair.roundtrip(wire) {
      Ok(n) => on_bytes = on_bytes + n
      Err(e) => return Err(e)
    }
  }
  let on_ms = @async.now() - on_start
  let (on_per_s, on_mib) = rates(record_iterations, record_payload, on_ms)
  println(
    "PERF kind=mtls_record payload=" +
    record_payload.to_string() +
    " iterations=" +
    record_iterations.to_string() +
    " ms=" +
    on_ms.to_string() +
    " msg_per_s=" +
    fmt2(on_per_s) +
    " mib_per_s=" +
    fmt2(on_mib) +
    " bytes=" +
    on_bytes.to_string(),
  )
  Ok(())
}

///|
fn main {
  for qos in [@protocol.qos0(), @protocol.qos1()] {
    for size in [32, 256, 1024] {
      bench_codec(qos, size)
    }
  }
  match bench_record() {
    Ok(_) => ()
    Err(e) => println("PERF kind=record error=" + e)
  }
  let peak = peak_rss_kib_ffi().reinterpret_as_int64()
  println(
    "PERF kind=rss peak_kib=" +
    peak.to_string() +
    (if peak == 0L { " note=platform-without-rss-counter" } else { "" }),
  )
}
