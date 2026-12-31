/// MQTT 5.0 UNSUBSCRIBE（0xA2）/ UNSUBACK（0xB0）编解码（M5.3 第十二段，0.7.18）。
///
/// 条款按 MQTT 5.0 OASIS Standard 原文（2026-12-31 取回核对）：
/// - §3.10.1：UNSUBSCRIBE 固定头 flags 必须是 0b0010（0xA2）；§3.10.2 可变头是
///   Packet Identifier（2 字节）+ Properties；§3.10.2.1 与 §2.2.2.3 表 2-4：
///   UNSUBSCRIBE 只允许 **User Property（0x26，UTF-8 string pair，可重复保序）**，
///   没有 Subscription Identifier / Reason String。Subscription Identifier（0x0B）
///   按表 2-4 只出现在 PUBLISH 与 SUBSCRIBE，**不允许出现在 UNSUBSCRIBE**；解码遇到
///   0x0B（无论值是否合法、是否重复）按协议错误精确拒绝，不把它猜成合法属性。
/// - §3.10.3：UNSUBSCRIBE Payload 是 Topic Filter 列表（UTF-8 Encoded String，
///   连续排布），MUST 至少一个 Topic Filter（[MQTT-3.10.3-2]）；过滤器按 §4.7.1.2
///   校验（非空、不含 NUL/非法通配符位置，`validate_topic_filter`）。
/// - §3.11.1：UNSUBACK 固定头 0xB0；§3.11.2 可变头是 Packet Identifier +
///   Properties（0x1F Reason String 最多一次，重复是 Protocol Error；0x26 User
///   Property 可重复保序）；§3.11.3 Payload 是 Reason Code 列表，每个 Topic Filter
///   一个且顺序一致（[MQTT-3.11.3-1]），MUST 至少一个；合法 Reason Code 为
///   表 3-9：0x00 Success / 0x11 No subscription existed / 0x80 Unspecified error /
///   0x83 Implementation specific error / 0x87 Not authorized / 0x8F Topic Filter
///   invalid / 0x91 Packet Identifier in use。
/// - 5.0 UNSUBACK 没有「RL 省略 reason/properties」规则（§3.11.2 / §3.11.3）：可变头
///   总是带 Property Length，Payload 总是至少一个 Reason Code，最小 RL = 4
///   （pid 2 + Property Length 0 + 1 reason code）；3.1.1 的 RL=2 形态只在
///   level = 4 路径接受。
///
/// 3.1.1 既有入口 `encode_unsubscribe` / `decode_unsuback` 的公开签名与字节行为
/// 不变；新增的 `*_at_level` 在 level = 4 委托旧路径（UNSUBSCRIBE 仍输出
/// 0xA2 + pid + filters 无 Property Length），level = 5 才写 Properties。

///|
/// 校验 UNSUBACK 的 Reason Code（§3.11.3 表 3-9）。
/// 越界错误：`unsuback reason code out of range: N (expected 0..255)`；
/// 非法值错误：`unsuback reason code invalid: 0xNN (expected 0x00, 0x11, 0x80, 0x83, 0x87, 0x8F or 0x91)`。
pub fn validate_unsuback_reason_code(
  reason_code : Int32,
) -> Result[Unit, String] {
  if reason_code < 0 || reason_code > 255 {
    return Err(
      "unsuback reason code out of range: " +
      reason_code.to_string() +
      " (expected 0..255)",
    )
  }
  let ok = reason_code == 0x00 ||
    reason_code == 0x11 ||
    reason_code == 0x80 ||
    reason_code == 0x83 ||
    reason_code == 0x87 ||
    reason_code == 0x8F ||
    reason_code == 0x91
  if !ok {
    return Err(
      "unsuback reason code invalid: 0x" +
      property_id_hex(reason_code) +
      " (expected 0x00, 0x11, 0x80, 0x83, 0x87, 0x8F or 0x91)",
    )
  }
  Ok(())
}

///|
/// 编码 UNSUBSCRIBE Properties 原始字节（不含 Properties Length 前缀）：
/// 只允许 0x26 User Property（可重复保序）；值非法返回精确错误文本。
/// 注意：0x0B Subscription Identifier 不属于 UNSUBSCRIBE（§3.10.2.1 / 表 2-4）。
pub fn encode_unsubscribe_properties(
  user_properties : Array[(String, String)],
) -> Result[Array[Int32], String] {
  let out : Array[Int32] = []
  for pair in user_properties {
    match encode_user_property(pair.0, pair.1) {
      Err(e) => return Err(e)
      Ok(raw) =>
        for b in raw {
          out.push(b)
        }
    }
  }
  Ok(out)
}

///|
/// 从 Properties 原始字节里解码 UNSUBSCRIBE 的属性（0x26 User Property，可重复保序）。
///
/// 按 §3.10.2.1 与表 2-4，UNSUBSCRIBE 唯一合法属性是 User Property：
/// - 0x26：按线上顺序追加 `(name, value)`，同名可重复；
/// - 0x0B Subscription Identifier：**不允许**出现在 UNSUBSCRIBE（只在 PUBLISH /
///   SUBSCRIBE），无论值是否合法、是否重复都按同一精确错误拒绝：
///   `property 0x0b subscription identifier is not allowed in unsubscribe (only PUBLISH and SUBSCRIBE)`；
/// - 其它 id：`unsupported property id 0xNN in unsubscribe property parser`；
/// - 截断/非法 UTF-8/NUL：`user property name/value truncated: ...` 等精确文本。
pub fn decode_unsubscribe_properties(
  props : Array[Int32],
) -> Result[Array[(String, String)], String] {
  let out : Array[(String, String)] = []
  let mut pos = 0
  while pos < props.length() {
    let id = props[pos]
    if id == USER_PROPERTY_ID {
      let (name, next1) = match
        read_utf8_field(props, pos + 1, "user property name") {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      match validate_utf8_field(name, "user property name") {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
      let (value, next2) = match
        read_utf8_field(props, next1, "user property value") {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      match validate_utf8_field(value, "user property value") {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
      out.push((name, value))
      pos = next2
    } else if id == SUBSCRIPTION_IDENTIFIER_ID {
      return Err(
        "property 0x0b subscription identifier is not allowed in unsubscribe (only PUBLISH and SUBSCRIBE)",
      )
    } else {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in unsubscribe property parser",
      )
    }
  }
  Ok(out)
}

///|
/// 编码 5.0 UNSUBSCRIBE 完整报文：固定头 0xA2，可变头 Packet Identifier +
/// Properties（只有 0x26 User Property），Payload 为非空 Topic Filter 列表。
/// 校验 packet id 1..65535、至少一个过滤器、每个过滤器合法（§3.10.3 / §4.7.1.2）。
pub fn encode_unsubscribe_v5(
  pkt : UnsubscribePacket,
) -> Result[Array[Int32], String] {
  if pkt.packet_id < 1 || pkt.packet_id > 65535 {
    return Err(
      "unsubscribe packet id must be in 1..65535, got " +
      pkt.packet_id.to_string(),
    )
  }
  if pkt.topics.length() == 0 {
    return Err("unsubscribe must contain at least one topic filter")
  }
  for t in pkt.topics {
    match validate_topic_filter(t) {
      Err(e) => return Err("unsubscribe topic filter invalid: " + e)
      Ok(_) => ()
    }
  }
  let raw_props = match encode_unsubscribe_properties(pkt.user_properties) {
    Err(e) => return Err(e)
    Ok(raw) => raw
  }
  let body = ByteWriter::new()
  body.push_u16(pkt.packet_id)
  for b in encode_properties(raw_props) {
    body.push_byte(b)
  }
  for t in pkt.topics {
    body.push_string(t)
  }
  let out = ByteWriter::new()
  out.push_byte(0xA2)
  out.push_remaining_length(body.bytes().length())
  for b in body.bytes() {
    out.push_byte(b)
  }
  Ok(out.bytes())
}

///|
/// 按协议级别编码 UNSUBSCRIBE：
/// - level = 4：与旧 `encode_unsubscribe` 逐字节相同（0xA2 + pid + filters，
///   没有 Property Length）；带 5.0 User Property 时返回明确错误；
/// - level = 5：走 `encode_unsubscribe_v5`（pid + Properties + 过滤器校验）。
pub fn encode_unsubscribe_at_level(
  pkt : UnsubscribePacket,
  level : Int32,
) -> Result[Array[Int32], String] {
  if !is_negotiable_level(level) {
    return Err("unsupported protocol level: " + level.to_string())
  }
  if level == MQTT_311_LEVEL {
    if pkt.packet_id < 1 || pkt.packet_id > 65535 {
      return Err(
        "unsubscribe packet id must be in 1..65535, got " +
        pkt.packet_id.to_string(),
      )
    }
    if pkt.user_properties.length() > 0 {
      return Err("unsubscribe user property requires MQTT 5.0 level 5")
    }
    return Ok(encode_unsubscribe(pkt))
  }
  encode_unsubscribe_v5(pkt)
}

///|
/// 按协议级别解码 UNSUBSCRIBE，返回 `(报文, properties 原始字节)`。
/// - level = 4：旧 3.1.1 布局（pid + 过滤器，无 Property Length）；
/// - level = 5：先读 Properties（只允许 0x26；0x0B/其它 id 精确拒绝），再解析
///   非空 Topic Filter 列表并逐个按 `validate_topic_filter` 校验。
pub fn decode_unsubscribe_at_level(
  data : Array[Int32],
  level : Int32,
) -> Result[(UnsubscribePacket, Array[Int32]), String] {
  if !is_negotiable_level(level) {
    return Err("unsupported protocol level: " + level.to_string())
  }
  if data.length() < 2 {
    return Err("unsubscribe too short")
  }
  if data[0] != 0xA2 {
    return Err("not an unsubscribe")
  }
  let (rlen, header_end) = match decode_remaining_length(data, 1) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  if rlen < 2 {
    return Err("unsubscribe remaining length too small")
  }
  let end = header_end + rlen
  if end != data.length() {
    return Err("unsubscribe length mismatch")
  }
  let r = ByteReader::new(data)
  let (pid, after_pid) = match r.read_u16(header_end) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  if pid == 0 {
    return Err("unsubscribe packet id must be nonzero")
  }
  let mut pos = after_pid
  let mut props : Array[Int32] = []
  let mut user_properties : Array[(String, String)] = []
  if level == MQTT_5_LEVEL {
    match skip_properties(data, pos) {
      Err(e) => return Err(e)
      Ok((raw, next)) => {
        props = raw
        pos = next
      }
    }
    user_properties = match decode_unsubscribe_properties(props) {
      Err(e) => return Err(e)
      Ok(x) => x
    }
  }
  if pos >= end {
    return Err("unsubscribe must contain at least one topic filter")
  }
  let topics : Array[String] = []
  while pos < end {
    let (filter, next) = match read_utf8_field(data, pos, "topic filter") {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    match validate_topic_filter(filter) {
      Err(e) => return Err("unsubscribe topic filter invalid: " + e)
      Ok(_) => ()
    }
    if next > end {
      return Err("unsubscribe topic filter exceeds remaining length")
    }
    topics.push(filter)
    pos = next
  }
  Ok(({ packet_id: pid, topics, user_properties, }, props))
}

///|
/// 解码 5.0 UNSUBSCRIBE（level = 5 的便捷入口），返回报文（属性已解析进
/// `user_properties`）。
pub fn decode_unsubscribe_v5(
  data : Array[Int32],
) -> Result[UnsubscribePacket, String] {
  match decode_unsubscribe_at_level(data, MQTT_5_LEVEL) {
    Err(e) => Err(e)
    Ok((pkt, _)) => Ok(pkt)
  }
}

///|
/// UNSUBACK 的 Properties：只含 0x1F Reason String（最多一次）与 0x26 User
/// Property（可重复、保序）。缺席时为空值。
pub struct UnsubackProperties {
  reason_string : String?
  user_properties : Array[(String, String)]
}

///|
/// 空 UNSUBACK Properties。
pub fn UnsubackProperties::new() -> UnsubackProperties {
  { reason_string: None, user_properties: [], }
}

///|
/// 设置 Reason String（0x1F，UTF-8 string）；编码时校验长度与 NUL。
pub fn UnsubackProperties::with_reason_string(
  self : UnsubackProperties,
  value : String,
) -> UnsubackProperties {
  { ..self, reason_string: Some(value), }
}

///|
/// 追加一条 User Property（0x26，UTF-8 string pair）；多条按调用顺序编码/解码。
pub fn UnsubackProperties::with_user_property(
  self : UnsubackProperties,
  name : String,
  value : String,
) -> UnsubackProperties {
  let props : Array[(String, String)] = []
  for p in self.user_properties {
    props.push(p)
  }
  props.push((name, value))
  { ..self, user_properties: props, }
}

///|
fn unsuback_properties_is_empty(props : UnsubackProperties) -> Bool {
  match props.reason_string {
    Some(_) => false
    None => props.user_properties.length() == 0
  }
}

///|
/// 编码 UNSUBACK Properties 原始字节（不含 Properties Length 前缀）：先 Reason
/// String（若存在），再按顺序写全部 User Property。值非法返回精确错误文本。
pub fn encode_unsuback_properties(
  props : UnsubackProperties,
) -> Result[Array[Int32], String] {
  let out : Array[Int32] = []
  match props.reason_string {
    Some(s) =>
      match encode_reason_string(s) {
        Err(e) => return Err(e)
        Ok(raw) =>
          for b in raw {
            out.push(b)
          }
      }
    None => ()
  }
  for pair in props.user_properties {
    match encode_user_property(pair.0, pair.1) {
      Err(e) => return Err(e)
      Ok(raw) =>
        for b in raw {
          out.push(b)
        }
    }
  }
  Ok(out)
}

///|
/// 从 Properties 原始字节里解码 UNSUBACK 的属性（0x1F / 0x26）。
/// 0x1F 最多一次（重复 `duplicate reason string property`）；0x26 可重复保序；
/// 未知属性 id → `unsupported property id 0xNN in unsuback property parser`；
/// 截断/非法 UTF-8/NUL 由字段名前缀的精确文本给出。
pub fn decode_unsuback_properties(
  props : Array[Int32],
) -> Result[UnsubackProperties, String] {
  let mut reason_string : String? = None
  let user_properties : Array[(String, String)] = []
  let mut pos = 0
  while pos < props.length() {
    let id = props[pos]
    if id == REASON_STRING_ID {
      match reason_string {
        Some(_) => return Err("duplicate reason string property")
        None => ()
      }
      let (s, next) = match read_utf8_field(props, pos + 1, "reason string") {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      match validate_utf8_field(s, "reason string") {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
      reason_string = Some(s)
      pos = next
    } else if id == USER_PROPERTY_ID {
      let (name, next1) = match
        read_utf8_field(props, pos + 1, "user property name") {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      match validate_utf8_field(name, "user property name") {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
      let (value, next2) = match
        read_utf8_field(props, next1, "user property value") {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      match validate_utf8_field(value, "user property value") {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
      user_properties.push((name, value))
      pos = next2
    } else {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in unsuback property parser",
      )
    }
  }
  Ok({ reason_string, user_properties, })
}

///|
/// 解码后的 5.0 UNSUBACK 报文：packet id、逐 Topic Filter 的 Reason Code（顺序
/// 与 UNSUBSCRIBE 一致）与已解析的属性。
pub struct UnsubackPacket {
  packet_id : Int32
  reason_codes : Array[Int32]
  properties : UnsubackProperties
}

///|
/// 编码 5.0 UNSUBACK 完整报文：固定头 0xB0，可变头 Packet Identifier +
/// Properties，Payload 为至少一个合法 Reason Code（§3.11.3 表 3-9）。
pub fn encode_unsuback_v5(
  packet_id : Int32,
  reason_codes : Array[Int32],
  props : UnsubackProperties,
) -> Result[Array[Int32], String] {
  if packet_id < 1 || packet_id > 65535 {
    return Err(
      "unsuback packet id must be in 1..65535, got " + packet_id.to_string(),
    )
  }
  if reason_codes.length() == 0 {
    return Err("unsuback must contain at least one reason code")
  }
  for code in reason_codes {
    match validate_unsuback_reason_code(code) {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
  }
  let raw_props = match encode_unsuback_properties(props) {
    Err(e) => return Err(e)
    Ok(raw) => raw
  }
  let body = ByteWriter::new()
  body.push_u16(packet_id)
  for b in encode_properties(raw_props) {
    body.push_byte(b)
  }
  for code in reason_codes {
    body.push_byte(code)
  }
  let out = ByteWriter::new()
  out.push_byte(0xB0)
  out.push_remaining_length(body.bytes().length())
  for b in body.bytes() {
    out.push_byte(b)
  }
  Ok(out.bytes())
}

///|
/// 按协议级别编码 UNSUBACK：
/// - level = 4：3.1.1 形态 `B0 02 <pid hi> <pid lo>`；带 Reason Code 或属性时
///   返回明确错误（3.1.1 UNSUBACK 没有这两个字段）；
/// - level = 5：走 `encode_unsuback_v5`。
pub fn encode_unsuback_at_level(
  packet_id : Int32,
  reason_codes : Array[Int32],
  props : UnsubackProperties,
  level : Int32,
) -> Result[Array[Int32], String] {
  if !is_negotiable_level(level) {
    return Err("unsupported protocol level: " + level.to_string())
  }
  if packet_id < 1 || packet_id > 65535 {
    return Err(
      "unsuback packet id must be in 1..65535, got " + packet_id.to_string(),
    )
  }
  if level == MQTT_311_LEVEL {
    if reason_codes.length() > 0 || !unsuback_properties_is_empty(props) {
      return Err("unsuback reason code or properties require MQTT 5.0 level 5")
    }
    return Ok([0xB0, 0x02, (packet_id >> 8) & 0xFF, packet_id & 0xFF])
  }
  encode_unsuback_v5(packet_id, reason_codes, props)
}

///|
/// 按协议级别解码 UNSUBACK：
/// - level = 4：与旧 `decode_unsuback` 同路径（RL 必须为 2，返回 packet id，
///   `reason_codes` 为空、属性为空）；
/// - level = 5：按 §3.11 解析 pid + Properties（0x1F/0x26）+ 至少一个 Reason
///   Code；RL < 4 视为剩余长度过小，错长度/缺失 reason codes/非法原因码/截断/
///   重复 Reason String/未知属性 id 均返回精确错误文本。
pub fn decode_unsuback_at_level(
  data : Array[Int32],
  level : Int32,
) -> Result[UnsubackPacket, String] {
  if !is_negotiable_level(level) {
    return Err("unsupported protocol level: " + level.to_string())
  }
  if level == MQTT_311_LEVEL {
    match decode_unsuback(data) {
      Err(e) => Err(e)
      Ok(pid) =>
        Ok({
          packet_id: pid,
          reason_codes: [],
          properties: UnsubackProperties::new(),
        })
    }
  } else {
    if data.length() < 2 {
      return Err("unsuback too short")
    }
    if data[0] != 0xB0 {
      return Err("not an unsuback")
    }
    let (rlen, header_end) = match decode_remaining_length(data, 1) {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    if rlen < 4 {
      return Err("unsuback remaining length too small")
    }
    let end = header_end + rlen
    if end != data.length() {
      return Err("unsuback length mismatch")
    }
    let r = ByteReader::new(data)
    let (pid, after_pid) = match r.read_u16(header_end) {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    if pid == 0 {
      return Err("unsuback packet id must be nonzero")
    }
    let (props_raw, pos) = match skip_properties(data, after_pid) {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    let properties = match decode_unsuback_properties(props_raw) {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    if pos >= end {
      return Err("unsuback has no reason codes")
    }
    let reason_codes : Array[Int32] = []
    let mut p = pos
    while p < end {
      let code = data[p]
      match validate_unsuback_reason_code(code) {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
      reason_codes.push(code)
      p = p + 1
    }
    Ok({ packet_id: pid, reason_codes, properties, })
  }
}

///|
/// 解码 5.0 UNSUBACK（level = 5 的便捷入口）。
pub fn decode_unsuback_v5(
  data : Array[Int32],
) -> Result[UnsubackPacket, String] {
  decode_unsuback_at_level(data, MQTT_5_LEVEL)
}
