/// MQTT 5.0 Request Problem Information（属性标识符 0x17）语义（M5.3 第十段）。
///
/// 规范 §3.1.2.11.7：该属性只出现在 CONNECT，类型 Byte，值只能是 0 或 1；
/// 重复出现或值不是 0/1 是 Protocol Error；属性缺席时规范默认值为 1。
///
/// 0 值语义（本文件只写注释与文档口径，不改 3.1.1 路径）：
/// 若 Request Problem Information 为 0，Server MAY 在 CONNACK / DISCONNECT 里返回
/// Reason String 或 User Property，但对 PUBLISH、CONNACK、DISCONNECT 之外的报文
/// MUST NOT 发送 Reason String 或 User Property（[MQTT-3.1.2-29]）；客户端若在
/// 这些报文之外收到 Reason String / User Property，按 §4.13 发送 Reason Code
/// 0x82（Protocol Error）的 DISCONNECT。值 1 时 Server 可在规范允许的任意报文里
/// 返回 Reason String / User Property。
///
/// 本文件只解释这一个属性：遇到未知 id 直接报错并写明该 id，不猜测其长度；
/// 旧的 `encode_connect_at_level` 默认输出与 3.1.1 路径一字节不变。

///|
/// Request Problem Information 的属性标识符（MQTT 5.0 §2.2.2.2）。
pub const REQUEST_PROBLEM_INFORMATION_ID : Int32 = 0x17

///|
/// 属性缺席时的规范默认值（§3.1.2.11.7）：1。
pub fn request_problem_information_default() -> Int32 {
  1
}

///|
/// 把解码结果（含缺席）折算成规范默认值：Some(v) → v，None → 1。
pub fn request_problem_information_effective(value : Int32?) -> Int32 {
  match value {
    Some(v) => v
    None => request_problem_information_default()
  }
}

///|
/// 编码 Request Problem Information 属性的原始字节（不含 Properties Length 前缀）：
/// `0x17` + 1 字节值。值只能是 0 或 1；其它值返回精确错误文本，不截断、不回绕。
pub fn encode_request_problem_information(
  value : Int32,
) -> Result[Array[Int32], String] {
  if value < 0 || value > 1 {
    return Err(
      "request problem information out of range: " +
      value.to_string() +
      " (expected 0..1)",
    )
  }
  Ok([REQUEST_PROBLEM_INFORMATION_ID, value])
}

///|
/// 从 Properties 原始字节里解码 Request Problem Information。
///
/// 返回 `Ok(None)` 表示属性缺席（规范默认 1）；`Ok(Some(v))` 表示存在（0 或 1）。
/// 拒绝：
/// - 未知属性 id → `unsupported property id 0xNN in request problem information parser`；
/// - 0x17 出现第二次 → `duplicate request problem information property`；
/// - 0x17 之后没有值字节 → `request problem information truncated: need 1 value byte, got 0`；
/// - 值不在 0..1 → `request problem information out of range: N (expected 0..1)`。
pub fn decode_request_problem_information(
  props : Array[Int32],
) -> Result[Int32?, String] {
  let mut pos = 0
  let mut value : Int32? = None
  while pos < props.length() {
    let id = props[pos]
    if id != REQUEST_PROBLEM_INFORMATION_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in request problem information parser",
      )
    }
    match value {
      Some(_) => return Err("duplicate request problem information property")
      None => ()
    }
    let remaining = props.length() - pos - 1
    if remaining < 1 {
      return Err(
        "request problem information truncated: need 1 value byte, got " +
        remaining.to_string(),
      )
    }
    let v = props[pos + 1]
    if v < 0 || v > 1 {
      return Err(
        "request problem information out of range: " +
        v.to_string() +
        " (expected 0..1)",
      )
    }
    value = Some(v)
    pos = pos + 2
  }
  Ok(value)
}

///|
/// 从完整 5.0 CONNECT 帧里取出并解码 Request Problem Information（不含
/// Properties Length 前缀）。要求协议级别为 5；3.1.1 返回 Err。
///
/// 只解析到 CONNECT 可变头 Properties 为止，不解释后续载荷。
pub fn decode_connect_request_problem_information(
  data : Array[Int32],
) -> Result[Int32?, String] {
  if data.length() < 2 {
    return Err("connect too short")
  }
  if data[0] != 0x10 {
    return Err("not a connect")
  }
  let (rlen, body_start) = match decode_remaining_length(data, 1) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let end = body_start + rlen
  if end > data.length() {
    return Err("connect length exceeds data")
  }
  let reader = ByteReader::new(data)
  let (proto, pos1) = match reader.read_string(body_start) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  if proto != "MQTT" {
    return Err("connect protocol name must be MQTT")
  }
  let (level, pos2) = match reader.read_byte(pos1) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  if level != MQTT_5_LEVEL {
    return Err(
      "connect request problem information requires MQTT 5.0 (level 5), got " +
      level.to_string(),
    )
  }
  let (_flags, pos3) = match reader.read_byte(pos2) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let (_keep_alive, pos4) = match reader.read_u16(pos3) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let (props, _pos5) = match skip_properties(data, pos4) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  decode_request_problem_information(props)
}
