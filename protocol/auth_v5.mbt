/// MQTT 5.0 AUTH 报文（0xF0）与增强认证属性（M5.3 第十三段，0.7.23）。
///
/// 条款按 MQTT 5.0 OASIS Standard：
/// - §3.15.1：AUTH 固定头是 `0xF0`（flags 必须为 0）。§3.15.2 可变头是
///   Reason Code（1 字节）+ Properties（属性长度 + 属性）；当 Reason Code 为
///   0x00 Success 且没有 Properties 时，Reason Code 与 Property Length 都可
///   省略，此时 Remaining Length = 0（`F0 00`）。带 Reason Code 时必须带
///   Property Length（最小 RL = 2，例如 `F0 02 18 00`）；RL = 1 不合法。
/// - §3.15.2.1 表 3-13 AUTH Reason Code 合法值只有三个：
///   0x00 Success / 0x18 Continue authentication / 0x19 Re-authenticate。
/// - §3.15.2.2 AUTH Properties：
///   - 0x15 Authentication Method（UTF-8 string，最多一次）；
///   - 0x16 Authentication Data（binary data，最多一次）；
///   - 0x1F Reason String（UTF-8 string，最多一次）；
///   - 0x26 User Property（UTF-8 string pair，可重复且保序）。
///   遇到未知 id 明确报错并写明 id，不猜长度；重复、截断、非法 UTF-8/NUL
///   返回精确错误文本。AUTH 报文里的 0x15 允许缺席（沿用 CONNECT 里的
///   Authentication Method），但 CONNECT/CONNACK 的认证属性解析要求带
///   Authentication Data 时必须同时带 Authentication Method。
///
/// 本文件只解释 AUTH 这一条 5.0 路径，不改 3.1.1 的 `decode_packet` 与既有
/// 公开入口；level = 4 的按级别入口直接拒绝 AUTH（3.1.1 没有该报文）。

///|
/// Authentication Method 的属性标识符（MQTT 5.0 §2.2.2.2）。
pub const AUTHENTICATION_METHOD_ID : Int32 = 0x15

///|
/// Authentication Data 的属性标识符（MQTT 5.0 §2.2.2.2）。
pub const AUTHENTICATION_DATA_ID : Int32 = 0x16

///|
/// AUTH Reason Code：Success（§3.15.2.1）。
pub const AUTH_REASON_SUCCESS : Int32 = 0x00

///|
/// AUTH Reason Code：Continue authentication（§3.15.2.1）。
pub const AUTH_REASON_CONTINUE_AUTHENTICATION : Int32 = 0x18

///|
/// AUTH Reason Code：Re-authenticate（§3.15.2.1）。
pub const AUTH_REASON_REAUTHENTICATE : Int32 = 0x19

///|
/// AUTH Reason Code 的名字；未知值返回 None，不猜语义。
pub fn auth_reason_code_name(reason_code : Int32) -> String? {
  if reason_code == AUTH_REASON_SUCCESS {
    Some("Success")
  } else if reason_code == AUTH_REASON_CONTINUE_AUTHENTICATION {
    Some("Continue authentication")
  } else if reason_code == AUTH_REASON_REAUTHENTICATE {
    Some("Re-authenticate")
  } else {
    None
  }
}

///|
/// 校验 AUTH Reason Code 是否属于表 3-13 的三个合法值。
/// 越界错误：`auth reason code out of range: N (expected 0..255)`；
/// 非法值错误：`auth reason code invalid: 0xNN (expected 0x00, 0x18 or 0x19)`。
pub fn validate_auth_reason_code(reason_code : Int32) -> Result[Unit, String] {
  if reason_code < 0 || reason_code > 255 {
    return Err(
      "auth reason code out of range: " +
      reason_code.to_string() +
      " (expected 0..255)",
    )
  }
  if reason_code != AUTH_REASON_SUCCESS &&
    reason_code != AUTH_REASON_CONTINUE_AUTHENTICATION &&
    reason_code != AUTH_REASON_REAUTHENTICATE {
    return Err(
      "auth reason code invalid: 0x" +
      property_id_hex(reason_code) +
      " (expected 0x00, 0x18 or 0x19)",
    )
  }
  Ok(())
}

///|
/// AUTH 报文的 Properties（0x15 / 0x16 / 0x1F / 0x26）。
pub struct AuthV5Properties {
  authentication_method : String?
  authentication_data : Array[Int32]?
  reason_string : String?
  user_properties : Array[(String, String)]
}

///|
/// 空 AUTH Properties（全部属性缺席）。
pub fn AuthV5Properties::new() -> AuthV5Properties {
  {
    authentication_method: None,
    authentication_data: None,
    reason_string: None,
    user_properties: [],
  }
}

///|
/// 设置 Authentication Method（0x15，UTF-8 string）。编码时校验长度与 NUL。
pub fn AuthV5Properties::with_authentication_method(
  self : AuthV5Properties,
  value : String,
) -> AuthV5Properties {
  { ..self, authentication_method: Some(value), }
}

///|
/// 设置 Authentication Data（0x16，binary data）。保存一份拷贝，避免外部
/// 数组后续修改影响已构图的结构。
pub fn AuthV5Properties::with_authentication_data(
  self : AuthV5Properties,
  data : Array[Int32],
) -> AuthV5Properties {
  let copied : Array[Int32] = []
  for b in data {
    copied.push(b)
  }
  { ..self, authentication_data: Some(copied), }
}

///|
/// 设置 Reason String（0x1F，UTF-8 string）。
pub fn AuthV5Properties::with_reason_string(
  self : AuthV5Properties,
  value : String,
) -> AuthV5Properties {
  { ..self, reason_string: Some(value), }
}

///|
/// 追加一条 User Property（0x26，UTF-8 string pair）；多条按调用顺序编码/解码。
pub fn AuthV5Properties::with_user_property(
  self : AuthV5Properties,
  name : String,
  value : String,
) -> AuthV5Properties {
  let props : Array[(String, String)] = []
  for p in self.user_properties {
    props.push(p)
  }
  props.push((name, value))
  { ..self, user_properties: props, }
}

///|
/// 编码 Authentication Method 属性的原始字节（不含 Properties Length 前缀）：
/// `0x15` + UTF-8 string。超长或含 NUL 返回精确错误文本。
pub fn encode_authentication_method(
  value : String,
) -> Result[Array[Int32], String] {
  match validate_utf8_field(value, "authentication method") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let writer = ByteWriter::new()
  writer.push_byte(AUTHENTICATION_METHOD_ID)
  writer.push_string(value)
  Ok(writer.bytes())
}

///|
/// 编码 Authentication Data 属性的原始字节（不含 Properties Length 前缀）：
/// `0x16` + binary data（2 字节大端长度 + 原始字节）。超过 65535 字节或
/// 字节值不在 0..255 返回精确错误文本。
pub fn encode_authentication_data(
  data : Array[Int32],
) -> Result[Array[Int32], String] {
  if data.length() > 65535 {
    return Err(
      "authentication data too long: " +
      data.length().to_string() +
      " bytes (max 65535)",
    )
  }
  match validate_byte_array(data) {
    Err(e) => return Err("invalid authentication data: " + e)
    Ok(_) => ()
  }
  let writer = ByteWriter::new()
  writer.push_byte(AUTHENTICATION_DATA_ID)
  writer.push_binary(data)
  Ok(writer.bytes())
}

///|
/// AUTH Properties 里是否至少有一个字段（用于区分 RL=0 的最小 AUTH）。
fn auth_props_has_any(props : AuthV5Properties) -> Bool {
  match props.authentication_method {
    Some(_) => true
    None =>
      match props.authentication_data {
        Some(_) => true
        None =>
          match props.reason_string {
            Some(_) => true
            None => props.user_properties.length() > 0
          }
      }
  }
}

///|
/// 编码 AUTH Properties 原始字节（不含 Properties Length 前缀）。
///
/// 固定顺序：0x15 Authentication Method → 0x16 Authentication Data（若存在）→
/// 0x1F Reason String（若存在）→ 0x26 User Property（按顺序）。
/// AUTH Properties 一旦有内容就必须包含 Authentication Method（§3.15.2.2.2
/// 规定 omit 或重复都是 Protocol Error）；全空时返回空数组（对应 RL=0 的
/// Success 最小报文）。
pub fn encode_auth_properties(
  props : AuthV5Properties,
) -> Result[Array[Int32], String] {
  if auth_props_has_any(props) {
    match props.authentication_method {
      None => return Err("authentication method is required in auth packet")
      Some(_) => ()
    }
  }
  let out : Array[Int32] = []
  match props.authentication_method {
    Some(m) =>
      match encode_authentication_method(m) {
        Err(e) => return Err(e)
        Ok(raw) =>
          for b in raw {
            out.push(b)
          }
      }
    None => ()
  }
  match props.authentication_data {
    Some(d) =>
      match encode_authentication_data(d) {
        Err(e) => return Err(e)
        Ok(raw) =>
          for b in raw {
            out.push(b)
          }
      }
    None => ()
  }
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
/// 从 Properties 原始字节里解码 AUTH 报文的全部属性（0x15/0x16/0x1F/0x26）。
///
/// 0x15/0x16/0x1F 各自最多一次（重复是 Protocol Error）；0x26 可重复且按
/// 线上顺序保留（同名可重复）。AUTH 报文里允许只带 Authentication Data 而
/// 不带 Authentication Method（沿用 CONNECT 的 method），由状态机核对方法名。
/// 拒绝：
/// - 未知属性 id → `unsupported property id 0xNN in auth property parser`；
/// - 重复 → `duplicate authentication method property` /
///   `duplicate authentication data property` / `duplicate reason string property`；
/// - 截断/非法 UTF-8/NUL → `authentication method ...` / `authentication data ...` /
///   `reason string ...` / `user property ...` 前缀的精确文本。
pub fn decode_auth_properties(
  props : Array[Int32],
) -> Result[AuthV5Properties, String] {
  let mut auth_method : String? = None
  let mut data : Array[Int32]? = None
  let mut reason_string : String? = None
  let user_properties : Array[(String, String)] = []
  let mut pos = 0
  while pos < props.length() {
    let id = props[pos]
    if id == AUTHENTICATION_METHOD_ID {
      match auth_method {
        Some(_) => return Err("duplicate authentication method property")
        None => ()
      }
      let (s, next) = match
        read_utf8_field(props, pos + 1, "authentication method") {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      match validate_utf8_field(s, "authentication method") {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
      auth_method = Some(s)
      pos = next
    } else if id == AUTHENTICATION_DATA_ID {
      match data {
        Some(_) => return Err("duplicate authentication data property")
        None => ()
      }
      let (raw, next) = match
        read_binary_field(props, pos + 1, "authentication data") {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      data = Some(raw)
      pos = next
    } else if id == REASON_STRING_ID {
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
        " in auth property parser",
      )
    }
  }
  match auth_method {
    Some(_) =>
      Ok({
        authentication_method: auth_method,
        authentication_data: data,
        reason_string,
        user_properties,
      })
    None => Err("authentication method is required in auth packet")
  }
}

///|
/// 从 CONNECT/CONNACK 的 Properties 原始字节里解码认证属性（只允许 0x15 与
/// 0x16）。返回 `(Authentication Method?, Authentication Data?)`。
///
/// 与 AUTH 报文不同，CONNECT/CONNACK 的认证属性解析要求 Authentication Data
/// 出现时必须同时带 Authentication Method；重复 0x15/0x16 分别报
/// `duplicate authentication method property` / `duplicate authentication data property`；
/// 未知 id 报 `unsupported property id 0xNN in authentication property parser`。
pub fn decode_connection_authentication_properties(
  props : Array[Int32],
) -> Result[(String?, Array[Int32]?), String] {
  let mut auth_method : String? = None
  let mut data : Array[Int32]? = None
  let mut pos = 0
  while pos < props.length() {
    let id = props[pos]
    if id == AUTHENTICATION_METHOD_ID {
      match auth_method {
        Some(_) => return Err("duplicate authentication method property")
        None => ()
      }
      let (s, next) = match
        read_utf8_field(props, pos + 1, "authentication method") {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      match validate_utf8_field(s, "authentication method") {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
      auth_method = Some(s)
      pos = next
    } else if id == AUTHENTICATION_DATA_ID {
      match data {
        Some(_) => return Err("duplicate authentication data property")
        None => ()
      }
      let (raw, next) = match
        read_binary_field(props, pos + 1, "authentication data") {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      data = Some(raw)
      pos = next
    } else {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in authentication property parser",
      )
    }
  }
  match (auth_method, data) {
    (None, Some(_)) =>
      return Err("authentication data requires authentication method")
    _ => ()
  }
  Ok((auth_method, data))
}

///|
/// 从 CONNACK 的 Properties 原始字节里解码 Authentication Method / Data。
/// `decode_connack_at_level(…, 5)` 返回的原始属性段直接交给这个入口。
pub fn decode_connack_authentication_properties(
  props : Array[Int32],
) -> Result[(String?, Array[Int32]?), String] {
  decode_connection_authentication_properties(props)
}

///|
/// 从完整 5.0 CONNECT 帧里取出并解码认证属性（Authentication Method /
/// Authentication Data）。要求协议级别为 5；3.1.1 返回 Err。
///
/// 只解析到 CONNECT 可变头 Properties 为止；属性解析器只认 0x15/0x16，
/// 遇到其它属性 id 按既有单属性解析器口径明确报错、不猜长度。
pub fn decode_connect_authentication_properties(
  data : Array[Int32],
) -> Result[(String?, Array[Int32]?), String] {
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
      "connect authentication properties requires MQTT 5.0 (level 5), got " +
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
  decode_connection_authentication_properties(props)
}

///|
/// 编码 5.0 AUTH 完整报文（level = 5）：固定头 0xF0，可变头 Reason Code +
/// Properties。Reason Code 0x00 且空属性时输出最小形态 `[0xF0, 0x00]`（RL=0，
/// 规范允许省略 reason 与 property length）；其它情况写 reason + 属性长度 +
/// 属性（无属性时属性长度为 0x00，最小 RL=2）。
pub fn encode_auth_v5(
  reason_code : Int32,
  props : AuthV5Properties,
) -> Result[Array[Int32], String] {
  match validate_auth_reason_code(reason_code) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if reason_code != AUTH_REASON_SUCCESS || auth_props_has_any(props) {
    match props.authentication_method {
      None => return Err("authentication method is required in auth packet")
      Some(_) => ()
    }
  }
  let raw_props = match encode_auth_properties(props) {
    Err(e) => return Err(e)
    Ok(raw) => raw
  }
  let body = ByteWriter::new()
  if reason_code != AUTH_REASON_SUCCESS || raw_props.length() > 0 {
    body.push_byte(reason_code)
    for b in encode_properties(raw_props) {
      body.push_byte(b)
    }
  }
  let out = ByteWriter::new()
  out.push_byte(0xF0)
  out.push_remaining_length(body.bytes().length())
  for b in body.bytes() {
    out.push_byte(b)
  }
  Ok(out.bytes())
}

///|
/// 按协议级别编码 AUTH：
/// - level = 4：3.1.1 没有 AUTH 报文，直接返回
///   `auth packet requires MQTT 5.0 level 5`；
/// - level = 5：走 `encode_auth_v5`。
pub fn encode_auth_at_level(
  reason_code : Int32,
  props : AuthV5Properties,
  level : Int32,
) -> Result[Array[Int32], String] {
  if !is_negotiable_level(level) {
    return Err("unsupported protocol level: " + level.to_string())
  }
  if level == MQTT_311_LEVEL {
    return Err("auth packet requires MQTT 5.0 level 5")
  }
  encode_auth_v5(reason_code, props)
}

///|
/// 解码 5.0 AUTH 完整报文，返回 `(reason_code, properties)`。
///
/// 接受：
/// - RL=0（`F0 00`）：reason 0x00 Success、空属性；
/// - RL>=2：Reason Code + Property Length + Properties，属性段恰好用完 RL。
/// 拒绝：
/// - 报文过短 / 类型不是 0xF0 / 长度不一致（`auth too short` / `not an auth` /
///   `auth has trailing bytes` / `auth length exceeds data`）；
/// - RL=1：`auth remaining length 1 is invalid: reason code requires a properties length`；
/// - 非法 Reason Code（见 `validate_auth_reason_code`）；
/// - 属性长度与 RL 不匹配 / 属性解析错误（见 `decode_auth_properties`）。
pub fn decode_auth_v5(
  data : Array[Int32],
) -> Result[(Int32, AuthV5Properties), String] {
  if data.length() < 2 {
    return Err("auth too short")
  }
  if data[0] != 0xF0 {
    return Err("not an auth")
  }
  let (rlen, pos) = match decode_remaining_length(data, 1) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let end = pos + rlen
  if end < data.length() {
    return Err("auth has trailing bytes")
  }
  if end > data.length() {
    return Err("auth length exceeds data")
  }
  if rlen == 0 {
    return Ok((AUTH_REASON_SUCCESS, AuthV5Properties::new()))
  }
  if rlen == 1 {
    return Err(
      "auth remaining length 1 is invalid: reason code requires a properties length",
    )
  }
  let reason_code = data[pos]
  match validate_auth_reason_code(reason_code) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let (props_raw, next) = match skip_properties(data, pos + 1) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  if next != end {
    return Err("auth properties length does not match remaining length")
  }
  let props = match decode_auth_properties(props_raw) {
    Err(e) => return Err(e)
    Ok(p) => p
  }
  Ok((reason_code, props))
}

///|
/// 按协议级别解码 AUTH：
/// - level = 4：直接返回 `auth packet requires MQTT 5.0 level 5`；
/// - level = 5：走 `decode_auth_v5`。
pub fn decode_auth_at_level(
  data : Array[Int32],
  level : Int32,
) -> Result[(Int32, AuthV5Properties), String] {
  if !is_negotiable_level(level) {
    return Err("unsupported protocol level: " + level.to_string())
  }
  if level == MQTT_311_LEVEL {
    return Err("auth packet requires MQTT 5.0 level 5")
  }
  decode_auth_v5(data)
}
