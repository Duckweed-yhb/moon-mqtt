///|
/// TLS 骨架回归：占位入口必须明确返回「未实现」，不能假装握手成功；
/// 默认配置的 SNI 与校验开关要符合预留语义。

///|
test "tls connect returns not implemented" {
  let config : TlsConfig = TlsConfig::new("example.com", 8883)
  match connect_tls(config) {
    Ok(_) => fail("skeleton must not establish a TLS session")
    Err(e) => assert_true(e.contains("handshake not implemented"))
  }
}

///|
test "tls config defaults follow reserve semantics" {
  let config : TlsConfig = TlsConfig::new("example.com", 8883)
  assert_eq(config.sni, "example.com")
  assert_true(config.verify)
  assert_eq(config.ca_file, "")
  assert_eq(config.cert_file, "")
  assert_eq(config.key_file, "")
}

///|
test "tls byte seams return not implemented" {
  let client : TlsClient = { config: TlsConfig::new("example.com", 8883), }
  match client.write([1]) {
    Ok(_) => fail("skeleton write must fail")
    Err(e) => assert_true(e.contains("write not implemented"))
  }
  match client.read_some(4) {
    Ok(_) => fail("skeleton read must fail")
    Err(e) => assert_true(e.contains("read not implemented"))
  }
  match client.wait_read(0) {
    Ok(_) => fail("skeleton wait_read must fail")
    Err(e) => assert_true(e.contains("wait_read not implemented"))
  }
  client.close()
}
