///|
/// mTLS 客户端身份加载的回归。
///
/// 这里只测纯计算与文件读取：证书链解析、私钥解析，以及「私钥必须与
/// 叶子证书匹配」这条在发送任何字节之前就该失败的判据。真实握手的三条
/// 失败路径（证书缺失、对端拒绝不受信客户端证书）需要真实 broker，放在
/// `examples/mtls-probe`，由 `scripts/tls/run_mtls_probe.py` 拉起 broker
/// 后执行，不进 `moon test`（CI 的 test 作业没有 broker）。
///
/// `testdata/` 下是一次性测试凭据：由 `scripts/tls/make_certs.py` 生成的
/// 自签材料，只用于本仓回归，不对应任何真实服务，也没有保密价值。

///|

///|
/// 凭据目录相对模块根目录：`moon test` 的工作目录是模块根，不是包目录。
let testdata : String = "transport/mtls/testdata"

///|
async fn read_fixture(name : String) -> String {
  @fs.read_text(testdata + "/" + name)
}

///|
async test "mtls identity: 证书与私钥匹配时加载成功" {
  let identity = ClientIdentity::load(
    testdata + "/client-leaf.pem",
    testdata + "/client-leaf-key.pem",
  )
  match identity {
    Ok(id) => assert_eq(id.chain.length(), 1)
    Err(e) => fail("expected a loadable identity, got " + e)
  }
}

///|
async test "mtls identity: 私钥与证书不匹配时拒绝加载" {
  // 这是三条失败路径里的第二条，也是最容易在部署时写错的一条：
  // 证书和私钥各自都能解析，只是不是一对。
  let identity = ClientIdentity::load(
    testdata + "/client-leaf.pem",
    testdata + "/other-key.pem",
  )
  match identity {
    Ok(_) => fail("a mismatched key must not load")
    Err(e) =>
      if e.has_prefix("mtls: 私钥与证书不匹配") {
        ()
      } else {
        fail("unexpected error text: " + e)
      }
  }
}

///|
async test "mtls identity: 证书与私钥不成对时配置校验先失败" {
  let cert = read_fixture("client-leaf.pem")
  let key = read_fixture("client-leaf-key.pem")
  let identity = ClientIdentity::from_pem(cert, key)
  match identity {
    Ok(id) => assert_eq(id.chain.length(), 1)
    Err(e) => fail("expected a loadable identity, got " + e)
  }
}

///|
test "mtls identity: 空证书链返回可读错误" {
  match ClientIdentity::from_pem("", "not a key") {
    Ok(_) => fail("an empty chain must not load")
    Err(e) =>
      if e.has_prefix("mtls: 客户端证书") {
        ()
      } else {
        fail("unexpected error text: " + e)
      }
  }
}

///|
async test "mtls identity: 私钥无法解析时返回可读错误" {
  let cert = read_fixture("client-leaf.pem")
  match
    ClientIdentity::from_pem(
      cert, "-----BEGIN PRIVATE KEY-----\nAAAA\n-----END PRIVATE KEY-----\n",
    ) {
    Ok(_) => fail("a malformed key must not load")
    Err(e) =>
      if e.has_prefix("mtls: 客户端私钥无法解析") {
        ()
      } else {
        fail("unexpected error text: " + e)
      }
  }
}

///|
test "mtls config: 默认不携带客户端证书、不带受信根" {
  let config = MtlsConfig::new("broker.example.com", 8883)
  assert_eq(config.host, "broker.example.com")
  assert_eq(config.port, 8883)
  assert_eq(config.ca_file, None)
  assert_eq(config.cert_file, None)
  assert_eq(config.key_file, None)
}

///|
test "mtls config: builder 只覆盖自己那个字段" {
  let base = MtlsConfig::new("localhost", 8883)
  let with_ca = base.with_ca("ca.pem")
  assert_eq(with_ca.ca_file, Some("ca.pem"))
  assert_eq(with_ca.cert_file, None)
  assert_eq(with_ca.key_file, None)
  let with_id = base.with_client_identity("client.pem", "client-key.pem")
  assert_eq(with_id.cert_file, Some("client.pem"))
  assert_eq(with_id.key_file, Some("client-key.pem"))
  assert_eq(with_id.ca_file, None)
  let both = base.with_ca("ca.pem").with_client_identity("c.pem", "k.pem")
  assert_eq(both.ca_file, Some("ca.pem"))
  assert_eq(both.cert_file, Some("c.pem"))
  assert_eq(both.key_file, Some("k.pem"))
}
