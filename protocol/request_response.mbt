/// MQTT 5.0 请求/响应属性（M5.3 第六段）。
///
/// 只解释四个请求/响应属性，不引入「5.0 全量属性」：
/// - 0x19 Request Response Information（CONNECT，1 字节 0/1，§3.1.2.11）；
/// - 0x1A Response Information（CONNACK，UTF-8 string，§3.2.2.3）；
/// - 0x08 Response Topic（PUBLISH，UTF-8 string，必须是合法 topic name，
///   不得含通配符 `+`/`#`，§3.3.2.3）；
/// - 0x09 Correlation Data（PUBLISH，binary data，§3.3.2.3）。
///
/// 0x08/0x09 的常量复用 `will_properties.mbt` 里既有定义（同一套属性标识符，
/// Will Properties 与 PUBLISH Properties 共用）。各属性解码器只接受自己那一个
/// 属性 id，遇到重复、截断、越界、非法 UTF-8/NUL、通配符或未知 id 均返回精确
/// 错误文本（点名字节数与原因），不猜测其余属性的长度。

///|
/// Request Response Information 的属性标识符（MQTT 5.0 §2.2.2.2）。
pub const REQUEST_RESPONSE_INFORMATION_ID : Int32 = 0x19

///|
/// Response Information 的属性标识符（MQTT 5.0 §2.2.2.2）。
pub const RESPONSE_INFORMATION_ID : Int32 = 0x1A

///|
/// 编码 Request Response Information 属性的原始字节（不含 Properties Length 前缀）：
/// `0x19` + 1 字节值。值只能是 0（不请求响应信息）或 1（请求响应信息）；
/// 其它值返回精确错误文本，不截断、不回绕。
pub fn encode_request_response_information(
  value : Int32,
) -> Result[Array[Int32], String] {
  if value < 0 || value > 1 {
    return Err(
      "request response information out of range: " +
      value.to_string() +
      " (expected 0..1)",
    )
  }
  Ok([REQUEST_RESPONSE_INFORMATION_ID, value])
}

///|
/// 从 Properties 原始字节里解码 Request Response Information。
///
/// 返回 `Ok(None)` 表示属性缺席；`Ok(Some(v))` 表示存在（0 或 1）。拒绝：
/// - 未知属性 id → `unsupported property id 0xNN in request response information parser`；
/// - 0x19 出现第二次 → `duplicate request response information property`；
/// - 0x19 之后没有值字节 → `request response information truncated: need 1 value byte, got 0`；
/// - 值不在 0..1 → `request response information out of range: N (expected 0..1)`。
pub fn decode_request_response_information(
  props : Array[Int32],
) -> Result[Int32?, String] {
  let mut pos = 0
  let mut value : Int32? = None
  while pos < props.length() {
    let id = props[pos]
    if id != REQUEST_RESPONSE_INFORMATION_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in request response information parser",
      )
    }
    match value {
      Some(_) => return Err("duplicate request response information property")
      None => ()
    }
    let remaining = props.length() - pos - 1
    if remaining < 1 {
      return Err(
        "request response information truncated: need 1 value byte, got " +
        remaining.to_string(),
      )
    }
    let v = props[pos + 1]
    if v < 0 || v > 1 {
      return Err(
        "request response information out of range: " +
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
/// 从完整 5.0 CONNECT 帧里取出并解码 Request Response Information（不含
/// Properties Length 前缀）。要求协议级别为 5；3.1.1 返回 Err。
///
/// 只解析到 CONNECT 可变头 Properties 为止，不解释后续载荷。
pub fn decode_connect_request_response_information(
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
      "connect request response information requires MQTT 5.0 (level 5), got " +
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
  decode_request_response_information(props)
}

///|
/// 编码 Response Information 属性的原始字节（不含 Properties Length 前缀）：
/// `0x1A` + UTF-8 string（2 字节大端长度 + UTF-8 字节）。
/// 超长（>65535 字节）或含 NUL 返回精确错误文本。
pub fn encode_response_information(
  value : String,
) -> Result[Array[Int32], String] {
  match validate_utf8_field(value, "response information") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let writer = ByteWriter::new()
  writer.push_byte(RESPONSE_INFORMATION_ID)
  writer.push_string(value)
  Ok(writer.bytes())
}

///|
/// 从 Properties 原始字节里解码 Response Information。
///
/// 返回 `Ok(None)` 表示缺席；`Ok(Some(s))` 表示存在。拒绝：
/// - 未知属性 id → `unsupported property id 0xNN in response information parser`；
/// - 0x1A 出现第二次 → `duplicate response information property`；
/// - 长度字节不足/值字节不足 → `response information truncated: ...`；
/// - 非法 UTF-8 或含 U+0000 → `response information invalid UTF-8: ...`。
pub fn decode_response_information(
  props : Array[Int32],
) -> Result[String?, String] {
  let mut pos = 0
  let mut value : String? = None
  while pos < props.length() {
    let id = props[pos]
    if id != RESPONSE_INFORMATION_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in response information parser",
      )
    }
    match value {
      Some(_) => return Err("duplicate response information property")
      None => ()
    }
    match read_utf8_field(props, pos + 1, "response information") {
      Err(e) => return Err(e)
      Ok((s, next)) => {
        value = Some(s)
        pos = next
      }
    }
  }
  Ok(value)
}

///|
/// 编码 Response Topic 属性的原始字节（不含 Properties Length 前缀）：
/// `0x08` + UTF-8 string。必须是合法 topic name（非空、不含通配符 `+`/`#`、
/// 不含 NUL、长度合规），否则返回精确错误文本。
pub fn encode_response_topic(topic : String) -> Result[Array[Int32], String] {
  match validate_utf8_field(topic, "response topic") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match validate_topic_name(topic) {
    Err(e) => return Err("invalid response topic: " + e)
    Ok(_) => ()
  }
  let writer = ByteWriter::new()
  writer.push_byte(RESPONSE_TOPIC_ID)
  writer.push_string(topic)
  Ok(writer.bytes())
}

///|
/// 从 Properties 原始字节里解码 Response Topic。
///
/// 返回 `Ok(None)` 表示缺席；`Ok(Some(t))` 表示存在。拒绝：
/// - 未知属性 id → `unsupported property id 0xNN in response topic parser`；
/// - 0x08 出现第二次 → `duplicate response topic property`；
/// - 截断 → `response topic truncated: ...`；
/// - 非法 UTF-8 → `response topic invalid UTF-8: ...`；
/// - 非法 topic name（空/通配符/NUL/超长）→ `invalid response topic: ...`。
pub fn decode_response_topic(props : Array[Int32]) -> Result[String?, String] {
  let mut pos = 0
  let mut value : String? = None
  while pos < props.length() {
    let id = props[pos]
    if id != RESPONSE_TOPIC_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in response topic parser",
      )
    }
    match value {
      Some(_) => return Err("duplicate response topic property")
      None => ()
    }
    match read_utf8_field(props, pos + 1, "response topic") {
      Err(e) => return Err(e)
      Ok((s, next)) => {
        match validate_topic_name(s) {
          Err(e) => return Err("invalid response topic: " + e)
          Ok(_) => ()
        }
        value = Some(s)
        pos = next
      }
    }
  }
  Ok(value)
}

///|
/// 编码 Correlation Data 属性的原始字节（不含 Properties Length 前缀）：
/// `0x09` + binary data（2 字节大端长度 + 原始字节）。超过 65535 字节或
/// 字节值不在 0..255 返回精确错误文本。
pub fn encode_correlation_data(
  data : Array[Int32],
) -> Result[Array[Int32], String] {
  if data.length() > 65535 {
    return Err(
      "correlation data too long: " +
      data.length().to_string() +
      " bytes (max 65535)",
    )
  }
  match validate_byte_array(data) {
    Err(e) => return Err("invalid correlation data: " + e)
    Ok(_) => ()
  }
  let writer = ByteWriter::new()
  writer.push_byte(CORRELATION_DATA_ID)
  writer.push_binary(data)
  Ok(writer.bytes())
}

///|
/// 从 Properties 原始字节里解码 Correlation Data。
///
/// 返回 `Ok(None)` 表示缺席；`Ok(Some(bytes))` 表示存在（空二进制也合法）。
/// 拒绝：
/// - 未知属性 id → `unsupported property id 0xNN in correlation data parser`；
/// - 0x09 出现第二次 → `duplicate correlation data property`；
/// - 长度字节/值字节不足 → `correlation data truncated: ...`。
pub fn decode_correlation_data(
  props : Array[Int32],
) -> Result[Array[Int32]?, String] {
  let mut pos = 0
  let mut value : Array[Int32]? = None
  while pos < props.length() {
    let id = props[pos]
    if id != CORRELATION_DATA_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in correlation data parser",
      )
    }
    match value {
      Some(_) => return Err("duplicate correlation data property")
      None => ()
    }
    match read_binary_field(props, pos + 1, "correlation data") {
      Err(e) => return Err(e)
      Ok((raw, next)) => {
        value = Some(raw)
        pos = next
      }
    }
  }
  Ok(value)
}
