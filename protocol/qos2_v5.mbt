/// MQTT 5.0 QoS 2 握手报文：PUBREC（0x50）/ PUBREL（0x62）/ PUBCOMP（0x70）
/// 编解码（M5.3 第十一段，0.7.17）。
///
/// 条款按 MQTT 5.0 OASIS Standard 原文（2026-12-31 取回核对）：
/// - §3.5 PUBREC / §3.6 PUBREL / §3.7 PUBCOMP：可变头是 Packet Identifier
///   （2 字节）+ 可选 Reason Code（1 字节）+ 可选 Properties（属性长度 + 属性）。
///   Reason Code 为 0x00 且没有 Properties 时两者都可省略（Remaining Length = 2）；
///   Remaining Length < 4 时没有 Property Length，按空属性处理（RL = 3 表示只带
///   Reason Code）。Packet Identifier 必须非零（§2.3.1）。
/// - PUBREL 固定头 flags 必须是 0b0010（0x62）；PUBREC/PUBCOMP flags 为 0。
/// - Reason Code 必须属于各自报文的合法值表（[MQTT-3.5.2-1] / [MQTT-3.6.2-1] /
///   [MQTT-3.7.2-1]）：
///   - PUBREC：0x00 / 0x10 / 0x80 / 0x83 / 0x87 / 0x90 / 0x91 / 0x97 / 0x99；
///   - PUBREL：0x00 / 0x92；PUBCOMP：0x00 / 0x92。
/// - Properties 只允许 0x1F Reason String（UTF-8 string，最多一次；重复是 Protocol
///   Error）与 0x26 User Property（UTF-8 string pair，可重复且保序）。本文件按
///   既有属性跳读框架（`skip_properties` / `encode_properties`）切出属性段，再解释
///   这两项；遇到未知 id 明确报错并写明 id，不猜长度。
///
/// 3.1.1 的默认编码入口 `encode_pubrec` / `encode_pubrel` / `encode_pubcomp` 与
/// 既有公开签名完全不变；新增的 `*_at_level` 在 level = 4 时只接受默认值并给出
/// 与旧入口逐字节相同的 4 字节报文，在 level = 5 时才写 Reason Code 与 Properties。

///|
/// Reason String 的属性标识符（MQTT 5.0 §2.2.2.2）。
pub const REASON_STRING_ID : Int32 = 0x1F

///|
/// 报文种类（内部编号）：0 = PUBREC，1 = PUBREL，2 = PUBCOMP。
fn qos2_kind_name(kind : Int32) -> String {
  if kind == 0 {
    "pubrec"
  } else if kind == 1 {
    "pubrel"
  } else {
    "pubcomp"
  }
}

///|
/// 固定头首字节：PUBREC=0x50，PUBREL=0x62（flags=0b0010），PUBCOMP=0x70。
fn qos2_type_byte(kind : Int32) -> Int32 {
  if kind == 0 {
    0x50
  } else if kind == 1 {
    0x62
  } else {
    0x70
  }
}

///|
fn pubrec_reason_code_allowed(code : Int32) -> Bool {
  code == 0x00 ||
  code == 0x10 ||
  code == 0x80 ||
  code == 0x83 ||
  code == 0x87 ||
  code == 0x90 ||
  code == 0x91 ||
  code == 0x97 ||
  code == 0x99
}

///|
fn pubrel_pubcomp_reason_code_allowed(code : Int32) -> Bool {
  code == 0x00 || code == 0x92
}

///|
/// 校验某种 QoS 2 握手报文的 Reason Code：先判字节范围 0..255，再判该报文的
/// 合法值表。错误文本精确到报文名、数值与允许集合。
fn validate_qos2_reason_code(
  kind : Int32,
  reason_code : Int32,
) -> Result[Unit, String] {
  let name = qos2_kind_name(kind)
  if reason_code < 0 || reason_code > 255 {
    return Err(
      name +
      " reason code out of range: " +
      reason_code.to_string() +
      " (expected 0..255)",
    )
  }
  let ok = if kind == 0 {
    pubrec_reason_code_allowed(reason_code)
  } else {
    pubrel_pubcomp_reason_code_allowed(reason_code)
  }
  if !ok {
    let expected = if kind == 0 {
      "0x00, 0x10, 0x80, 0x83, 0x87, 0x90, 0x91, 0x97 or 0x99"
    } else {
      "0x00 or 0x92"
    }
    return Err(
      name +
      " reason code invalid: 0x" +
      property_id_hex(reason_code) +
      " (expected " +
      expected +
      ")",
    )
  }
  Ok(())
}

///|
/// 校验 PUBREC 的 Reason Code（合法值见 §3.5.2.1 表 3-5）。
/// 越界错误：`pubrec reason code out of range: N (expected 0..255)`；
/// 非法值错误：`pubrec reason code invalid: 0xNN (expected 0x00, 0x10, 0x80, 0x83, 0x87, 0x90, 0x91, 0x97 or 0x99)`。
pub fn validate_pubrec_reason_code(reason_code : Int32) -> Result[Unit, String] {
  validate_qos2_reason_code(0, reason_code)
}

///|
/// 校验 PUBREL 的 Reason Code（合法值 0x00 / 0x92，§3.6.2.1 表 3-6）。
pub fn validate_pubrel_reason_code(reason_code : Int32) -> Result[Unit, String] {
  validate_qos2_reason_code(1, reason_code)
}

///|
/// 校验 PUBCOMP 的 Reason Code（合法值 0x00 / 0x92，§3.7.2.1 表 3-7）。
pub fn validate_pubcomp_reason_code(
  reason_code : Int32,
) -> Result[Unit, String] {
  validate_qos2_reason_code(2, reason_code)
}

///|
/// PUBREC / PUBREL / PUBCOMP 的 Properties：只含 0x1F Reason String（最多一次）
/// 与 0x26 User Property（可重复、保序）。缺席时为空值。
pub struct Qos2AckProperties {
  reason_string : String?
  user_properties : Array[(String, String)]
}

///|
/// 空 Properties（Reason String 缺席、无 User Property）。
pub fn Qos2AckProperties::new() -> Qos2AckProperties {
  { reason_string: None, user_properties: [], }
}

///|
/// 设置 Reason String（0x1F，UTF-8 string）。编码时校验 UTF-8 长度与 NUL。
pub fn Qos2AckProperties::with_reason_string(
  self : Qos2AckProperties,
  value : String,
) -> Qos2AckProperties {
  { ..self, reason_string: Some(value), }
}

///|
/// 追加一条 User Property（0x26，UTF-8 string pair）；多条按调用顺序编码/解码。
pub fn Qos2AckProperties::with_user_property(
  self : Qos2AckProperties,
  name : String,
  value : String,
) -> Qos2AckProperties {
  let props : Array[(String, String)] = []
  for p in self.user_properties {
    props.push(p)
  }
  props.push((name, value))
  { ..self, user_properties: props, }
}

///|
/// Properties 是否为空（Reason String 缺席且没有 User Property）。
fn qos2_ack_properties_is_empty(props : Qos2AckProperties) -> Bool {
  match props.reason_string {
    Some(_) => false
    None => props.user_properties.length() == 0
  }
}

///|
/// 编码 Reason String 属性的原始字节（不含 Properties Length 前缀）：
/// `0x1F` + UTF-8 string（2 字节大端长度 + UTF-8 字节）。
/// 超长（>65535 字节）或含 NUL 返回精确错误文本（§1.5.4）。
pub fn encode_reason_string(value : String) -> Result[Array[Int32], String] {
  match validate_utf8_field(value, "reason string") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let writer = ByteWriter::new()
  writer.push_byte(REASON_STRING_ID)
  writer.push_string(value)
  Ok(writer.bytes())
}

///|
/// 从 Properties 原始字节里解码 Reason String（0x1F，最多一次）。
///
/// 返回 `Ok(None)` 表示缺席；`Ok(Some(s))` 表示存在（可为空字符串）。拒绝：
/// - 未知属性 id → `unsupported property id 0xNN in reason string parser`；
/// - 0x1F 出现第二次 → `duplicate reason string property`；
/// - 截断 → `reason string truncated: ...`；
/// - 非法 UTF-8 或含 U+0000 → `reason string invalid UTF-8: ...` / `reason string contains NUL`。
pub fn decode_reason_string(props : Array[Int32]) -> Result[String?, String] {
  let mut pos = 0
  let mut value : String? = None
  while pos < props.length() {
    let id = props[pos]
    if id != REASON_STRING_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in reason string parser",
      )
    }
    match value {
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
    value = Some(s)
    pos = next
  }
  Ok(value)
}

///|
/// 编码完整 Properties 原始字节（不含 Properties Length 前缀）：先写 Reason
/// String（若存在），再按顺序写全部 User Property。值非法返回精确错误文本。
pub fn encode_qos2_ack_properties(
  props : Qos2AckProperties,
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
/// 从 Properties 原始字节里解码 PUBREC/PUBREL/PUBCOMP 的全部属性（0x1F / 0x26）。
///
/// 0x1F 最多一次；0x26 可重复且按线上顺序保留（同名可重复）。拒绝未知属性 id
/// （`unsupported property id 0xNN in qos2 ack property parser`）、重复 Reason
/// String（`duplicate reason string property`）与截断/非法 UTF-8/NUL（由字段名
/// 前缀的精确文本给出）。
pub fn decode_qos2_ack_properties(
  props : Array[Int32],
) -> Result[Qos2AckProperties, String] {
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
        " in qos2 ack property parser",
      )
    }
  }
  Ok({ reason_string, user_properties, })
}

///|
/// 编码 5.0 PUBREC / PUBREL / PUBCOMP 完整报文（内部共享实现）。
///
/// 规则：Reason Code 为 0x00 且 Properties 为空时省略 Reason Code 与 Properties
/// （RL = 2，与 3.1.1 编码逐字节相同）；否则写 Reason Code 并按属性跳读框架写
/// `encode_properties(raw)`（即使属性为空也写 Property Length = 0）。
fn encode_qos2_ack_v5(
  kind : Int32,
  packet_id : Int32,
  reason_code : Int32,
  props : Qos2AckProperties,
) -> Result[Array[Int32], String] {
  if packet_id < 1 || packet_id > 65535 {
    return Err(
      "control packet id must be in 1..65535, got " + packet_id.to_string(),
    )
  }
  match validate_qos2_reason_code(kind, reason_code) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let raw_props = match encode_qos2_ack_properties(props) {
    Err(e) => return Err(e)
    Ok(raw) => raw
  }
  let body = ByteWriter::new()
  body.push_u16(packet_id)
  if reason_code != 0 || raw_props.length() > 0 {
    body.push_byte(reason_code)
    for b in encode_properties(raw_props) {
      body.push_byte(b)
    }
  }
  let out = ByteWriter::new()
  out.push_byte(qos2_type_byte(kind))
  out.push_remaining_length(body.bytes().length())
  for b in body.bytes() {
    out.push_byte(b)
  }
  Ok(out.bytes())
}

///|
/// 编码 5.0 PUBREC 完整报文（level = 5）。Reason Code 合法值见
/// `validate_pubrec_reason_code`；Properties 只允许 0x1F / 0x26。
pub fn encode_pubrec_v5(
  packet_id : Int32,
  reason_code : Int32,
  props : Qos2AckProperties,
) -> Result[Array[Int32], String] {
  encode_qos2_ack_v5(0, packet_id, reason_code, props)
}

///|
/// 编码 5.0 PUBREL 完整报文（level = 5；固定头 0x62）。Reason Code 合法值
/// 0x00 / 0x92。
pub fn encode_pubrel_v5(
  packet_id : Int32,
  reason_code : Int32,
  props : Qos2AckProperties,
) -> Result[Array[Int32], String] {
  encode_qos2_ack_v5(1, packet_id, reason_code, props)
}

///|
/// 编码 5.0 PUBCOMP 完整报文（level = 5）。Reason Code 合法值 0x00 / 0x92。
pub fn encode_pubcomp_v5(
  packet_id : Int32,
  reason_code : Int32,
  props : Qos2AckProperties,
) -> Result[Array[Int32], String] {
  encode_qos2_ack_v5(2, packet_id, reason_code, props)
}

///|
/// 按协议级别编码 PUBREC：level = 4 只接受默认值（reason 0 且无属性），返回与
/// 旧 `encode_pubrec` 逐字节相同的 4 字节报文；level = 5 走 5.0 布局。
pub fn encode_pubrec_at_level(
  packet_id : Int32,
  reason_code : Int32,
  props : Qos2AckProperties,
  level : Int32,
) -> Result[Array[Int32], String] {
  if !is_negotiable_level(level) {
    return Err("unsupported protocol level: " + level.to_string())
  }
  if level == MQTT_311_LEVEL {
    if packet_id < 1 || packet_id > 65535 {
      return Err(
        "control packet id must be in 1..65535, got " + packet_id.to_string(),
      )
    }
    if reason_code != 0 || !qos2_ack_properties_is_empty(props) {
      return Err("pubrec reason code or properties require MQTT 5.0 level 5")
    }
    return Ok(encode_pubrec(packet_id))
  }
  encode_pubrec_v5(packet_id, reason_code, props)
}

///|
/// 按协议级别编码 PUBREL：level = 4 只接受默认值并返回旧 `encode_pubrel`
/// 逐字节相同的报文；level = 5 走 5.0 布局。
pub fn encode_pubrel_at_level(
  packet_id : Int32,
  reason_code : Int32,
  props : Qos2AckProperties,
  level : Int32,
) -> Result[Array[Int32], String] {
  if !is_negotiable_level(level) {
    return Err("unsupported protocol level: " + level.to_string())
  }
  if level == MQTT_311_LEVEL {
    if packet_id < 1 || packet_id > 65535 {
      return Err(
        "control packet id must be in 1..65535, got " + packet_id.to_string(),
      )
    }
    if reason_code != 0 || !qos2_ack_properties_is_empty(props) {
      return Err("pubrel reason code or properties require MQTT 5.0 level 5")
    }
    return Ok(encode_pubrel(packet_id))
  }
  encode_pubrel_v5(packet_id, reason_code, props)
}

///|
/// 按协议级别编码 PUBCOMP：level = 4 只接受默认值并返回旧 `encode_pubcomp`
/// 逐字节相同的报文；level = 5 走 5.0 布局。
pub fn encode_pubcomp_at_level(
  packet_id : Int32,
  reason_code : Int32,
  props : Qos2AckProperties,
  level : Int32,
) -> Result[Array[Int32], String] {
  if !is_negotiable_level(level) {
    return Err("unsupported protocol level: " + level.to_string())
  }
  if level == MQTT_311_LEVEL {
    if packet_id < 1 || packet_id > 65535 {
      return Err(
        "control packet id must be in 1..65535, got " + packet_id.to_string(),
      )
    }
    if reason_code != 0 || !qos2_ack_properties_is_empty(props) {
      return Err("pubcomp reason code or properties require MQTT 5.0 level 5")
    }
    return Ok(encode_pubcomp(packet_id))
  }
  encode_pubcomp_v5(packet_id, reason_code, props)
}

///|
/// 按协议级别解码 PUBREC / PUBREL / PUBCOMP（内部共享实现）。
///
/// level = 4：只有 4 字节的 `type 0x02 pid` 形态，reason 恒 0、属性恒空；
/// level = 5：接受 RL = 2（省略 reason 与属性）、RL = 3（只带 reason，没有
/// Property Length，按空属性处理）或带 Property Length 与属性的形态。严格校验
/// 固定头字节、长度、Packet Identifier 非零、Reason Code 合法值表与属性段
/// 恰好用完剩余长度。
fn decode_qos2_ack_at_level(
  data : Array[Int32],
  level : Int32,
  kind : Int32,
) -> Result[(Int32, Int32, Qos2AckProperties), String] {
  let name = qos2_kind_name(kind)
  let type_byte = qos2_type_byte(kind)
  if level == MQTT_311_LEVEL {
    match decode_packet_id(data, type_byte) {
      Ok(id) => Ok((id, 0, Qos2AckProperties::new()))
      Err(e) => Err(e)
    }
  } else if level == MQTT_5_LEVEL {
    if data.length() < 4 {
      return Err(name + " too short")
    }
    if data[0] != type_byte {
      return Err(name + " type mismatch")
    }
    let (rlen, pos) = match decode_remaining_length(data, 1) {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    if rlen < 2 {
      return Err(name + " remaining length too small")
    }
    let end = pos + rlen
    if end != data.length() {
      return Err(name + " length mismatch")
    }
    let reader = ByteReader::new(data)
    match reader.read_u16(pos) {
      Err(e) => Err(e)
      Ok((id, after_pid)) => {
        if id == 0 {
          return Err("packet id must not be zero")
        }
        if after_pid == end {
          return Ok((id, 0, Qos2AckProperties::new()))
        }
        let reason = data[after_pid]
        match validate_qos2_reason_code(kind, reason) {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
        if after_pid + 1 == end {
          return Ok((id, reason, Qos2AckProperties::new()))
        }
        match skip_properties(data, after_pid + 1) {
          Err(e) => Err(e)
          Ok((props_raw, next)) =>
            if next != end {
              Err(name + " properties length does not match remaining length")
            } else {
              match decode_qos2_ack_properties(props_raw) {
                Err(e) => Err(e)
                Ok(props) => Ok((id, reason, props))
              }
            }
        }
      }
    }
  } else {
    Err("unsupported protocol level: " + level.to_string())
  }
}

///|
/// 按协议级别解码 PUBREC，返回 `(packet_id, reason_code, properties)`。
pub fn decode_pubrec_at_level(
  data : Array[Int32],
  level : Int32,
) -> Result[(Int32, Int32, Qos2AckProperties), String] {
  decode_qos2_ack_at_level(data, level, 0)
}

///|
/// 按协议级别解码 PUBREL，返回 `(packet_id, reason_code, properties)`。
pub fn decode_pubrel_at_level(
  data : Array[Int32],
  level : Int32,
) -> Result[(Int32, Int32, Qos2AckProperties), String] {
  decode_qos2_ack_at_level(data, level, 1)
}

///|
/// 按协议级别解码 PUBCOMP，返回 `(packet_id, reason_code, properties)`。
pub fn decode_pubcomp_at_level(
  data : Array[Int32],
  level : Int32,
) -> Result[(Int32, Int32, Qos2AckProperties), String] {
  decode_qos2_ack_at_level(data, level, 2)
}

///|
/// 解码 5.0 PUBREC 完整报文（level = 5 的便捷入口）。
pub fn decode_pubrec_v5(
  data : Array[Int32],
) -> Result[(Int32, Int32, Qos2AckProperties), String] {
  decode_pubrec_at_level(data, MQTT_5_LEVEL)
}

///|
/// 解码 5.0 PUBREL 完整报文（level = 5 的便捷入口）。
pub fn decode_pubrel_v5(
  data : Array[Int32],
) -> Result[(Int32, Int32, Qos2AckProperties), String] {
  decode_pubrel_at_level(data, MQTT_5_LEVEL)
}

///|
/// 解码 5.0 PUBCOMP 完整报文（level = 5 的便捷入口）。
pub fn decode_pubcomp_v5(
  data : Array[Int32],
) -> Result[(Int32, Int32, Qos2AckProperties), String] {
  decode_pubcomp_at_level(data, MQTT_5_LEVEL)
}
