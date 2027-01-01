/// MQTT 5.0 CONNACK 服务端分配 / 下发的连接参数（M5.3 第十四段）。
///
/// 条款按 MQTT 5.0 OASIS Standard 原文核对：
/// - §3.2.2.3.7 Assigned Client Identifier（0x12，UTF-8 Encoded String）：
///   客户端用零长度 Client Identifier 连接时，Server MUST 在 CONNACK 里返回
///   Assigned Client Identifier [MQTT-3.2.2-16]，且必须是当前 Server 中没有
///   其它 Session 使用的新 Client Identifier；重复出现是 Protocol Error。
///   本仓客户端侧另要求该字符串非空（否则无法作为重连 Client Identifier），
///   且只允许出现在客户端请求了空 Client Identifier 的连接上（见 session 层）。
/// - §3.2.2.3.14 Server Keep Alive（0x13，Two Byte Integer）：
///   出现时 Client MUST 用该值替代 CONNECT 里发送的 Keep Alive
///   [MQTT-3.2.2-21]，缺席时 Server 必须使用 CONNECT 里的 Keep Alive
///   [MQTT-3.2.2-22]；重复出现是 Protocol Error。值域为 0..65535 的两字节
///   无符号整数（0 与 CONNECT Keep Alive=0 同义：不要求保活）。
///
/// 本文件只解释 0x12 / 0x13 两个属性与它们组合的 CONNACK 属性段，不铺开
/// 5.0 全量属性。单属性解析器只接受自身 id；混合属性段解析器只额外跳过
/// 本仓已实现且长度已知的 0x11（4 字节）、0x19（1 字节）、0x21/0x22（2
/// 字节）与 0x27（4 字节），遇到其它 id 明确报错，不猜长度。

///|
/// Assigned Client Identifier 的属性标识符（MQTT 5.0 §2.2.2.2 / §3.2.2.3.7）。
pub const ASSIGNED_CLIENT_IDENTIFIER_ID : Int32 = 0x12

///|
/// Server Keep Alive 的属性标识符（MQTT 5.0 §2.2.2.2 / §3.2.2.3.14）。
pub const SERVER_KEEP_ALIVE_ID : Int32 = 0x13

///|
/// 编码 Assigned Client Identifier 属性的原始字节（不含 Properties Length
/// 前缀）：`0x12` + UTF-8 string。空字符串（无法作为 Client Identifier 使用）、
/// 超长或含 NUL 返回精确错误文本。
pub fn encode_assigned_client_identifier(
  value : String,
) -> Result[Array[Int32], String] {
  if value == "" {
    return Err("assigned client identifier must not be empty")
  }
  match validate_utf8_field(value, "assigned client identifier") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let writer = ByteWriter::new()
  writer.push_byte(ASSIGNED_CLIENT_IDENTIFIER_ID)
  writer.push_string(value)
  Ok(writer.bytes())
}

///|
/// 从 Properties 原始字节里解码 Assigned Client Identifier（0x12）。
///
/// 返回 `Ok(None)` 表示缺席；`Ok(Some(id))` 表示存在且非空。拒绝：
/// - 未知属性 id → `unsupported property id 0xNN in assigned client identifier parser`；
/// - 重复 0x12 → `duplicate assigned client identifier property`；
/// - 空字符串 → `assigned client identifier must not be empty`；
/// - 截断 / 非法 UTF-8 / NUL → `assigned client identifier ...` 前缀的精确文本。
pub fn decode_assigned_client_identifier(
  props : Array[Int32],
) -> Result[String?, String] {
  let mut pos = 0
  let mut value : String? = None
  while pos < props.length() {
    let id = props[pos]
    if id != ASSIGNED_CLIENT_IDENTIFIER_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in assigned client identifier parser",
      )
    }
    match value {
      Some(_) => return Err("duplicate assigned client identifier property")
      None => ()
    }
    let (s, next) = match
      read_utf8_field(props, pos + 1, "assigned client identifier") {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    match validate_utf8_field(s, "assigned client identifier") {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
    if s == "" {
      return Err("assigned client identifier must not be empty")
    }
    value = Some(s)
    pos = next
  }
  Ok(value)
}

///|
/// 编码 Server Keep Alive 属性的原始字节（不含 Properties Length 前缀）：
/// `0x13` + 2 字节大端无符号整数。值域 0..65535；越界返回精确错误文本。
pub fn encode_server_keep_alive(value : Int32) -> Result[Array[Int32], String] {
  if value < 0 || value > 65535 {
    return Err(
      "server keep alive out of range: " +
      value.to_string() +
      " (expected 0..65535)",
    )
  }
  Ok([SERVER_KEEP_ALIVE_ID, (value >> 8) & 0xFF, value & 0xFF])
}

///|
/// 从 `start` 读一个 Server Keep Alive 值（2 字节大端），返回 (值, 下一位置)。
/// Two Byte Integer 无符号值域天然是 0..65535。
fn read_server_keep_alive_value(
  data : Array[Int32],
  start : Int32,
) -> Result[(Int32, Int32), String] {
  let remaining = data.length() - start
  if remaining < 2 {
    return Err(
      "server keep alive truncated: need 2 value bytes, got " +
      remaining.to_string(),
    )
  }
  let value = (data[start] << 8) | data[start + 1]
  Ok((value, start + 2))
}

///|
/// 从 Properties 原始字节里解码 Server Keep Alive（0x13）。
///
/// 返回 `Ok(None)` 表示缺席（使用 CONNECT 里的 Keep Alive）；`Ok(Some(v))`
/// 表示存在（0..65535，替代 CONNECT 值）。拒绝：
/// - 未知属性 id → `unsupported property id 0xNN in server keep alive parser`；
/// - 重复 0x13 → `duplicate server keep alive property`；
/// - 截断 → `server keep alive truncated: need 2 value bytes, got N`。
pub fn decode_server_keep_alive(props : Array[Int32]) -> Result[Int32?, String] {
  let mut pos = 0
  let mut value : Int32? = None
  while pos < props.length() {
    let id = props[pos]
    if id != SERVER_KEEP_ALIVE_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in server keep alive parser",
      )
    }
    match value {
      Some(_) => return Err("duplicate server keep alive property")
      None => ()
    }
    let (v, next) = match read_server_keep_alive_value(props, pos + 1) {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    value = Some(v)
    pos = next
  }
  Ok(value)
}

///|
/// CONNACK 里本段解释的两个服务端连接参数（0x12 / 0x13）。
pub struct ConnackAssignmentV5Properties {
  assigned_client_identifier : String?
  server_keep_alive : Int32?
}

///|
/// 空属性（两项均缺席）。
pub fn ConnackAssignmentV5Properties::new() -> ConnackAssignmentV5Properties {
  { assigned_client_identifier: None, server_keep_alive: None, }
}

///|
/// 设置 Assigned Client Identifier（0x12，UTF-8 string）。
pub fn ConnackAssignmentV5Properties::with_assigned_client_identifier(
  self : ConnackAssignmentV5Properties,
  value : String,
) -> ConnackAssignmentV5Properties {
  { ..self, assigned_client_identifier: Some(value), }
}

///|
/// 设置 Server Keep Alive（0x13，0..65535）。
pub fn ConnackAssignmentV5Properties::with_server_keep_alive(
  self : ConnackAssignmentV5Properties,
  value : Int32,
) -> ConnackAssignmentV5Properties {
  { ..self, server_keep_alive: Some(value), }
}

///|
/// 编码 CONNACK 连接参数属性原始字节（不含 Properties Length 前缀）：
/// 固定顺序 0x12 Assigned Client Identifier（若存在）→ 0x13 Server Keep Alive
/// （若存在）；全空返回空数组。
pub fn encode_connack_assignment_properties(
  props : ConnackAssignmentV5Properties,
) -> Result[Array[Int32], String] {
  let out : Array[Int32] = []
  match props.assigned_client_identifier {
    Some(v) =>
      match encode_assigned_client_identifier(v) {
        Err(e) => return Err(e)
        Ok(raw) =>
          for b in raw {
            out.push(b)
          }
      }
    None => ()
  }
  match props.server_keep_alive {
    Some(v) =>
      match encode_server_keep_alive(v) {
        Err(e) => return Err(e)
        Ok(raw) =>
          for b in raw {
            out.push(b)
          }
      }
    None => ()
  }
  Ok(out)
}

///|
/// 严格解析 CONNACK 连接参数属性段（只允许 0x12 / 0x13）。
///
/// 0x12 / 0x13 各自最多一次；重复与语法错误返回与单属性解析器一致的精确文本；
/// 其它 id 返回 `unsupported property id 0xNN in connack assignment property parser`。
pub fn decode_connack_assignment_properties(
  props : Array[Int32],
) -> Result[ConnackAssignmentV5Properties, String] {
  let mut assigned : String? = None
  let mut keep_alive : Int32? = None
  let mut pos = 0
  while pos < props.length() {
    let id = props[pos]
    if id == ASSIGNED_CLIENT_IDENTIFIER_ID {
      match assigned {
        Some(_) => return Err("duplicate assigned client identifier property")
        None => ()
      }
      let (s, next) = match
        read_utf8_field(props, pos + 1, "assigned client identifier") {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      match validate_utf8_field(s, "assigned client identifier") {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
      if s == "" {
        return Err("assigned client identifier must not be empty")
      }
      assigned = Some(s)
      pos = next
    } else if id == SERVER_KEEP_ALIVE_ID {
      match keep_alive {
        Some(_) => return Err("duplicate server keep alive property")
        None => ()
      }
      let (v, next) = match read_server_keep_alive_value(props, pos + 1) {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      keep_alive = Some(v)
      pos = next
    } else {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in connack assignment property parser",
      )
    }
  }
  Ok({ assigned_client_identifier: assigned, server_keep_alive: keep_alive, })
}

///|
/// 跳过混合 CONNACK 属性段里本仓已实现且长度已知的属性（不解释语义）：
/// 0x11 Session Expiry Interval（4 字节）、0x19 Request Response Information
/// （1 字节）、0x21 Receive Maximum（2 字节）、0x22 Topic Alias Maximum
/// （2 字节）、0x27 Maximum Packet Size（4 字节），以及 M5.3 第十五段能力
/// 标志的 0x24/0x25/0x28/0x29/0x2A（各 1 字节）。`pos` 指向 id 字节。
fn skip_known_connack_property(
  props : Array[Int32],
  pos : Int32,
) -> Result[Int32, String] {
  let id = props[pos]
  let need = if id == 0x11 {
    4
  } else if id == 0x19 {
    1
  } else if id == 0x21 || id == 0x22 {
    2
  } else if id == 0x27 {
    4
  } else if id == 0x24 || id == 0x25 || id == 0x28 || id == 0x29 || id == 0x2A {
    1
  } else {
    return Err(
      "unsupported property id 0x" +
      property_id_hex(id) +
      " in connack assignment parser",
    )
  }
  let remaining = props.length() - pos - 1
  if remaining < need {
    return Err(
      "property 0x" +
      property_id_hex(id) +
      " truncated: need " +
      need.to_string() +
      " value bytes, got " +
      remaining.to_string(),
    )
  }
  Ok(pos + 1 + need)
}

///|
/// 从混合 CONNACK 属性段里解码 Assigned Client Identifier（0x12）与
/// Server Keep Alive（0x13），同时跳过本仓已实现且长度已知的 0x11 / 0x19 /
/// 0x21 / 0x22 / 0x27（不解释其语义、不猜其它属性长度）。其它未知 id 报错
/// `unsupported property id 0xNN in connack assignment parser`。
///
/// 真实 Mosquitto 2.1.4 的 CONNACK 默认带 0x22/0x27/0x21，所以真实链路探针
/// 使用这个入口；只含 0x12/0x13 的隔离测试可用严格入口
/// `decode_connack_assignment_properties`。
pub fn decode_connack_assignment_mixed(
  props : Array[Int32],
) -> Result[ConnackAssignmentV5Properties, String] {
  let mut assigned : String? = None
  let mut keep_alive : Int32? = None
  let mut pos = 0
  while pos < props.length() {
    let id = props[pos]
    if id == ASSIGNED_CLIENT_IDENTIFIER_ID {
      match assigned {
        Some(_) => return Err("duplicate assigned client identifier property")
        None => ()
      }
      let (s, next) = match
        read_utf8_field(props, pos + 1, "assigned client identifier") {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      match validate_utf8_field(s, "assigned client identifier") {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
      if s == "" {
        return Err("assigned client identifier must not be empty")
      }
      assigned = Some(s)
      pos = next
    } else if id == SERVER_KEEP_ALIVE_ID {
      match keep_alive {
        Some(_) => return Err("duplicate server keep alive property")
        None => ()
      }
      let (v, next) = match read_server_keep_alive_value(props, pos + 1) {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      keep_alive = Some(v)
      pos = next
    } else {
      match skip_known_connack_property(props, pos) {
        Err(e) => return Err(e)
        Ok(next) => pos = next
      }
    }
  }
  Ok({ assigned_client_identifier: assigned, server_keep_alive: keep_alive, })
}

///|
/// 从完整 5.0 CONNACK 帧里取出并解码 Assigned Client Identifier / Server Keep
/// Alive。只按 5.0 布局校验固定头、Remaining Length 与属性长度后调用
/// `decode_connack_assignment_mixed`；level 不是 5.0 的帧或长度不一致返回精确错误。
pub fn decode_connack_assignment_frame(
  data : Array[Int32],
) -> Result[ConnackAssignmentV5Properties, String] {
  match decode_connack_at_level(data, MQTT_5_LEVEL) {
    Err(e) => Err(e)
    Ok((_connack, props)) => decode_connack_assignment_mixed(props)
  }
}
