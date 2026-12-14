///|
/// CLI 的传输方式。默认 `PlainText`；`--tls` / `--mtls` 分别切到单向与双向 TLS。
///
/// 这个枚举是「不静默回落明文」的结构保证：`mode` 一旦不是 `PlainText`，
/// 连接只走 `run_tls_*`，那条路径上没有第二条到 `@client.connect` 的边。
enum TlsMode {
  PlainText
  Tls
  MutualTls
}

///|
/// 命令行里的 TLS 参数。只来自 argv，不读环境变量、不读配置文件。
struct TlsOptions {
  mode : TlsMode
  ca_file : String?
  cert_file : String?
  key_file : String?
  sni : String?
}

///|
fn plain_tls_options() -> TlsOptions {
  {
    mode: PlainText,
    ca_file: None,
    cert_file: None,
    key_file: None,
    sni: None,
  }
}

///|
/// 是否要走 TLS（单向或双向）。子命令用这个判定分派到 `run_tls_*`。
fn TlsOptions::is_tls(self : TlsOptions) -> Bool {
  match self.mode {
    PlainText => false
    _ => true
  }
}

///|
fn tls_flag_takes_value(flag : String) -> Bool {
  flag == "--ca" || flag == "--cert" || flag == "--key" || flag == "--sni"
}

///|
fn tls_flag(flag : String) -> Bool {
  flag == "--tls" || flag == "--mtls" || tls_flag_takes_value(flag)
}

///|
/// 从 `start` 起收集 TLS 开关并做前置校验。非 TLS 开关在这里一律跳过，
/// 由各子命令自己的循环负责拒绝未知开关。
///
/// 只做「结构」校验（互斥、成对、非空）；文件是否存在由
/// `verify_tls_material` 负责，这样纯解析部分可以离开文件系统单测。
fn parse_tls_options(
  args : Array[String],
  start : Int32,
) -> Result[TlsOptions, String] {
  let mut one_way = false
  let mut mutual = false
  let mut ca : String? = None
  let mut cert : String? = None
  let mut key : String? = None
  let mut sni : String? = None
  let mut i = start
  while i < args.length() {
    let flag = args[i]
    if flag == "--tls" {
      if one_way {
        return Err("duplicate flag --tls")
      }
      one_way = true
      i += 1
    } else if flag == "--mtls" {
      if mutual {
        return Err("duplicate flag --mtls")
      }
      mutual = true
      i += 1
    } else if tls_flag_takes_value(flag) {
      if i + 1 >= args.length() {
        return Err(flag + " requires a path")
      }
      let value = args[i + 1]
      if value.is_empty() {
        return Err(flag + " requires a non-empty value")
      }
      match flag {
        "--ca" =>
          if ca is Some(_) {
            return Err("duplicate flag --ca")
          } else {
            ca = Some(value)
          }
        "--cert" =>
          if cert is Some(_) {
            return Err("duplicate flag --cert")
          } else {
            cert = Some(value)
          }
        "--key" =>
          if key is Some(_) {
            return Err("duplicate flag --key")
          } else {
            key = Some(value)
          }
        _ =>
          if sni is Some(_) {
            return Err("duplicate flag --sni")
          } else {
            sni = Some(value)
          }
      }
      i += 2
    } else {
      i += 1
    }
  }
  if one_way && mutual {
    return Err("--tls and --mtls are mutually exclusive")
  }
  if !one_way && !mutual {
    if ca is Some(_) || cert is Some(_) || key is Some(_) || sni is Some(_) {
      return Err("--ca / --cert / --key / --sni require --tls or --mtls")
    }
    return Ok(plain_tls_options())
  }
  match (cert, key) {
    (Some(_), Some(_)) => ()
    (None, None) => ()
    (Some(_), None) => return Err("--cert requires --key")
    (None, Some(_)) => return Err("--key requires --cert")
  }
  if one_way {
    if cert is Some(_) || key is Some(_) {
      return Err("--cert / --key require --mtls")
    }
    return Ok({ mode: Tls, ca_file: ca, cert_file: None, key_file: None, sni, })
  }
  if cert is None {
    return Err("--mtls requires --cert and --key")
  }
  Ok({ mode: MutualTls, ca_file: ca, cert_file: cert, key_file: key, sni, })
}

///|
/// 文件存在性校验。缺文件在这里就报错，不把「读不到 CA」留到握手阶段
/// 变成一条含糊的连接失败。
async fn verify_tls_material(opts : TlsOptions) -> Result[Unit, String] {
  match opts.mode {
    PlainText => Ok(())
    _ => {
      match opts.ca_file {
        Some(path) =>
          if !(@afs.exists(path) catch { _ => false }) {
            return Err("TLS CA file not found: " + path)
          }
        None => ()
      }
      match opts.cert_file {
        Some(path) =>
          if !(@afs.exists(path) catch { _ => false }) {
            return Err("TLS client certificate not found: " + path)
          }
        None => ()
      }
      match opts.key_file {
        Some(path) =>
          if !(@afs.exists(path) catch { _ => false }) {
            return Err("TLS client key not found: " + path)
          }
        None => ()
      }
      Ok(())
    }
  }
}
