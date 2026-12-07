/// MQTT 协议版本锚点。
///
/// 当前库只实现 MQTT 3.1.1（CONNECT 可变头协议级别 = 4）。这里把版本级别
/// 集中成一个常量与只读探测接口，作为后续 MQTT 5.0（级别 = 5）扩展的边界：
/// 5.0 的 properties、reason code、topic alias、共享订阅等字段在落地前不会
/// 混入 3.1.1 的编解码路径，也不会被本库当成受支持版本对外上报。

///|
/// MQTT 3.1.1 的协议级别（CONNECT 可变头里的 Protocol Level 字节）。
pub const MQTT_311_LEVEL : Int32 = 4

///|
/// 已知协议级别对应的规范名；未实现的级别（含 MQTT 5.0 = 5）返回 `None`，
/// 调用方不能把它当成受支持版本上报给上层或监控。
pub fn protocol_level_name(level : Int32) -> String? {
  match level {
    4 => Some("MQTT 3.1.1")
    _ => None
  }
}

///|
/// 是否为本库当前实现的 3.1.1 级别。
pub fn is_mqtt_311_level(level : Int32) -> Bool {
  level == MQTT_311_LEVEL
}
