/// CONNECT 报文（3.1.1 §3.1）编码与 CONNACK 应答（§3.2）解码。

///|
/// 客户端发起连接参数。
pub struct ConnectPacket {
  client_id : String
  keep_alive : Int32
  clean_session : Bool
  username : String?
  password : Array[Int32]?
  will_topic : String?
  will_message : Array[Int32]?
  will_qos : QoS
  will_retain : Bool
  will_properties : WillProperties
  /// MQTT 5.0 CONNECT Properties 里的 Request Response Information（0x19）。
  /// None 表示属性缺席（编码时不写 0x19）；Some(0/1) 时写入 0x19 + 1 字节。
  request_response_information : Int32?
  /// MQTT 5.0 CONNECT Properties 里的 Request Problem Information（0x17）。
  /// None 表示属性缺席（规范默认 1，编码时不写 0x17）；Some(0/1) 时写入 0x17 + 1 字节。
  request_problem_information : Int32?
  /// MQTT 5.0 CONNECT Properties 里的 Topic Alias Maximum（0x22，客户端能接收的别名上限）。
  /// None 表示属性缺席（规范默认 0，不接受任何别名）；Some(0..65535) 时写入 0x22 + 2 字节。
  topic_alias_maximum : Int32?
  /// MQTT 5.0 CONNECT Properties 里的 Receive Maximum（0x21，客户端愿意并发处理的
  /// QoS 1/2 PUBLISH 上限）。None 表示缺席（规范默认 65535）；Some(1..65535) 时写 0x21。
  receive_maximum : Int32?
  /// MQTT 5.0 CONNECT Properties 里的 Maximum Packet Size（0x27，客户端能接受的报文
  /// 最大字节数）。None 表示缺席（不限制）；Some(1..4294967295) 时写 0x27 + 4 字节。
  maximum_packet_size : UInt32?
  /// MQTT 5.0 CONNECT Properties 里的 Authentication Method（0x15，UTF-8 string）。
  /// None 表示缺席（不走增强认证）；Some 时 level 5 写入 0x15。
  authentication_method : String?
  /// MQTT 5.0 CONNECT Properties 里的 Authentication Data（0x16，binary data）。
  /// None 表示缺席；Some 时必须同时设置 authentication_method，level 5 写入 0x16。
  authentication_data : Array[Int32]?
}

///|
/// 最小 CONNECT 参数：默认 keep_alive=60、clean_session=true、无认证无遗嘱。
pub fn ConnectPacket::new(client_id : String) -> ConnectPacket {
  return {
    client_id,
    keep_alive: 60,
    clean_session: true,
    username: None,
    password: None,
    will_topic: None,
    will_message: None,
    will_qos: QoS::AtMostOnce,
    will_retain: false,
    will_properties: WillProperties::new(),
    request_response_information: None,
    request_problem_information: None,
    topic_alias_maximum: None,
    receive_maximum: None,
    maximum_packet_size: None,
    authentication_method: None,
    authentication_data: None,
  }
}

///|
/// 设置 keep_alive（秒，0 = 不发 PINGREQ）。
pub fn ConnectPacket::with_keep_alive(
  self : ConnectPacket,
  secs : Int32,
) -> ConnectPacket {
  { ..self, keep_alive: secs, }
}

///|
/// 设置 clean_session。false = 让 broker 保留同名 client_id 的会话。
pub fn ConnectPacket::with_clean_session(
  self : ConnectPacket,
  v : Bool,
) -> ConnectPacket {
  { ..self, clean_session: v, }
}

///|
/// 设置 Client Identifier（ClientID）。用于 MQTT 5.0 CONNACK 返回 Assigned
/// Client Identifier（0x12）后重建后续重连的 CONNECT（见
/// `session/connack_params_v5.mbt`）；默认与旧输出逐字节不变。
pub fn ConnectPacket::with_client_id(
  self : ConnectPacket,
  value : String,
) -> ConnectPacket {
  { ..self, client_id: value, }
}

///|
/// 设置用户名密码（两者必须同时给或同时 None）。
pub fn ConnectPacket::with_auth(
  self : ConnectPacket,
  user : String,
  pass : Array[Int32],
) -> ConnectPacket {
  { ..self, username: Some(user), password: Some(pass), }
}

///|
/// 设置遗嘱（Will）：连接异常掉线时 broker 会向 will_topic 发 will_message。
/// qos / retain 同 PUBLISH 语义。
pub fn ConnectPacket::with_will(
  self : ConnectPacket,
  topic : String,
  msg : Array[Int32],
  qos : QoS,
  retain : Bool,
) -> ConnectPacket {
  {
    ..self,
    will_topic: Some(topic),
    will_message: Some(msg),
    will_qos: qos,
    will_retain: retain,
  }
}

///|
/// 设置 5.0 Will Properties（白名单编码/解码见 `will_properties.mbt`）。
/// 3.1.1（level 4）带非空 Will Properties 会在编码时 abort；默认空属性不变。
pub fn ConnectPacket::with_will_properties(
  self : ConnectPacket,
  props : WillProperties,
) -> ConnectPacket {
  { ..self, will_properties: props, }
}

///|
/// 设置 5.0 CONNECT Properties 的 Request Response Information（0x19，0/1）。
/// 3.1.1（level 4）带该属性会在编码时 abort；默认 None 与旧输出逐字节相同。
pub fn ConnectPacket::with_request_response_information(
  self : ConnectPacket,
  value : Int32,
) -> ConnectPacket {
  { ..self, request_response_information: Some(value), }
}

///|
/// 设置 5.0 CONNECT Properties 的 Request Problem Information（0x17，0/1）。
/// 缺席时规范默认 1；0 表示 Server 不应在 PUBLISH/CONNACK/DISCONNECT 之外的
/// 报文里发 Reason String / User Property（语义只写注释与文档口径）。
/// 3.1.1（level 4）带该属性会在编码时 abort；默认 None 与旧输出逐字节相同。
pub fn ConnectPacket::with_request_problem_information(
  self : ConnectPacket,
  value : Int32,
) -> ConnectPacket {
  { ..self, request_problem_information: Some(value), }
}

///|
/// 设置 5.0 CONNECT Properties 的 Topic Alias Maximum（0x22，0..65535，0 表示
/// 不接受任何服务端发来的别名）。3.1.1（level 4）带该属性会在编码时 abort；
/// 默认 None 与旧输出逐字节相同。
pub fn ConnectPacket::with_topic_alias_maximum(
  self : ConnectPacket,
  value : Int32,
) -> ConnectPacket {
  { ..self, topic_alias_maximum: Some(value), }
}

///|
/// 设置 5.0 CONNECT Properties 的 Receive Maximum（0x21，1..65535；0 非法）。
/// 3.1.1（level 4）带该属性会在编码时 abort；默认 None（缺席默认 65535）与
/// 旧输出逐字节相同。
pub fn ConnectPacket::with_receive_maximum(
  self : ConnectPacket,
  value : Int32,
) -> ConnectPacket {
  { ..self, receive_maximum: Some(value), }
}

///|
/// 设置 5.0 CONNECT Properties 的 Maximum Packet Size（0x27，1..4294967295；
/// 0 非法）。3.1.1（level 4）带该属性会在编码时 abort；默认 None（不限制）与
/// 旧输出逐字节相同。
pub fn ConnectPacket::with_maximum_packet_size(
  self : ConnectPacket,
  value : UInt32,
) -> ConnectPacket {
  { ..self, maximum_packet_size: Some(value), }
}

///|
/// 设置 5.0 CONNECT Properties 的 Authentication Method（0x15，UTF-8 string）。
/// 3.1.1（level 4）带该属性会在编码时 abort；默认 None 与旧输出逐字节相同。
pub fn ConnectPacket::with_authentication_method(
  self : ConnectPacket,
  value : String,
) -> ConnectPacket {
  { ..self, authentication_method: Some(value), }
}

///|
/// 设置 5.0 CONNECT Properties 的 Authentication Data（0x16，binary data）。
/// 需要同时设置 authentication_method（否则编码时 abort）；
/// 3.1.1（level 4）带该属性会在编码时 abort；默认 None 与旧输出逐字节相同。
pub fn ConnectPacket::with_authentication_data(
  self : ConnectPacket,
  data : Array[Int32],
) -> ConnectPacket {
  let copied : Array[Int32] = []
  for b in data {
    copied.push(b)
  }
  { ..self, authentication_data: Some(copied), }
}

///|
/// 把 CONNECT 编码为完整报文（含固定头）。
///
/// §3.1.3.1：client_id 为空时 clean_session 必须为 1，否则 broker 必须回
/// IdentifierRejected。这一条在编码侧先拒，别把一次注定失败的握手发出去。
pub fn encode_connect(pkt : ConnectPacket) -> Array[Int32] {
  return encode_connect_at_level(pkt, MQTT_311_LEVEL)
}

///|
/// 按指定协议级别编码 CONNECT（M5.1）。level 只能是 4（3.1.1）或 5（5.0）。
///
/// level = 4 与 `encode_connect` 逐字节相同；level = 5 只差两处布局：
/// - 级别字节写 5，并在 keep_alive 之后插入 Properties Length；默认空属性
///   仍是 0x00；
/// - 带遗嘱时在遗嘱主题前插入 Will Properties Length；默认空属性仍是 0x00，
///   设置 `will_properties` 时写白名单属性（0.7.6 M5.3 第四段）；
/// - 设置 `request_response_information` 时在 CONNECT Properties 写 0x19 属性
///   （0.7.8 M5.3 第六段）；
/// - 设置 `request_problem_information` 时在 CONNECT Properties 写 0x17 属性
///   （0.7.16 M5.3 第十段，顺序接在既有属性之后）；
/// - 设置 `topic_alias_maximum` 时在 CONNECT Properties 写 0x22 属性
///   （0.7.10 M5.3 第八段）；
/// - 设置 `receive_maximum` / `maximum_packet_size` 时写 0x21 / 0x27 属性
///   （0.7.11 M5.3 第九段，顺序接在既有属性之后）。
///
/// 白名单外的属性不猜不铺开；`encode_will_properties` 只编六个白名单属性与
/// 原样保留的 `unknown_raw`。
pub fn encode_connect_at_level(
  pkt : ConnectPacket,
  level : Int32,
) -> Array[Int32] {
  let will_raw = match encode_will_properties(pkt.will_properties) {
    Ok(raw) => raw
    Err(e) => abort("mqtt: " + e)
  }
  if level == MQTT_311_LEVEL && will_raw.length() > 0 {
    abort("mqtt: will properties require MQTT 5.0 level 5")
  }
  encode_connect_impl(pkt, level, [], will_raw)
}

///|
/// 内部实现：`encode_connect_at_level` 与 M5.3 的单属性入口共用。
/// `v5_props` 是 5.0 CONNECT 可变头 Properties 的原始属性字节（不含长度前缀）；
/// `will_props_raw` 是 5.0 Will Properties 的原始属性字节（不含长度前缀）。
/// 为空时输出与旧实现逐字节相同（对应 Properties Length = 0x00）。
fn encode_connect_impl(
  pkt : ConnectPacket,
  level : Int32,
  v5_props : Array[Int32],
  will_props_raw : Array[Int32],
) -> Array[Int32] {
  if !is_negotiable_level(level) {
    abort("mqtt: unsupported protocol level: " + level.to_string())
  }
  if level == MQTT_311_LEVEL {
    match pkt.request_response_information {
      Some(_) =>
        abort("mqtt: request response information requires MQTT 5.0 level 5")
      None => ()
    }
    match pkt.request_problem_information {
      Some(_) =>
        abort("mqtt: request problem information requires MQTT 5.0 level 5")
      None => ()
    }
    match pkt.topic_alias_maximum {
      Some(_) => abort("mqtt: topic alias maximum requires MQTT 5.0 level 5")
      None => ()
    }
    match pkt.receive_maximum {
      Some(_) => abort("mqtt: receive maximum requires MQTT 5.0 level 5")
      None => ()
    }
    match pkt.maximum_packet_size {
      Some(_) => abort("mqtt: maximum packet size requires MQTT 5.0 level 5")
      None => ()
    }
    match pkt.authentication_method {
      Some(_) => abort("mqtt: authentication method requires MQTT 5.0 level 5")
      None => ()
    }
    match pkt.authentication_data {
      Some(_) => abort("mqtt: authentication data requires MQTT 5.0 level 5")
      None => ()
    }
  }
  match (pkt.authentication_method, pkt.authentication_data) {
    (None, Some(_)) =>
      abort(
        "mqtt: authentication data requires authentication method (§3.1.2.11)",
      )
    _ => ()
  }
  if pkt.client_id == "" && !pkt.clean_session {
    abort("mqtt: empty client id requires clean_session=true")
  }
  // §3.1.2.11 [MQTT-3.1.2-12]：Password 标志置 1 时 User Name 标志必须置 1；
  // 反过来 §3.1.2.10 规定 User Name 为 0 时 Password 必须为 0。公开结构体可以
  // 绕过 with_auth 直接拼出「有密码没用户名」，编码侧先挡下，不把必然被 broker
  // 当协议错误断连的帧编出去。
  match (pkt.username, pkt.password) {
    (None, Some(_)) => abort("mqtt: password requires username (§3.1.2.11)")
    _ => ()
  }
  // §3.1.2.9：Will Message 标志只在 Will Topic 标志存在时才有意义；
  // 反过来「有遗嘱消息没遗嘱主题」是单侧不一致，编码侧先挡下。
  match (pkt.will_topic, pkt.will_message) {
    (None, Some(_)) =>
      abort("mqtt: will message requires will topic (§3.1.2.9)")
    _ => ()
  }
  // 遗嘱主题本质是一条 PUBLISH topic name，通配符 / NUL / 超长同样不允许。
  match pkt.will_topic {
    Some(t) =>
      match validate_topic_name(t) {
        Ok(_) => ()
        Err(e) => abort("mqtt: invalid will topic: " + e)
      }
    None =>
      if will_props_raw.length() > 0 {
        abort("mqtt: will properties require will topic (§3.1.2.9)")
      }
  }
  if level == MQTT_311_LEVEL && will_props_raw.length() > 0 {
    abort("mqtt: will properties require MQTT 5.0 level 5")
  }
  // 可变头：协议名 + 级别 + 连接标志 + 保持连接
  let vh = ByteWriter::new()
  vh.push_string("MQTT")
  vh.push_byte(level) // protocol level: 4 = 3.1.1, 5 = 5.0（M5.1 可配）
  let mut flags = 0
  if pkt.clean_session {
    flags = flags | 0x02
  }
  match pkt.username {
    Some(_) => flags = flags | 0x80
    None => ()
  }
  match pkt.password {
    Some(_) => flags = flags | 0x40
    None => ()
  }
  match pkt.will_topic {
    Some(_) => {
      flags = flags | 0x04
      if pkt.will_retain {
        flags = flags | 0x20
      }
      flags = flags | ((qos_value(pkt.will_qos) << 3) & 0x18)
    }
    None => ()
  }
  vh.push_byte(flags)
  vh.push_u16(pkt.keep_alive)
  // 5.0 可变头：keep_alive 之后是 Properties。M5.2 的默认入口传空属性，
  // 这里输出一个 0x00 占位；M5.3 的单属性入口通过 v5_props 传原始属性字节。
  if level == MQTT_5_LEVEL {
    let props = ByteWriter::new()
    for b in v5_props {
      props.push_byte(b)
    }
    match pkt.request_response_information {
      Some(v) =>
        match encode_request_response_information(v) {
          Ok(raw) =>
            for b in raw {
              props.push_byte(b)
            }
          Err(e) => abort("mqtt: " + e)
        }
      None => ()
    }
    match pkt.topic_alias_maximum {
      Some(v) =>
        match encode_topic_alias_maximum(v) {
          Ok(raw) =>
            for b in raw {
              props.push_byte(b)
            }
          Err(e) => abort("mqtt: " + e)
        }
      None => ()
    }
    match pkt.receive_maximum {
      Some(v) =>
        match encode_receive_maximum(v) {
          Ok(raw) =>
            for b in raw {
              props.push_byte(b)
            }
          Err(e) => abort("mqtt: " + e)
        }
      None => ()
    }
    match pkt.maximum_packet_size {
      Some(v) =>
        match encode_maximum_packet_size(v) {
          Ok(raw) =>
            for b in raw {
              props.push_byte(b)
            }
          Err(e) => abort("mqtt: " + e)
        }
      None => ()
    }
    match pkt.request_problem_information {
      Some(v) =>
        match encode_request_problem_information(v) {
          Ok(raw) =>
            for b in raw {
              props.push_byte(b)
            }
          Err(e) => abort("mqtt: " + e)
        }
      None => ()
    }
    match pkt.authentication_method {
      Some(v) =>
        match encode_authentication_method(v) {
          Ok(raw) =>
            for b in raw {
              props.push_byte(b)
            }
          Err(e) => abort("mqtt: " + e)
        }
      None => ()
    }
    match pkt.authentication_data {
      Some(v) =>
        match encode_authentication_data(v) {
          Ok(raw) =>
            for b in raw {
              props.push_byte(b)
            }
          Err(e) => abort("mqtt: " + e)
        }
      None => ()
    }
    for b in encode_properties(props.bytes()) {
      vh.push_byte(b)
    }
  }

  // 载荷：clientId, will topic+message, username, password（按标志位顺序）
  let pl = ByteWriter::new()
  pl.push_string(pkt.client_id)
  match pkt.will_topic {
    Some(t) => {
      // 5.0 载荷：遗嘱属性段在遗嘱主题之前；空属性输出 0x00，白名单属性写完整段。
      if level == MQTT_5_LEVEL {
        for b in encode_properties(will_props_raw) {
          pl.push_byte(b)
        }
      }
      pl.push_string(t)
      match pkt.will_message {
        Some(m) => pl.push_binary(m)
        None => pl.push_binary([])
      }
    }
    None => ()
  }
  match pkt.username {
    Some(u) => pl.push_string(u)
    None => ()
  }
  match pkt.password {
    Some(p) => pl.push_binary(p)
    None => ()
  }

  // 组装
  let body = ByteWriter::new()
  for b in vh.bytes() {
    body.push_byte(b)
  }
  for b in pl.bytes() {
    body.push_byte(b)
  }
  let out = ByteWriter::new()
  out.push_byte(0x10)
  out.push_remaining_length(body.bytes().length())
  for b in body.bytes() {
    out.push_byte(b)
  }
  return out.bytes()
}

///|
/// CONNACK 返回码（3.1.1 §3.2.2.3）。
#derive(Eq, Debug)
pub enum ConnectReturnCode {
  ConnectionAccepted
  UnacceptableProtocolVersion
  IdentifierRejected
  ServerUnavailable
  BadUsernameOrPassword
  NotAuthorized
}

///|
pub extend ConnectReturnCode with Eq::{not_equal, equal}

///|
pub extend ConnectReturnCode with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// 返回码字节值到枚举；未知值返回 None。
pub fn return_code_from_int(v : Int32) -> ConnectReturnCode? {
  match v {
    0 => Some(ConnectReturnCode::ConnectionAccepted)
    1 => Some(ConnectReturnCode::UnacceptableProtocolVersion)
    2 => Some(ConnectReturnCode::IdentifierRejected)
    3 => Some(ConnectReturnCode::ServerUnavailable)
    4 => Some(ConnectReturnCode::BadUsernameOrPassword)
    5 => Some(ConnectReturnCode::NotAuthorized)
    _ => None
  }
}

///|
/// 解码后的 CONNACK。
pub struct Connack {
  session_present : Bool
  return_code : ConnectReturnCode
}

///|
/// 解码 CONNACK。data 为完整报文（含固定头）。
pub fn decode_connack(data : Array[Int32]) -> Result[Connack, String] {
  if data.length() < 4 {
    return Err("connack too short")
  }
  if data[0] != 0x20 {
    return Err("not a connack")
  }
  if data[1] != 2 {
    return Err("connack remaining length != 2")
  }
  let ack_flags = data[2]
  // §3.2.2.1：acknowledge flags 的 bit 7-1 是保留位，必须为 0。
  if (ack_flags & 0xFE) != 0 {
    return Err("connack reserved flags must be zero")
  }
  let session_present = (ack_flags & 0x01) == 1
  match return_code_from_int(data[3]) {
    Some(rc) => {
      // §3.2.2.1.2：连接被拒时 session present 必须为 0。
      match rc {
        ConnectReturnCode::ConnectionAccepted => ()
        _ =>
          if session_present {
            return Err(
              "connack session present must be 0 when the connection is refused",
            )
          }
      }
      Ok({ session_present, return_code: rc, })
    }
    None => Err("unknown connack return code")
  }
}

///|
/// 按协议级别解码 CONNACK（M5.1），返回 (Connack, properties 原始字节)。
///
/// level = 4：直接走 `decode_connack`，属性字节恒为空数组，3.1.1 路径一字节不变。
/// level = 5：CONNACK 可变头是 ack flags + reason code + Properties。reason 只映射
/// 两个值——0（Success）与 132（0x84 Unsupported Protocol Version，映射到同一个
/// `UnacceptableProtocolVersion` 供判版用）；其它 5.0 原因码尚未建表（M5.3），
/// 遇到直接报错并点明未映射，不猜语义。
/// 属性段按 M5.2 只跳过：返回原始字节供调用方透传或丢弃，不解释任何属性。
pub fn decode_connack_at_level(
  data : Array[Int32],
  level : Int32,
) -> Result[(Connack, Array[Int32]), String] {
  if level == MQTT_311_LEVEL {
    match decode_connack(data) {
      Ok(connack) => Ok((connack, []))
      Err(e) => Err(e)
    }
  } else if level == MQTT_5_LEVEL {
    decode_connack_v5(data)
  } else {
    Err("unsupported protocol level: " + level.to_string())
  }
}

///|
/// 5.0 CONNACK 解码：ack flags + reason code + Properties（长度 + 原始字节）。
fn decode_connack_v5(
  data : Array[Int32],
) -> Result[(Connack, Array[Int32]), String] {
  if data.length() < 2 {
    return Err("connack too short")
  }
  if data[0] != 0x20 {
    return Err("not a connack")
  }
  let (rlen, pos) = match decode_remaining_length(data, 1) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let end = pos + rlen
  if end > data.length() {
    return Err("connack length exceeds data")
  }
  if end < data.length() {
    return Err("connack has trailing bytes")
  }
  if pos + 2 > end {
    return Err("connack too short")
  }
  let ack_flags = data[pos]
  if (ack_flags & 0xFE) != 0 {
    return Err("connack reserved flags must be zero")
  }
  let session_present = (ack_flags & 0x01) == 1
  let reason = data[pos + 1]
  let return_code = match reason {
    0 => ConnectReturnCode::ConnectionAccepted
    132 => ConnectReturnCode::UnacceptableProtocolVersion
    _ =>
      return Err(
        "mqtt5 connack reason code " +
        reason.to_string() +
        " is not mapped yet (M5.3)",
      )
  }
  let (properties, next) = match skip_properties(data, pos + 2) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  if next != end {
    return Err("connack properties length does not match remaining length")
  }
  match return_code {
    ConnectReturnCode::ConnectionAccepted => ()
    _ =>
      if session_present {
        return Err(
          "connack session present must be 0 when the connection is refused",
        )
      }
  }
  Ok(({ session_present, return_code, }, properties))
}

///|
test "encode_connect minimal" {
  let pkt = ConnectPacket::new("client-1")
  let bytes = encode_connect(pkt)
  assert_eq(bytes, [
    0x10, 0x14, 0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x04, 0x02, 0x00, 0x3C, 0x00,
    0x08, 0x63, 0x6C, 0x69, 0x65, 0x6E, 0x74, 0x2D, 0x31,
  ])
}

///|
test "encode_connect with auth and will" {
  let pkt = {
    client_id: "c2",
    keep_alive: 30,
    clean_session: false,
    username: Some("u1"),
    password: Some([0x01, 0x02]),
    will_topic: Some("w/t"),
    will_message: Some([0xAA]),
    will_qos: QoS::AtLeastOnce,
    will_retain: true,
    will_properties: WillProperties::new(),
    request_response_information: None,
    request_problem_information: None,
    topic_alias_maximum: None,
    receive_maximum: None,
    maximum_packet_size: None,
    authentication_method: None,
    authentication_data: None,
  }
  let bytes = encode_connect(pkt)
  // 固定头 0x10 + 剩余长度 + 可变头 + 载荷
  assert_eq(bytes[0], 0x10)
  let flags = bytes[9]
  // clean=0, username(0x80) + password(0x40) + will(0x04) + will retain(0x20) + will qos=1(0x08)
  assert_eq(flags, 0x80 | 0x40 | 0x04 | 0x20 | 0x08)
}

///|
/// 遗嘱完整编码：主题与消息字节进入载荷，Will / Retain / QoS 位落到连接标志。
test "encode_connect will topic message qos and retain flags" {
  let pkt = {
    client_id: "wc",
    keep_alive: 30,
    clean_session: true,
    username: None,
    password: None,
    will_topic: Some("w/topic"),
    will_message: Some([0x41, 0x42]),
    will_qos: QoS::ExactlyOnce,
    will_retain: true,
    will_properties: WillProperties::new(),
    request_response_information: None,
    request_problem_information: None,
    topic_alias_maximum: None,
    receive_maximum: None,
    maximum_packet_size: None,
    authentication_method: None,
    authentication_data: None,
  }
  let bytes = encode_connect(pkt)
  let reader = ByteReader::new(bytes)
  // 固定头 2 字节后读可变头：协议名、级别、标志位、保持连接。
  match reader.read_string(2) {
    Err(e) => fail(e)
    Ok((proto, p1)) => {
      assert_eq(proto, "MQTT")
      match reader.read_byte(p1) {
        Err(e) => fail(e)
        Ok((level, p2)) => {
          assert_eq(level, MQTT_311_LEVEL)
          match reader.read_byte(p2) {
            Err(e) => fail(e)
            Ok((flags, p3)) => {
              // clean=1(0x02) + will(0x04) + will retain(0x20) + will qos=2(0x10)
              assert_eq(flags, 0x02 | 0x04 | 0x20 | 0x10)
              match reader.read_u16(p3) {
                Err(e) => fail(e)
                Ok((keep, p4)) => {
                  assert_eq(keep, 30)
                  match reader.read_string(p4) {
                    Err(e) => fail(e)
                    Ok((cid, p5)) => {
                      assert_eq(cid, "wc")
                      match reader.read_string(p5) {
                        Err(e) => fail(e)
                        Ok((topic, p6)) => {
                          assert_eq(topic, "w/topic")
                          match reader.read_binary(p6) {
                            Err(e) => fail(e)
                            Ok((msg, _)) => assert_eq(msg, [0x41, 0x42])
                          }
                        }
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
  }
}

///|
/// 空遗嘱消息是合法载荷：长度前缀为 0，消息体为空二进制。
test "encode_connect empty will message encodes zero-length payload" {
  let pkt = {
    client_id: "wc2",
    keep_alive: 60,
    clean_session: true,
    username: None,
    password: None,
    will_topic: Some("w/empty"),
    will_message: Some([]),
    will_qos: QoS::AtMostOnce,
    will_retain: false,
    will_properties: WillProperties::new(),
    request_response_information: None,
    request_problem_information: None,
    topic_alias_maximum: None,
    receive_maximum: None,
    maximum_packet_size: None,
    authentication_method: None,
    authentication_data: None,
  }
  let bytes = encode_connect(pkt)
  let reader = ByteReader::new(bytes)
  match reader.read_string(2) {
    Err(e) => fail(e)
    Ok((_, p1)) =>
      match reader.read_byte(p1) {
        Err(e) => fail(e)
        Ok((_, p2)) =>
          match reader.read_byte(p2) {
            Err(e) => fail(e)
            Ok((flags, p3)) => {
              assert_true((flags & 0x04) != 0)
              match reader.read_u16(p3) {
                Err(e) => fail(e)
                Ok((_, p4)) =>
                  match reader.read_string(p4) {
                    Err(e) => fail(e)
                    Ok((_, p5)) =>
                      match reader.read_string(p5) {
                        Err(e) => fail(e)
                        Ok((topic, p6)) => {
                          assert_eq(topic, "w/empty")
                          match reader.read_binary(p6) {
                            Err(e) => fail(e)
                            Ok((msg, _)) => assert_eq(msg.length(), 0)
                          }
                        }
                      }
                  }
              }
            }
          }
      }
  }
}

///|
/// 未配置遗嘱时连接标志不含 Will 位，载荷也没有主题与消息段。
test "encode_connect without will clears will flag and payload" {
  let pkt = ConnectPacket::new("wc3")
  let bytes = encode_connect(pkt)
  let reader = ByteReader::new(bytes)
  match reader.read_string(2) {
    Err(e) => fail(e)
    Ok((_, p1)) =>
      match reader.read_byte(p1) {
        Err(e) => fail(e)
        Ok((_, p2)) =>
          match reader.read_byte(p2) {
            Err(e) => fail(e)
            Ok((flags, _)) => assert_true((flags & 0x04) == 0)
          }
      }
  }
}

///|
/// 遗嘱主题本质是 PUBLISH topic name：通配符、NUL 等边界由主题校验挡下，
/// 与普通发布主题同一套规则。
test "will topic boundary validation" {
  match validate_topic_name("w/+") {
    Ok(_) => fail("wildcard will topic must be rejected")
    Err(e) => assert_true(e.contains("wildcard"))
  }
  match validate_topic_name("w/\u{0000}") {
    Ok(_) => fail("NUL will topic must be rejected")
    Err(e) => assert_true(e.contains("NUL"))
  }
  assert_true(validate_topic_name("w/device-1") is Ok(_))
}

///|
/// 只有用户名、不带密码是规范允许的组合：User Name 标志 0x80 置位，
/// Password 标志 0x40 不置位；反过来「有密码没用户名」在编码侧直接 abort。
test "encode_connect username without password" {
  let pkt = {
    client_id: "c3",
    keep_alive: 60,
    clean_session: true,
    username: Some("u1"),
    password: None,
    will_topic: None,
    will_message: None,
    will_qos: QoS::AtMostOnce,
    will_retain: false,
    will_properties: WillProperties::new(),
    request_response_information: None,
    request_problem_information: None,
    topic_alias_maximum: None,
    receive_maximum: None,
    maximum_packet_size: None,
    authentication_method: None,
    authentication_data: None,
  }
  let bytes = encode_connect(pkt)
  assert_eq(bytes[9], 0x80 | 0x02)
}

///|
test "decode_connack accepted" {
  match decode_connack([0x20, 0x02, 0x00, 0x00]) {
    Ok(c) => {
      assert_eq(c.session_present, false)
      assert_eq(c.return_code, ConnectReturnCode::ConnectionAccepted)
    }
    Err(e) => fail(e)
  }
}

///|
test "decode_connack session present" {
  match decode_connack([0x20, 0x02, 0x01, 0x00]) {
    Ok(c) => {
      assert_eq(c.session_present, true)
      assert_eq(c.return_code, ConnectReturnCode::ConnectionAccepted)
    }
    Err(e) => fail(e)
  }
}

///|
test "decode_connack bad credentials" {
  match decode_connack([0x20, 0x02, 0x00, 0x04]) {
    Ok(c) => assert_eq(c.return_code, ConnectReturnCode::BadUsernameOrPassword)
    Err(e) => fail(e)
  }
}

///|
test "decode_connack invalid" {
  assert_true(
    match decode_connack([0x10, 0x02, 0x00, 0x00]) {
      Err(_) => true
      Ok(_) => false
    },
  )
}

///|
/// CONNACK 的保留位必须为 0（§3.2.2.1），旧实现只读 bit0。
test "connack rejects reserved flags" {
  match decode_connack([0x20, 0x02, 0x02, 0x00]) {
    Ok(_) => fail("reserved flags must be rejected")
    Err(e) => assert_true(e.contains("reserved"))
  }
  // 正常的接受帧仍然通过
  match decode_connack([0x20, 0x02, 0x01, 0x00]) {
    Ok(c) => assert_true(c.session_present)
    Err(e) => fail(e)
  }
}

///|
/// 连接被拒时 session present 必须为 0（§3.2.2.1.2）。
test "connack rejects session present on a refused connection" {
  match decode_connack([0x20, 0x02, 0x01, 0x05]) {
    Ok(_) => fail("session_present=1 with refusal must be rejected")
    Err(e) => assert_true(e.contains("session present"))
  }
  // 被拒且 session_present=0 是合法的
  match decode_connack([0x20, 0x02, 0x00, 0x05]) {
    Ok(c) => assert_true(c.return_code == ConnectReturnCode::NotAuthorized)
    Err(e) => fail(e)
  }
}
