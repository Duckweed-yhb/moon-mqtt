/// MQTT 5.0 DISCONNECT（0xE0）完整语义（M5.3 第十六段，0.7.26）。
///
/// 条款按 MQTT 5.0 OASIS Standard 原文（2027-01-02 取回核对）：
/// - §3.14.1：固定头第一字节必须是 0xE0（type=14，flags 全 0，[MQTT-3.14.1-1]）；
///   Remaining Length 是可变头长度（变长编码）。
/// - §3.14.2 / §3.14.2.1：可变头按顺序是 Disconnect Reason Code（Byte）与
///   Properties。Remaining Length < 1 时 Reason Code 取 0x00 Normal
///   disconnection；Reason Code 为 0x00 且没有 Properties 时 Reason Code 与
///   Property Length 都可省略，此时 RL = 0（`E0 00`）；RL = 1 时只有 Reason
///   Code、没有 Property Length（§3.14.2.2.1：RL < 2 时 Properties Length
///   视为 0）；RL >= 2 时带 Property Length（可以是 0）与 Properties。
/// - §3.14.2.1 表 3-10 Disconnect Reason Code values：合法值共 29 个，
///   并区分 Sent by（Client or Server / Client / Server）：
///   0x00, 0x04, 0x80, 0x81, 0x82, 0x83, 0x87, 0x89, 0x8B, 0x8D, 0x8E,
///   0x8F, 0x90, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9A, 0x9B,
///   0x9C, 0x9D, 0x9E, 0x9F, 0xA0, 0xA1, 0xA2；其它值按非法 Reason Code 拒绝。
/// - §3.14.2.2 DISCONNECT Properties（表 2-4）只允许四项：
///   - 0x11 Session Expiry Interval（Four Byte Integer，最多一次；重复是
///     Protocol Error）；Server MUST NOT 在 DISCONNECT 发送 [MQTT-3.14.2-2]；
///     若 CONNECT 的 Session Expiry Interval 为 0，Client 在 DISCONNECT 设
///     非零值是 Protocol Error（§3.14.2.2.2，调用方通过上下文参数核对）；
///   - 0x1C Server Reference（UTF-8 Encoded String，最多一次；重复是
///     Protocol Error）；按 §3.14.2.2.5 与 §4.11 仅由 Server 在 Reason Code
///     0x9C Use another server / 0x9D Server moved 时携带；
///   - 0x1F Reason String（UTF-8 Encoded String，最多一次；重复是 Protocol
///     Error）；
///   - 0x26 User Property（UTF-8 String Pair，可重复且保序，同名可重复）。
///   其它属性 id 一律报错，不猜长度；UTF-8 字段校验长度与 NUL。
/// - §3.14.3：DISCONNECT 没有 Payload。
///
/// 本文件只做显式 5.0 层：默认 3.1.1 `encode_disconnect()` 仍逐字节输出
/// `E0 00`；旧的 `encode_disconnect_v5_with_session_expiry` /
/// `decode_disconnect_v5_session_expiry` 保留原行为；不改 `decode_packet`。

///|
/// Server Reference 的属性标识符（MQTT 5.0 §2.2.2.2 / §3.14.2.2.5）。
pub const SERVER_REFERENCE_ID : Int32 = 0x1C

///|
/// Disconnect Reason Code: Normal disconnection（§3.14.2.1 表 3-10）。
pub const DISCONNECT_REASON_NORMAL_DISCONNECTION : Int32 = 0x00

///|
/// Disconnect Reason Code: Disconnect with Will Message（Client only）。
pub const DISCONNECT_REASON_DISCONNECT_WITH_WILL_MESSAGE : Int32 = 0x04

///|
/// Disconnect Reason Code: Unspecified error。
pub const DISCONNECT_REASON_UNSPECIFIED_ERROR : Int32 = 0x80

///|
/// Disconnect Reason Code: Malformed Packet。
pub const DISCONNECT_REASON_MALFORMED_PACKET : Int32 = 0x81

///|
/// Disconnect Reason Code: Protocol Error。
pub const DISCONNECT_REASON_PROTOCOL_ERROR : Int32 = 0x82

///|
/// Disconnect Reason Code: Implementation specific error。
pub const DISCONNECT_REASON_IMPLEMENTATION_SPECIFIC_ERROR : Int32 = 0x83

///|
/// Disconnect Reason Code: Not authorized（Server only）。
pub const DISCONNECT_REASON_NOT_AUTHORIZED : Int32 = 0x87

///|
/// Disconnect Reason Code: Server busy（Server only）。
pub const DISCONNECT_REASON_SERVER_BUSY : Int32 = 0x89

///|
/// Disconnect Reason Code: Server shutting down（Server only）。
pub const DISCONNECT_REASON_SERVER_SHUTTING_DOWN : Int32 = 0x8B

///|
/// Disconnect Reason Code: Keep Alive timeout（Server only）。
pub const DISCONNECT_REASON_KEEP_ALIVE_TIMEOUT : Int32 = 0x8D

///|
/// Disconnect Reason Code: Session taken over（Server only）。
pub const DISCONNECT_REASON_SESSION_TAKEN_OVER : Int32 = 0x8E

///|
/// Disconnect Reason Code: Topic Filter invalid（Server only）。
pub const DISCONNECT_REASON_TOPIC_FILTER_INVALID : Int32 = 0x8F

///|
/// Disconnect Reason Code: Topic Name invalid。
pub const DISCONNECT_REASON_TOPIC_NAME_INVALID : Int32 = 0x90

///|
/// Disconnect Reason Code: Receive Maximum exceeded。
pub const DISCONNECT_REASON_RECEIVE_MAXIMUM_EXCEEDED : Int32 = 0x93

///|
/// Disconnect Reason Code: Topic Alias invalid。
pub const DISCONNECT_REASON_TOPIC_ALIAS_INVALID : Int32 = 0x94

///|
/// Disconnect Reason Code: Packet too large。
pub const DISCONNECT_REASON_PACKET_TOO_LARGE : Int32 = 0x95

///|
/// Disconnect Reason Code: Message rate too high。
pub const DISCONNECT_REASON_MESSAGE_RATE_TOO_HIGH : Int32 = 0x96

///|
/// Disconnect Reason Code: Quota exceeded。
pub const DISCONNECT_REASON_QUOTA_EXCEEDED : Int32 = 0x97

///|
/// Disconnect Reason Code: Administrative action。
pub const DISCONNECT_REASON_ADMINISTRATIVE_ACTION : Int32 = 0x98

///|
/// Disconnect Reason Code: Payload format invalid。
pub const DISCONNECT_REASON_PAYLOAD_FORMAT_INVALID : Int32 = 0x99

///|
/// Disconnect Reason Code: Retain not supported（Server only）。
pub const DISCONNECT_REASON_RETAIN_NOT_SUPPORTED : Int32 = 0x9A

///|
/// Disconnect Reason Code: QoS not supported（Server only）。
pub const DISCONNECT_REASON_QOS_NOT_SUPPORTED : Int32 = 0x9B

///|
/// Disconnect Reason Code: Use another server（Server only）。
pub const DISCONNECT_REASON_USE_ANOTHER_SERVER : Int32 = 0x9C

///|
/// Disconnect Reason Code: Server moved（Server only）。
pub const DISCONNECT_REASON_SERVER_MOVED : Int32 = 0x9D

///|
/// Disconnect Reason Code: Shared Subscriptions not supported（Server only）。
pub const DISCONNECT_REASON_SHARED_SUBSCRIPTIONS_NOT_SUPPORTED : Int32 = 0x9E

///|
/// Disconnect Reason Code: Connection rate exceeded（Server only）。
pub const DISCONNECT_REASON_CONNECTION_RATE_EXCEEDED : Int32 = 0x9F

///|
/// Disconnect Reason Code: Maximum connect time（Server only）。
pub const DISCONNECT_REASON_MAXIMUM_CONNECT_TIME : Int32 = 0xA0

///|
/// Disconnect Reason Code: Subscription Identifiers not supported（Server only）。
pub const DISCONNECT_REASON_SUBSCRIPTION_IDENTIFIERS_NOT_SUPPORTED : Int32 = 0xA1

///|
/// Disconnect Reason Code: Wildcard Subscriptions not supported（Server only）。
pub const DISCONNECT_REASON_WILDCARD_SUBSCRIPTIONS_NOT_SUPPORTED : Int32 = 0xA2

///|
/// DISCONNECT 的发送方角色（用于表 3-10 的 Sent by 方向校验）。
#derive(Eq, Debug)
pub(all) enum DisconnectSender {
  Client
  Server
}

///|
pub extend DisconnectSender with Eq::{not_equal, equal}

///|
pub extend DisconnectSender with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// 表 3-10 中 Reason Code 的发送方适用类别。
#derive(Eq, Debug)
pub(all) enum DisconnectReasonSender {
  ClientOrServer
  ClientOnly
  ServerOnly
}

///|
pub extend DisconnectReasonSender with Eq::{not_equal, equal}

///|
pub extend DisconnectReasonSender with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// 按 §3.14.2.1 表 3-10 查询 Disconnect Reason Code 的发送方类别；
/// 非法/未知值返回 None（不猜）。
pub fn disconnect_reason_sender(reason_code : Int32) -> DisconnectReasonSender? {
  match reason_code {
    0x04 => Some(DisconnectReasonSender::ClientOnly)
    0x87
    | 0x89
    | 0x8B
    | 0x8D
    | 0x8E
    | 0x8F
    | 0x9A
    | 0x9B
    | 0x9C
    | 0x9D
    | 0x9E
    | 0x9F
    | 0xA0
    | 0xA1
    | 0xA2 => Some(DisconnectReasonSender::ServerOnly)
    0x00
    | 0x80
    | 0x81
    | 0x82
    | 0x83
    | 0x90
    | 0x93
    | 0x94
    | 0x95
    | 0x96
    | 0x97
    | 0x98
    | 0x99 => Some(DisconnectReasonSender::ClientOrServer)
    _ => None
  }
}

///|
/// Disconnect Reason Code 的规范名字（表 3-10）；未知值返回 None，不猜语义。
pub fn disconnect_reason_code_name(reason_code : Int32) -> String? {
  match reason_code {
    0x00 => Some("Normal disconnection")
    0x04 => Some("Disconnect with Will Message")
    0x80 => Some("Unspecified error")
    0x81 => Some("Malformed Packet")
    0x82 => Some("Protocol Error")
    0x83 => Some("Implementation specific error")
    0x87 => Some("Not authorized")
    0x89 => Some("Server busy")
    0x8B => Some("Server shutting down")
    0x8D => Some("Keep Alive timeout")
    0x8E => Some("Session taken over")
    0x8F => Some("Topic Filter invalid")
    0x90 => Some("Topic Name invalid")
    0x93 => Some("Receive Maximum exceeded")
    0x94 => Some("Topic Alias invalid")
    0x95 => Some("Packet too large")
    0x96 => Some("Message rate too high")
    0x97 => Some("Quota exceeded")
    0x98 => Some("Administrative action")
    0x99 => Some("Payload format invalid")
    0x9A => Some("Retain not supported")
    0x9B => Some("QoS not supported")
    0x9C => Some("Use another server")
    0x9D => Some("Server moved")
    0x9E => Some("Shared Subscriptions not supported")
    0x9F => Some("Connection rate exceeded")
    0xA0 => Some("Maximum connect time")
    0xA1 => Some("Subscription Identifiers not supported")
    0xA2 => Some("Wildcard Subscriptions not supported")
    _ => None
  }
}

///|
/// 校验 Disconnect Reason Code 是否属于表 3-10 的 29 个合法值。
/// 越界：`disconnect reason code out of range: N (expected 0..255)`；
/// 非法：`disconnect reason code invalid: 0xNN (expected 0x00, ... or 0xA2)`。
pub fn validate_disconnect_reason_code(
  reason_code : Int32,
) -> Result[Unit, String] {
  if reason_code < 0 || reason_code > 255 {
    return Err(
      "disconnect reason code out of range: " +
      reason_code.to_string() +
      " (expected 0..255)",
    )
  }
  match disconnect_reason_sender(reason_code) {
    Some(_) => Ok(())
    None =>
      Err(
        "disconnect reason code invalid: 0x" +
        property_id_hex(reason_code) +
        " (expected 0x00, 0x04, 0x80, 0x81, 0x82, 0x83, 0x87, 0x89, 0x8b, 0x8d, 0x8e, 0x8f, 0x90, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a, 0x9b, 0x9c, 0x9d, 0x9e, 0x9f, 0xa0, 0xa1 or 0xa2)",
      )
  }
}

///|
/// 按表 3-10 的 Sent by 校验 Reason Code 是否允许由给定角色发送。
/// 方向违规：`disconnect reason code 0xNN is server-only` /
/// `disconnect reason code 0x04 is client-only`。
pub fn validate_disconnect_reason_for_sender(
  reason_code : Int32,
  sender : DisconnectSender,
) -> Result[Unit, String] {
  match validate_disconnect_reason_code(reason_code) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match (sender, disconnect_reason_sender(reason_code)) {
    (DisconnectSender::Client, Some(DisconnectReasonSender::ServerOnly)) =>
      return Err(
        "disconnect reason code 0x" +
        property_id_hex(reason_code) +
        " is server-only",
      )
    (DisconnectSender::Server, Some(DisconnectReasonSender::ClientOnly)) =>
      return Err(
        "disconnect reason code 0x" +
        property_id_hex(reason_code) +
        " is client-only",
      )
    _ => ()
  }
  Ok(())
}

///|
/// DISCONNECT 报文允许的四个属性：0x11 Session Expiry Interval、0x1C Server
/// Reference、0x1F Reason String、0x26 User Property（可重复保序）。
pub struct DisconnectV5Properties {
  session_expiry_interval : Int64?
  server_reference : String?
  reason_string : String?
  user_properties : Array[(String, String)]
}

///|
/// 空 DISCONNECT Properties（四个属性全部缺席）。
pub fn DisconnectV5Properties::new() -> DisconnectV5Properties {
  {
    session_expiry_interval: None,
    server_reference: None,
    reason_string: None,
    user_properties: [],
  }
}

///|
/// 设置 Session Expiry Interval（0x11，4 字节大端无符号秒数）。
pub fn DisconnectV5Properties::with_session_expiry_interval(
  self : DisconnectV5Properties,
  seconds : Int64,
) -> DisconnectV5Properties {
  { ..self, session_expiry_interval: Some(seconds), }
}

///|
/// 设置 Server Reference（0x1C，UTF-8 string；仅 Server 在 0x9C/0x9D 时可带）。
pub fn DisconnectV5Properties::with_server_reference(
  self : DisconnectV5Properties,
  value : String,
) -> DisconnectV5Properties {
  { ..self, server_reference: Some(value), }
}

///|
/// 设置 Reason String（0x1F，UTF-8 string）。
pub fn DisconnectV5Properties::with_reason_string(
  self : DisconnectV5Properties,
  value : String,
) -> DisconnectV5Properties {
  { ..self, reason_string: Some(value), }
}

///|
/// 追加一条 User Property（0x26，UTF-8 string pair）；多条按调用顺序编码/解码。
pub fn DisconnectV5Properties::with_user_property(
  self : DisconnectV5Properties,
  name : String,
  value : String,
) -> DisconnectV5Properties {
  let props : Array[(String, String)] = []
  for p in self.user_properties {
    props.push(p)
  }
  props.push((name, value))
  { ..self, user_properties: props, }
}

///|
fn disconnect_props_is_empty(props : DisconnectV5Properties) -> Bool {
  match props.session_expiry_interval {
    Some(_) => false
    None =>
      match props.server_reference {
        Some(_) => false
        None =>
          match props.reason_string {
            Some(_) => false
            None => props.user_properties.length() == 0
          }
      }
  }
}

///|
/// 编码 Server Reference 属性的原始字节（`0x1C` + UTF-8 string）。超长或含
/// NUL 返回精确错误文本（§1.5.4）。
pub fn encode_server_reference(value : String) -> Result[Array[Int32], String] {
  match validate_utf8_field(value, "server reference") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let writer = ByteWriter::new()
  writer.push_byte(SERVER_REFERENCE_ID)
  writer.push_string(value)
  Ok(writer.bytes())
}

///|
/// 从 Properties 原始字节里解码 Server Reference（0x1C，最多一次）。
/// 返回 None 表示缺席；未知 id / 重复 / 截断 / 非法 UTF-8 / NUL 精确报错。
pub fn decode_server_reference(props : Array[Int32]) -> Result[String?, String] {
  let mut pos = 0
  let mut value : String? = None
  while pos < props.length() {
    let id = props[pos]
    if id != SERVER_REFERENCE_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in server reference parser",
      )
    }
    match value {
      Some(_) => return Err("duplicate server reference property")
      None => ()
    }
    let (s, next) = match read_utf8_field(props, pos + 1, "server reference") {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    match validate_utf8_field(s, "server reference") {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
    value = Some(s)
    pos = next
  }
  Ok(value)
}

///|
/// 编码 DISCONNECT Properties 原始字节（不含 Properties Length 前缀）。
/// 固定顺序：0x11 Session Expiry Interval → 0x1C Server Reference →
/// 0x1F Reason String → 0x26 User Property（按顺序）。值非法返回精确错误。
pub fn encode_disconnect_properties(
  props : DisconnectV5Properties,
) -> Result[Array[Int32], String] {
  let out : Array[Int32] = []
  match props.session_expiry_interval {
    Some(seconds) =>
      match encode_session_expiry_interval(seconds) {
        Err(e) => return Err(e)
        Ok(raw) =>
          for b in raw {
            out.push(b)
          }
      }
    None => ()
  }
  match props.server_reference {
    Some(ref_val) =>
      match encode_server_reference(ref_val) {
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
/// 从 Properties 原始字节里解码 DISCONNECT 的全部属性（0x11/0x1C/0x1F/0x26）。
/// 0x11/0x1C/0x1F 各自最多一次（重复是 Protocol Error）；0x26 可重复保序，
/// 同名可重复。未知 id 报 `unsupported property id 0xNN in disconnect property parser`。
pub fn decode_disconnect_properties(
  props : Array[Int32],
) -> Result[DisconnectV5Properties, String] {
  let mut session_expiry : Int64? = None
  let mut server_reference : String? = None
  let mut reason_string : String? = None
  let user_properties : Array[(String, String)] = []
  let mut pos = 0
  while pos < props.length() {
    let id = props[pos]
    if id == SESSION_EXPIRY_INTERVAL_ID {
      match session_expiry {
        Some(_) => return Err("duplicate session expiry interval property")
        None => ()
      }
      let remaining = props.length() - pos - 1
      if remaining < 4 {
        return Err(
          "session expiry interval truncated: need 4 value bytes, got " +
          remaining.to_string(),
        )
      }
      let v = (props[pos + 1].to_int64() << 24) |
        (props[pos + 2].to_int64() << 16) |
        (props[pos + 3].to_int64() << 8) |
        props[pos + 4].to_int64()
      session_expiry = Some(v)
      pos = pos + 5
    } else if id == SERVER_REFERENCE_ID {
      match server_reference {
        Some(_) => return Err("duplicate server reference property")
        None => ()
      }
      let (s, next) = match
        read_utf8_field(props, pos + 1, "server reference") {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      match validate_utf8_field(s, "server reference") {
        Err(e) => return Err(e)
        Ok(_) => ()
      }
      server_reference = Some(s)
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
        " in disconnect property parser",
      )
    }
  }
  Ok({
    session_expiry_interval: session_expiry,
    server_reference,
    reason_string,
    user_properties,
  })
}

///|
/// 按规范校验 DISCONNECT 的 Reason Code 方向与属性适用限制（§3.14.2.1 表 3-10、
/// §3.14.2.2.2、§3.14.2.2.5、§4.11）：
/// - Reason Code 必须属于表 3-10 且允许由 `sender` 发送
///   （0x04 Client only；0x87/0x89/0x8B/0x8D/0x8E/0x8F/0x9A/0x9B/0x9C/0x9D/
///   0x9E/0x9F/0xA0/0xA1/0xA2 Server only）；
/// - 0x11 Session Expiry Interval：Server MUST NOT 发送 [MQTT-3.14.2-2]；
///   Client 发送时，若 `connect_session_expiry` 为 Some(0) 且 DISCONNECT 值为
///   非零，按 §3.14.2.2.2 是 Protocol Error；
/// - 0x1C Server Reference：仅 Server 可发送，且仅在 Reason Code 0x9C
///   (Use another server) / 0x9D (Server moved) 时携带（§3.14.2.2.5 / §4.11）。
/// `connect_session_expiry` 为 None 表示调用方不提供 CONNECT 上下文，只做
/// 不依赖上下文的检查。
pub fn validate_disconnect_properties_for_sender(
  reason_code : Int32,
  props : DisconnectV5Properties,
  sender : DisconnectSender,
  connect_session_expiry : Int64?,
) -> Result[Unit, String] {
  match validate_disconnect_reason_for_sender(reason_code, sender) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match props.session_expiry_interval {
    Some(value) => {
      match sender {
        DisconnectSender::Server =>
          return Err(
            "session expiry interval must not be sent on a disconnect by the server",
          )
        DisconnectSender::Client => ()
      }
      match connect_session_expiry {
        Some(connect_value) =>
          if connect_value == 0L && value != 0L {
            return Err(
              "session expiry interval on disconnect must be 0 when connect session expiry interval was 0",
            )
          }
        None => ()
      }
    }
    None => ()
  }
  match props.server_reference {
    Some(_) => {
      match sender {
        DisconnectSender::Client =>
          return Err("server reference can only be sent by the server")
        DisconnectSender::Server => ()
      }
      if reason_code != DISCONNECT_REASON_USE_ANOTHER_SERVER &&
        reason_code != DISCONNECT_REASON_SERVER_MOVED {
        return Err(
          "server reference requires disconnect reason code 0x9C or 0x9D",
        )
      }
    }
    None => ()
  }
  Ok(())
}

///|
/// 编码 5.0 DISCONNECT 完整报文（结构校验，不含发送方方向语义）。
///
/// 形态：
/// - Reason Code 0x00 且无属性：最小形态 `E0 00`（RL=0，省略 reason 与属性长度）；
/// - 非 0 Reason Code 且无属性：`E0 01 <reason>`（RL=1，省略属性长度）；
/// - 有属性：`E0 <RL> <reason> <Properties Length> <Properties>`（RL>=2 必有属性长度）。
/// Reason Code 非法或属性值非法返回精确错误文本。
pub fn encode_disconnect_v5(
  reason_code : Int32,
  props : DisconnectV5Properties,
) -> Result[Array[Int32], String] {
  match validate_disconnect_reason_code(reason_code) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let raw_props = match encode_disconnect_properties(props) {
    Err(e) => return Err(e)
    Ok(raw) => raw
  }
  let body = ByteWriter::new()
  if reason_code == DISCONNECT_REASON_NORMAL_DISCONNECTION &&
    raw_props.length() == 0 {
    return Ok([0xE0, 0x00])
  }
  body.push_byte(reason_code)
  if raw_props.length() > 0 {
    for b in encode_properties(raw_props) {
      body.push_byte(b)
    }
  }
  let out = ByteWriter::new()
  out.push_byte(0xE0)
  out.push_remaining_length(body.bytes().length())
  for b in body.bytes() {
    out.push_byte(b)
  }
  Ok(out.bytes())
}

///|
/// 编码 5.0 DISCONNECT 并同时校验发送方方向/适用限制（见
/// `validate_disconnect_properties_for_sender`）。
pub fn encode_disconnect_v5_for(
  sender : DisconnectSender,
  reason_code : Int32,
  props : DisconnectV5Properties,
  connect_session_expiry : Int64?,
) -> Result[Array[Int32], String] {
  match
    validate_disconnect_properties_for_sender(
      reason_code, props, sender, connect_session_expiry,
    ) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  encode_disconnect_v5(reason_code, props)
}

///|
/// 按协议级别编码 DISCONNECT：
/// - level = 4：仅允许默认 3.1.1 形态（reason 0x00 + 无属性），返回
///   `encode_disconnect()` 的 `[0xE0, 0x00]`；非默认 reason 或任何 5.0 属性
///   分别返回 `disconnect reason code requires MQTT 5.0 level 5` /
///   `disconnect properties require MQTT 5.0 level 5`；
/// - level = 5：走 `encode_disconnect_v5`；
/// - 其它级别：`unsupported protocol level: N`。
pub fn encode_disconnect_at_level(
  reason_code : Int32,
  props : DisconnectV5Properties,
  level : Int32,
) -> Result[Array[Int32], String] {
  if !is_negotiable_level(level) {
    return Err("unsupported protocol level: " + level.to_string())
  }
  if level == MQTT_311_LEVEL {
    if reason_code != DISCONNECT_REASON_NORMAL_DISCONNECTION {
      return Err("disconnect reason code requires MQTT 5.0 level 5")
    }
    if !disconnect_props_is_empty(props) {
      return Err("disconnect properties require MQTT 5.0 level 5")
    }
    return Ok(encode_disconnect())
  }
  encode_disconnect_v5(reason_code, props)
}

///|
/// 解码 5.0 DISCONNECT 完整报文，返回 `(reason_code, properties)`。
///
/// 接受：
/// - RL=0（`E0 00`）：reason 0x00、空属性；
/// - RL=1：Reason Code，无属性（Properties Length 省略，按规范视为 0）；
/// - RL>=2：Reason Code + Property Length + Properties，属性段恰好用完 RL
///   （Property Length 可以是 0）。
/// 拒绝：报文过短、固定头 flags 非 0、非 DISCONNECT、长度不一致、尾随字节、
/// 非法 Reason Code、属性长度不匹配、重复/未知属性、截断、非法 UTF-8/NUL。
pub fn decode_disconnect_v5(
  data : Array[Int32],
) -> Result[(Int32, DisconnectV5Properties), String] {
  if data.length() < 2 {
    return Err("disconnect too short")
  }
  if data[0] != 0xE0 {
    if (data[0] & 0xF0) == 0xE0 {
      return Err("disconnect fixed header flags must be 0")
    }
    return Err("not a disconnect")
  }
  let (rlen, pos) = match decode_remaining_length(data, 1) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let end = pos + rlen
  if end < data.length() {
    return Err("disconnect has trailing bytes")
  }
  if end > data.length() {
    return Err("disconnect length exceeds data")
  }
  if rlen == 0 {
    return Ok(
      (DISCONNECT_REASON_NORMAL_DISCONNECTION, DisconnectV5Properties::new()),
    )
  }
  let reason_code = data[pos]
  match validate_disconnect_reason_code(reason_code) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if rlen == 1 {
    return Ok((reason_code, DisconnectV5Properties::new()))
  }
  let (props_raw, next) = match skip_properties(data, pos + 1) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  if next != end {
    return Err("disconnect properties length does not match remaining length")
  }
  let props = match decode_disconnect_properties(props_raw) {
    Err(e) => return Err(e)
    Ok(p) => p
  }
  Ok((reason_code, props))
}

///|
/// 解码 5.0 DISCONNECT 并按发送方角色与 CONNECT 上下文校验方向/适用限制
/// （见 `validate_disconnect_properties_for_sender`）。
pub fn decode_disconnect_v5_for(
  data : Array[Int32],
  sender : DisconnectSender,
  connect_session_expiry : Int64?,
) -> Result[(Int32, DisconnectV5Properties), String] {
  let (reason_code, props) = match decode_disconnect_v5(data) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  match
    validate_disconnect_properties_for_sender(
      reason_code, props, sender, connect_session_expiry,
    ) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  Ok((reason_code, props))
}

///|
/// 按协议级别解码 DISCONNECT：
/// - level = 4：只接受 3.1.1 的 `E0 00`；其它（非默认 reason 或 5.0 属性）
///   返回 `disconnect reason code or properties require MQTT 5.0 level 5`；
/// - level = 5：走 `decode_disconnect_v5`；
/// - 其它级别：`unsupported protocol level: N`。
pub fn decode_disconnect_at_level(
  data : Array[Int32],
  level : Int32,
) -> Result[(Int32, DisconnectV5Properties), String] {
  if !is_negotiable_level(level) {
    return Err("unsupported protocol level: " + level.to_string())
  }
  if level == MQTT_311_LEVEL {
    if data.length() < 2 {
      return Err("disconnect too short")
    }
    if data[0] != 0xE0 {
      if (data[0] & 0xF0) == 0xE0 {
        return Err("disconnect fixed header flags must be 0")
      }
      return Err("not a disconnect")
    }
    if data.length() != 2 || data[1] != 0x00 {
      return Err(
        "disconnect reason code or properties require MQTT 5.0 level 5",
      )
    }
    return Ok(
      (DISCONNECT_REASON_NORMAL_DISCONNECTION, DisconnectV5Properties::new()),
    )
  }
  decode_disconnect_v5(data)
}
