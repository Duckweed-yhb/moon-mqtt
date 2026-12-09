///|
/// TLS 配置语义白盒回归。
///
/// 这里只测纯计算部分：默认值、三个 builder 的覆盖语义，以及配置到
/// 工具链信任根策略的映射。真实握手与证书校验的正负路径需要本地
/// broker，放在 `examples/tls-probe`，由 `scripts/tls/run_tls_probe.py`
/// 拉起 broker 后执行，不进 `moon test`（CI 的 test 作业没有 broker）。

///|
test "tls config defaults: sni follows host, system root, verify on" {
  let config = TlsConfig::new("broker.example.com", 8883)
  assert_eq(config.host, "broker.example.com")
  assert_eq(config.port, 8883)
  assert_eq(config.sni, None)
  assert_eq(config.ca_file, None)
  assert_true(config.verify)
}

///|
test "tls config builders override only their own field" {
  let base = TlsConfig::new("localhost", 8883)
  let with_ca = base.with_ca("scripts/tls/generated/ca.pem")
  assert_eq(with_ca.ca_file, Some("scripts/tls/generated/ca.pem"))
  assert_eq(with_ca.sni, None)
  assert_true(with_ca.verify)
  let with_sni = base.with_sni("other.example")
  assert_eq(with_sni.sni, Some("other.example"))
  assert_eq(with_sni.ca_file, None)
  let no_verify = base.without_verification()
  assert_false(no_verify.verify)
  assert_eq(no_verify.ca_file, None)
}

///|
test "tls trust mapping: verify off wins over ca file" {
  // 关掉校验时显式走 NoVerification，不能因为同时给了 CA 就变成校验模式。
  let config = TlsConfig::new("localhost", 8883)
    .with_ca("scripts/tls/generated/ca.pem")
    .without_verification()
  match config.trusted_root() {
    @mtls.NoVerification => ()
    _ => fail("verify=false must map to NoVerification")
  }
}

///|
test "tls trust mapping: ca file and system root" {
  let custom = TlsConfig::new("localhost", 8883).with_ca("ca.pem")
  match custom.trusted_root() {
    @mtls.CustomPemFile(path) => assert_eq(path, "ca.pem")
    _ => fail("ca_file must map to CustomPemFile")
  }
  let system = TlsConfig::new("localhost", 8883)
  match system.trusted_root() {
    @mtls.SystemRoot => ()
    _ => fail("no ca_file must map to SystemRoot")
  }
}
