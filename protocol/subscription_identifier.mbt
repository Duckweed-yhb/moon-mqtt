/// MQTT 5.0 Subscription Identifier（Property 0x0B，M5.3 第三段）。
///
/// 规范 §3.8.2.1.2 / §3.3.4：属性 id 0x0B，值是 Variable Byte Integer，
/// 合法范围 1..268435455；SUBSCRIBE 里最多出现一次，服务端在匹配的 PUBLISH
/// 里回传同一 id（PUBLISH 里可多条，按线上顺序保留）。
///
/// 本文件拒绝：0、超过 268435455、非最小 varint 编码、截断、超过 4 字节、
/// SUBSCRIBE 里的重复 0x0B 与其它属性 id；错误文本精确到值/字节数。

///|
/// Subscription Identifier 的属性标识符（MQTT 5.0 §2.2.2.2）。
pub const SUBSCRIPTION_IDENTIFIER_ID : Int32 = 0x0B

///|
/// Variable Byte Integer 能表示的最大值（4 字节 × 7 位）。
pub const MAX_SUBSCRIPTION_IDENTIFIER : Int32 = 268435455

///|
/// 把整数编码为最小 Variable Byte Integer（1..268435455）。
fn encode_varint_minimal(value : Int32) -> Array[Int32] {
  let out : Array[Int32] = []
  let mut v = value
  while v > 0 {
    let digit0 = v % 128
    v = v / 128
    let digit = if v > 0 { digit0 | 0x80 } else { digit0 }
    out.push(digit)
  }
  if out.length() == 0 {
    out.push(0)
  }
  out
}

///|
/// 编码 Subscription Identifier 属性原始字节（不含 Properties Length 前缀）：
/// `0x0B` + 最小 varint。
///
/// 合法范围 1..268435455；0、负数与超界返回精确错误文本：
/// `subscription identifier out of range: <v> (expected 1..268435455)`。
pub fn encode_subscription_identifier(
  id : Int32,
) -> Result[Array[Int32], String] {
  if id < 1 || id > MAX_SUBSCRIPTION_IDENTIFIER {
    return Err(
      "subscription identifier out of range: " +
      id.to_string() +
      " (expected 1..268435455)",
    )
  }
  let out : Array[Int32] = [SUBSCRIPTION_IDENTIFIER_ID]
  for b in encode_varint_minimal(id) {
    out.push(b)
  }
  Ok(out)
}

///|
/// 从 `start` 读一个最小 varint（Subscription Identifier 值），返回 (值, 下一位置)。
///
/// 拒绝截断、超过 4 字节、非最小编码（多字节且末字节为 0）与 0/超界。
fn read_subscription_identifier_value(
  data : Array[Int32],
  start : Int32,
) -> Result[(Int32, Int32), String] {
  let mut value = 0
  let mut multiplier = 1
  let mut pos = start
  let mut count = 0
  let mut last = 0
  while true {
    if pos >= data.length() {
      return Err("subscription identifier varint truncated")
    }
    if count >= 4 {
      return Err("subscription identifier varint exceeds 4 bytes")
    }
    let b = data[pos]
    last = b
    value = value + (b & 0x7F) * multiplier
    pos = pos + 1
    count = count + 1
    if (b & 0x80) == 0 {
      break
    }
    multiplier = multiplier * 128
  }
  if count > 1 && (last & 0x7F) == 0 {
    return Err(
      "subscription identifier varint not minimal: value " +
      value.to_string() +
      " encoded in " +
      count.to_string() +
      " bytes",
    )
  }
  if value < 1 || value > MAX_SUBSCRIPTION_IDENTIFIER {
    return Err(
      "subscription identifier out of range: " +
      value.to_string() +
      " (expected 1..268435455)",
    )
  }
  Ok((value, pos))
}

///|
/// 从 Properties 原始字节里解码 Subscription Identifier（SUBSCRIBE 语义：最多一次）。
///
/// 返回 None 表示属性缺席。拒绝：
/// - 未知属性 id → `unsupported property id 0xNN in subscription identifier parser`；
/// - 重复 0x0B → `duplicate subscription identifier property`；
/// - 值 0 / 超界 / 非最小 varint / 截断 / 超过 4 字节（见 `encode_*` 与 varint 规则）。
pub fn decode_subscription_identifier(
  props : Array[Int32],
) -> Result[Int32?, String] {
  let mut pos = 0
  let mut found : Int32? = None
  while pos < props.length() {
    let id = props[pos]
    if id != SUBSCRIPTION_IDENTIFIER_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in subscription identifier parser",
      )
    }
    match found {
      Some(_) => return Err("duplicate subscription identifier property")
      None => ()
    }
    let (value, next) = match
      read_subscription_identifier_value(props, pos + 1) {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    found = Some(value)
    pos = next
  }
  Ok(found)
}

///|
/// 从 Properties 原始字节里解码 PUBLISH 里的所有 Subscription Identifier（按线上顺序）。
///
/// PUBLISH 可携带多条 0x0B（匹配多个订阅时）；本函数按出现顺序返回数组，不做
/// 去重/合并。未知属性 id、非法 varint 与 0/超界同样返回 Err。
pub fn decode_subscription_identifiers(
  props : Array[Int32],
) -> Result[Array[Int32], String] {
  let out : Array[Int32] = []
  let mut pos = 0
  while pos < props.length() {
    let id = props[pos]
    if id != SUBSCRIPTION_IDENTIFIER_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in subscription identifier parser",
      )
    }
    let (value, next) = match
      read_subscription_identifier_value(props, pos + 1) {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    out.push(value)
    pos = next
  }
  Ok(out)
}
