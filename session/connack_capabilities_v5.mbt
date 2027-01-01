/// MQTT 5.0 CONNACK 服务器能力标志的策略 / 状态（M5.3 第十五段）。
///
/// 只服务显式 5.0 路径；3.1.1 默认 `client/` / `core/` / `browser/` / `async/`
/// 行为不动（仍只发级别 4）。本层把 `protocol/connack_capabilities_v5.mbt`
/// 解码出的五个 CONNACK 能力属性按规范折算成可执行的客户端策略：
/// - **Maximum QoS（§3.2.2.3.4，0x24）**：属性允许值只有 0/1，缺席默认 2。
///   Client MUST NOT 发送超过该值的 QoS PUBLISH [MQTT-3.2.2-11]；本层拒绝
///   `qos > maximum_qos`。
/// - **Retain Available（§3.2.2.3.5，0x25）**：0 时 Client MUST NOT 发送
///   RETAIN=1 的 PUBLISH [MQTT-3.2.2-14]；缺席 / 1 允许。
/// - **Wildcard Subscription Available（§3.2.2.3.11，0x28）**：0 时禁止携带
///   `+` / `#` 通配符的订阅；缺席 / 1 允许。
/// - **Subscription Identifiers Available（§3.2.2.3.12，0x29）**：0 时禁止
///   SUBSCRIBE 携带 Subscription Identifier（0x0B）；缺席 / 1 允许。
/// - **Shared Subscription Available（§3.2.2.3.13，0x2A）**：0 时禁止
///   `$share/<group>/<filter>` 共享订阅；缺席 / 1 允许。
///
/// 边界：本层只提供可测试的纯策略判定（返回精确错误文本），由调用方在显式
/// 5.0 路径发送 PUBLISH/SUBSCRIBE 之前调用；它不改变既有协议编码器、不接入
/// `decode_packet` 与 3.1.1/core/高层默认路径，也不承担 broker 侧拒绝/断连或
/// 共享订阅转发语义。调用方若绕过这些 `check_*` 方法自行发送不合规报文，其
/// 后果（broker 按 Protocol Error 断连）由调用方负责。

///|
/// 生效的 CONNACK 服务器能力 / 限制。
pub struct ConnackCapabilitiesV5 {
  maximum_qos : Int32
  retain_available : Bool
  wildcard_subscription_available : Bool
  subscription_identifier_available : Bool
  shared_subscription_available : Bool
}

///|
/// 规范缺省能力：Maximum QoS 2，四项 Available 均为 true（均允许）。
pub fn ConnackCapabilitiesV5::new() -> ConnackCapabilitiesV5 {
  {
    maximum_qos: 2,
    retain_available: true,
    wildcard_subscription_available: true,
    subscription_identifier_available: true,
    shared_subscription_available: true,
  }
}

///|
/// 把解码后的可选标志折算成 Bool：None 默认 true；Some(0/1) 映射 false/true；
/// 其它值（绕过协议解码器直接构造）返回精确错误。
fn connack_capability_flag_effective(
  value : Int32?,
  field : String,
) -> Result[Bool, String] {
  match value {
    None => Ok(true)
    Some(v) =>
      if v == 0 {
        Ok(false)
      } else if v == 1 {
        Ok(true)
      } else {
        Err(field + " out of range: " + v.to_string() + " (expected 0..1)")
      }
  }
}

///|
/// 从协议层解码结果构造生效能力策略：缺席项按规范默认（Maximum QoS 2、各
/// Available 默认 true），存在的非法值（Maximum QoS 非 0/1、标志非 0/1）返回
/// 精确错误。
pub fn ConnackCapabilitiesV5::from_properties(
  props : @protocol.ConnackCapabilitiesV5Properties,
) -> Result[ConnackCapabilitiesV5, String] {
  let maximum_qos = match props.maximum_qos {
    None => 2
    Some(v) =>
      if v == 0 || v == 1 {
        v
      } else {
        return Err(
          "maximum qos out of range: " + v.to_string() + " (expected 0..1)",
        )
      }
  }
  let retain_available = match
    connack_capability_flag_effective(
      props.retain_available,
      "retain available",
    ) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let wildcard_subscription_available = match
    connack_capability_flag_effective(
      props.wildcard_subscription_available,
      "wildcard subscription available",
    ) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let subscription_identifier_available = match
    connack_capability_flag_effective(
      props.subscription_identifier_available,
      "subscription identifier available",
    ) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let shared_subscription_available = match
    connack_capability_flag_effective(
      props.shared_subscription_available,
      "shared subscription available",
    ) {
    Err(e) => return Err(e)
    Ok(v) => v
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
/// 生效的 Maximum QoS（0/1/2，缺席默认 2）。
pub fn ConnackCapabilitiesV5::maximum_qos(
  self : ConnackCapabilitiesV5,
) -> Int32 {
  self.maximum_qos
}

///|
/// Retain Available 生效值（缺席默认 true）。
pub fn ConnackCapabilitiesV5::retain_available(
  self : ConnackCapabilitiesV5,
) -> Bool {
  self.retain_available
}

///|
/// Wildcard Subscription Available 生效值（缺席默认 true）。
pub fn ConnackCapabilitiesV5::wildcard_subscription_available(
  self : ConnackCapabilitiesV5,
) -> Bool {
  self.wildcard_subscription_available
}

///|
/// Subscription Identifiers Available 生效值（缺席默认 true）。
pub fn ConnackCapabilitiesV5::subscription_identifier_available(
  self : ConnackCapabilitiesV5,
) -> Bool {
  self.subscription_identifier_available
}

///|
/// Shared Subscription Available 生效值（缺席默认 true）。
pub fn ConnackCapabilitiesV5::shared_subscription_available(
  self : ConnackCapabilitiesV5,
) -> Bool {
  self.shared_subscription_available
}

///|
/// 检查出站 PUBLISH 的 QoS：qos 必须在 0..2；且不得超过 Maximum QoS
/// [MQTT-3.2.2-11]。返回的 Err 文本可直接交给调用方拒绝发送。
pub fn ConnackCapabilitiesV5::check_publish_qos(
  self : ConnackCapabilitiesV5,
  qos : Int32,
) -> Result[Unit, String] {
  if qos < 0 || qos > 2 {
    return Err(
      "publish qos out of range: " + qos.to_string() + " (expected 0..2)",
    )
  }
  if qos > self.maximum_qos {
    return Err(
      "publish qos " +
      qos.to_string() +
      " exceeds server maximum qos " +
      self.maximum_qos.to_string(),
    )
  }
  Ok(())
}

///|
/// 检查出站 PUBLISH 的 RETAIN 标志：Retain Available=0 时禁止 RETAIN=1
/// [MQTT-3.2.2-14]。
pub fn ConnackCapabilitiesV5::check_publish_retain(
  self : ConnackCapabilitiesV5,
  retain : Bool,
) -> Result[Unit, String] {
  if retain && !self.retain_available {
    return Err("retain not supported: server retain available=0")
  }
  Ok(())
}

///|
/// 检查一次出站 PUBLISH 的 (qos, retain)：依次校验 QoS（含 Maximum QoS 上限）
/// 与 retained 限制。
pub fn ConnackCapabilitiesV5::check_publish(
  self : ConnackCapabilitiesV5,
  qos : Int32,
  retain : Bool,
) -> Result[Unit, String] {
  match self.check_publish_qos(qos) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  self.check_publish_retain(retain)
}

///|
/// 检查订阅过滤器是否使用通配符（`+` 或 `#`）：Wildcard Subscription
/// Available=0 时拒绝。
pub fn ConnackCapabilitiesV5::check_wildcard_subscription(
  self : ConnackCapabilitiesV5,
  filter : String,
) -> Result[Unit, String] {
  if !self.wildcard_subscription_available &&
    (filter.contains("+") || filter.contains("#")) {
    return Err(
      "wildcard subscription not supported: server wildcard subscription available=0",
    )
  }
  Ok(())
}

///|
/// 检查订阅过滤器是否为共享订阅（`$share/<group>/<filter>` 前缀）：
/// Shared Subscription Available=0 时拒绝。
pub fn ConnackCapabilitiesV5::check_shared_subscription(
  self : ConnackCapabilitiesV5,
  filter : String,
) -> Result[Unit, String] {
  if !self.shared_subscription_available && filter.has_prefix("$share/") {
    return Err(
      "shared subscription not supported: server shared subscription available=0",
    )
  }
  Ok(())
}

///|
/// 检查 SUBSCRIBE 是否携带 Subscription Identifier（0x0B）：Subscription
/// Identifiers Available=0 时出现 Some(..) 即拒绝；None 允许。
pub fn ConnackCapabilitiesV5::check_subscription_identifier(
  self : ConnackCapabilitiesV5,
  subscription_identifier : Int32?,
) -> Result[Unit, String] {
  match subscription_identifier {
    Some(_) =>
      if !self.subscription_identifier_available {
        return Err(
          "subscription identifier not supported: server subscription identifier available=0",
        )
      }
    None => ()
  }
  Ok(())
}

///|
/// 检查一次出站 SUBSCRIBE 的过滤器与可选 Subscription Identifier：按共享订阅
/// → 通配符订阅 → Subscription Identifier 的顺序逐项校验，返回首个违规项。
pub fn ConnackCapabilitiesV5::check_subscribe(
  self : ConnackCapabilitiesV5,
  filter : String,
  subscription_identifier : Int32?,
) -> Result[Unit, String] {
  match self.check_shared_subscription(filter) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match self.check_wildcard_subscription(filter) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  self.check_subscription_identifier(subscription_identifier)
}
