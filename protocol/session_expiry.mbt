/// MQTT 5.0 Session Expiry Interval（属性标识符 0x11）语义（M5.3 第一段）。
///
/// 规范 §3.1.2.11.2 / §3.2.2.3.2 / §3.14.2.2.2：该属性是 4 字节大端无符号整数
/// （秒）。0 表示网络连接关闭即结束会话；0xFFFFFFFF 表示会话不过期。属性缺席时
/// 默认值 0（CONNECT/CONNACK）或沿用 CONNECT 值（DISCONNECT）。
///
/// 本文件只解释这一个属性：不对其它属性标识符做猜测，遇到未知 id 直接报错并写明
/// 该 id。M5.2 的 `protocol/properties.mbt` 保持「只搬字节」；旧的 `*_at_level`
/// 入口与 `encode_disconnect()`、3.1.1 报文一字节不变。

///|
/// Session Expiry Interval 的属性标识符（MQTT 5.0 §2.2.2.2）。
pub const SESSION_EXPIRY_INTERVAL_ID : Int32 = 0x11

///|
/// 属性 id 的两位十六进制写法（只用于错误文本）。
fn property_id_hex(id : Int32) -> String {
  let digits = "0123456789abcdef"
  let hi = (id >> 4) & 0x0F
  let lo = id & 0x0F
  digits[hi:hi + 1].to_owned() + digits[lo:lo + 1].to_owned()
}

///|
/// 编码 Session Expiry Interval 属性的原始字节（不含 Properties Length 前缀）：
/// `0x11` + 4 字节大端无符号秒数。
///
/// 秒数必须在 0..=4294967295（4 字节无符号上限）内；负数或越界返回 Err，
/// 不截断、不回绕。
pub fn encode_session_expiry_interval(
  seconds : Int64,
) -> Result[Array[Int32], String] {
  if seconds < 0L || seconds > 4294967295L {
    return Err(
      "session expiry interval out of range: " +
      seconds.to_string() +
      " (expected 0..4294967295)",
    )
  }
  let b3 = ((seconds >> 24) & 0xFFL).to_int()
  let b2 = ((seconds >> 16) & 0xFFL).to_int()
  let b1 = ((seconds >> 8) & 0xFFL).to_int()
  let b0 = (seconds & 0xFFL).to_int()
  Ok([SESSION_EXPIRY_INTERVAL_ID, b3, b2, b1, b0])
}

///|
/// 从 Properties 原始字节里解码 Session Expiry Interval。
///
/// 返回 `Ok(None)` 表示属性缺席；`Ok(Some(seconds))` 表示存在并给出秒数。
/// 拒绝三种畸形并给精确错误文本：
/// - 遇到 0x11 以外的属性标识符 → `unsupported property id 0xNN in session expiry parser`；
/// - 0x11 出现第二次 → `duplicate session expiry interval property`；
/// - 0x11 之后不足 4 字节 → `session expiry interval truncated: need 4 value bytes, got N`。
pub fn decode_session_expiry_interval(
  props : Array[Int32],
) -> Result[Int64?, String] {
  let mut pos = 0
  let mut value : Int64? = None
  while pos < props.length() {
    let id = props[pos]
    if id != SESSION_EXPIRY_INTERVAL_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in session expiry parser",
      )
    }
    match value {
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
    value = Some(v)
    pos = pos + 5
  }
  Ok(value)
}

///|
/// 以 MQTT 5.0 编码带 Session Expiry Interval 的 CONNECT，返回完整报文。
///
/// 固定协议级别 5（3.1.1 没有属性字段）；属性放进 CONNECT 可变头 Properties，
/// 遗嘱属性段按 `pkt.will_properties` 写入（默认空仍输出 0x00，0.7.6 起支持
/// 白名单 Will Properties）。
/// 无效秒数返回 Err，不产生报文。旧的 `encode_connect_at_level(pkt, 5)` 仍输出
/// Properties Length = 0，行为不变。
pub fn encode_connect_v5_with_session_expiry(
  pkt : ConnectPacket,
  seconds : Int64,
) -> Result[Array[Int32], String] {
  match encode_session_expiry_interval(seconds) {
    Err(e) => Err(e)
    Ok(raw) =>
      match encode_will_properties(pkt.will_properties) {
        Err(e) => Err(e)
        Ok(will_raw) =>
          Ok(encode_connect_impl(pkt, MQTT_5_LEVEL, raw, will_raw))
      }
  }
}

///|
/// 编码带 Session Expiry Interval 的 MQTT 5.0 DISCONNECT（Normal disconnection，
/// 原因码 0x00）。
///
/// 5.0 DISCONNECT 带属性时可变头是 reason + Properties Length + Properties；
/// 旧的 `encode_disconnect()` 仍产出 3.1.1 的规则 `[0xE0, 0x00]`。
pub fn encode_disconnect_v5_with_session_expiry(
  seconds : Int64,
) -> Result[Array[Int32], String] {
  match encode_session_expiry_interval(seconds) {
    Err(e) => Err(e)
    Ok(raw) => {
      let body = ByteWriter::new()
      body.push_byte(0x00) // Normal disconnection
      for b in encode_properties(raw) {
        body.push_byte(b)
      }
      let out = ByteWriter::new()
      out.push_byte(0xE0)
      out.push_remaining_length(body.bytes().length())
      for b in body.bytes() {
        out.push_byte(b)
      }
      Ok(out.bytes())
    }
  }
}

///|
/// 解码 MQTT 5.0 DISCONNECT，返回 (reason_code, Session Expiry Interval?)。
///
/// 规范允许 RL = 0（Normal disconnection、无原因码无属性）；也接受带 reason
/// 但无属性（RL = 1）；带属性时解析出 0x11 这一个属性。只认 5.0 帧；3.1.1 的
/// `[0xE0, 0x00]` 走这条也得到 (0, None)，与 `encode_disconnect()` 兼容。
pub fn decode_disconnect_v5_session_expiry(
  data : Array[Int32],
) -> Result[(Int32, Int64?), String] {
  if data.length() < 2 {
    return Err("disconnect too short")
  }
  if data[0] != 0xE0 {
    return Err("not a disconnect")
  }
  let (rlen, pos) = match decode_remaining_length(data, 1) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let end = pos + rlen
  if end != data.length() {
    return Err("disconnect length mismatch")
  }
  if rlen == 0 {
    return Ok((0, None))
  }
  let reason = data[pos]
  if pos + 1 == end {
    return Ok((reason, None))
  }
  let (props, next) = match skip_properties(data, pos + 1) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  if next != end {
    return Err("disconnect properties length does not match remaining length")
  }
  match decode_session_expiry_interval(props) {
    Err(e) => Err(e)
    Ok(value) => Ok((reason, value))
  }
}
