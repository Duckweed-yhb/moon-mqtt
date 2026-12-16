/// MQTT 5.0 Will Properties 白名单（M5.3 第四段）。
///
/// 只解释 CONNECT 遗嘱属性里的六个白名单属性：
/// - 0x01 Payload Format Indicator（1 字节，0/1）；
/// - 0x03 Content Type（UTF-8 string）；
/// - 0x08 Response Topic（UTF-8 string，必须是合法 topic name）；
/// - 0x09 Correlation Data（binary data）；
/// - 0x18 Will Delay Interval（4 字节大端无符号秒数，0..4294967295）；
/// - 0x26 User Property（UTF-8 string pair，可重复、保序）。
///
/// 白名单之外的属性一律**原样不猜**：解码遇到未知 id 时不再向下解析，把从该 id
/// 开始的剩余属性字节原样收进 `unknown_raw`（重编码时按原字节写回），不猜测它
/// 的值类型/长度/名字，也不引入「5.0 全量属性」。这只是白名单，不是全量表。

///|
/// 属性标识符（MQTT 5.0 §2.2.2.2）。
pub const PAYLOAD_FORMAT_INDICATOR_ID : Int32 = 0x01

///|
pub const CONTENT_TYPE_ID : Int32 = 0x03

///|
pub const RESPONSE_TOPIC_ID : Int32 = 0x08

///|
pub const CORRELATION_DATA_ID : Int32 = 0x09

///|
pub const WILL_DELAY_INTERVAL_ID : Int32 = 0x18

///|
pub const USER_PROPERTY_ID : Int32 = 0x26

///|
/// 解码后的 Will Properties。白名单外的属性原样保存在 `unknown_raw`（含未知 id
/// 起的剩余字节），不解释语义。
pub struct WillProperties {
  will_delay_interval : Int64?
  payload_format_indicator : Int32?
  content_type : String?
  response_topic : String?
  correlation_data : Array[Int32]?
  user_properties : Array[(String, String)]
  unknown_raw : Array[Int32]
}

///|
/// 空 Will Properties（所有属性缺席，unknown_raw 为空）。
pub fn WillProperties::new() -> WillProperties {
  {
    will_delay_interval: None,
    payload_format_indicator: None,
    content_type: None,
    response_topic: None,
    correlation_data: None,
    user_properties: [],
    unknown_raw: [],
  }
}

///|
/// 设置 Will Delay Interval（秒）。
pub fn WillProperties::with_will_delay_interval(
  self : WillProperties,
  seconds : Int64,
) -> WillProperties {
  { ..self, will_delay_interval: Some(seconds), }
}

///|
/// 设置 Payload Format Indicator（0 = 未指定，1 = UTF-8）。
pub fn WillProperties::with_payload_format_indicator(
  self : WillProperties,
  value : Int32,
) -> WillProperties {
  { ..self, payload_format_indicator: Some(value), }
}

///|
pub fn WillProperties::with_content_type(
  self : WillProperties,
  value : String,
) -> WillProperties {
  { ..self, content_type: Some(value), }
}

///|
pub fn WillProperties::with_response_topic(
  self : WillProperties,
  value : String,
) -> WillProperties {
  { ..self, response_topic: Some(value), }
}

///|
pub fn WillProperties::with_correlation_data(
  self : WillProperties,
  value : Array[Int32],
) -> WillProperties {
  { ..self, correlation_data: Some(value), }
}

///|
/// 追加一条 User Property；多条按调用顺序编码/解码。
pub fn WillProperties::with_user_property(
  self : WillProperties,
  name : String,
  value : String,
) -> WillProperties {
  let props : Array[(String, String)] = []
  for p in self.user_properties {
    props.push(p)
  }
  props.push((name, value))
  { ..self, user_properties: props, }
}

///|
/// 设置白名单外属性的原样字节（重编码时原样追加，不解释）。
pub fn WillProperties::with_unknown_raw(
  self : WillProperties,
  raw : Array[Int32],
) -> WillProperties {
  { ..self, unknown_raw: raw, }
}

///|
/// 编码 4 字节大端无符号整数，越界返回精确错误文本。
fn encode_u32_be(value : Int64, field : String) -> Result[Array[Int32], String] {
  if value < 0L || value > 4294967295L {
    return Err(
      field +
      " out of range: " +
      value.to_string() +
      " (expected 0..4294967295)",
    )
  }
  let b3 = ((value >> 24) & 0xFFL).to_int()
  let b2 = ((value >> 16) & 0xFFL).to_int()
  let b1 = ((value >> 8) & 0xFFL).to_int()
  let b0 = (value & 0xFFL).to_int()
  Ok([b3, b2, b1, b0])
}

///|
/// UTF-8 string 编码校验：长度不超过 65535 字节，且不含 U+0000。
fn validate_utf8_field(value : String, field : String) -> Result[Unit, String] {
  let raw = utf8_encode(value)
  if raw.length() > 65535 {
    return Err(
      field + " too long: " + raw.length().to_string() + " bytes (max 65535)",
    )
  }
  if value.contains("\u{0000}") {
    return Err(field + " contains NUL")
  }
  Ok(())
}

///|
/// 从 `start` 读一个 UTF-8 string（2 字节长度 + UTF-8 字节），错误文本带字段名。
fn read_utf8_field(
  data : Array[Int32],
  start : Int32,
  field : String,
) -> Result[(String, Int32), String] {
  let remaining = data.length() - start
  if remaining < 2 {
    return Err(
      field + " truncated: need 2 length bytes, got " + remaining.to_string(),
    )
  }
  let len = (data[start] << 8) | data[start + 1]
  let value_start = start + 2
  let value_remaining = data.length() - value_start
  if len > value_remaining {
    return Err(
      field +
      " truncated: need " +
      len.to_string() +
      " value bytes, got " +
      value_remaining.to_string(),
    )
  }
  let raw : Array[Int32] = []
  for i in 0..<len {
    raw.push(data[value_start + i])
  }
  match utf8_decode(raw, 0, raw.length()) {
    Err(e) => Err(field + " invalid UTF-8: " + e)
    Ok(s) => Ok((s, value_start + len))
  }
}

///|
/// 从 `start` 读 binary data（2 字节长度 + 原始字节）。
fn read_binary_field(
  data : Array[Int32],
  start : Int32,
  field : String,
) -> Result[(Array[Int32], Int32), String] {
  let remaining = data.length() - start
  if remaining < 2 {
    return Err(
      field + " truncated: need 2 length bytes, got " + remaining.to_string(),
    )
  }
  let len = (data[start] << 8) | data[start + 1]
  let value_start = start + 2
  let value_remaining = data.length() - value_start
  if len > value_remaining {
    return Err(
      field +
      " truncated: need " +
      len.to_string() +
      " value bytes, got " +
      value_remaining.to_string(),
    )
  }
  let raw : Array[Int32] = []
  for i in 0..<len {
    raw.push(data[value_start + i])
  }
  Ok((raw, value_start + len))
}

///|
/// 编码 Will Properties 原始字节（不含 Properties Length 前缀）。
///
/// 按固定顺序写已知字段：0x18、0x01、0x03、0x08、0x09、0x26（可多条），最后把
/// `unknown_raw` 原样追加。非法值（越界、非法 topic、超长）返回精确错误文本。
pub fn encode_will_properties(
  props : WillProperties,
) -> Result[Array[Int32], String] {
  encode_will_properties_impl(props)
}

///|
/// 逐字段写入编码实现（带长度前缀）。
fn encode_will_properties_impl(
  props : WillProperties,
) -> Result[Array[Int32], String] {
  let writer = ByteWriter::new()
  match props.will_delay_interval {
    Some(seconds) =>
      match encode_u32_be(seconds, "will delay interval") {
        Err(e) => return Err(e)
        Ok(raw) => {
          writer.push_byte(WILL_DELAY_INTERVAL_ID)
          for b in raw {
            writer.push_byte(b)
          }
        }
      }
    None => ()
  }
  match props.payload_format_indicator {
    Some(v) =>
      if v < 0 || v > 1 {
        return Err(
          "payload format indicator out of range: " +
          v.to_string() +
          " (expected 0..1)",
        )
      } else {
        writer.push_byte(PAYLOAD_FORMAT_INDICATOR_ID)
        writer.push_byte(v)
      }
    None => ()
  }
  match props.content_type {
    Some(v) =>
      match validate_utf8_field(v, "content type") {
        Err(e) => return Err(e)
        Ok(_) => {
          writer.push_byte(CONTENT_TYPE_ID)
          writer.push_string(v)
        }
      }
    None => ()
  }
  match props.response_topic {
    Some(v) => {
      match validate_utf8_field(v, "response topic") {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
      match validate_topic_name(v) {
        Err(e) => return Err("invalid response topic: " + e)
        Ok(_) => ()
      }
      writer.push_byte(RESPONSE_TOPIC_ID)
      writer.push_string(v)
    }
    None => ()
  }
  match props.correlation_data {
    Some(v) =>
      if v.length() > 65535 {
        return Err(
          "correlation data too long: " +
          v.length().to_string() +
          " bytes (max 65535)",
        )
      } else {
        match validate_byte_array(v) {
          Err(e) => return Err("invalid correlation data: " + e)
          Ok(_) => ()
        }
        writer.push_byte(CORRELATION_DATA_ID)
        writer.push_binary(v)
      }
    None => ()
  }
  for pair in props.user_properties {
    match validate_utf8_field(pair.0, "user property name") {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
    match validate_utf8_field(pair.1, "user property value") {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
    writer.push_byte(USER_PROPERTY_ID)
    writer.push_string(pair.0)
    writer.push_string(pair.1)
  }
  for b in props.unknown_raw {
    writer.push_byte(b)
  }
  Ok(writer.bytes())
}

///|
/// 解码 Will Properties 原始字节。
///
/// 只解析六项白名单；遇到白名单外的 id 时不再向下解析，把从该 id 起的剩余
/// 字节原样放进 `unknown_raw` 并结束（不猜值类型/长度/名字）。已知字段有
/// 精确错误文本：截断、非法 UTF-8、非法 topic、0x01 非 0/1、重复单值属性等。
pub fn decode_will_properties(
  props : Array[Int32],
) -> Result[WillProperties, String] {
  let mut pos = 0
  let mut will_delay : Int64? = None
  let mut payload_format : Int32? = None
  let mut content_type : String? = None
  let mut response_topic : String? = None
  let mut correlation_data : Array[Int32]? = None
  let user_properties : Array[(String, String)] = []
  let mut unknown_raw : Array[Int32] = []
  while pos < props.length() {
    let id = props[pos]
    pos = pos + 1
    if id == WILL_DELAY_INTERVAL_ID {
      match will_delay {
        Some(_) => return Err("duplicate will delay interval property")
        None => ()
      }
      let remaining = props.length() - pos
      if remaining < 4 {
        return Err(
          "will delay interval truncated: need 4 value bytes, got " +
          remaining.to_string(),
        )
      }
      let v = (props[pos].to_int64() << 24) |
        (props[pos + 1].to_int64() << 16) |
        (props[pos + 2].to_int64() << 8) |
        props[pos + 3].to_int64()
      will_delay = Some(v)
      pos = pos + 4
    } else if id == PAYLOAD_FORMAT_INDICATOR_ID {
      match payload_format {
        Some(_) => return Err("duplicate payload format indicator property")
        None => ()
      }
      let remaining = props.length() - pos
      if remaining < 1 {
        return Err(
          "payload format indicator truncated: need 1 value byte, got 0",
        )
      }
      let v = props[pos]
      if v < 0 || v > 1 {
        return Err(
          "payload format indicator out of range: " +
          v.to_string() +
          " (expected 0..1)",
        )
      }
      payload_format = Some(v)
      pos = pos + 1
    } else if id == CONTENT_TYPE_ID {
      match content_type {
        Some(_) => return Err("duplicate content type property")
        None => ()
      }
      match read_utf8_field(props, pos, "content type") {
        Err(e) => return Err(e)
        Ok((s, next)) => {
          content_type = Some(s)
          pos = next
        }
      }
    } else if id == RESPONSE_TOPIC_ID {
      match response_topic {
        Some(_) => return Err("duplicate response topic property")
        None => ()
      }
      match read_utf8_field(props, pos, "response topic") {
        Err(e) => return Err(e)
        Ok((s, next)) => {
          match validate_topic_name(s) {
            Err(e) => return Err("invalid response topic: " + e)
            Ok(_) => ()
          }
          response_topic = Some(s)
          pos = next
        }
      }
    } else if id == CORRELATION_DATA_ID {
      match correlation_data {
        Some(_) => return Err("duplicate correlation data property")
        None => ()
      }
      match read_binary_field(props, pos, "correlation data") {
        Err(e) => return Err(e)
        Ok((raw, next)) => {
          correlation_data = Some(raw)
          pos = next
        }
      }
    } else if id == USER_PROPERTY_ID {
      match read_utf8_field(props, pos, "user property name") {
        Err(e) => return Err(e)
        Ok((name, next1)) =>
          match read_utf8_field(props, next1, "user property value") {
            Err(e) => return Err(e)
            Ok((value, next2)) => {
              user_properties.push((name, value))
              pos = next2
            }
          }
      }
    } else {
      // 白名单外的属性：原样保留从 id 起的剩余字节，不猜值长度与语义。
      let raw : Array[Int32] = [id]
      for i in pos..<props.length() {
        raw.push(props[i])
      }
      unknown_raw = raw
      pos = props.length()
    }
  }
  Ok({
    will_delay_interval: will_delay,
    payload_format_indicator: payload_format,
    content_type,
    response_topic,
    correlation_data,
    user_properties,
    unknown_raw,
  })
}

///|
/// 从完整 5.0 CONNECT 帧里取出并解码 Will Properties（不含 Properties Length
/// 前缀）。要求协议级别为 5 且 Will Flag=1；3.1.1 或没有遗嘱的 CONNECT 返回 Err。
///
/// 这里只解析到 Will Properties 为止，不解释后续 will topic/message 与用户名密码。
pub fn decode_connect_will_properties(
  data : Array[Int32],
) -> Result[WillProperties, String] {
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
      "connect will properties require MQTT 5.0 (level 5), got " +
      level.to_string(),
    )
  }
  let (flags, pos3) = match reader.read_byte(pos2) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  if (flags & 0x04) == 0 {
    return Err("connect has no will flag")
  }
  let (_keep_alive, pos4) = match reader.read_u16(pos3) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let (_connect_props, pos5) = match skip_properties(data, pos4) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let (_client_id, pos6) = match reader.read_string(pos5) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let (will_props_raw, _pos7) = match skip_properties(data, pos6) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  decode_will_properties(will_props_raw)
}
