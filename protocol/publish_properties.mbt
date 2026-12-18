/// MQTT 5.0 PUBLISH 属性：Payload Format Indicator（0x01）、Content Type（0x03）、
/// User Property（0x26）（M5.3 第七段，0.7.9）。
///
/// 条款与错误条件按 MQTT 5.0 规范原文（OASIS Standard，2026-12-18 取回核对）：
/// - §3.3.2.3.2 Payload Format Indicator（0x01）：1 字节，取值只有 0（载荷为未
///   指定字节，等同不发该属性）与 1（载荷是 UTF-8 编码字符数据）；其它取值不是
///   合法值，按协议错误拒绝（同 §3.1.3.2.2 对重复 0x01 的 Protocol Error 口径）。
///   [MQTT-3.3.2-4] 服务端转发时 MUST 原样带出该属性；接收端 MAY 校验载荷格式。
/// - §3.3.2.3.9 Content Type（0x03）：UTF-8 Encoded String（须符合 §1.5.4
///   [MQTT-3.3.2-19]）；同一 PUBLISH 中出现多次是 Protocol Error；[MQTT-3.3.2-20]
///   服务端转发时 MUST 原样带出。
/// - §3.3.2.3.7 User Property（0x26）：UTF-8 String Pair，允许出现多次且同名可重复，
///   顺序必须保留；[MQTT-3.3.2-17] 服务端 MUST 原样转发全部 User Property，
///   [MQTT-3.3.2-18] 服务端 MUST 保持转发顺序。
///
/// 本文件只解释这三个属性，不引入「5.0 全量属性」。单属性解析器只接受自身 id，
/// 遇到未知 id 明确报错、不猜长度；0x01/0x03/0x26 的常量复用
/// `will_properties.mbt` 里既有定义（Will Properties 与 PUBLISH Properties 共享属性 id）。

///|
/// 检查 Payload Format Indicator 取值（0 或 1），越界返回精确错误文本。
fn check_payload_format_indicator(value : Int32) -> Result[Unit, String] {
  if value < 0 || value > 1 {
    return Err(
      "payload format indicator out of range: " +
      value.to_string() +
      " (expected 0..1)",
    )
  }
  Ok(())
}

///|
/// 编码 Payload Format Indicator 属性的原始字节（不含 Properties Length 前缀）：
/// `0x01` + 1 字节值（0 或 1）。
pub fn encode_payload_format_indicator(
  value : Int32,
) -> Result[Array[Int32], String] {
  match check_payload_format_indicator(value) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  Ok([PAYLOAD_FORMAT_INDICATOR_ID, value])
}

///|
/// 从 `start` 读一个 Payload Format Indicator 值（1 字节，0/1），返回 (值, 下一位置)。
fn read_payload_format_indicator_value(
  data : Array[Int32],
  start : Int32,
) -> Result[(Int32, Int32), String] {
  let remaining = data.length() - start
  if remaining < 1 {
    return Err(
      "payload format indicator truncated: need 1 value byte, got " +
      remaining.to_string(),
    )
  }
  let v = data[start]
  match check_payload_format_indicator(v) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  Ok((v, start + 1))
}

///|
/// 从 Properties 原始字节里解码 Payload Format Indicator（PUBLISH 属性段）。
///
/// 返回 `Ok(None)` 表示缺席；`Ok(Some(v))` 表示存在（0 或 1）。拒绝：
/// - 未知属性 id → `unsupported property id 0xNN in payload format indicator parser`；
/// - 0x01 出现第二次 → `duplicate payload format indicator property`；
/// - 0x01 之后没有值字节 → `payload format indicator truncated: need 1 value byte, got 0`；
/// - 值不在 0..1 → `payload format indicator out of range: N (expected 0..1)`。
pub fn decode_payload_format_indicator(
  props : Array[Int32],
) -> Result[Int32?, String] {
  let mut pos = 0
  let mut value : Int32? = None
  while pos < props.length() {
    let id = props[pos]
    if id != PAYLOAD_FORMAT_INDICATOR_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in payload format indicator parser",
      )
    }
    match value {
      Some(_) => return Err("duplicate payload format indicator property")
      None => ()
    }
    let (v, next) = match read_payload_format_indicator_value(props, pos + 1) {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    value = Some(v)
    pos = next
  }
  Ok(value)
}

///|
/// 编码 Content Type 属性的原始字节（不含 Properties Length 前缀）：
/// `0x03` + UTF-8 string（2 字节大端长度 + UTF-8 字节）。超过 65535 字节或含
/// NUL 返回精确错误文本（§1.5.4 / [MQTT-3.3.2-19]）。
pub fn encode_content_type(value : String) -> Result[Array[Int32], String] {
  match validate_utf8_field(value, "content type") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let writer = ByteWriter::new()
  writer.push_byte(CONTENT_TYPE_ID)
  writer.push_string(value)
  Ok(writer.bytes())
}

///|
/// 从 `start` 读一个 Content Type（UTF-8 string），错误文本带字段名。
fn read_content_type_value(
  data : Array[Int32],
  start : Int32,
) -> Result[(String, Int32), String] {
  read_utf8_field(data, start, "content type")
}

///|
/// 从 Properties 原始字节里解码 Content Type（PUBLISH 属性段）。
///
/// 返回 `Ok(None)` 表示缺席；`Ok(Some(s))` 表示存在（可为空字符串）。拒绝：
/// - 未知属性 id → `unsupported property id 0xNN in content type parser`；
/// - 0x03 出现第二次 → `duplicate content type property`；
/// - 截断 → `content type truncated: ...`；
/// - 非法 UTF-8 或含 U+0000 → `content type invalid UTF-8: ...`。
pub fn decode_content_type(props : Array[Int32]) -> Result[String?, String] {
  let mut pos = 0
  let mut value : String? = None
  while pos < props.length() {
    let id = props[pos]
    if id != CONTENT_TYPE_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in content type parser",
      )
    }
    match value {
      Some(_) => return Err("duplicate content type property")
      None => ()
    }
    let (s, next) = match read_content_type_value(props, pos + 1) {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    value = Some(s)
    pos = next
  }
  Ok(value)
}

///|
/// 编码一条 User Property 的原始字节（不含 Properties Length 前缀）：
/// `0x26` + UTF-8 string name + UTF-8 string value。name/value 均须符合 §1.5.4
/// （不超过 65535 字节、不含 NUL）；非法值返回精确错误文本。
pub fn encode_user_property(
  name : String,
  value : String,
) -> Result[Array[Int32], String] {
  match validate_utf8_field(name, "user property name") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match validate_utf8_field(value, "user property value") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let writer = ByteWriter::new()
  writer.push_byte(USER_PROPERTY_ID)
  writer.push_string(name)
  writer.push_string(value)
  Ok(writer.bytes())
}

///|
/// 从 `start` 读一条 User Property（UTF-8 string pair），返回 ((name, value), 下一位置)。
fn read_user_property_value(
  data : Array[Int32],
  start : Int32,
) -> Result[((String, String), Int32), String] {
  match read_utf8_field(data, start, "user property name") {
    Err(e) => Err(e)
    Ok((name, next1)) =>
      match read_utf8_field(data, next1, "user property value") {
        Err(e) => Err(e)
        Ok((value, next2)) => Ok(((name, value), next2))
      }
  }
}

///|
/// 从 Properties 原始字节里解码全部 User Property（PUBLISH 属性段，0x26 可重复）。
///
/// 返回按线上出现顺序排列的 `(name, value)` 数组；同名可重复且保留相对顺序
/// （§3.3.2.3.7）。拒绝未知属性 id（`unsupported property id 0xNN in user property parser`）、
/// 截断（`user property name/value truncated: ...`）与非法 UTF-8/NUL。
pub fn decode_user_properties(
  props : Array[Int32],
) -> Result[Array[(String, String)], String] {
  let out : Array[(String, String)] = []
  let mut pos = 0
  while pos < props.length() {
    let id = props[pos]
    if id != USER_PROPERTY_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in user property parser",
      )
    }
    let (pair, next) = match read_user_property_value(props, pos + 1) {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    out.push(pair)
    pos = next
  }
  Ok(out)
}

///|
/// 解码 PUBLISH Properties 子集时的内部结果（M5.3 第三、五、六、七、八段）。
priv struct PublishPropertiesSubset {
  message_expiry_interval : UInt32
  subscription_identifiers : Array[Int32]
  response_topic : String?
  correlation_data : Array[Int32]?
  payload_format_indicator : Int32?
  content_type : String?
  user_properties : Array[(String, String)]
  topic_alias : Int32?
}

///|
/// 空的 PUBLISH Properties 子集（全部属性缺席），供空属性段与首位未知透传使用。
fn empty_publish_properties_subset() -> PublishPropertiesSubset {
  {
    message_expiry_interval: 0U,
    subscription_identifiers: [],
    response_topic: None,
    correlation_data: None,
    payload_format_indicator: None,
    content_type: None,
    user_properties: [],
    topic_alias: None,
  }
}
