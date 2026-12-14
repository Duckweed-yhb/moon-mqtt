///|
/// 参数解析与「不回落明文」的单测。全部只碰 argv 与文件系统，
/// 不连 broker，也不依赖 scripts/tls 生成的证书。

///|
fn parse_or_fail(args : Array[String], start : Int32) -> TlsOptions raise {
  match parse_tls_options(args, start) {
    Ok(value) => value
    Err(reason) => fail("expected Ok, got Err: " + reason)
  }
}

///|
fn rejection(args : Array[String], start : Int32) -> String raise {
  match parse_tls_options(args, start) {
    Ok(_) => fail("expected a rejection, got Ok")
    Err(reason) => reason
  }
}

///|
test "tls: 默认明文，不带任何 TLS 开关" {
  let opts = parse_or_fail(["m", "pub", "h", "1883", "t", "m"], 6)
  assert_true(opts.mode is TlsMode::PlainText)
  assert_true(opts.ca_file is None)
}

///|
test "tls: --tls 加 --ca 解析为单向 TLS" {
  let opts = parse_or_fail(
    ["m", "pub", "h", "8883", "t", "m", "--tls", "--ca", "ca.pem"],
    6,
  )
  assert_true(opts.mode is TlsMode::Tls)
  match opts.ca_file {
    Some(path) => assert_eq(path, "ca.pem")
    None => fail("ca_file is None")
  }
}

///|
test "tls: --mtls 加证书与私钥解析为双向 TLS" {
  let opts = parse_or_fail(
    [
      "m", "sub", "h", "8883", "f", "--mtls", "--cert", "c.pem", "--key", "k.pem",
      "--ca", "ca.pem", "--sni", "broker.example",
    ],
    5,
  )
  assert_true(opts.mode is TlsMode::MutualTls)
  match opts.cert_file {
    Some(v) => assert_eq(v, "c.pem")
    None => fail("cert_file is None")
  }
  match opts.sni {
    Some(v) => assert_eq(v, "broker.example")
    None => fail("sni is None")
  }
}

///|
test "tls: --tls 与 --mtls 同时给是错误" {
  let reason = rejection(
    [
      "m", "pub", "h", "8883", "t", "m", "--tls", "--mtls", "--cert", "c.pem", "--key",
      "k.pem",
    ],
    6,
  )
  assert_true(reason.contains("mutually exclusive"))
}

///|
test "tls: 只给 --cert 不给 --key 是错误" {
  let reason = rejection(
    ["m", "pub", "h", "8883", "t", "m", "--mtls", "--cert", "c.pem"],
    6,
  )
  assert_true(reason.contains("--cert requires --key"))
}

///|
test "tls: 只给 --key 不给 --cert 是错误" {
  let reason = rejection(
    ["m", "pub", "h", "8883", "t", "m", "--mtls", "--key", "k.pem"],
    6,
  )
  assert_true(reason.contains("--key requires --cert"))
}

///|
test "tls: --mtls 不带客户端材料是错误" {
  let reason = rejection(["m", "pub", "h", "8883", "t", "m", "--mtls"], 6)
  assert_true(reason.contains("--mtls requires --cert and --key"))
}

///|
test "tls: 单向 TLS 下给 --cert 是错误" {
  let reason = rejection(
    [
      "m", "pub", "h", "8883", "t", "m", "--tls", "--cert", "c.pem", "--key", "k.pem",
    ],
    6,
  )
  assert_true(reason.contains("--cert / --key require --mtls"))
}

///|
test "tls: 没有 TLS 模式却给 --ca 是错误" {
  let reason = rejection(
    ["m", "pub", "h", "1883", "t", "m", "--ca", "ca.pem"],
    6,
  )
  assert_true(reason.contains("require --tls or --mtls"))
}

///|
test "tls: 重复 --tls 是错误" {
  let reason = rejection(
    ["m", "pub", "h", "8883", "t", "m", "--tls", "--tls"],
    6,
  )
  assert_true(reason.contains("duplicate flag --tls"))
}

///|
test "tls: --ca 缺路径是错误" {
  let reason = rejection(
    ["m", "pub", "h", "8883", "t", "m", "--tls", "--ca"],
    6,
  )
  assert_true(reason.contains("requires a path"))
}

///|
async test "tls: 证书路径不存在时报错，且不去连 broker" {
  let opts = parse_or_fail(
    ["m", "pub", "h", "8883", "t", "m", "--tls", "--ca", "no/such/ca.pem"],
    6,
  )
  match verify_tls_material(opts) {
    Ok(_) => fail("missing CA file must be rejected")
    Err(reason) => assert_true(reason.contains("TLS CA file not found"))
  }
}

///|
async test "tls: 客户端证书缺失时报错" {
  let opts = parse_or_fail(
    [
      "m", "pub", "h", "8883", "t", "m", "--mtls", "--cert", "no/such/client.pem",
      "--key", "no/such/client-key.pem",
    ],
    6,
  )
  match verify_tls_material(opts) {
    Ok(_) => fail("missing client certificate must be rejected")
    Err(reason) =>
      assert_true(reason.contains("TLS client certificate not found"))
  }
}

///|
async test "tls: 存在的文件通过校验" {
  // 仓库根下的 moon.mod 一定存在；校验只做存在性，不解析内容。
  let opts = parse_or_fail(
    ["m", "pub", "h", "8883", "t", "m", "--tls", "--ca", "moon.mod"],
    6,
  )
  match verify_tls_material(opts) {
    Ok(_) => ()
    Err(reason) => fail("existing file rejected: " + reason)
  }
}

///|
async test "tls: 握手失败只返回 Err，不回落明文" {
  // 127.0.0.1:1 上没有 TLS 服务端。正确行为是拿到带 `tls: ` 前缀的 Err：
  // 如果存在「握手失败退回明文」的分支，这里会变成一次明文连接尝试
  // （连接被拒绝，返回的就不是 tls: 前缀，或干脆挂到超时）。
  let opts = parse_or_fail(["m", "pub", "h", "1", "t", "m", "--tls"], 6)
  let outcome = @async.with_timeout_opt(5000, () => {
    open_link(opts, "127.0.0.1", 1)
  })
  match outcome {
    None => fail("TLS connect did not settle within 5s")
    Some(Err(reason)) => assert_true(reason.has_prefix("tls: "))
    Some(Ok(_)) => fail("TLS connect to 127.0.0.1:1 unexpectedly succeeded")
  }
}
