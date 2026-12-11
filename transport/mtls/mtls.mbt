///|
/// 双向 TLS（mTLS）连接配置。
///
/// `ca_file` 是校验 broker 用的受信根；`cert_file` / `key_file` 是客户端
/// 出示给 broker 的证书链与私钥。三者都可以不配：
///
/// - 不给 `ca_file`：受信根为空，任何 broker 证书都会被拒绝（fail-closed）。
/// - 不给 `cert_file` / `key_file`：不携带客户端证书，broker 若要求客户端
///   认证会在握手中拒绝——这条路径正是 `certificate_required` 的来源。
#derive(Debug)
pub struct MtlsConfig {
  host : String
  port : Int32
  ca_file : String?
  cert_file : String?
  key_file : String?
}

///|
/// 默认配置：SNI 跟随 host，受信根为空，不携带客户端证书。
pub fn MtlsConfig::new(host : String, port : Int32) -> MtlsConfig {
  { host, port, ca_file: None, cert_file: None, key_file: None, }
}

///|
/// 指定校验 broker 证书用的受信根（PEM 文件路径）。
pub fn MtlsConfig::with_ca(self : MtlsConfig, ca_file : String) -> MtlsConfig {
  { ..self, ca_file: Some(ca_file), }
}

///|
/// 指定客户端证书链与私钥（两个 PEM 文件路径），供 broker 做客户端认证。
pub fn MtlsConfig::with_client_identity(
  self : MtlsConfig,
  cert_file : String,
  key_file : String,
) -> MtlsConfig {
  { ..self, cert_file: Some(cert_file), key_file: Some(key_file), }
}

///|
/// 校验并持有客户端证书链与私钥。
///
/// 只是「读到两个文件」不算加载完成：证书链至少要有一张证书，私钥必须
/// 真的是链上第一张（叶子）证书对应的私钥。密钥与证书不匹配时，TLS 1.3
/// 的 CertificateVerify 会在对端失败，而失败现场在握手之后、报错文本只
/// 有对端的 alert；所以这里在发送任何字节之前就把它变成一句可读的错误。
pub struct ClientIdentity {
  chain : Array[Bytes]
  key : @x509.PrivateKey
}

///|
/// 从两段 PEM 文本构造客户端身份。纯计算，不碰文件系统，便于逐后端回归。
pub fn ClientIdentity::from_pem(
  cert_pem : String,
  key_pem : String,
) -> Result[ClientIdentity, String] {
  let chain = @x509.pems(cert_pem) catch {
    e => return Err("mtls: 客户端证书无法解析: " + e.to_string())
  }
  if chain.length() == 0 {
    return Err("mtls: 客户端证书链为空")
  }
  let leaf = @x509.parse(chain[0]) catch {
    e => return Err("mtls: 客户端证书无法解析: " + e.to_string())
  }
  let key = @x509.PrivateKey::pem(key_pem) catch {
    e => return Err("mtls: 客户端私钥无法解析: " + e.to_string())
  }
  if !leaf.spki.holds(key.public()) {
    return Err("mtls: 私钥与证书不匹配")
  }
  Ok({ chain, key, })
}

///|
/// 从文件读取客户端证书链与私钥。读不到文件、内容不是 PEM、私钥与证书
/// 不匹配，都以 `Err` 返回，不会带着半套凭据进入握手。
pub async fn ClientIdentity::load(
  cert_file : String,
  key_file : String,
) -> Result[ClientIdentity, String] {
  let cert_pem = @fs.read_text(cert_file) catch {
    e => return Err("mtls: 读取客户端证书失败: " + @debug.to_string(e))
  }
  let key_pem = @fs.read_text(key_file) catch {
    e => return Err("mtls: 读取客户端私钥失败: " + @debug.to_string(e))
  }
  ClientIdentity::from_pem(cert_pem, key_pem)
}

///|
/// 握手轮数上限。TLS 1.3 的客户端握手在一个来回内就能完成，这里留出
/// 余量；超过上限说明对端在无意义地翻包，不该无限等下去。
const MAX_HANDSHAKE_ROUNDS : Int32 = 32

///|
/// 已完成的 mTLS 连接。持有 sans-IO TLS 状态机、底层 socket，以及一段
/// 明文字节缓冲：`read_some(max)` 要按 max 截断，多读到的字节留在本地。
pub struct MtlsConn {
  tcp : @socket.Tcp
  conn : @tls.Conn
  mut pending : Array[Int32]
  mut offset : Int32
  mut closed : Bool
}

///|
/// 握手失败时的错误文本前缀。探针与 harness 靠它区分「TLS 拒绝」和
/// 「连不上 broker」——后者是环境问题，不能算证书校验的证据。
fn handshake_failed(what : String) -> String {
  "mtls: 握手失败: " + what
}

///|
/// 把状态机攒下的出站字节全部写进 socket。
async fn flush_out(tcp : @socket.Tcp, conn : @tls.Conn) -> Result[Unit, String] {
  let out = conn.take()
  if out.length() == 0 {
    return Ok(())
  }
  tcp.write(out) catch {
    e => return Err(handshake_failed("write: " + @debug.to_string(e)))
  }
  Ok(())
}

///|
/// 完成 TCP 连接 + TLS 握手 + broker 证书校验 + 客户端证书出示。
///
/// 任何一步失败都返回 `Err`，不会回落到明文，也不会回落到「不校验」。
pub async fn connect_mtls(config : MtlsConfig) -> Result[MtlsConn, String] {
  // 受信根：给了 ca_file 就用它，否则用空集合。空集合意味着拒绝一切
  // broker 证书——比「不校验」安全，也比静默降级可预期。
  let roots = match config.ca_file {
    Some(path) => {
      let text = @fs.read_text(path) catch {
        e => return Err("mtls: 读取 CA 失败: " + @debug.to_string(e))
      }
      @x509.Roots::pem(text) catch {
        e => return Err("mtls: CA 无法解析: " + e.to_string())
      }
    }
    None =>
      @x509.Roots::new() catch {
        e => return Err("mtls: CA 无法解析: " + e.to_string())
      }
  }
  // 客户端身份：只配了证书或只配了私钥都是配置错误，直接拒绝，不要
  // 带着半套凭据握手。
  let identity = match (config.cert_file, config.key_file) {
    (Some(cert), Some(key)) =>
      match ClientIdentity::load(cert, key) {
        Ok(id) => Some(id)
        Err(e) => return Err(e)
      }
    (None, None) => None
    _ => return Err("mtls: 客户端证书与私钥必须成对配置")
  }
  let client_config = match identity {
    Some(id) => @tls.Client::new(roots, cert=id.chain, cert_key=id.key)
    None => @tls.Client::new(roots)
  }
  let tcp = @socket.Tcp::connect_to_host(
    config.host,
    port=config.port.to_uint16(),
  ) catch {
    e => return Err("mtls: 连接失败: " + @debug.to_string(e))
  }
  let conn = @tls.Conn::client(
    client_config,
    config.host,
    rand=fn(n) {
      @moonseed.bytes(n, @system.source) catch {
        // 熵源不可用时不退化成全零随机数：那会让握手看起来成功，
        // 实际密钥可预测。宁可当场终止。
        _ => abort("mtls: 系统熵源不可用")
      }
    },
    now=@async.now() / 1000L,
  ) catch {
    @alert.Alert(kind~, ..) => {
      tcp.close()
      return Err(handshake_failed(kind.name()))
    }
  }
  // ClientHello 已经在 outbox 里，先发出去。
  match flush_out(tcp, conn) {
    Err(e) => {
      tcp.close()
      return Err(e)
    }
    Ok(_) => ()
  }
  let mut rounds = 0
  while !conn.is_connected() {
    if rounds >= MAX_HANDSHAKE_ROUNDS {
      tcp.close()
      return Err(handshake_failed("轮数超过上限"))
    }
    rounds = rounds + 1
    let incoming = tcp.read() catch {
      e => {
        tcp.close()
        return Err(handshake_failed("read: " + @debug.to_string(e)))
      }
    }
    match incoming {
      None => {
        tcp.close()
        return Err(handshake_failed("对端在握手中关闭连接"))
      }
      Some(bytes) =>
        if bytes.length() > 0 {
          conn.receive(bytes) catch {
            @alert.Alert(kind~, ..) => {
              // 对端已经给出了原因（例如 unknown_ca / certificate_required），
              // 把它记进错误文本；探针据此区分两条失败路径。
              let reason = kind.name()
              let _ = flush_out(tcp, conn)
              tcp.close()
              return Err(handshake_failed(reason))
            }
          }
        }
    }
    match flush_out(tcp, conn) {
      Err(e) => {
        tcp.close()
        return Err(e)
      }
      Ok(_) => ()
    }
  }
  Ok({ tcp, conn, pending: [], offset: 0, closed: false, })
}

///|
/// 协商出的 TLS 版本，形如 `TLSv1.3`。握手未完成或对端未协商时返回
/// `unknown`。
pub fn MtlsConn::tls_version(self : MtlsConn) -> String {
  match self.conn.version() {
    Some(@tls.Tls13) => "TLSv1.3"
    Some(@tls.Tls12) => "TLSv1.2"
    Some(@tls.Tls11) => "TLSv1.1"
    Some(@tls.Tls10) => "TLSv1.0"
    None => "unknown"
  }
}

///|
/// 写入明文字节，由 TLS 记录层加密后发出。字节取值范围 0-255，与
/// `transport.TcpClient::write` 的接缝一致。
pub async fn MtlsConn::write(
  self : MtlsConn,
  bytes : Array[Int32],
) -> Result[Unit, String] {
  if self.closed {
    return Err("mtls: 连接已关闭")
  }
  self.conn.write(Bytes::from_array(bytes.map(b => b.to_byte()))) catch {
    @alert.Alert(kind~, ..) => return Err("mtls: 写入失败: " + kind.name())
  }
  let out = self.conn.take()
  if out.length() == 0 {
    return Ok(())
  }
  self.tcp.write(out) catch {
    e => return Err("mtls: 写入失败: " + @debug.to_string(e))
  }
  Ok(())
}

///|
/// 读取至多 max 个明文字节。对端关闭时返回空数组，不报错——与
/// `TcpClient::read_some` / `TlsConn::read_some` 的行为对齐。
pub async fn MtlsConn::read_some(
  self : MtlsConn,
  max : Int32,
) -> Result[Array[Int32], String] {
  if max <= 0 {
    return Ok([])
  }
  if self.offset >= self.pending.length() {
    // 先把状态机里已经解出的明文取干净。
    let plain = self.conn.read()
    if plain.length() > 0 {
      self.pending = plain.to_array().map(b => b.to_int())
      self.offset = 0
    } else {
      if self.closed || self.conn.is_closed() {
        return Ok([])
      }
      let incoming = self.tcp.read() catch {
        e => return Err("mtls: 读取失败: " + @debug.to_string(e))
      }
      match incoming {
        None => {
          self.closed = true
          return Ok([])
        }
        Some(bytes) => {
          if bytes.length() > 0 {
            self.conn.receive(bytes) catch {
              @alert.Alert(kind~, ..) =>
                return Err("mtls: 读取失败: " + kind.name())
            }
          }
          let more = self.conn.read()
          if more.length() == 0 {
            return Ok([])
          }
          self.pending = more.to_array().map(b => b.to_int())
          self.offset = 0
        }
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
pub fn MtlsConn::close(self : MtlsConn) -> Unit {
  if self.closed {
    return
  }
  self.closed = true
  self.conn.close()
  self.tcp.close()
}
