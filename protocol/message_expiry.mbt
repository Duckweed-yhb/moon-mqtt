/// MQTT 5.0 Message Expiry Interval（Property 0x02，PUBLISH 侧，M5.3 第五段）。
///
/// §3.3.2.4：PUBLISH Properties 里的 0x02 是 4 字节大端无符号秒数，表示消息的
/// 剩余寿命。发送端写入该属性；转发端（broker）每次转发前要按已等待时间递减；
/// 接收端拿到的是剩余寿命。本地若已缓存等待时间达到剩余寿命，按 §3.3.2.4 不投递
/// （`is_expired` / `message_expiry_drop_reason` 给出判定与日志原因文本）。
///
/// 本文件只解释 0x02 这一个属性；PUBLISH Properties 里其它属性仍按 M5.2/M5.3
/// 既有入口透传/逐个解释，不引入「5.0 全量属性」。
///
/// API 约定：`PublishPacket.message_expiry_interval` 为 `UInt32`，默认/0 表示
/// 不过期（编码时不写 0x02 属性；线上收到 0x02=0 也按本约定归为不过期）。
/// 非零时编码为 `0x02 + 4 字节大端`。

///|
/// Message Expiry Interval 的属性标识符（MQTT 5.0 §2.2.2.2）。
pub const MESSAGE_EXPIRY_INTERVAL_ID : Int32 = 0x02

///|
/// 本地过期丢弃时写入日志的原因文本（§3.3.2.4 没有专用 reason code）。
pub const MESSAGE_EXPIRY_DROP_REASON : String = "message expiry interval elapsed"

///|
/// 编码 Message Expiry Interval 属性的原始字节（不含 Properties Length 前缀）：
/// `0x02` + 4 字节大端无符号秒数。`UInt32` 全范围 0..4294967295 都合法。
pub fn encode_message_expiry_interval(seconds : UInt32) -> Array[Int32] {
  let b3 = ((seconds >> 24) & 255U).reinterpret_as_int()
  let b2 = ((seconds >> 16) & 255U).reinterpret_as_int()
  let b1 = ((seconds >> 8) & 255U).reinterpret_as_int()
  let b0 = (seconds & 255U).reinterpret_as_int()
  [MESSAGE_EXPIRY_INTERVAL_ID, b3, b2, b1, b0]
}

///|
/// 从 Properties 原始字节里解码 Message Expiry Interval。
///
/// 返回 `Ok(None)` 表示属性缺席；`Ok(Some(seconds))` 表示存在。拒绝三种畸形并给
/// 精确错误文本：
/// - 遇到 0x02 以外的属性标识符 → `unsupported property id 0xNN in message expiry parser`；
/// - 0x02 出现第二次 → `duplicate message expiry interval property`；
/// - 0x02 之后不足 4 字节 → `message expiry interval truncated: need 4 value bytes, got N`。
pub fn decode_message_expiry_interval(
  props : Array[Int32],
) -> Result[UInt32?, String] {
  let mut pos = 0
  let mut value : UInt32? = None
  while pos < props.length() {
    let id = props[pos]
    if id != MESSAGE_EXPIRY_INTERVAL_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in message expiry parser",
      )
    }
    match value {
      Some(_) => return Err("duplicate message expiry interval property")
      None => ()
    }
    let remaining = props.length() - pos - 1
    if remaining < 4 {
      return Err(
        "message expiry interval truncated: need 4 value bytes, got " +
        remaining.to_string(),
      )
    }
    let v : UInt32 = (props[pos + 1].reinterpret_as_uint() << 24) |
      (props[pos + 2].reinterpret_as_uint() << 16) |
      (props[pos + 3].reinterpret_as_uint() << 8) |
      props[pos + 4].reinterpret_as_uint()
    value = Some(v)
    pos = pos + 5
  }
  Ok(value)
}

///|
/// 解析 PUBLISH Properties 里本仓已解释的子集：0x02 Message Expiry Interval、
/// 0x0B Subscription Identifier（多条按顺序）、0x08 Response Topic、0x09
/// Correlation Data（0.7.8 M5.3 第六段）。
///
/// M5.2 兼容边界：属性段首位不是这四者之一时整段视为不透明透传（返回
/// 0/空数组/None/None），不动旧行为；首位是已知属性后遇到其它 id 则严格报错，
/// 不猜长度。
fn decode_publish_properties_subset(
  props : Array[Int32],
) -> Result[(UInt32, Array[Int32], String?, Array[Int32]?), String] {
  if props.length() == 0 {
    return Ok((0U, [], None, None))
  }
  let first = props[0]
  if first != MESSAGE_EXPIRY_INTERVAL_ID &&
    first != SUBSCRIPTION_IDENTIFIER_ID &&
    first != RESPONSE_TOPIC_ID &&
    first != CORRELATION_DATA_ID {
    return Ok((0U, [], None, None))
  }
  let mut pos = 0
  let mut expiry : UInt32 = 0U
  let mut seen_expiry = false
  let mut response_topic : String? = None
  let mut correlation_data : Array[Int32]? = None
  let ids : Array[Int32] = []
  while pos < props.length() {
    let id = props[pos]
    if id == MESSAGE_EXPIRY_INTERVAL_ID {
      if seen_expiry {
        return Err("duplicate message expiry interval property")
      }
      let remaining = props.length() - pos - 1
      if remaining < 4 {
        return Err(
          "message expiry interval truncated: need 4 value bytes, got " +
          remaining.to_string(),
        )
      }
      expiry = (props[pos + 1].reinterpret_as_uint() << 24) |
        (props[pos + 2].reinterpret_as_uint() << 16) |
        (props[pos + 3].reinterpret_as_uint() << 8) |
        props[pos + 4].reinterpret_as_uint()
      seen_expiry = true
      pos = pos + 5
    } else if id == SUBSCRIPTION_IDENTIFIER_ID {
      let (value, next) = match
        read_subscription_identifier_value(props, pos + 1) {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      ids.push(value)
      pos = next
    } else if id == RESPONSE_TOPIC_ID {
      match response_topic {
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
          response_topic = Some(s)
          pos = next
        }
      }
    } else if id == CORRELATION_DATA_ID {
      match correlation_data {
        Some(_) => return Err("duplicate correlation data property")
        None => ()
      }
      match read_binary_field(props, pos + 1, "correlation data") {
        Err(e) => return Err(e)
        Ok((raw, next)) => {
          correlation_data = Some(raw)
          pos = next
        }
      }
    } else {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in publish properties parser",
      )
    }
  }
  Ok((expiry, ids, response_topic, correlation_data))
}

///|
/// 判定「本地已缓存等待 `elapsed_seconds` 秒」是否已达到/超过剩余寿命。
///
/// `seconds == 0` 按本仓 API 约定表示不过期，恒返回 false；非零时
/// `elapsed_seconds >= seconds` 即过期（§3.3.2.4：等待时间达到剩余寿命后不投递）。
pub fn message_expiry_expired(
  seconds : UInt32,
  elapsed_seconds : UInt32,
) -> Bool {
  if seconds == 0U {
    return false
  }
  elapsed_seconds >= seconds
}

///|
/// PUBLISH 报文是否已过期（基于报文的 `message_expiry_interval`）。
pub fn PublishPacket::is_expired(
  self : PublishPacket,
  elapsed_seconds : UInt32,
) -> Bool {
  message_expiry_expired(self.message_expiry_interval, elapsed_seconds)
}

///|
/// 已过期时返回日志原因文本 `Some(MESSAGE_EXPIRY_DROP_REASON)`，否则 None。
/// 调用方应按 §3.3.2.4 不投递，并把该原因写入日志。
pub fn PublishPacket::message_expiry_drop_reason(
  self : PublishPacket,
  elapsed_seconds : UInt32,
) -> String? {
  if self.is_expired(elapsed_seconds) {
    Some(MESSAGE_EXPIRY_DROP_REASON)
  } else {
    None
  }
}
