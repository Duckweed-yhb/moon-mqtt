/// MQTT 5.0 订阅选项（SUBSCRIBE Subscription Options，M5.3 第二段）。
///
/// 规范 §3.8.3.1：SUBSCRIBE 载荷里每个 topic filter 后面跟 1 字节 Subscription
/// Options：
/// - bit 0-1：QoS（0/1/2；3 非法）；
/// - bit 2：No Local（`0x04`）；
/// - bit 3：Retain As Published（`0x08`）；
/// - bit 4-5：Retain Handling（值 0/1/2；3 非法）；
/// - bit 6-7：保留位，必须为 0。
///
/// 任务口径里也用 `0x04` / `0x08` / `0x09` 指代这三个选项。本文件提供：
/// 1. 选项字节的编解码与严格校验（`decode_subscription_options`）；
/// 2. 三个选项 id 的属性式编解码（`encode_subscribe_option_property` /
///    `decode_subscribe_option_properties`），每个值必须恰好 1 字节，并拒绝
///    0..2 之外的 Retain Handling、重复 id 与未知 id；
/// 3. 客户端侧行为辅助：Retain Handling 0/1/2 是否接收保留消息
///    （`retain_handling_allows_retained`），以及 Retain As Published 对转发
///    保留标志的处理（`retain_flag_on_forward`）。
///
/// 这里只做选项层；3.1.1 的帧布局与既有 `encode_subscribe_at_level` 默认输出
/// 保持不变（由 subscribe.mbt 在 level=5 分支使用 `subscription_options_byte`）。

///|
/// No Local 选项 id（对应 Subscription Options 的 bit 2 掩码 0x04）。
pub const SUBSCRIBE_OPTION_NO_LOCAL_ID : Int32 = 0x04

///|
/// Retain As Published 选项 id（对应 bit 3 掩码 0x08）。
pub const SUBSCRIBE_OPTION_RETAIN_AS_PUBLISHED_ID : Int32 = 0x08

///|
/// Retain Handling 选项 id（选项值 0/1/2，落在 bit 4-5）。
pub const SUBSCRIBE_OPTION_RETAIN_HANDLING_ID : Int32 = 0x09

///|
/// Retain Handling：订阅时保留消息如何发送（MQTT 5.0 §3.8.3.1）。
#derive(Eq, Debug)
pub enum RetainHandling {
  /// 0：订阅时发送保留消息。
  SendAtSubscribe
  /// 1：仅当该订阅不存在时发送保留消息。
  SendIfNewSubscription
  /// 2：订阅时不发送保留消息。
  DoNotSend
}

///|
pub extend RetainHandling with Eq::{not_equal, equal}

///|
pub extend RetainHandling with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// Retain Handing 到协议值（0/1/2）。
pub fn retain_handling_value(rh : RetainHandling) -> Int32 {
  match rh {
    RetainHandling::SendAtSubscribe => 0
    RetainHandling::SendIfNewSubscription => 1
    RetainHandling::DoNotSend => 2
  }
}

///|
/// 协议值（0/1/2）到 Retain Handling；非法值返回 None。
pub fn retain_handling_from_int(v : Int32) -> RetainHandling? {
  if v == 0 {
    Some(RetainHandling::SendAtSubscribe)
  } else if v == 1 {
    Some(RetainHandling::SendIfNewSubscription)
  } else if v == 2 {
    Some(RetainHandling::DoNotSend)
  } else {
    None
  }
}

///|
/// 供 executable 包（examples 等）构造 Retain Handling 值，避开跨包直接构造
/// enum variant 的工具链限制（与 qos0/qos1/qos2 同一做法）。
pub fn retain_handling0() -> RetainHandling {
  RetainHandling::SendAtSubscribe
}

///|
pub fn retain_handling1() -> RetainHandling {
  RetainHandling::SendIfNewSubscription
}

///|
pub fn retain_handling2() -> RetainHandling {
  RetainHandling::DoNotSend
}

///|
/// 把一条订阅的三个选项编码进 SUBSCRIBE 载荷的 1 字节选项字段。
///
/// 默认选项（no_local=false、retain_as_published=false、SendAtSubscribe）只
/// 产出 QoS 位，与 0.7.3 的字节完全相同。
pub fn subscription_options_byte(sub : Subscription) -> Int32 {
  let mut b = qos_value(sub.qos)
  if sub.no_local {
    b = b | SUBSCRIBE_OPTION_NO_LOCAL_ID
  }
  if sub.retain_as_published {
    b = b | SUBSCRIBE_OPTION_RETAIN_AS_PUBLISHED_ID
  }
  b = b | ((retain_handling_value(sub.retain_handling) << 4) & 0x30)
  b
}

///|
/// 解码并校验 SUBSCRIBE 的 1 字节 Subscription Options。
///
/// 返回 (QoS, no_local, retain_as_published, retain_handling)。拒绝：
/// - bit 6-7 置位 → `subscribe options reserved bits must be zero`；
/// - QoS=3 → `subscribe options bad qos`；
/// - Retain Handling=3 → `retain handling out of range: 3 (expected 0..2)`。
pub fn decode_subscription_options(
  byte : Int32,
) -> Result[(QoS, Bool, Bool, RetainHandling), String] {
  if (byte & 0xC0) != 0 {
    return Err("subscribe options reserved bits must be zero")
  }
  let qos = match qos_from_int(byte & 0x03) {
    Some(q) => q
    None => return Err("subscribe options bad qos")
  }
  let rh_bits = (byte >> 4) & 0x03
  let rh = match retain_handling_from_int(rh_bits) {
    Some(v) => v
    None =>
      return Err(
        "retain handling out of range: " +
        rh_bits.to_string() +
        " (expected 0..2)",
      )
  }
  Ok((qos, (byte & 0x04) != 0, (byte & 0x08) != 0, rh))
}

///|
/// 编码一条选项属性（属性式接口）：id 必须是 0x04 / 0x08 / 0x09，value 必须
/// 恰好 1 字节。
///
/// 拒绝并给精确错误文本：
/// - 未知 id → `unsupported property id 0xNN in subscribe options parser`；
/// - value 长度不是 1 → `subscribe option 0xNN value must be 1 byte, got N`；
/// - No Local / Retain As Published 值不是 0/1 →
///   `subscribe option 0xNN must be 0 or 1, got N`；
/// - Retain Handling 不在 0..2 →
///   `retain handling out of range: N (expected 0..2)`。
pub fn encode_subscribe_option_property(
  id : Int32,
  value : Array[Int32],
) -> Result[Array[Int32], String] {
  if id != SUBSCRIBE_OPTION_NO_LOCAL_ID &&
    id != SUBSCRIBE_OPTION_RETAIN_AS_PUBLISHED_ID &&
    id != SUBSCRIBE_OPTION_RETAIN_HANDLING_ID {
    return Err(
      "unsupported property id 0x" +
      property_id_hex(id) +
      " in subscribe options parser",
    )
  }
  if value.length() != 1 {
    return Err(
      "subscribe option 0x" +
      property_id_hex(id) +
      " value must be 1 byte, got " +
      value.length().to_string(),
    )
  }
  let v = value[0]
  if id == SUBSCRIBE_OPTION_RETAIN_HANDLING_ID {
    if v < 0 || v > 2 {
      return Err(
        "retain handling out of range: " + v.to_string() + " (expected 0..2)",
      )
    }
  } else if v != 0 && v != 1 {
    return Err(
      "subscribe option 0x" +
      property_id_hex(id) +
      " must be 0 or 1, got " +
      v.to_string(),
    )
  }
  Ok([id, v])
}

///|
/// 编码三个选项的完整属性式列表（按 0x04 / 0x08 / 0x09 顺序，各 2 字节）。
pub fn encode_subscribe_option_properties(
  no_local : Bool,
  retain_as_published : Bool,
  retain_handling : RetainHandling,
) -> Result[Array[Int32], String] {
  let out : Array[Int32] = []
  let items = [
    (SUBSCRIBE_OPTION_NO_LOCAL_ID, if no_local { 1 } else { 0 }),
    (
      SUBSCRIBE_OPTION_RETAIN_AS_PUBLISHED_ID,
      if retain_as_published {
        1
      } else {
        0
      },
    ),
    (
      SUBSCRIBE_OPTION_RETAIN_HANDLING_ID,
      retain_handling_value(retain_handling),
    ),
  ]
  for item in items {
    match encode_subscribe_option_property(item.0, [item.1]) {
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
/// 解码属性式选项列表（`id` + 1 字节 value 循环），返回
/// (no_local, retain_as_published, retain_handling)。
///
/// 拒绝未知 id（`unsupported property id 0xNN in subscribe options parser`）、
/// 重复 id（`duplicate subscribe option 0xNN`）、缺 value（
/// `subscribe option 0xNN value must be 1 byte, got 0`）与非法值。
pub fn decode_subscribe_option_properties(
  props : Array[Int32],
) -> Result[(Bool, Bool, RetainHandling), String] {
  let mut no_local = false
  let mut retain_as_published = false
  let mut retain_handling = RetainHandling::SendAtSubscribe
  let mut seen_nl = false
  let mut seen_rap = false
  let mut seen_rh = false
  let mut pos = 0
  while pos < props.length() {
    let id = props[pos]
    let mut target = 0
    if id == SUBSCRIBE_OPTION_NO_LOCAL_ID {
      if seen_nl {
        return Err("duplicate subscribe option 0x04")
      }
      seen_nl = true
      target = 1
    } else if id == SUBSCRIBE_OPTION_RETAIN_AS_PUBLISHED_ID {
      if seen_rap {
        return Err("duplicate subscribe option 0x08")
      }
      seen_rap = true
      target = 2
    } else if id == SUBSCRIBE_OPTION_RETAIN_HANDLING_ID {
      if seen_rh {
        return Err("duplicate subscribe option 0x09")
      }
      seen_rh = true
      target = 3
    } else {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in subscribe options parser",
      )
    }
    if pos + 1 >= props.length() {
      return Err(
        "subscribe option 0x" +
        property_id_hex(id) +
        " value must be 1 byte, got 0",
      )
    }
    let v = props[pos + 1]
    if target == 3 {
      match retain_handling_from_int(v) {
        Some(rh) => retain_handling = rh
        None =>
          return Err(
            "retain handling out of range: " +
            v.to_string() +
            " (expected 0..2)",
          )
      }
    } else if v != 0 && v != 1 {
      return Err(
        "subscribe option 0x" +
        property_id_hex(id) +
        " must be 0 or 1, got " +
        v.to_string(),
      )
    } else if target == 1 {
      no_local = v == 1
    } else {
      retain_as_published = v == 1
    }
    pos = pos + 2
  }
  Ok((no_local, retain_as_published, retain_handling))
}

///|
/// Retain Handling 0/1/2 的客户端判定：本次订阅是否应接收保留消息。
///
/// `subscription_already_existed` 表示同一 topic filter 在本次 SUBSCRIBE
/// 之前是否已存在。
pub fn retain_handling_allows_retained(
  rh : RetainHandling,
  subscription_already_existed : Bool,
) -> Bool {
  match rh {
    RetainHandling::SendAtSubscribe => true
    RetainHandling::SendIfNewSubscription => !subscription_already_existed
    RetainHandling::DoNotSend => false
  }
}

///|
/// Retain As Published 的客户端侧标志处理：RAP=1 保留服务端下发的 RETAIN
/// 标志，RAP=0 则按规范清成 false。
pub fn retain_flag_on_forward(
  retain_as_published : Bool,
  incoming_retain : Bool,
) -> Bool {
  if retain_as_published {
    incoming_retain
  } else {
    false
  }
}
