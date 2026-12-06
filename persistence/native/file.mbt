///|
/// 原子保存会话快照。
///
/// 内容先写到同目录的 `<path>.tmp` 并以 Full 模式同步，再用 rename 替换
/// 正式文件。进程若在 rename 前退出，旧正式快照保持完整；下次保存会覆盖
/// 遗留临时文件。调用方应为不同客户端使用不同 path。
pub async fn save_atomic(
  path : String,
  snapshot : @core.ClientSessionSnapshot,
) -> Unit {
  let temporary = path + ".tmp"
  let text = @persistence.encode_json(snapshot)
  @fs.write_text(temporary, text, sync=Full)
  @fs.rename(temporary, path, replace=true)
}

///|
/// 从文件读取并解码快照。I/O 错误由 async fs 抛出；内容错误以 `Err` 返回，
/// 供应用隔离坏文件并建立新会话。
pub async fn load(path : String) -> Result[@core.ClientSessionSnapshot, String] {
  let text = @fs.read_text(path)
  return @persistence.decode_json(text)
}

///|
/// 从原子快照直接恢复一个可继续重连的客户端核心。
///
/// 该入口把文件解码与 MQTT 会话语义校验合并为一次原子恢复：只有 JSON
/// 格式、packet-id、在途 QoS 状态和订阅记录全部有效时才返回客户端，避免应用
/// 忘记调用 `ClientCore::restore_session` 而误用未经校验的快照。
pub async fn load_client(
  path : String,
  connect : @protocol.ConnectPacket,
) -> Result[@core.ClientCore, String] {
  let snapshot = match load(path) {
    Err(e) => return Err(e)
    Ok(value) => value
  }
  @core.ClientCore::restore_session(connect, snapshot)
}
