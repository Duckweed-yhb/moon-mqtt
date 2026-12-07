///|
/// TLS 传输骨架（握手与加解密后端尚未接入）。
///
/// 现状：native 传输只有 `TcpClient`（普通 TCP，见 `transport.mbt`）。
/// 本模块先固定未来 TLS 适配器的配置结构与字节接缝形状；握手、证书校验
/// 与加解密都未落地，所有连接/读写入口返回未实现错误，不打开 socket。
///
/// 分层决策、后端选型与未做部分见 `docs/TLS_SCOPE.md`。TLS 适配器未来
/// 实现与 `TcpClient` 相同的字节读写接缝，上层 `client.Conn` 不感知底层
/// 是明文 TCP 还是 TLS。

///|
/// TLS 连接配置。字段预留，当前不参与任何握手。
pub struct TlsConfig {
  host : String
  port : Int32
  /// SNI 主机名；留空则回退到 host。
  sni : String
  /// 受信 CA 证书文件路径；留空表示使用系统默认信任库。
  ca_file : String
  /// 客户端证书与私钥路径（双向 TLS）；留空表示不提供客户端证书。
  cert_file : String
  key_file : String
  /// 是否校验对端证书链；默认 true。置 false 仅供本地自测，生产不开放。
  verify : Bool
}

///|
/// 用 host:port 构造默认 TLS 配置：SNI 跟随 host，校验开启，不携带
/// 客户端证书。
pub fn TlsConfig::new(host : String, port : Int32) -> TlsConfig {
  {
    host,
    port,
    sni: host,
    ca_file: "",
    cert_file: "",
    key_file: "",
    verify: true,
  }
}

///|
/// TLS 客户端占位结构。只记录配置，不持有已建立的 TLS 会话句柄。
pub struct TlsClient {
  config : TlsConfig
}

///|
/// 预留连接入口：完成 TCP 连接 + TLS 握手 + 证书校验后返回客户端。
/// 当前骨架只返回未实现错误，不打开 socket，也不分配句柄。
pub fn connect_tls(config : TlsConfig) -> Result[TlsClient, String] {
  let client : TlsClient = { config, }
  let _ = client
  Err("TLS transport skeleton: handshake not implemented")
}

///|
/// 字节接缝占位：与 `TcpClient::write` 同签名。底层后端落地后，该适配器
/// 可被 `client.Conn` 直接接纳，上层协议代码不用改动。
pub fn TlsClient::write(
  self : TlsClient,
  _bytes : Array[Int32],
) -> Result[Unit, String] {
  let _ = self
  Err("TLS transport skeleton: write not implemented")
}

///|
/// 字节接缝占位：与 `TcpClient::read_some` 同签名。
pub fn TlsClient::read_some(
  self : TlsClient,
  _max : Int32,
) -> Result[Array[Int32], String] {
  let _ = self
  Err("TLS transport skeleton: read not implemented")
}

///|
/// 字节接缝占位：与 `TcpClient::wait_read` 同签名。
pub fn TlsClient::wait_read(
  self : TlsClient,
  _timeout_ms : Int32,
) -> Result[Bool, String] {
  let _ = self
  Err("TLS transport skeleton: wait_read not implemented")
}

///|
/// 关闭占位连接。骨架未持有句柄，无可释放资源。
pub fn TlsClient::close(self : TlsClient) -> Unit {
  let _ = self
}
