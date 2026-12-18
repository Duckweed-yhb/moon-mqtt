/// PUBLISH 报文（3.1.1 §3.3）编解码，以及 QoS 1/2 握手控制包：
/// PUBACK(0x40)/PUBREC(0x50)/PUBREL(0x62)/PUBCOMP(0x70)。

///|
/// PUBLISH 报文参数。packet_id 仅 QoS 1/2 需要。
pub struct PublishPacket {
  topic : String
  payload : Array[Int32]
  qos : QoS
  retain : Bool
  dup : Bool
  packet_id : Int32
  /// MQTT 5.0 PUBLISH 属性里的 Subscription Identifier（0x0B）列表；
  /// 按线上出现顺序保留，未带该属性时为空数组。
  subscription_identifiers : Array[Int32]
  /// MQTT 5.0 PUBLISH 属性里的 Message Expiry Interval（0x02，秒）。
  /// 默认 0 表示不过期（编码时不写 0x02 属性；线上值原样暴露，0/缺失均不过期）。
  message_expiry_interval : UInt32
  /// MQTT 5.0 PUBLISH 属性里的 Response Topic（0x08，UTF-8）。
  /// None 表示属性缺席；Some 时编码写 0x08（不得含通配符）。
  response_topic : String?
  /// MQTT 5.0 PUBLISH 属性里的 Correlation Data（0x09，binary）。
  /// None 表示属性缺席；Some 时编码写 0x09。
  correlation_data : Array[Int32]?
  /// MQTT 5.0 PUBLISH 属性里的 Payload Format Indicator（0x01，0/1）。
  /// None 表示属性缺席；Some(0/1) 时编码写 0x01 + 1 字节；其它值编码时 abort。
  payload_format_indicator : Int32?
  /// MQTT 5.0 PUBLISH 属性里的 Content Type（0x03，UTF-8）。
  /// None 表示属性缺席；Some 时编码写 0x03。
  content_type : String?
  /// MQTT 5.0 PUBLISH 属性里的 User Property（0x26，UTF-8 键值对）。
  /// 可重复且必须保序；未带该属性时为空数组。
  user_properties : Array[(String, String)]
  /// MQTT 5.0 PUBLISH 属性里的 Topic Alias（0x23，1..65535）。
  /// None 表示属性缺席；Some 时编码写 0x23 + 2 字节（0 非法编码时 abort）。
  topic_alias : Int32?
}

///|
/// 构造 PUBLISH 参数（供消费者在库外创建报文）。
pub fn PublishPacket::new(
  topic : String,
  payload : Array[Int32],
  qos : QoS,
  retain : Bool,
  dup : Bool,
  packet_id : Int32,
) -> PublishPacket {
  return {
    topic,
    payload,
    qos,
    retain,
    dup,
    packet_id,
    subscription_identifiers: [],
    message_expiry_interval: 0U,
    response_topic: None,
    correlation_data: None,
    payload_format_indicator: None,
    content_type: None,
    user_properties: [],
    topic_alias: None,
  }
}

///|
/// 返回一个仅改写报文标识的副本（发送侧分配 packet_id 后回填用）。
pub fn PublishPacket::with_packet_id(
  pkt : PublishPacket,
  packet_id : Int32,
) -> PublishPacket {
  return {
    topic: pkt.topic,
    payload: pkt.payload,
    qos: pkt.qos,
    retain: pkt.retain,
    dup: pkt.dup,
    packet_id,
    subscription_identifiers: pkt.subscription_identifiers,
    message_expiry_interval: pkt.message_expiry_interval,
    response_topic: pkt.response_topic,
    correlation_data: pkt.correlation_data,
    payload_format_indicator: pkt.payload_format_indicator,
    content_type: pkt.content_type,
    user_properties: pkt.user_properties,
    topic_alias: pkt.topic_alias,
  }
}

///|
/// 返回一个仅改写 DUP 标记的副本（断线重连重放时置 DUP=1）。
pub fn PublishPacket::with_dup(
  pkt : PublishPacket,
  dup : Bool,
) -> PublishPacket {
  return {
    topic: pkt.topic,
    payload: pkt.payload,
    qos: pkt.qos,
    retain: pkt.retain,
    dup,
    packet_id: pkt.packet_id,
    subscription_identifiers: pkt.subscription_identifiers,
    message_expiry_interval: pkt.message_expiry_interval,
    response_topic: pkt.response_topic,
    correlation_data: pkt.correlation_data,
    payload_format_indicator: pkt.payload_format_indicator,
    content_type: pkt.content_type,
    user_properties: pkt.user_properties,
    topic_alias: pkt.topic_alias,
  }
}

///|
/// 设置 MQTT 5.0 Message Expiry Interval（秒，UInt32；0 表示不过期/不写属性）。
/// 3.1.1（level 4）带非零值编码时 abort；默认 0 与旧输出逐字节相同。
pub fn PublishPacket::with_message_expiry_interval(
  self : PublishPacket,
  seconds : UInt32,
) -> PublishPacket {
  return { ..self, message_expiry_interval: seconds, }
}

///|
/// 设置 MQTT 5.0 Response Topic（0x08，UTF-8，不得含通配符）。
/// 3.1.1（level 4）带该属性编码时 abort；默认 None 与旧输出逐字节相同。
pub fn PublishPacket::with_response_topic(
  self : PublishPacket,
  topic : String,
) -> PublishPacket {
  return { ..self, response_topic: Some(topic), }
}

///|
/// 设置 MQTT 5.0 Correlation Data（0x09，binary）。
/// 3.1.1（level 4）带该属性编码时 abort；默认 None 与旧输出逐字节相同。
pub fn PublishPacket::with_correlation_data(
  self : PublishPacket,
  data : Array[Int32],
) -> PublishPacket {
  return { ..self, correlation_data: Some(data), }
}

///|
/// 设置 MQTT 5.0 Payload Format Indicator（0x01，0 或 1）。
/// 3.1.1（level 4）带该属性编码时 abort；默认 None 与旧输出逐字节相同。
pub fn PublishPacket::with_payload_format_indicator(
  self : PublishPacket,
  value : Int32,
) -> PublishPacket {
  return { ..self, payload_format_indicator: Some(value), }
}

///|
/// 设置 MQTT 5.0 Content Type（0x03，UTF-8）。
/// 3.1.1（level 4）带该属性编码时 abort；默认 None 与旧输出逐字节相同。
pub fn PublishPacket::with_content_type(
  self : PublishPacket,
  value : String,
) -> PublishPacket {
  return { ..self, content_type: Some(value), }
}

///|
/// 追加一条 MQTT 5.0 User Property（0x26，UTF-8 键值对）；多条按调用顺序编码/解码。
/// 3.1.1（level 4）带该属性编码时 abort；默认空数组与旧输出逐字节相同。
pub fn PublishPacket::with_user_property(
  self : PublishPacket,
  name : String,
  value : String,
) -> PublishPacket {
  let props : Array[(String, String)] = []
  for p in self.user_properties {
    props.push(p)
  }
  props.push((name, value))
  return { ..self, user_properties: props, }
}

///|
/// 设置 MQTT 5.0 Topic Alias（0x23，1..65535）。3.1.1（level 4）带该属性编码时
/// abort；默认 None 与旧输出逐字节相同。发送/接收映射表的规划与还原见
/// `topic_alias.mbt`。
pub fn PublishPacket::with_topic_alias(
  self : PublishPacket,
  alias_id : Int32,
) -> PublishPacket {
  return { ..self, topic_alias: Some(alias_id), }
}

///|
/// 编码 PUBLISH 为完整报文（含固定头）。
///
/// QoS1/2 的 packet_id 不能为 0（§2.3.1）：解码侧本来就拒这种帧，编码侧也
/// 必须拒——`PublishPacket` 是公开类型，库外自己构造一个 pid=0 的包进来，
/// 以前会静默产出一条 broker 必须当协议错误处理的报文。
pub fn encode_publish(pkt : PublishPacket) -> Array[Int32] {
  return encode_publish_at_level(pkt, MQTT_311_LEVEL)
}

///|
/// 按协议级别编码 PUBLISH（M5.1/M5.2）。level = 4 与 `encode_publish` 逐字节相同；
/// level = 5 在 topic（与 QoS1/2 的 packet id）之后写入空的 Properties Length（0x00）。
pub fn encode_publish_at_level(
  pkt : PublishPacket,
  level : Int32,
) -> Array[Int32] {
  if !is_negotiable_level(level) {
    abort("mqtt: unsupported protocol level: " + level.to_string())
  }
  if pkt.qos != QoS::AtMostOnce && pkt.packet_id == 0 {
    abort("mqtt: qos1/qos2 publish needs a nonzero packet id")
  }
  if level == MQTT_311_LEVEL {
    if pkt.message_expiry_interval != 0U {
      abort("mqtt: message expiry interval requires MQTT 5.0 level 5")
    }
    match pkt.response_topic {
      Some(_) => abort("mqtt: response topic requires MQTT 5.0 level 5")
      None => ()
    }
    match pkt.correlation_data {
      Some(_) => abort("mqtt: correlation data requires MQTT 5.0 level 5")
      None => ()
    }
    match pkt.payload_format_indicator {
      Some(_) =>
        abort("mqtt: payload format indicator requires MQTT 5.0 level 5")
      None => ()
    }
    match pkt.content_type {
      Some(_) => abort("mqtt: content type requires MQTT 5.0 level 5")
      None => ()
    }
    if pkt.user_properties.length() > 0 {
      abort("mqtt: user property requires MQTT 5.0 level 5")
    }
    match pkt.topic_alias {
      Some(_) => abort("mqtt: topic alias requires MQTT 5.0 level 5")
      None => ()
    }
  }
  // §3.3.2.1：topic name 不合法（空串 / 通配符 / NUL）在解码侧本来就拒；
  // PublishPacket 是公开类型，库外直接构造时编码侧也要同一道守卫，避免把 broker
  // 必须当协议错误断连的报文编出去。上层 core / client / browser / async 已先校验过。
  // 例外（§3.3.2.3.4）：5.0 带 Topic Alias 时零长度 topic name 合法（别名复用帧）。
  let empty_topic = pkt.topic == ""
  let empty_allowed = match pkt.topic_alias {
    Some(_) => level == MQTT_5_LEVEL
    None => false
  }
  if empty_topic {
    if !empty_allowed {
      abort("mqtt: publish topic invalid: empty topic")
    }
  } else {
    match validate_topic_name(pkt.topic) {
      Ok(_) => ()
      Err(e) => abort("mqtt: publish topic invalid: " + e)
    }
  }
  let body = ByteWriter::new()
  body.push_string(pkt.topic)
  if pkt.qos != QoS::AtMostOnce {
    body.push_u16(pkt.packet_id)
  }
  // 5.0：topic（与 packet id）之后是 Properties。默认空/0/None/[] 仍写长度 0；
  // 按固定顺序写 0x01 Payload Format Indicator、0x02 Message Expiry、0x03 Content Type、
  // 0x08 Response Topic、0x09 Correlation Data、0x23 Topic Alias、0x26 User Property（可多条保序）。
  if level == MQTT_5_LEVEL {
    let props = ByteWriter::new()
    match pkt.payload_format_indicator {
      Some(v) =>
        match encode_payload_format_indicator(v) {
          Ok(raw) =>
            for b in raw {
              props.push_byte(b)
            }
          Err(e) => abort("mqtt: " + e)
        }
      None => ()
    }
    if pkt.message_expiry_interval != 0U {
      for b in encode_message_expiry_interval(pkt.message_expiry_interval) {
        props.push_byte(b)
      }
    }
    match pkt.content_type {
      Some(t) =>
        match encode_content_type(t) {
          Ok(raw) =>
            for b in raw {
              props.push_byte(b)
            }
          Err(e) => abort("mqtt: " + e)
        }
      None => ()
    }
    match pkt.response_topic {
      Some(t) =>
        match encode_response_topic(t) {
          Ok(raw) =>
            for b in raw {
              props.push_byte(b)
            }
          Err(e) => abort("mqtt: " + e)
        }
      None => ()
    }
    match pkt.correlation_data {
      Some(d) =>
        match encode_correlation_data(d) {
          Ok(raw) =>
            for b in raw {
              props.push_byte(b)
            }
          Err(e) => abort("mqtt: " + e)
        }
      None => ()
    }
    match pkt.topic_alias {
      Some(a) =>
        match encode_topic_alias(a) {
          Ok(raw) =>
            for b in raw {
              props.push_byte(b)
            }
          Err(e) => abort("mqtt: " + e)
        }
      None => ()
    }
    for pair in pkt.user_properties {
      match encode_user_property(pair.0, pair.1) {
        Ok(raw) =>
          for b in raw {
            props.push_byte(b)
          }
        Err(e) => abort("mqtt: " + e)
      }
    }
    for b in encode_properties(props.bytes()) {
      body.push_byte(b)
    }
  }
  for b in pkt.payload {
    body.push_byte(b)
  }
  let mut flags = 0
  if pkt.retain {
    flags = flags | 0x01
  }
  flags = flags | ((qos_value(pkt.qos) << 1) & 0x06)
  if pkt.dup {
    flags = flags | 0x08
  }
  let out = ByteWriter::new()
  out.push_byte(0x30 | flags)
  out.push_remaining_length(body.bytes().length())
  for b in body.bytes() {
    out.push_byte(b)
  }
  return out.bytes()
}

///|
/// 解码 PUBLISH（3.1.1 路径，level = 4）。data 为完整报文（含固定头）。
pub fn decode_publish(data : Array[Int32]) -> Result[PublishPacket, String] {
  match decode_publish_at_level(data, MQTT_311_LEVEL) {
    Ok((packet, _)) => Ok(packet)
    Err(e) => Err(e)
  }
}

///|
/// 按协议级别解码 PUBLISH（M5.1/M5.2），返回 (报文, properties 原始字节)。
///
/// level = 4 与 `decode_publish` 完全同一条路径（属性恒为空数组）；
/// level = 5 在 topic（与 QoS1/2 的 packet id）之后先读 Properties：只跳过并
/// 把原始字节交出（透传），不解释任何属性。
pub fn decode_publish_at_level(
  data : Array[Int32],
  level : Int32,
) -> Result[(PublishPacket, Array[Int32]), String] {
  if !is_negotiable_level(level) {
    return Err("unsupported protocol level: " + level.to_string())
  }
  if data.length() < 2 {
    return Err("publish too short")
  }
  let first = data[0]
  if first >> 4 != 3 {
    return Err("not a publish")
  }
  let flags = first & 0x0F
  match qos_from_int((flags >> 1) & 0x03) {
    None => Err("publish bad qos")
    Some(q) => {
      // QoS0 没有重传语义，规范不允许把 DUP 位置 1（§3.3.2.3）。
      if q == QoS::AtMostOnce && (flags & 0x08) != 0 {
        return Err("qos0 publish must not set dup")
      }
      match decode_remaining_length(data, 1) {
        Err(e) => Err(e)
        Ok((rlen, p)) => {
          let end = p + rlen
          // 严格帧长：声明长度既不能超过实际字节，也不能小于实际字节——
          // 尾部多余字节说明这条帧要么被拼接错位，要么对端在塞协议外数据。
          if end > data.length() {
            return Err("publish length exceeds data")
          } else if end < data.length() {
            return Err("publish has trailing bytes")
          }
          let r = ByteReader::new(data)
          match r.read_string(p) {
            Err(e) => Err(e)
            Ok((topic, p2)) => {
              // §4.7.3：topic name 带通配符或 U+0000 属协议错误，按坏帧拒绝。
              // 5.0 + Topic Alias 例外（§3.3.2.3.4）：零长度 topic name 在带 0x23
              // 时合法，由 `decode_publish_with_topic_alias` 按映射表还原；无别名时
              // 仍按 §3.3.2.1 的空主题拒绝（错误文本与旧路径一致）。
              let empty_topic = topic == ""
              if !empty_topic {
                match validate_topic_name(topic) {
                  Ok(_) => ()
                  Err(e) => return Err("publish: " + e)
                }
              }
              let mut pos = p2
              let mut pid = 0
              if q != QoS::AtMostOnce {
                match r.read_u16(pos) {
                  Err(e) => return Err(e)
                  Ok((id, p3)) => {
                    // QoS1/2 的 packet id 必须非零（§2.3.1），0 不是合法标识。
                    if id == 0 {
                      return Err("qos1/qos2 packet id must be nonzero")
                    }
                    pid = id
                    pos = p3
                  }
                }
              }
              let mut props : Array[Int32] = []
              if level == MQTT_5_LEVEL {
                match skip_properties(data, pos) {
                  Err(e) => return Err(e)
                  Ok((raw, next)) => {
                    props = raw
                    pos = next
                  }
                }
                if pos > end {
                  return Err("publish properties exceed remaining length")
                }
              }
              let payload : Array[Int32] = []
              for i in pos..<end {
                payload.push(data[i])
              }
              // M5.3：PUBLISH Properties 里 0x01 Payload Format Indicator、0x02
              // Message Expiry Interval、0x03 Content Type、0x08 Response Topic、
              // 0x09 Correlation Data、0x0B Subscription Identifier、0x23 Topic
              // Alias 与 0x26 User Property 暴露给上层；首位不是这些已知属性时
              // 保持 M5.2 原样透传，不破坏旧行为。
              let mut expiry : UInt32 = 0U
              let mut ids : Array[Int32] = []
              let mut response_topic : String? = None
              let mut correlation_data : Array[Int32]? = None
              let mut pfi : Int32? = None
              let mut content_type : String? = None
              let mut user_properties : Array[(String, String)] = []
              let mut topic_alias : Int32? = None
              if level == MQTT_5_LEVEL && props.length() > 0 {
                match decode_publish_properties_subset(props) {
                  Err(e) => return Err(e)
                  Ok(subset) => {
                    expiry = subset.message_expiry_interval
                    ids = subset.subscription_identifiers
                    response_topic = subset.response_topic
                    correlation_data = subset.correlation_data
                    pfi = subset.payload_format_indicator
                    content_type = subset.content_type
                    user_properties = subset.user_properties
                    topic_alias = subset.topic_alias
                  }
                }
              }
              if empty_topic {
                match topic_alias {
                  Some(_) => ()
                  None => return Err("publish: empty topic")
                }
              }
              Ok(
                (
                  {
                    topic,
                    payload,
                    qos: q,
                    retain: (flags & 0x01) != 0,
                    dup: (flags & 0x08) != 0,
                    packet_id: pid,
                    subscription_identifiers: ids,
                    message_expiry_interval: expiry,
                    response_topic,
                    correlation_data,
                    payload_format_indicator: pfi,
                    content_type,
                    user_properties,
                    topic_alias,
                  },
                  props,
                ),
              )
            }
          }
        }
      }
    }
  }
}

///|
/// 编码仅含 packet_id 的 QoS 控制包（PUBACK/PUBREC/PUBREL/PUBCOMP）。
pub fn encode_packet_id(type_byte : Int32, packet_id : Int32) -> Array[Int32] {
  if packet_id <= 0 {
    abort(
      "mqtt: control packet id must be in 1..65535, got " +
      packet_id.to_string(),
    )
  }
  let out = ByteWriter::new()
  out.push_byte(type_byte)
  out.push_remaining_length(2)
  out.push_u16(packet_id)
  return out.bytes()
}

///|
pub fn encode_puback(packet_id : Int32) -> Array[Int32] {
  return encode_packet_id(0x40, packet_id)
}

///|
pub fn encode_pubrec(packet_id : Int32) -> Array[Int32] {
  return encode_packet_id(0x50, packet_id)
}

///|
pub fn encode_pubrel(packet_id : Int32) -> Array[Int32] {
  return encode_packet_id(0x62, packet_id)
}

///|
pub fn encode_pubcomp(packet_id : Int32) -> Array[Int32] {
  return encode_packet_id(0x70, packet_id)
}

///|
/// 解码 QoS 控制包，取出 packet_id。
///
/// 固定头必须是 `type_byte + Remaining Length(2) + 2 字节 id`，总长 4；
/// MQTT §2.3.1 规定 packet identifier 必须非零，零值或多余字节按坏帧拒绝。
pub fn decode_packet_id(
  data : Array[Int32],
  type_byte : Int32,
) -> Result[Int32, String] {
  if data.length() < 4 {
    return Err("packet id packet too short")
  }
  if data[0] != type_byte {
    return Err("packet id type mismatch")
  }
  if data[1] != 2 {
    return Err("packet id packet bad remaining length")
  }
  if data.length() != 4 {
    return Err("packet id packet has trailing bytes")
  }
  let r = ByteReader::new(data)
  match r.read_u16(2) {
    Ok((id, _)) => {
      if id == 0 {
        return Err("packet id must not be zero")
      }
      Ok(id)
    }
    Err(e) => Err(e)
  }
}

///|
/// 按协议级别解码 PUBACK（M5.1/M5.2），返回 (packet_id, reason_code, properties 原始字节)。
///
/// level = 4：仍是 4 字节的 `0x40 0x02 pid`，走 `decode_packet_id`。
/// level = 5：PUBACK 可变头是 packet id + 可选 reason code + 可选 Properties。
/// 规范允许 Reason Code 与 Property Length 在「成功且无属性」时整体省略（RL = 2），
/// 也允许只带 reason（RL = 3），或 reason + 属性。这里三种都按长度切开：
/// reason 原样交出（不建原因码表，语义留给调用方，原因码全表在 M5.3），
/// 属性只跳过并把原始字节透传出去。packet id 为 0 仍按坏帧拒绝。
pub fn decode_puback_at_level(
  data : Array[Int32],
  level : Int32,
) -> Result[(Int32, Int32, Array[Int32]), String] {
  if level == MQTT_311_LEVEL {
    match decode_packet_id(data, 0x40) {
      Ok(id) => Ok((id, 0, []))
      Err(e) => Err(e)
    }
  } else if level == MQTT_5_LEVEL {
    if data.length() < 4 {
      return Err("puback too short")
    }
    if data[0] != 0x40 {
      return Err("puback type mismatch")
    }
    let (rlen, pos) = match decode_remaining_length(data, 1) {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    if rlen < 2 {
      return Err("puback remaining length too small")
    }
    let end = pos + rlen
    if end != data.length() {
      return Err("puback length mismatch")
    }
    let reader = ByteReader::new(data)
    match reader.read_u16(pos) {
      Err(e) => Err(e)
      Ok((id, after_pid)) => {
        if id == 0 {
          return Err("packet id must not be zero")
        }
        if after_pid == end {
          return Ok((id, 0, []))
        }
        let reason = data[after_pid]
        if after_pid + 1 == end {
          return Ok((id, reason, []))
        }
        match skip_properties(data, after_pid + 1) {
          Err(e) => Err(e)
          Ok((props, next)) =>
            if next != end {
              Err("puback properties length does not match remaining length")
            } else {
              Ok((id, reason, props))
            }
        }
      }
    }
  } else {
    Err("unsupported protocol level: " + level.to_string())
  }
}

///|
test "decode_packet_id rejects malformed and zero id" {
  // Remaining Length 不是 2
  assert_true(
    match decode_packet_id([0x40, 0x03, 0x00, 0x01, 0x00], 0x40) {
      Err(_) => true
      Ok(_) => false
    },
  )
  // packet_id = 0
  assert_true(
    match decode_packet_id([0x40, 0x02, 0x00, 0x00], 0x40) {
      Err(_) => true
      Ok(_) => false
    },
  )
  // 多余字节
  assert_true(
    match decode_packet_id([0x40, 0x02, 0x00, 0x07, 0x00], 0x40) {
      Err(_) => true
      Ok(_) => false
    },
  )
  // 正常
  match decode_packet_id([0x40, 0x02, 0x00, 0x07], 0x40) {
    Ok(id) => assert_eq(id, 7)
    Err(e) => fail(e)
  }
}

///|
test "encode_publish qos0" {
  let pkt = {
    topic: "a/b",
    payload: [0x01, 0x02, 0x03],
    qos: QoS::AtMostOnce,
    retain: false,
    dup: false,
    packet_id: 0,
    subscription_identifiers: [],
    message_expiry_interval: 0U,
    response_topic: None,
    correlation_data: None,
    payload_format_indicator: None,
    content_type: None,
    user_properties: [],
    topic_alias: None,
  }
  let bytes = encode_publish(pkt)
  // body: topic "a/b"(00 02 61 2F 62)=5 + payload 01 02 03=3 → rlen=8
  assert_eq(bytes[0], 0x30)
  assert_eq(bytes[1], 8)
  assert_eq(bytes[2], 0x00)
  assert_eq(bytes[3], 0x03) // "a/b" 长度 = 3
  assert_eq(bytes[4], 0x61) // 'a'
  assert_eq(bytes[5], 0x2F) // '/'
  assert_eq(bytes[6], 0x62) // 'b'
  assert_eq(bytes[7], 0x01)
  assert_eq(bytes[8], 0x02)
  assert_eq(bytes[9], 0x03)
}

///|
test "encode_publish qos1 with packet id" {
  let pkt = {
    topic: "t",
    payload: [0x00],
    qos: QoS::AtLeastOnce,
    retain: false,
    dup: false,
    packet_id: 7,
    subscription_identifiers: [],
    message_expiry_interval: 0U,
    response_topic: None,
    correlation_data: None,
    payload_format_indicator: None,
    content_type: None,
    user_properties: [],
    topic_alias: None,
  }
  let bytes = encode_publish(pkt)
  // 0x32 (qos1 flag=0x02)
  assert_eq(bytes[0], 0x32)
  // body: topic(00 01 74)=3 + pid(00 07)=2 + payload(00)=1 → 6
  assert_eq(bytes[1], 6)
  assert_eq(bytes[2], 0x00)
  assert_eq(bytes[3], 0x01)
  assert_eq(bytes[4], 0x74) // 't'
  assert_eq(bytes[5], 0x00)
  assert_eq(bytes[6], 0x07) // packet_id
  assert_eq(bytes[7], 0x00) // payload
}

///|
test "publish roundtrip" {
  let pkt = {
    topic: "dev/1/status",
    payload: [0xAB, 0xCD],
    qos: QoS::ExactlyOnce,
    retain: true,
    dup: false,
    packet_id: 42,
    subscription_identifiers: [],
    message_expiry_interval: 0U,
    response_topic: None,
    correlation_data: None,
    payload_format_indicator: None,
    content_type: None,
    user_properties: [],
    topic_alias: None,
  }
  let bytes = encode_publish(pkt)
  match decode_publish(bytes) {
    Ok(d) => {
      assert_eq(d.topic, "dev/1/status")
      assert_eq(d.payload, [0xAB, 0xCD])
      assert_eq(d.qos, QoS::ExactlyOnce)
      assert_eq(d.retain, true)
      assert_eq(d.dup, false)
      assert_eq(d.packet_id, 42)
    }
    Err(e) => fail(e)
  }
}

///|
test "decode_publish bad type" {
  assert_true(
    match decode_publish([0x20, 0x02, 0x00, 0x00]) {
      Err(_) => true
      Ok(_) => false
    },
  )
}

///|
test "qos control packets" {
  // QoS1: PUBLISH → PUBACK
  assert_eq(encode_puback(5), [0x40, 0x02, 0x00, 0x05])
  assert_eq(encode_pubrec(5), [0x50, 0x02, 0x00, 0x05])
  assert_eq(encode_pubrel(5), [0x62, 0x02, 0x00, 0x05])
  assert_eq(encode_pubcomp(5), [0x70, 0x02, 0x00, 0x05])

  match decode_packet_id(encode_pubrec(5), 0x50) {
    Ok(id) => assert_eq(id, 5)
    Err(e) => fail(e)
  }
  assert_true(
    match decode_packet_id(encode_pubrec(5), 0x62) {
      Err(_) => true
      Ok(_) => false
    },
  )
}

///|
test "decode_publish rejects qos0 dup flag" {
  // 0x38：QoS0 但 DUP 位置 1，规范不允许重传标记出现在 QoS0 报文上。
  let data = [0x38, 0x03, 0x00, 0x01, 0x61]
  assert_true(
    match decode_publish(data) {
      Err(_) => true
      Ok(_) => false
    },
  )
}

///|
test "decode_publish rejects qos1 zero packet id" {
  // QoS1 报文的 packet_id 为 0，不是合法标识符。
  let data = [0x32, 0x05, 0x00, 0x01, 0x61, 0x00, 0x00]
  assert_true(
    match decode_publish(data) {
      Err(_) => true
      Ok(_) => false
    },
  )
}

///|
test "decode_publish allows qos1 dup with nonzero packet id" {
  // QoS 大于 0 时 DUP=1 是合法重传，守卫只拒绝 QoS0 的 DUP。
  let data = [0x3A, 0x05, 0x00, 0x01, 0x61, 0x00, 0x07]
  match decode_publish(data) {
    Ok(p) => {
      assert_eq(p.dup, true)
      assert_eq(p.qos, QoS::AtLeastOnce)
      assert_eq(p.packet_id, 7)
    }
    Err(e) => fail(e)
  }
}
