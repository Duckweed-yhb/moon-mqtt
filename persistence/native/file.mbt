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
/// 快照文件不存在时返回 `None`；存在则解码并做 JSON 层校验。
///
/// 供阻塞式客户端/CLI 区分「首次启动」与「从落盘会话恢复」：坏文件仍以
/// `Err` 返回，不会被静默当成新会话。
pub async fn load_if_exists(
  path : String,
) -> Result[@core.ClientSessionSnapshot?, String] {
  if !@fs.exists(path) {
    return Ok(None)
  }
  match load(path) {
    Ok(snapshot) => Ok(Some(snapshot))
    Err(e) => Err(e)
  }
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

///|
/// 启动时恢复已有会话；快照文件不存在时创建全新客户端。
///
/// 返回值中的 `Bool` 为 `true` 表示成功恢复了持久会话，为 `false` 表示首次
/// 启动。只有“文件不存在”会回退为新会话；文件存在但内容损坏时仍返回错误，
/// 防止静默丢弃尚未完成的 QoS 1/2 交付状态。
pub async fn load_or_new(
  path : String,
  connect : @protocol.ConnectPacket,
) -> Result[(@core.ClientCore, Bool), String] {
  if !@fs.exists(path) {
    return Ok((@core.ClientCore::new(connect), false))
  }
  match load_client(path, connect) {
    Err(e) => Err(e)
    Ok(client) => Ok((client, true))
  }
}
