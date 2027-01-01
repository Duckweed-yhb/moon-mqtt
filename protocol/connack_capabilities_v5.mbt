/// MQTT 5.0 CONNACK 服务器能力标志（M5.3 第十五段）。
///
/// 条款按 MQTT 5.0 OASIS Standard 原文核对：
/// - §3.2.2.3.4 Maximum QoS（0x24，Byte）：值只能是 0 或 1；重复出现或值不是
///   0/1 是 Protocol Error；属性缺席时 Client 使用 Maximum QoS 2。Server 不支持
///   QoS 1/2 PUBLISH 时 MUST 发送该属性 [MQTT-3.2.2-9]；Client 收到后 MUST NOT
///   发送超过该上限的 QoS PUBLISH [MQTT-3.2.2-11]，否则 Server 按 Protocol
///   Error 用 DISCONNECT 0x9B（QoS not supported）处理。
/// - §3.2.2.3.5 Retain Available（0x25，Byte）：0 表示不支持 retained messages，
///   1 表示支持，缺席默认支持；重复或非 0/1 是 Protocol Error。Client 收到 0
///   后 MUST NOT 发送 RETAIN=1 的 PUBLISH [MQTT-3.2.2-14]。
/// - §3.2.2.3.11 Wildcard Subscription Available（0x28，Byte）：0 不支持通配符
///   订阅，1 支持，缺席默认支持；重复或非 0/1 是 Protocol Error。
/// - §3.2.2.3.12 Subscription Identifiers Available（0x29，Byte）：0 不支持
///   Subscription Identifier，1 支持，缺席默认支持；重复或非 0/1 是 Protocol Error。
/// - §3.2.2.3.13 Shared Subscription Available（0x2A，Byte）：0 不支持共享订阅，
///   1 支持，缺席默认支持；重复或非 0/1 是 Protocol Error。
///
/// 本文件只解释上述五个 CONNACK 属性，不铺开 5.0 全量属性。单属性解析器只接受
/// 自身 id；混合属性段解析器额外跳过本仓已实现且长度已知的 0x11（4 字节）、
/// 0x19（1 字节）、0x21/0x22（2 字节）、0x27（4 字节）与既有 0x12/0x13，遇到
/// 其它 id 明确报错，不猜长度。

///|
/// Maximum QoS 的属性标识符（MQTT 5.0 §2.2.2.2 / §3.2.2.3.4）。
pub const MAXIMUM_QOS_ID : Int32 = 0x24

///|
/// Retain Available 的属性标识符（MQTT 5.0 §2.2.2.2 / §3.2.2.3.5）。
pub const RETAIN_AVAILABLE_ID : Int32 = 0x25

///|
/// Wildcard Subscription Available 的属性标识符（§3.2.2.3.11）。
pub const WILDCARD_SUBSCRIPTION_AVAILABLE_ID : Int32 = 0x28

///|
/// Subscription Identifiers Available 的属性标识符（§3.2.2.3.12）。
pub const SUBSCRIPTION_IDENTIFIER_AVAILABLE_ID : Int32 = 0x29

///|
/// Shared Subscription Available 的属性标识符（§3.2.2.3.13）。
pub const SHARED_SUBSCRIPTION_AVAILABLE_ID : Int32 = 0x2A

///|
/// Maximum QoS 缺席时的规范默认值（§3.2.2.3.4）：2。
pub fn maximum_qos_default() -> Int32 {
  2
}

///|
/// 把 Maximum QoS 解码结果（含缺席）折算成规范生效值：Some(0/1) → 值，None → 2。
pub fn maximum_qos_effective(value : Int32?) -> Int32 {
  match value {
    Some(v) => v
    None => maximum_qos_default()
  }
}

///|
/// 编码一个 Byte 0/1 能力属性（`id` + 1 字节值）。值不在 0..1 返回精确错误。
fn encode_capability_flag(
  id : Int32,
  value : Int32,
  field : String,
) -> Result[Array[Int32], String] {
  if value < 0 || value > 1 {
    return Err(
      field + " out of range: " + value.to_string() + " (expected 0..1)",
    )
  }
  Ok([id, value])
}

///|
/// 从 `start` 读一个 Byte 0/1 能力值，返回 (值, 下一位置)。截断与越界精确报错。
fn read_capability_flag(
  data : Array[Int32],
  start : Int32,
  field : String,
) -> Result[(Int32, Int32), String] {
  let remaining = data.length() - start
  if remaining < 1 {
    return Err(
      field + " truncated: need 1 value byte, got " + remaining.to_string(),
    )
  }
  let value = data[start]
  if value < 0 || value > 1 {
    return Err(
      field + " out of range: " + value.to_string() + " (expected 0..1)",
    )
  }
  Ok((value, start + 1))
}

///|
/// 编码 Maximum QoS 属性原始字节（`0x24` + Byte，值只能是 0 或 1）。注意：
/// 规范里 Maximum QoS 属性不允许取 2；若服务器支持 QoS 2 应省略该属性（缺席
/// 语义为 2），因此本函数对 2 返回 `maximum qos out of range: 2 (expected 0..1)`。
pub fn encode_maximum_qos(value : Int32) -> Result[Array[Int32], String] {
  encode_capability_flag(MAXIMUM_QOS_ID, value, "maximum qos")
}

///|
/// 从 Properties 原始字节解码 Maximum QoS（0x24）。返回 `Ok(None)` 表示缺席
/// （生效值 2）；`Ok(Some(0/1))` 表示存在。重复、截断、越界、未知 id 精确报错。
pub fn decode_maximum_qos(props : Array[Int32]) -> Result[Int32?, String] {
  let mut pos = 0
  let mut value : Int32? = None
  while pos < props.length() {
    let id = props[pos]
    if id != MAXIMUM_QOS_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in maximum qos parser",
      )
    }
    match value {
      Some(_) => return Err("duplicate maximum qos property")
      None => ()
    }
    let (v, next) = match read_capability_flag(props, pos + 1, "maximum qos") {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    value = Some(v)
    pos = next
  }
  Ok(value)
}

///|
/// 编码 Retain Available 属性原始字节（`0x25` + Byte 0/1）。
pub fn encode_retain_available(value : Int32) -> Result[Array[Int32], String] {
  encode_capability_flag(RETAIN_AVAILABLE_ID, value, "retain available")
}

///|
/// 解码 Retain Available（0x25）；`Ok(None)` 表示缺席（规范默认支持）。
pub fn decode_retain_available(props : Array[Int32]) -> Result[Int32?, String] {
  let mut pos = 0
  let mut value : Int32? = None
  while pos < props.length() {
    let id = props[pos]
    if id != RETAIN_AVAILABLE_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in retain available parser",
      )
    }
    match value {
      Some(_) => return Err("duplicate retain available property")
      None => ()
    }
    let (v, next) = match
      read_capability_flag(props, pos + 1, "retain available") {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    value = Some(v)
    pos = next
  }
  Ok(value)
}

///|
/// 编码 Wildcard Subscription Available 属性原始字节（`0x28` + Byte 0/1）。
pub fn encode_wildcard_subscription_available(
  value : Int32,
) -> Result[Array[Int32], String] {
  encode_capability_flag(
    WILDCARD_SUBSCRIPTION_AVAILABLE_ID,
    value,
    "wildcard subscription available",
  )
}

///|
/// 解码 Wildcard Subscription Available（0x28）；`Ok(None)` 表示缺席（默认支持）。
pub fn decode_wildcard_subscription_available(
  props : Array[Int32],
) -> Result[Int32?, String] {
  let mut pos = 0
  let mut value : Int32? = None
  while pos < props.length() {
    let id = props[pos]
    if id != WILDCARD_SUBSCRIPTION_AVAILABLE_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in wildcard subscription available parser",
      )
    }
    match value {
      Some(_) =>
        return Err("duplicate wildcard subscription available property")
      None => ()
    }
    let (v, next) = match
      read_capability_flag(props, pos + 1, "wildcard subscription available") {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    value = Some(v)
    pos = next
  }
  Ok(value)
}

///|
/// 编码 Subscription Identifiers Available 属性原始字节（`0x29` + Byte 0/1）。
pub fn encode_subscription_identifier_available(
  value : Int32,
) -> Result[Array[Int32], String] {
  encode_capability_flag(
    SUBSCRIPTION_IDENTIFIER_AVAILABLE_ID,
    value,
    "subscription identifier available",
  )
}

///|
/// 解码 Subscription Identifiers Available（0x29）；`Ok(None)` 表示缺席（默认支持）。
pub fn decode_subscription_identifier_available(
  props : Array[Int32],
) -> Result[Int32?, String] {
  let mut pos = 0
  let mut value : Int32? = None
  while pos < props.length() {
    let id = props[pos]
    if id != SUBSCRIPTION_IDENTIFIER_AVAILABLE_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in subscription identifier available parser",
      )
    }
    match value {
      Some(_) =>
        return Err("duplicate subscription identifier available property")
      None => ()
    }
    let (v, next) = match
      read_capability_flag(props, pos + 1, "subscription identifier available") {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    value = Some(v)
    pos = next
  }
  Ok(value)
}

///|
/// 编码 Shared Subscription Available 属性原始字节（`0x2A` + Byte 0/1）。
pub fn encode_shared_subscription_available(
  value : Int32,
) -> Result[Array[Int32], String] {
  encode_capability_flag(
    SHARED_SUBSCRIPTION_AVAILABLE_ID,
    value,
    "shared subscription available",
  )
}

///|
/// 解码 Shared Subscription Available（0x2A）；`Ok(None)` 表示缺席（默认支持）。
pub fn decode_shared_subscription_available(
  props : Array[Int32],
) -> Result[Int32?, String] {
  let mut pos = 0
  let mut value : Int32? = None
  while pos < props.length() {
    let id = props[pos]
    if id != SHARED_SUBSCRIPTION_AVAILABLE_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in shared subscription available parser",
      )
    }
    match value {
      Some(_) => return Err("duplicate shared subscription available property")
      None => ()
    }
    let (v, next) = match
      read_capability_flag(props, pos + 1, "shared subscription available") {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    value = Some(v)
    pos = next
  }
  Ok(value)
}

///|
/// CONNACK 能力标志五个属性（缺席保持 None，由语义层按规范折算默认值）。
pub struct ConnackCapabilitiesV5Properties {
  maximum_qos : Int32?
  retain_available : Int32?
  wildcard_subscription_available : Int32?
  subscription_identifier_available : Int32?
  shared_subscription_available : Int32?
}

///|
/// 空能力属性（五项均缺席，语义层按默认全部允许 / Maximum QoS 2 解释）。
pub fn ConnackCapabilitiesV5Properties::new() -> ConnackCapabilitiesV5Properties {
  {
    maximum_qos: None,
    retain_available: None,
    wildcard_subscription_available: None,
    subscription_identifier_available: None,
    shared_subscription_available: None,
  }
}

///|
/// 设置 Maximum QoS（0x24，只能是 0 或 1）。
pub fn ConnackCapabilitiesV5Properties::with_maximum_qos(
  self : ConnackCapabilitiesV5Properties,
  value : Int32,
) -> ConnackCapabilitiesV5Properties {
  { ..self, maximum_qos: Some(value), }
}

///|
/// 设置 Retain Available（0x25，0/1）。
pub fn ConnackCapabilitiesV5Properties::with_retain_available(
  self : ConnackCapabilitiesV5Properties,
  value : Int32,
) -> ConnackCapabilitiesV5Properties {
  { ..self, retain_available: Some(value), }
}

///|
/// 设置 Wildcard Subscription Available（0x28，0/1）。
pub fn ConnackCapabilitiesV5Properties::with_wildcard_subscription_available(
  self : ConnackCapabilitiesV5Properties,
  value : Int32,
) -> ConnackCapabilitiesV5Properties {
  { ..self, wildcard_subscription_available: Some(value), }
}

///|
/// 设置 Subscription Identifiers Available（0x29，0/1）。
pub fn ConnackCapabilitiesV5Properties::with_subscription_identifier_available(
  self : ConnackCapabilitiesV5Properties,
  value : Int32,
) -> ConnackCapabilitiesV5Properties {
  { ..self, subscription_identifier_available: Some(value), }
}

///|
/// 设置 Shared Subscription Available（0x2A，0/1）。
pub fn ConnackCapabilitiesV5Properties::with_shared_subscription_available(
  self : ConnackCapabilitiesV5Properties,
  value : Int32,
) -> ConnackCapabilitiesV5Properties {
  { ..self, shared_subscription_available: Some(value), }
}

///|
/// 编码 CONNACK 能力属性原始字节（不含 Properties Length 前缀），固定顺序
/// 0x24 → 0x25 → 0x28 → 0x29 → 0x2A；全空返回空数组。
pub fn encode_connack_capabilities_properties(
  props : ConnackCapabilitiesV5Properties,
) -> Result[Array[Int32], String] {
  let out : Array[Int32] = []
  match props.maximum_qos {
    Some(v) =>
      match encode_maximum_qos(v) {
        Err(e) => return Err(e)
        Ok(raw) =>
          for b in raw {
            out.push(b)
          }
      }
    None => ()
  }
  match props.retain_available {
    Some(v) =>
      match encode_retain_available(v) {
        Err(e) => return Err(e)
        Ok(raw) =>
          for b in raw {
            out.push(b)
          }
      }
    None => ()
  }
  match props.wildcard_subscription_available {
    Some(v) =>
      match encode_wildcard_subscription_available(v) {
        Err(e) => return Err(e)
        Ok(raw) =>
          for b in raw {
            out.push(b)
          }
      }
    None => ()
  }
  match props.subscription_identifier_available {
    Some(v) =>
      match encode_subscription_identifier_available(v) {
        Err(e) => return Err(e)
        Ok(raw) =>
          for b in raw {
            out.push(b)
          }
      }
    None => ()
  }
  match props.shared_subscription_available {
    Some(v) =>
      match encode_shared_subscription_available(v) {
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
/// 严格解析 CONNACK 能力属性段（只允许 0x24/0x25/0x28/0x29/0x2A）。
/// 各属性最多一次；重复、截断、非 0/1、未知 id 返回精确错误文本。
pub fn decode_connack_capabilities_properties(
  props : Array[Int32],
) -> Result[ConnackCapabilitiesV5Properties, String] {
  let mut maximum_qos : Int32? = None
  let mut retain_available : Int32? = None
  let mut wildcard_subscription_available : Int32? = None
  let mut subscription_identifier_available : Int32? = None
  let mut shared_subscription_available : Int32? = None
  let mut pos = 0
  while pos < props.length() {
    let id = props[pos]
    if id == MAXIMUM_QOS_ID {
      match maximum_qos {
        Some(_) => return Err("duplicate maximum qos property")
        None => ()
      }
      let (v, next) = match
        read_capability_flag(props, pos + 1, "maximum qos") {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      maximum_qos = Some(v)
      pos = next
    } else if id == RETAIN_AVAILABLE_ID {
      match retain_available {
        Some(_) => return Err("duplicate retain available property")
        None => ()
      }
      let (v, next) = match
        read_capability_flag(props, pos + 1, "retain available") {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      retain_available = Some(v)
      pos = next
    } else if id == WILDCARD_SUBSCRIPTION_AVAILABLE_ID {
      match wildcard_subscription_available {
        Some(_) =>
          return Err("duplicate wildcard subscription available property")
        None => ()
      }
      let (v, next) = match
        read_capability_flag(props, pos + 1, "wildcard subscription available") {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      wildcard_subscription_available = Some(v)
      pos = next
    } else if id == SUBSCRIPTION_IDENTIFIER_AVAILABLE_ID {
      match subscription_identifier_available {
        Some(_) =>
          return Err("duplicate subscription identifier available property")
        None => ()
      }
      let (v, next) = match
        read_capability_flag(
          props,
          pos + 1,
          "subscription identifier available",
        ) {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      subscription_identifier_available = Some(v)
      pos = next
    } else if id == SHARED_SUBSCRIPTION_AVAILABLE_ID {
      match shared_subscription_available {
        Some(_) =>
          return Err("duplicate shared subscription available property")
        None => ()
      }
      let (v, next) = match
        read_capability_flag(props, pos + 1, "shared subscription available") {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      shared_subscription_available = Some(v)
      pos = next
    } else {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in connack capabilities property parser",
      )
    }
  }
  Ok({
    maximum_qos,
    retain_available,
    wildcard_subscription_available,
    subscription_identifier_available,
    shared_subscription_available,
  })
}

///|
/// 跳过混合 CONNACK 属性段里既有且已知长度的属性（不解释其语义）：
/// 0x11（4 字节）、0x19（1 字节）、0x21/0x22（2 字节）、0x27（4 字节），
/// 以及 0x12 Assigned Client Identifier（带 2 字节长度前缀的 UTF-8 string）与
/// 0x13 Server Keep Alive（2 字节）。其它 id 返回未支持错误，不猜长度。
fn skip_known_capabilities_compat_property(
  props : Array[Int32],
  pos : Int32,
) -> Result[Int32, String] {
  let id = props[pos]
  if id == 0x12 {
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
    return Ok(next)
  }
  if id == 0x13 {
    let (_, next) = match read_server_keep_alive_value(props, pos + 1) {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    return Ok(next)
  }
  let need = if id == 0x11 {
    4
  } else if id == 0x19 {
    1
  } else if id == 0x21 || id == 0x22 {
    2
  } else if id == 0x27 {
    4
  } else {
    return Err(
      "unsupported property id 0x" +
      property_id_hex(id) +
      " in connack capabilities parser",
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
/// 从混合 CONNACK 属性段里解码五个能力标志，同时跳过本仓已实现且长度已知的
/// 既有属性 0x11/0x19/0x21/0x22/0x27 与 0x12/0x13（不解释其语义、不猜其它
/// 属性长度）。其它未知 id 报错 `unsupported property id 0xNN in connack
/// capabilities parser`。真实 Mosquitto 2.1.4 的 CONNACK 同时带 0x22/0x27/0x21，
/// 在受限配置下还会带 0x24/0x25，因此真实链路探针使用这个入口。
pub fn decode_connack_capabilities_mixed(
  props : Array[Int32],
) -> Result[ConnackCapabilitiesV5Properties, String] {
  let mut maximum_qos : Int32? = None
  let mut retain_available : Int32? = None
  let mut wildcard_subscription_available : Int32? = None
  let mut subscription_identifier_available : Int32? = None
  let mut shared_subscription_available : Int32? = None
  let mut pos = 0
  while pos < props.length() {
    let id = props[pos]
    if id == MAXIMUM_QOS_ID {
      match maximum_qos {
        Some(_) => return Err("duplicate maximum qos property")
        None => ()
      }
      let (v, next) = match
        read_capability_flag(props, pos + 1, "maximum qos") {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      maximum_qos = Some(v)
      pos = next
    } else if id == RETAIN_AVAILABLE_ID {
      match retain_available {
        Some(_) => return Err("duplicate retain available property")
        None => ()
      }
      let (v, next) = match
        read_capability_flag(props, pos + 1, "retain available") {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      retain_available = Some(v)
      pos = next
    } else if id == WILDCARD_SUBSCRIPTION_AVAILABLE_ID {
      match wildcard_subscription_available {
        Some(_) =>
          return Err("duplicate wildcard subscription available property")
        None => ()
      }
      let (v, next) = match
        read_capability_flag(props, pos + 1, "wildcard subscription available") {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      wildcard_subscription_available = Some(v)
      pos = next
    } else if id == SUBSCRIPTION_IDENTIFIER_AVAILABLE_ID {
      match subscription_identifier_available {
        Some(_) =>
          return Err("duplicate subscription identifier available property")
        None => ()
      }
      let (v, next) = match
        read_capability_flag(
          props,
          pos + 1,
          "subscription identifier available",
        ) {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      subscription_identifier_available = Some(v)
      pos = next
    } else if id == SHARED_SUBSCRIPTION_AVAILABLE_ID {
      match shared_subscription_available {
        Some(_) =>
          return Err("duplicate shared subscription available property")
        None => ()
      }
      let (v, next) = match
        read_capability_flag(props, pos + 1, "shared subscription available") {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      shared_subscription_available = Some(v)
      pos = next
    } else {
      match skip_known_capabilities_compat_property(props, pos) {
        Err(e) => return Err(e)
        Ok(next) => pos = next
      }
    }
  }
  Ok({
    maximum_qos,
    retain_available,
    wildcard_subscription_available,
    subscription_identifier_available,
    shared_subscription_available,
  })
}

///|
/// 从完整 5.0 CONNACK 帧里取出并解码五个能力标志。只按 5.0 布局校验固定头、
/// Remaining Length 与属性长度后调用 `decode_connack_capabilities_mixed`；
/// level 不是 5.0 的帧或长度不一致返回精确错误。
pub fn decode_connack_capabilities_frame(
  data : Array[Int32],
) -> Result[ConnackCapabilitiesV5Properties, String] {
  match decode_connack_at_level(data, MQTT_5_LEVEL) {
    Err(e) => Err(e)
    Ok((_connack, props)) => decode_connack_capabilities_mixed(props)
  }
}
