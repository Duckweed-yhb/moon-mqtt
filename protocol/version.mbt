/// MQTT 协议版本锚点。
///
/// 库的默认与对外「已支持」的协议级别只有 MQTT 3.1.1（级别 4）。M5.1 起
/// 允许把 CONNECT 的协议级别显式配成 5 做**版本协商探测**：发 5 看 CONNACK
/// 怎么回——接受就说明对端支持 5.0，回 UnacceptableProtocolVersion（0x84）
/// 就退回 3.1.1。5.0 的完整能力（M5.3 的原因码表 / 属性语义 / 订阅会话特性）
/// 尚未落地，因此本库不把 5.0 报为「已支持」；只有 3.1.1 是受支持版本。

///|
/// MQTT 3.1.1 的协议级别（CONNECT 可变头里的 Protocol Level 字节）。
pub const MQTT_311_LEVEL : Int32 = 4

///|
/// MQTT 5.0 的协议级别（CONNECT 可变头里的 Protocol Level 字节）。
pub const MQTT_5_LEVEL : Int32 = 5

///|
/// 已知协议级别对应的规范名；未知级别返回 `None`。
///
/// M5.1 起 5 有了名字（"MQTT 5.0"）。名字存在不等于「已支持」：是否受支持
/// 看 `is_mqtt_311_level`，5.0 目前只作为协商探测与技术预览落地了
/// M5.1/M5.2 两层。
pub fn protocol_level_name(level : Int32) -> String? {
  match level {
    4 => Some("MQTT 3.1.1")
    5 => Some("MQTT 5.0")
    _ => None
  }
}

///|
/// 是否为本库对外报为受支持的 3.1.1 级别。
pub fn is_mqtt_311_level(level : Int32) -> Bool {
  level == MQTT_311_LEVEL
}

///|
/// 是否为 MQTT 5.0 级别（5）。只表示「这是 5.0 的级别字节」，不代表 5.0 已支持。
pub fn is_mqtt_5_level(level : Int32) -> Bool {
  level == MQTT_5_LEVEL
}

///|
/// 是否可以作为 CONNECT 的协议级别发出去：4（3.1.1）或 5（5.0 探测）。
pub fn is_negotiable_level(level : Int32) -> Bool {
  level == MQTT_311_LEVEL || level == MQTT_5_LEVEL
}

///|
/// 按 CONNACK 判定最终协议级别（M5.1 的「判版」）。
///
/// - 发 4 且被接受 → 4；发 4 被拒（UnacceptableProtocolVersion）→ Err，没有更低
///   版本可退，直接报错。
/// - 发 5 且被接受 → 5；发 5 收到 UnacceptableProtocolVersion（5.0 的 0x84，
///   解码时映射到同一个 `UnacceptableProtocolVersion`）→ 退回 4。
/// - 其它拒绝码（NotAuthorized 等）与版本无关，原样返回 Err 由调用方处理。
pub fn negotiate_protocol_level(
  sent_level : Int32,
  connack : Connack,
) -> Result[Int32, String] {
  if !is_negotiable_level(sent_level) {
    return Err("unsupported sent protocol level: " + sent_level.to_string())
  }
  match connack.return_code {
    ConnectReturnCode::ConnectionAccepted => Ok(sent_level)
    ConnectReturnCode::UnacceptableProtocolVersion =>
      if sent_level == MQTT_5_LEVEL {
        Ok(MQTT_311_LEVEL)
      } else {
        Err("broker refused MQTT 3.1.1: UnacceptableProtocolVersion")
      }
    _ => Err("connect refused: " + return_code_label(connack.return_code))
  }
}

///|
/// CONNACK 返回码的可读名字（只用于错误文本；不引入新的公开 API）。
fn return_code_label(code : ConnectReturnCode) -> String {
  match code {
    ConnectReturnCode::ConnectionAccepted => "ConnectionAccepted"
    ConnectReturnCode::UnacceptableProtocolVersion =>
      "UnacceptableProtocolVersion"
    ConnectReturnCode::IdentifierRejected => "IdentifierRejected"
    ConnectReturnCode::ServerUnavailable => "ServerUnavailable"
    ConnectReturnCode::BadUsernameOrPassword => "BadUsernameOrPassword"
    ConnectReturnCode::NotAuthorized => "NotAuthorized"
  }
}
