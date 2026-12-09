///|
/// TLS 连接配置。
///
/// `sni` 留空时跟随 `host`；`ca_file` 留空时使用系统信任库；`verify=false`
/// 只供本地自测，会关闭证书链校验，生产不要开。
#derive(Debug)
pub struct TlsConfig {
  host : String
  port : Int32
  sni : String?
  ca_file : String?
  verify : Bool
}

///|
/// 默认配置：SNI 跟随 host，用系统信任库，校验开启。
pub fn TlsConfig::new(host : String, port : Int32) -> TlsConfig {
  { host, port, sni: None, ca_file: None, verify: true, }
}

///|
/// 指定受信 CA（PEM 文件路径），用于本地自签 broker。
pub fn TlsConfig::with_ca(self : TlsConfig, ca_file : String) -> TlsConfig {
  { ..self, ca_file: Some(ca_file), }
}

///|
/// 指定 SNI 主机名，用于与证书 CN/SAN 不一致的负路径测试。
pub fn TlsConfig::with_sni(self : TlsConfig, sni : String) -> TlsConfig {
  { ..self, sni: Some(sni), }
}

///|
/// 关闭证书校验。仅本地自测使用。
pub fn TlsConfig::without_verification(self : TlsConfig) -> TlsConfig {
  { ..self, verify: false, }
}

///|
/// 把配置翻译成工具链的信任根策略。校验关闭时显式走 NoVerification，
/// 不做「校验失败就降级为明文」这类回落。
fn TlsConfig::trusted_root(self : TlsConfig) -> @mtls.TrustedRoot {
  if !self.verify {
    @mtls.NoVerification
  } else {
    match self.ca_file {
      Some(path) => @mtls.CustomPemFile(path)
      None => @mtls.SystemRoot
    }
  }
}

///|
/// 已握手的 TLS 连接。持有工具链 TLS 流，外加一段读缓冲：
/// `read_some(max)` 要按 max 截断，多读到的字节留在本地，不能丢。
pub struct TlsConn {
  stream : @mtls.Tls
  mut pending : Array[Int32]
  mut offset : Int32
}

///|
/// 完成 TCP 连接 + TLS 握手 + 证书链/主机名校验。
///
/// 任何一步失败都返回 Err，且不会回落到明文连接。
pub async fn connect_tls(config : TlsConfig) -> Result[TlsConn, String] {
  let tcp = @socket.Tcp::connect_to_host(
    config.host,
    port=config.port.to_uint16(),
  ) catch {
    e => return Err("tls: tcp connect failed: " + @debug.to_string(e))
  }
  let host = match config.sni {
    Some(h) => h
    None => config.host
  }
  let stream = @mtls.Tls::client(tcp, host~, trust=config.trusted_root()) catch {
    e => {
      tcp.close()
      return Err("tls: handshake failed: " + @debug.to_string(e))
    }
  }
  Ok({ stream, pending: [], offset: 0, })
}

///|
/// 写入明文字节，由 TLS 记录层加密后发出。字节取值范围 0-255，
/// 与 `transport.TcpClient::write` 的接缝一致。
pub async fn TlsConn::write(
  self : TlsConn,
  bytes : Array[Int32],
) -> Result[Unit, String] {
  let buf = Bytes::from_array(bytes.map(b => b.to_byte()))
  self.stream.write(buf) catch {
    e => return Err("tls: write failed: " + @debug.to_string(e))
  }
  Ok(())
}

///|
/// 读取至多 max 个明文字节。对端关闭时返回空数组，不报错——
/// 与 `TcpClient::read_some` 的行为对齐，上层据此判断链路断开。
pub async fn TlsConn::read_some(
  self : TlsConn,
  max : Int32,
) -> Result[Array[Int32], String] {
  if max <= 0 {
    return Ok([])
  }
  if self.offset >= self.pending.length() {
    let chunk = self.stream.read() catch {
      e => return Err("tls: read failed: " + @debug.to_string(e))
    }
    match chunk {
      None => return Ok([])
      Some(b) => {
        let arr : Array[Int32] = []
        for i = 0; i < b.length(); i = i + 1 {
          arr.push(b[i].to_int())
        }
        self.pending = arr
        self.offset = 0
      }
    }
  }
  let available = self.pending.length() - self.offset
  let n = if available < max { available } else { max }
  let out : Array[Int32] = []
  for i = 0; i < n; i = i + 1 {
    out.push(self.pending[self.offset + i])
  }
  self.offset = self.offset + n
  if self.offset >= self.pending.length() {
    self.pending = []
    self.offset = 0
  }
  Ok(out)
}

///|
/// 关闭 TLS 会话与底层 socket。
pub fn TlsConn::close(self : TlsConn) -> Unit {
  self.stream.close()
}
