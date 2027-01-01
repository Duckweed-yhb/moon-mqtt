/// MQTT 5.0 报文流控与尺寸协商（M5.3 第九段，0.7.11）。
///
/// 条款与错误条件按 MQTT 5.0 OASIS Standard 原文核对（2026-12-18 取回）：
/// - §3.1.2.11.3 Receive Maximum（CONNECT，0x21，Two Byte Integer）：包含超过一次
///   或值为 0 都是 Protocol Error；表示 Client 愿意并发处理的 QoS 1/2 PUBLISH 的
///   最大数量（不限制 QoS 0）；仅当前 Network Connection 有效，缺席默认 65,535。
/// - §3.1.2.11.4 Maximum Packet Size（CONNECT，0x27，Four Byte Integer）：包含超过
///   一次或值为 0 都是 Protocol Error；缺席表示除协议自身限制外不设上限；报文大小
///   是控制报文的全部字节数（§2.1.4）；Server MUST NOT 发送超过该值的报文
///   [MQTT-3.1.2-24]；Client 收到超限报文按 Protocol Error 用 DISCONNECT 0x95
///   (Packet too large) 处理；Server 对过大的报文 MUST 丢弃且不发送
///   [MQTT-3.1.2-25]。
/// - §3.2.2.3.3 Receive Maximum（CONNACK，0x21）：同样的语法、重复/0 非法与缺省
///   默认 65,535；表示 Server 愿意并发处理的 QoS 1/2 PUBLISH 数量。
/// - §3.2.2.3.6 Maximum Packet Size（CONNACK，0x27）：同样的语法、重复/0 非法与
///   缺省不限制语义；Client MUST NOT 发送超过该值的报文 [MQTT-3.2.2-15]；Server
///   收到超限报文按 Protocol Error 用 DISCONNECT 0x95 处理。
/// - §3.3.4：Client MUST NOT 发送超过 Receive Maximum 个未确认的 QoS 1/2 PUBLISH
///   [MQTT-3.3.4-7]；Server MUST NOT 发送超过 Receive Maximum 个未确认的 QoS 1/2
///   PUBLISH [MQTT-3.3.4-9]；超过时接收方用 DISCONNECT 0x93 (Receive Maximum
///   exceeded) 处理。
/// - §4.9 Flow Control：初始 send quota 为不超过 Receive Maximum 的非零值
///   [MQTT-4.9.0-1]；每发一条 QoS > 0 PUBLISH 配额减 1，归零后不得再发 QoS > 0
///   PUBLISH [MQTT-4.9.0-2]，其它控制报文必须继续处理 [MQTT-4.9.0-3]；收到
///   PUBACK/PUBCOMP（不论原因码）或 PUBREC（原因码 >= 0x80）时配额加 1，且不会
///   超过初始配额；send quota 与 Receive Maximum 都不跨 Network Connection 保留。
///
/// 本文件只解释 0x21/0x27 这两个属性与收发侧流控/尺寸状态，不引入「5.0 全量属性」；
/// 单属性解析器只接受自身 id，未知 id 报错不猜长度。混合属性段解析器只跳过本仓
/// 已有固定长度的 0x11（4 字节）、0x19（1 字节）、0x22（2 字节），不猜其它属性。

///|
/// Receive Maximum 的属性标识符（MQTT 5.0 §2.2.2.2 / §3.1.2.11.3 / §3.2.2.3.3）。
pub const RECEIVE_MAXIMUM_ID : Int32 = 0x21

///|
/// Maximum Packet Size 的属性标识符（MQTT 5.0 §2.2.2.2 / §3.1.2.11.4 / §3.2.2.3.6）。
pub const MAXIMUM_PACKET_SIZE_ID : Int32 = 0x27

///|
/// Receive Maximum 缺席时的规范默认值（§3.1.2.11.3 / §3.2.2.3.3）。
pub const DEFAULT_RECEIVE_MAXIMUM : Int32 = 65535

///|
/// 编码 Receive Maximum 属性的原始字节（不含 Properties Length 前缀）：
/// `0x21` + 2 字节大端无符号整数。值域 1..65535；0 是 Protocol Error。
pub fn encode_receive_maximum(value : Int32) -> Result[Array[Int32], String] {
  if value < 1 || value > 65535 {
    return Err(
      "receive maximum out of range: " +
      value.to_string() +
      " (expected 1..65535)",
    )
  }
  Ok([RECEIVE_MAXIMUM_ID, (value >> 8) & 0xFF, value & 0xFF])
}

///|
/// 从 `start` 读一个 Receive Maximum 值（2 字节大端），返回 (值, 下一位置)。
/// 值为 0 按协议错误拒绝。
fn read_receive_maximum_value(
  data : Array[Int32],
  start : Int32,
) -> Result[(Int32, Int32), String] {
  let remaining = data.length() - start
  if remaining < 2 {
    return Err(
      "receive maximum truncated: need 2 value bytes, got " +
      remaining.to_string(),
    )
  }
  let value = (data[start] << 8) | data[start + 1]
  if value < 1 || value > 65535 {
    return Err(
      "receive maximum out of range: " +
      value.to_string() +
      " (expected 1..65535)",
    )
  }
  Ok((value, start + 2))
}

///|
/// 从 Properties 原始字节里解码 Receive Maximum（CONNECT / CONNACK 通用语法）。
///
/// 返回 `Ok(None)` 表示缺席（调用方按规范默认值 65535 处理）；`Ok(Some(v))`
/// 表示存在（1..65535）。拒绝：未知属性 id →
/// `unsupported property id 0xNN in receive maximum parser`；0x21 出现第二次 →
/// `duplicate receive maximum property`；值不足 2 字节 →
/// `receive maximum truncated: need 2 value bytes, got N`；值为 0 →
/// `receive maximum out of range: 0 (expected 1..65535)`。
pub fn decode_receive_maximum(props : Array[Int32]) -> Result[Int32?, String] {
  let mut pos = 0
  let mut value : Int32? = None
  while pos < props.length() {
    let id = props[pos]
    if id != RECEIVE_MAXIMUM_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in receive maximum parser",
      )
    }
    match value {
      Some(_) => return Err("duplicate receive maximum property")
      None => ()
    }
    let (v, next) = match read_receive_maximum_value(props, pos + 1) {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    value = Some(v)
    pos = next
  }
  Ok(value)
}

///|
/// 编码 Maximum Packet Size 属性的原始字节（不含 Properties Length 前缀）：
/// `0x27` + 4 字节大端无符号整数。值域 1..4294967295；0 是 Protocol Error。
pub fn encode_maximum_packet_size(
  value : UInt32,
) -> Result[Array[Int32], String] {
  if value == 0U {
    return Err("maximum packet size out of range: 0 (expected 1..4294967295)")
  }
  let b3 = ((value >> 24) & 255U).reinterpret_as_int()
  let b2 = ((value >> 16) & 255U).reinterpret_as_int()
  let b1 = ((value >> 8) & 255U).reinterpret_as_int()
  let b0 = (value & 255U).reinterpret_as_int()
  Ok([MAXIMUM_PACKET_SIZE_ID, b3, b2, b1, b0])
}

///|
/// 从 `start` 读一个 Maximum Packet Size 值（4 字节大端），返回 (值, 下一位置)。
/// 值为 0 按协议错误拒绝。
fn read_maximum_packet_size_value(
  data : Array[Int32],
  start : Int32,
) -> Result[(UInt32, Int32), String] {
  let remaining = data.length() - start
  if remaining < 4 {
    return Err(
      "maximum packet size truncated: need 4 value bytes, got " +
      remaining.to_string(),
    )
  }
  let value : UInt32 = (data[start].reinterpret_as_uint() << 24) |
    (data[start + 1].reinterpret_as_uint() << 16) |
    (data[start + 2].reinterpret_as_uint() << 8) |
    data[start + 3].reinterpret_as_uint()
  if value == 0U {
    return Err("maximum packet size out of range: 0 (expected 1..4294967295)")
  }
  Ok((value, start + 4))
}

///|
/// 从 Properties 原始字节里解码 Maximum Packet Size（CONNECT / CONNACK 通用语法）。
///
/// 返回 `Ok(None)` 表示缺席（按规范不设上限）；`Ok(Some(v))` 表示存在
/// （1..4294967295）。拒绝：未知属性 id →
/// `unsupported property id 0xNN in maximum packet size parser`；0x27 出现第二次 →
/// `duplicate maximum packet size property`；值不足 4 字节 →
/// `maximum packet size truncated: need 4 value bytes, got N`；值为 0 →
/// `maximum packet size out of range: 0 (expected 1..4294967295)`。
pub fn decode_maximum_packet_size(
  props : Array[Int32],
) -> Result[UInt32?, String] {
  let mut pos = 0
  let mut value : UInt32? = None
  while pos < props.length() {
    let id = props[pos]
    if id != MAXIMUM_PACKET_SIZE_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in maximum packet size parser",
      )
    }
    match value {
      Some(_) => return Err("duplicate maximum packet size property")
      None => ()
    }
    let (v, next) = match read_maximum_packet_size_value(props, pos + 1) {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    value = Some(v)
    pos = next
  }
  Ok(value)
}

///|
/// 跳过混合属性段里本仓其它已实现属性（固定长度、不猜）：
/// 0x11 Session Expiry Interval（4 字节）、0x19 Request Response Information
/// （1 字节）、0x22 Topic Alias Maximum（2 字节），以及 M5.3 第十五段能力
/// 标志 0x24/0x25/0x28/0x29/0x2A（各 1 字节）。`pos` 指向 id 字节。
fn skip_known_non_flow_property(
  props : Array[Int32],
  pos : Int32,
) -> Result[Int32, String] {
  let id = props[pos]
  let need = if id == 0x11 {
    4
  } else if id == 0x19 {
    1
  } else if id == 0x22 {
    2
  } else if id == 0x24 || id == 0x25 || id == 0x28 || id == 0x29 || id == 0x2A {
    1
  } else {
    return Err(
      "unsupported property id 0x" +
      property_id_hex(id) +
      " in flow control parser",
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
/// 从混合 Properties 原始字节里解码流控两项（0x21 Receive Maximum 与 0x27
/// Maximum Packet Size），返回 `(Receive Maximum?, Maximum Packet Size?)`。
///
/// 允许同段出现 0x11/0x19/0x22（只按固定长度跳过，不解释语义、不猜其它属性
/// 长度）；其它未知 id 直接报错。0x21/0x27 各自重复或为 0 按协议错误拒绝。
pub fn decode_flow_control_properties(
  props : Array[Int32],
) -> Result[(Int32?, UInt32?), String] {
  let mut pos = 0
  let mut receive_maximum : Int32? = None
  let mut maximum_packet_size : UInt32? = None
  while pos < props.length() {
    let id = props[pos]
    if id == RECEIVE_MAXIMUM_ID {
      match receive_maximum {
        Some(_) => return Err("duplicate receive maximum property")
        None => ()
      }
      let (v, next) = match read_receive_maximum_value(props, pos + 1) {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      receive_maximum = Some(v)
      pos = next
    } else if id == MAXIMUM_PACKET_SIZE_ID {
      match maximum_packet_size {
        Some(_) => return Err("duplicate maximum packet size property")
        None => ()
      }
      let (v, next) = match read_maximum_packet_size_value(props, pos + 1) {
        Err(e) => return Err(e)
        Ok(x) => x
      }
      maximum_packet_size = Some(v)
      pos = next
    } else {
      match skip_known_non_flow_property(props, pos) {
        Err(e) => return Err(e)
        Ok(next) => pos = next
      }
    }
  }
  Ok((receive_maximum, maximum_packet_size))
}

///|
/// 从完整 5.0 CONNECT 帧里取出并解码 Receive Maximum 与 Maximum Packet Size
/// （§3.1.2.11.3 / §3.1.2.11.4）。要求协议级别为 5；3.1.1 返回 Err。
pub fn decode_connect_flow_control(
  frame : Array[Int32],
) -> Result[(Int32?, UInt32?), String] {
  if frame.length() < 2 {
    return Err("connect too short")
  }
  if frame[0] != 0x10 {
    return Err("not a connect")
  }
  let (rlen, body_start) = match decode_remaining_length(frame, 1) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let end = body_start + rlen
  if end > frame.length() {
    return Err("connect length exceeds data")
  }
  let reader = ByteReader::new(frame)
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
      "connect flow control requires MQTT 5.0 (level 5), got " +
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
  let (props, _pos5) = match skip_properties(frame, pos4) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  decode_flow_control_properties(props)
}

///|
/// 从完整 5.0 CONNACK 帧里取出并解码 Receive Maximum 与 Maximum Packet Size
/// （§3.2.2.3.3 / §3.2.2.3.6）。混合属性段按本仓已知固定长度跳过 0x11/0x19/0x22，
/// 其它未知 id 报错不猜长度。
pub fn decode_connack_flow_control(
  frame : Array[Int32],
) -> Result[(Int32?, UInt32?), String] {
  match decode_connack_at_level(frame, MQTT_5_LEVEL) {
    Err(e) => Err(e)
    Ok((_, props)) => decode_flow_control_properties(props)
  }
}

///|
/// 从完整 5.0 CONNECT 帧取出 Receive Maximum；缺席返回 None。
pub fn decode_connect_receive_maximum(
  frame : Array[Int32],
) -> Result[Int32?, String] {
  match decode_connect_flow_control(frame) {
    Err(e) => Err(e)
    Ok((rm, _)) => Ok(rm)
  }
}

///|
/// 从完整 5.0 CONNECT 帧取出 Maximum Packet Size；缺席返回 None。
pub fn decode_connect_maximum_packet_size(
  frame : Array[Int32],
) -> Result[UInt32?, String] {
  match decode_connect_flow_control(frame) {
    Err(e) => Err(e)
    Ok((_, mps)) => Ok(mps)
  }
}

///|
/// 从完整 5.0 CONNACK 帧取出 Receive Maximum；缺席返回 None（规范默认 65535）。
pub fn decode_connack_receive_maximum(
  frame : Array[Int32],
) -> Result[Int32?, String] {
  match decode_connack_flow_control(frame) {
    Err(e) => Err(e)
    Ok((rm, _)) => Ok(rm)
  }
}

///|
/// 从完整 5.0 CONNACK 帧取出 Maximum Packet Size；缺席返回 None（不设上限）。
pub fn decode_connack_maximum_packet_size(
  frame : Array[Int32],
) -> Result[UInt32?, String] {
  match decode_connack_flow_control(frame) {
    Err(e) => Err(e)
    Ok((_, mps)) => Ok(mps)
  }
}

///|
/// 发送侧规划结果：`Send(frame)` 表示现在可以发出完整帧；`Queued` 表示当前
/// 对端 Receive Maximum 配额已满，报文已按规范排队等待确认释放（不静默丢弃）。
pub enum OutgoingPublishAction {
  Send(Array[Int32])
  Queued
}

///|
/// 一个连接内的流控与报文尺寸状态（§4.9 Flow Control + §3.1.2.11.3/§3.1.2.11.4 +
/// §3.2.2.3.3/§3.2.2.3.6）。
///
/// 四个值分开保存：本端在 CONNECT 声明的 `local_receive_maximum` /
/// `local_maximum_packet_size`（用于收到的 QoS>0 PUBLISH 计数与入站帧尺寸检查），
/// 以及对端在 CONNACK 公布、可随连接更新（`set_peer_limits`）的
/// `peer_receive_maximum` / `peer_maximum_packet_size`（用于发送配额与出站尺寸检查）。
/// 发送配额与 Receive Maximum 都不跨 Network Connection 保留，连接结束即丢弃本对象。
pub struct FlowControlState {
  local_receive_maximum : Int32
  local_maximum_packet_size : UInt32?
  mut peer_receive_maximum : Int32
  mut peer_maximum_packet_size : UInt32?
  /// 已发出、尚未被 PUBACK/PUBCOMP（或错误 PUBREC）释放的 QoS 1/2 PUBLISH：
  /// packet_id -> QoS。
  in_flight : Map[Int32, QoS]
  /// 因配额已满而排队的 QoS 1/2 PUBLISH，按原始顺序保存，确认释放后按序发送。
  mut queue : Array[PublishPacket]
  /// 已收到、尚未回复 PUBACK/PUBCOMP 的入站 QoS 1/2 PUBLISH 数量。
  mut incoming_unacked : Int32
}

///|
/// 构造流控状态。`local_receive_maximum` 取 1..65535（CONNECT 0x21，缺席时可传
/// 默认 65535）；`local_maximum_packet_size` 为 None（CONNECT 未声明）或
/// Some(1..4294967295)。对端上限初始为规范默认：Receive Maximum=65535、不限尺寸，
/// 收到 CONNACK 后由 `set_peer_limits` 更新。
pub fn FlowControlState::new(
  local_receive_maximum : Int32,
  local_maximum_packet_size : UInt32?,
) -> Result[FlowControlState, String] {
  if local_receive_maximum < 1 || local_receive_maximum > 65535 {
    return Err(
      "receive maximum out of range: " +
      local_receive_maximum.to_string() +
      " (expected 1..65535)",
    )
  }
  match local_maximum_packet_size {
    Some(v) =>
      if v == 0U {
        return Err(
          "maximum packet size out of range: 0 (expected 1..4294967295)",
        )
      }
    None => ()
  }
  Ok({
    local_receive_maximum,
    local_maximum_packet_size,
    peer_receive_maximum: DEFAULT_RECEIVE_MAXIMUM,
    peer_maximum_packet_size: None,
    in_flight: Map([]),
    queue: [],
    incoming_unacked: 0,
  })
}

///|
/// 本端声明的 Receive Maximum（CONNECT 0x21，缺席语义为 65535）。
pub fn FlowControlState::local_receive_maximum(
  self : FlowControlState,
) -> Int32 {
  self.local_receive_maximum
}

///|
/// 本端声明的 Maximum Packet Size（CONNECT 0x27，None 表示未声明/不限制）。
pub fn FlowControlState::local_maximum_packet_size(
  self : FlowControlState,
) -> UInt32? {
  self.local_maximum_packet_size
}

///|
/// 对端当前生效的 Receive Maximum（CONNACK 0x21，缺席时为 65535）。
pub fn FlowControlState::peer_receive_maximum(self : FlowControlState) -> Int32 {
  self.peer_receive_maximum
}

///|
/// 对端当前生效的 Maximum Packet Size（CONNACK 0x27，None 表示不限制）。
pub fn FlowControlState::peer_maximum_packet_size(
  self : FlowControlState,
) -> UInt32? {
  self.peer_maximum_packet_size
}

///|
/// 当前已发出且未确认的 QoS 1/2 PUBLISH 数量。
pub fn FlowControlState::in_flight_count(self : FlowControlState) -> Int32 {
  self.in_flight.length()
}

///|
/// 当前排队等待发送配额的 QoS 1/2 PUBLISH 数量。
pub fn FlowControlState::queued_count(self : FlowControlState) -> Int32 {
  self.queue.length()
}

///|
/// 当前剩余发送配额（不小于 0）。初始为对端 Receive Maximum；每条 QoS > 0
/// PUBLISH 消耗 1，收到 PUBACK/PUBCOMP 或错误 PUBREC 时释放 1。
pub fn FlowControlState::send_quota(self : FlowControlState) -> Int32 {
  let quota = self.peer_receive_maximum - self.in_flight.length()
  if quota < 0 {
    0
  } else {
    quota
  }
}

///|
/// 已收到但未回复确认的入站 QoS 1/2 PUBLISH 数量。
pub fn FlowControlState::incoming_unacked_count(
  self : FlowControlState,
) -> Int32 {
  self.incoming_unacked
}

///|
/// 用 CONNACK 的 0x21/0x27 更新对端上限（None 表示属性缺席：Receive Maximum
/// 回到默认 65535，Maximum Packet Size 清零为不限制）。值非法（Receive Maximum
/// 不在 1..65535、Maximum Packet Size 为 0）返回精确错误，不修改当前状态。
/// 更新后调用方用 `drain_ready` 按新配额重新计算可发送的排队报文。
pub fn FlowControlState::set_peer_limits(
  self : FlowControlState,
  receive_maximum : Int32?,
  maximum_packet_size : UInt32?,
) -> Result[Unit, String] {
  let new_rm = match receive_maximum {
    Some(v) => {
      if v < 1 || v > 65535 {
        return Err(
          "receive maximum out of range: " +
          v.to_string() +
          " (expected 1..65535)",
        )
      }
      v
    }
    None => DEFAULT_RECEIVE_MAXIMUM
  }
  let new_mps = match maximum_packet_size {
    Some(v) => {
      if v == 0U {
        return Err(
          "maximum packet size out of range: 0 (expected 1..4294967295)",
        )
      }
      Some(v)
    }
    None => None
  }
  self.peer_receive_maximum = new_rm
  self.peer_maximum_packet_size = new_mps
  Ok(())
}

///|
/// 出站报文尺寸检查：对端声明了 Maximum Packet Size 且 `size` 超过它时返回
/// 明确错误 `outgoing packet size N exceeds peer maximum packet size M`
/// （[MQTT-3.2.2-15]：Client MUST NOT 发送超过该上限的报文）。
pub fn FlowControlState::check_outgoing_packet_size(
  self : FlowControlState,
  size : Int32,
) -> Result[Unit, String] {
  if size < 0 {
    return Err("packet size out of range: " + size.to_string())
  }
  match self.peer_maximum_packet_size {
    Some(limit) =>
      if size.reinterpret_as_uint() > limit {
        Err(
          "outgoing packet size " +
          size.to_string() +
          " exceeds peer maximum packet size " +
          limit.to_string(),
        )
      } else {
        Ok(())
      }
    None => Ok(())
  }
}

///|
/// 入站报文尺寸检查：本端声明了 Maximum Packet Size 且 `size` 超过它时返回
/// 明确错误 `incoming packet size N exceeds local maximum packet size M
/// (reason 0x95 packet too large)`（§3.1.2.11.4：Client 收到超限报文按 Protocol
/// Error 用 DISCONNECT 0x95 处理）。
pub fn FlowControlState::check_incoming_packet_size(
  self : FlowControlState,
  size : Int32,
) -> Result[Unit, String] {
  if size < 0 {
    return Err("packet size out of range: " + size.to_string())
  }
  match self.local_maximum_packet_size {
    Some(limit) =>
      if size.reinterpret_as_uint() > limit {
        Err(
          "incoming packet size " +
          size.to_string() +
          " exceeds local maximum packet size " +
          limit.to_string() +
          " (reason 0x95 packet too large)",
        )
      } else {
        Ok(())
      }
    None => Ok(())
  }
}

///|
/// 记录收到一条 PUBLISH：QoS 0 不计入未确认配额；QoS 1/2 会增加本端未确认数，
/// 超过本端公布的 Receive Maximum 时返回 Protocol Error（§3.3.4，DISCONNECT
/// 0x93 Receive Maximum exceeded）。收到对应 PUBACK/PUBCOMP 后调用
/// `release_incoming_publish` 释放。
pub fn FlowControlState::note_incoming_publish(
  self : FlowControlState,
  qos : QoS,
) -> Result[Unit, String] {
  if qos == QoS::AtMostOnce {
    return Ok(())
  }
  if self.incoming_unacked >= self.local_receive_maximum {
    return Err(
      "receive maximum exceeded: " +
      (self.incoming_unacked + 1).to_string() +
      " unacknowledged qos>0 publish exceeds local receive maximum " +
      self.local_receive_maximum.to_string() +
      " (reason 0x93 receive maximum exceeded)",
    )
  }
  self.incoming_unacked += 1
  Ok(())
}

///|
/// 释放一条入站 QoS 1/2 PUBLISH 的未确认计数（发出 PUBACK/PUBCOMP 后调用）。
pub fn FlowControlState::release_incoming_publish(
  self : FlowControlState,
) -> Result[Unit, String] {
  if self.incoming_unacked <= 0 {
    return Err("no unacknowledged incoming publish to release")
  }
  self.incoming_unacked -= 1
  Ok(())
}

///|
/// 发送侧完整规划（仅 MQTT 5.0）：先编码完整 PUBLISH 帧，再做对端 Maximum
/// Packet Size 检查（超限返回明确错误且不占用配额/不排队）；QoS 0 不消耗配额，
/// 直接 `Send(frame)`；QoS 1/2 在配额未满且队列为空时发出并把 packet_id 记入
/// 在途，否则进入 FIFO 队列返回 `Queued`（不静默丢弃）。
pub fn FlowControlState::plan_outgoing_publish(
  self : FlowControlState,
  pkt : PublishPacket,
  level : Int32,
) -> Result[OutgoingPublishAction, String] {
  if level != MQTT_5_LEVEL {
    return Err("flow control requires MQTT 5.0 level 5")
  }
  if pkt.qos != QoS::AtMostOnce {
    if pkt.packet_id == 0 {
      return Err("qos1/qos2 publish needs a nonzero packet id")
    }
    if self.in_flight.contains(pkt.packet_id) {
      return Err("packet id already in flight: " + pkt.packet_id.to_string())
    }
    for queued_pkt in self.queue {
      if queued_pkt.packet_id == pkt.packet_id {
        return Err("packet id already queued: " + pkt.packet_id.to_string())
      }
    }
  }
  let frame = encode_publish_at_level(pkt, level)
  match self.check_outgoing_packet_size(frame.length()) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if pkt.qos == QoS::AtMostOnce {
    return Ok(OutgoingPublishAction::Send(frame))
  }
  if self.queue.length() > 0 ||
    self.in_flight.length() >= self.peer_receive_maximum {
    self.queue.push(pkt)
    return Ok(OutgoingPublishAction::Queued)
  }
  self.in_flight.set(pkt.packet_id, pkt.qos)
  Ok(OutgoingPublishAction::Send(frame))
}

///|
/// 从在途表中释放一个 packet_id（QoS 1/2）。用于 PUBACK、PUBCOMP 与原因码
/// >= 0x80 的 PUBREC（§4.9）；未知 id 返回明确错误。
fn release_in_flight(
  self : FlowControlState,
  packet_id : Int32,
) -> Result[Unit, String] {
  if !self.in_flight.contains(packet_id) {
    return Err("unknown in-flight packet id: " + packet_id.to_string())
  }
  self.in_flight.remove(packet_id)
  Ok(())
}

///|
/// 收到 PUBACK：释放对应 QoS 1 PUBLISH 的在途占用（不论原因码是否 >= 0x80，
/// §4.9）。
pub fn FlowControlState::on_puback(
  self : FlowControlState,
  packet_id : Int32,
) -> Result[Unit, String] {
  release_in_flight(self, packet_id)
}

///|
/// 收到 PUBCOMP：释放对应 QoS 2 PUBLISH 的在途占用（§4.9）。
pub fn FlowControlState::on_pubcomp(
  self : FlowControlState,
  packet_id : Int32,
) -> Result[Unit, String] {
  release_in_flight(self, packet_id)
}

///|
/// 收到原因码 >= 0x80 的 PUBREC：按 §4.9 释放对应 QoS 2 PUBLISH 的在途占用。
/// 成功 PUBREC（< 0x80）不释放，等 PUBCOMP。
pub fn FlowControlState::on_pubrec_error(
  self : FlowControlState,
  packet_id : Int32,
) -> Result[Unit, String] {
  release_in_flight(self, packet_id)
}

///|
/// 按当前对端 Receive Maximum 从队列头部取出可发送的 QoS 1/2 PUBLISH，按原顺序
/// 编码后返回 `(packet, frame)` 列表，并记入在途表。配额已满或队列为空时返回空
/// 数组。若队列头部报文在 `set_peer_limits` 收紧尺寸后已超过对端 Maximum Packet
/// Size，返回明确错误且不丢弃该报文（留在队列头部）。
pub fn FlowControlState::drain_ready(
  self : FlowControlState,
  level : Int32,
) -> Result[Array[(PublishPacket, Array[Int32])], String] {
  if level != MQTT_5_LEVEL {
    return Err("flow control requires MQTT 5.0 level 5")
  }
  let sent : Array[(PublishPacket, Array[Int32])] = []
  while self.queue.length() > 0 &&
        self.in_flight.length() < self.peer_receive_maximum {
    let pkt = self.queue[0]
    let frame = encode_publish_at_level(pkt, level)
    match self.check_outgoing_packet_size(frame.length()) {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
    let rest : Array[PublishPacket] = []
    for i in 1..<self.queue.length() {
      rest.push(self.queue[i])
    }
    self.queue = rest
    self.in_flight.set(pkt.packet_id, pkt.qos)
    sent.push((pkt, frame))
  }
  Ok(sent)
}
