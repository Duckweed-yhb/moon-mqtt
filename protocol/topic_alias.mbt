/// MQTT 5.0 Topic Alias（M5.3 第八段，0.7.10）。
///
/// 条款与错误条件按 MQTT 5.0 OASIS Standard 原文核对（2026-12-18 取回）：
/// - §3.1.2.11.5 Topic Alias Maximum（CONNECT，0x22，Two Byte Integer）：包含两次是
///   Protocol Error，缺席默认 0；表示 Client 愿意从 Server 接受的 Topic Alias 最高值；
///   Server MUST NOT 发送大于该值的 Alias [MQTT-3.1.2-26]；缺席或 0 时 Server MUST NOT
///   发送任何 Topic Alias [MQTT-3.1.2-27]。
/// - §3.2.2.3.8 Topic Alias Maximum（CONNACK，0x22）：同上语法与重复/缺省规则；表示
///   Server 愿意从 Client 接受的最高值；Client MUST NOT 发送大于该值的 Alias
///   [MQTT-3.2.2-17]；缺席或 0 时 Client MUST NOT 发送任何 Topic Alias [MQTT-3.2.2-18]。
/// - §3.3.2.3.4 Topic Alias（PUBLISH，0x23，Two Byte Integer）：包含两次是 Protocol
///   Error；非零长度 Topic Name + Alias 建立映射，之后可用零长度 Topic Name + 同一
///   Alias 复用；发送端可用同一 Alias + 不同非零 Topic Name 覆盖映射；映射仅在当前
///   Network Connection 有效 [MQTT-3.3.2-7]；Alias 0 不允许 [MQTT-3.3.2-8]；Client
///   MUST NOT 发送大于 CONNACK 上限的值 [MQTT-3.3.2-9]；Client MUST 接受 1..<=CONNECT
///   上限的值 [MQTT-3.3.2-10]；Server MUST NOT 发送大于 CONNECT 上限的值
///   [MQTT-3.3.2-11]；Server MUST 接受 1..<=CONNACK 上限的值 [MQTT-3.3.2-12]；两个方向
///   的映射彼此独立。
/// - §3.3.2.1：Topic Name 为零长度且没有 Topic Alias 是 Protocol Error。
///
/// 本文件只解释这两个属性与别名映射表，不引入「5.0 全量属性」；单属性解析器只接受
/// 自身 id、未知 id 报错不猜长度。

///|
/// Topic Alias Maximum 的属性标识符（MQTT 5.0 §2.2.2.2 / §3.1.2.11.5 / §3.2.2.3.8）。
pub const TOPIC_ALIAS_MAXIMUM_ID : Int32 = 0x22

///|
/// Topic Alias 的属性标识符（MQTT 5.0 §2.2.2.2 / §3.3.2.3.4）。
pub const TOPIC_ALIAS_ID : Int32 = 0x23

///|
/// 编码 Topic Alias Maximum 属性的原始字节（不含 Properties Length 前缀）：
/// `0x22` + 2 字节大端无符号整数。值域 0..65535；0 合法（表示不接受任何别名）。
pub fn encode_topic_alias_maximum(
  value : Int32,
) -> Result[Array[Int32], String] {
  if value < 0 || value > 65535 {
    return Err(
      "topic alias maximum out of range: " +
      value.to_string() +
      " (expected 0..65535)",
    )
  }
  Ok([TOPIC_ALIAS_MAXIMUM_ID, (value >> 8) & 0xFF, value & 0xFF])
}

///|
/// 从 `start` 读一个 Topic Alias Maximum 值（2 字节大端），返回 (值, 下一位置)。
fn read_topic_alias_maximum_value(
  data : Array[Int32],
  start : Int32,
) -> Result[(Int32, Int32), String] {
  let remaining = data.length() - start
  if remaining < 2 {
    return Err(
      "topic alias maximum truncated: need 2 value bytes, got " +
      remaining.to_string(),
    )
  }
  let value = (data[start] << 8) | data[start + 1]
  Ok((value, start + 2))
}

///|
/// 从 Properties 原始字节里解码 Topic Alias Maximum（CONNECT / CONNACK 通用语法）。
///
/// 返回 `Ok(None)` 表示缺席（调用方按规范默认值 0 处理）；`Ok(Some(v))` 表示存在。
/// 拒绝：未知属性 id → `unsupported property id 0xNN in topic alias maximum parser`；
/// 0x22 出现第二次 → `duplicate topic alias maximum property`；值不足 2 字节 →
/// `topic alias maximum truncated: need 2 value bytes, got N`。
pub fn decode_topic_alias_maximum(
  props : Array[Int32],
) -> Result[Int32?, String] {
  let mut pos = 0
  let mut value : Int32? = None
  while pos < props.length() {
    let id = props[pos]
    if id != TOPIC_ALIAS_MAXIMUM_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in topic alias maximum parser",
      )
    }
    match value {
      Some(_) => return Err("duplicate topic alias maximum property")
      None => ()
    }
    let (v, next) = match read_topic_alias_maximum_value(props, pos + 1) {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    value = Some(v)
    pos = next
  }
  Ok(value)
}

///|
/// 只读取属性段**首位**的 0x22 Topic Alias Maximum，允许其后还有其它属性字节。
///
/// 供混合属性段（例如真实 Mosquitto 2.1.4 的 CONNACK 首位 0x22 + 后续 0x27/0x21）
/// 读取前置上限使用：不解释也不猜测后续未知属性的长度。属性段为空或首位不是
/// 0x22 时返回 `Ok(None)`（不声称缺席，仅表示无法从首位读到）；首位是 0x22 但
/// 值字节不足返回精确截断错误。
pub fn decode_leading_topic_alias_maximum(
  props : Array[Int32],
) -> Result[Int32?, String] {
  if props.length() == 0 || props[0] != TOPIC_ALIAS_MAXIMUM_ID {
    return Ok(None)
  }
  match read_topic_alias_maximum_value(props, 1) {
    Err(e) => Err(e)
    Ok((v, _)) => Ok(Some(v))
  }
}

///|
/// 从完整 5.0 CONNECT 帧里取出并解码 Topic Alias Maximum（CONNECT §3.1.2.11.5）。
/// 要求协议级别为 5；3.1.1 返回 Err。只解析到 CONNECT 可变头 Properties 为止。
pub fn decode_connect_topic_alias_maximum(
  data : Array[Int32],
) -> Result[Int32?, String] {
  if data.length() < 2 {
    return Err("connect too short")
  }
  if data[0] != 0x10 {
    return Err("not a connect")
  }
  let (rlen, body_start) = match decode_remaining_length(data, 1) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  let end = body_start + rlen
  if end > data.length() {
    return Err("connect length exceeds data")
  }
  let reader = ByteReader::new(data)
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
      "connect topic alias maximum requires MQTT 5.0 (level 5), got " +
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
  let (props, _pos5) = match skip_properties(data, pos4) {
    Err(e) => return Err(e)
    Ok(x) => x
  }
  decode_topic_alias_maximum(props)
}

///|
/// 从完整 5.0 CONNACK 帧里取出并解码 Topic Alias Maximum（CONNACK §3.2.2.3.8）。
/// 只接受属性段仅含 0x22 的帧；混合属性段请用 `decode_connack_at_level` 取原始属性
/// 字节后再用 `decode_leading_topic_alias_maximum`（不猜后续未知属性长度）。
pub fn decode_connack_topic_alias_maximum(
  data : Array[Int32],
) -> Result[Int32?, String] {
  match decode_connack_at_level(data, MQTT_5_LEVEL) {
    Err(e) => Err(e)
    Ok((_, props)) => decode_topic_alias_maximum(props)
  }
}

///|
/// 编码 Topic Alias 属性的原始字节（不含 Properties Length 前缀）：
/// `0x23` + 2 字节大端无符号整数。值域 1..65535；0 不允许（§3.3.2.3.4
/// [MQTT-3.3.2-8]），负数与越界返回精确错误文本。
pub fn encode_topic_alias(alias_id : Int32) -> Result[Array[Int32], String] {
  if alias_id < 1 || alias_id > 65535 {
    return Err(
      "topic alias out of range: " +
      alias_id.to_string() +
      " (expected 1..65535)",
    )
  }
  Ok([TOPIC_ALIAS_ID, (alias_id >> 8) & 0xFF, alias_id & 0xFF])
}

///|
/// 从 `start` 读一个 Topic Alias 值（2 字节大端），返回 (值, 下一位置)。
fn read_topic_alias_value(
  data : Array[Int32],
  start : Int32,
) -> Result[(Int32, Int32), String] {
  let remaining = data.length() - start
  if remaining < 2 {
    return Err(
      "topic alias truncated: need 2 value bytes, got " + remaining.to_string(),
    )
  }
  let value = (data[start] << 8) | data[start + 1]
  if value < 1 || value > 65535 {
    return Err(
      "topic alias out of range: " + value.to_string() + " (expected 1..65535)",
    )
  }
  Ok((value, start + 2))
}

///|
/// 从 Properties 原始字节里解码 Topic Alias（PUBLISH §3.3.2.3.4）。
///
/// 返回 `Ok(None)` 表示属性缺席；`Ok(Some(alias))` 表示存在（1..65535）。拒绝：
/// 未知属性 id → `unsupported property id 0xNN in topic alias parser`；
/// 0x23 出现第二次 → `duplicate topic alias property`；值不足 2 字节 →
/// `topic alias truncated: need 2 value bytes, got N`；值为 0 →
/// `topic alias out of range: 0 (expected 1..65535)`。
pub fn decode_topic_alias(props : Array[Int32]) -> Result[Int32?, String] {
  let mut pos = 0
  let mut alias_id : Int32? = None
  while pos < props.length() {
    let id = props[pos]
    if id != TOPIC_ALIAS_ID {
      return Err(
        "unsupported property id 0x" +
        property_id_hex(id) +
        " in topic alias parser",
      )
    }
    match alias_id {
      Some(_) => return Err("duplicate topic alias property")
      None => ()
    }
    let (v, next) = match read_topic_alias_value(props, pos + 1) {
      Err(e) => return Err(e)
      Ok(x) => x
    }
    alias_id = Some(v)
    pos = next
  }
  Ok(alias_id)
}

///|
/// 单个方向（客户端→服务端或服务端→客户端）的 Topic Alias 映射表。
///
/// 每个连接、每个方向各持有一份，映射只在该连接内有效（§3.3.2.3.4
/// [MQTT-3.3.2-7]）；两个方向的映射彼此独立。`maximum` 是本方向允许的别名上限：
/// 发送方向取对端在 CONNACK/CONNECT 公布的上限；接收方向取本端在
/// CONNECT/CONNACK 公布的上限。
pub struct TopicAliasTable {
  maximum : Int32
  mut next_alias : Int32
  alias_to_topic : Map[Int32, String]
  topic_to_alias : Map[String, Int32]
}

///|
/// 构造一个方向的别名映射表；`maximum` 须在 0..65535（0 表示本方向禁止使用别名）。
pub fn TopicAliasTable::new(maximum : Int32) -> Result[TopicAliasTable, String] {
  if maximum < 0 || maximum > 65535 {
    return Err(
      "topic alias maximum out of range: " +
      maximum.to_string() +
      " (expected 0..65535)",
    )
  }
  Ok({
    maximum,
    next_alias: 1,
    alias_to_topic: Map([]),
    topic_to_alias: Map([]),
  })
}

///|
/// 本方向允许的 Topic Alias 上限。
pub fn TopicAliasTable::maximum(self : TopicAliasTable) -> Int32 {
  self.maximum
}

///|
/// 当前已建立的别名映射条数。
pub fn TopicAliasTable::alias_count(self : TopicAliasTable) -> Int32 {
  self.alias_to_topic.length()
}

///|
/// 主题名当前映射到的别名；未映射返回 None。
pub fn TopicAliasTable::mapping_for_topic(
  self : TopicAliasTable,
  topic : String,
) -> Int32? {
  self.topic_to_alias.get(topic)
}

///|
/// 别名当前映射到的主题名；未映射返回 None。
pub fn TopicAliasTable::topic_for_alias(
  self : TopicAliasTable,
  alias_id : Int32,
) -> String? {
  self.alias_to_topic.get(alias_id)
}

///|
/// 发送侧规划：命中已建立映射时返回 `("", Some(alias))`（省略主题名）；
/// 未命中且本方向上限 > 0 时分配一个 1..=maximum 的别名（超出上限循环复用并
/// 覆盖旧映射），返回 `(topic, Some(alias))`（首帧带全名建立映射）；上限为 0 时
/// 不分配别名，返回 `(topic, None)`（[MQTT-3.2.2-18] / [MQTT-3.1.2-27]）。
pub fn TopicAliasTable::plan_outgoing(
  self : TopicAliasTable,
  topic : String,
) -> Result[(String, Int32?), String] {
  if topic == "" {
    return Err("topic alias plan requires a non-empty topic")
  }
  if self.maximum == 0 {
    return Ok((topic, None))
  }
  match self.topic_to_alias.get(topic) {
    Some(alias_id) => Ok(("", Some(alias_id)))
    None => {
      let alias_id = self.next_alias
      let next = if alias_id >= self.maximum { 1 } else { alias_id + 1 }
      match self.alias_to_topic.get(alias_id) {
        Some(old_topic) => self.topic_to_alias.remove(old_topic)
        None => ()
      }
      self.alias_to_topic.set(alias_id, topic)
      self.topic_to_alias.set(topic, alias_id)
      self.next_alias = next
      Ok((topic, Some(alias_id)))
    }
  }
}

///|
/// 接收侧应用：校验别名 1..=本端公布上限，按映射还原主题名；收到非空主题名时
/// 建立或覆盖该别名的映射（同一别名换新主题名时移除旧主题名的反向映射），
/// 空主题名必须命中已建立映射，否则按协议错误拒绝。
pub fn TopicAliasTable::apply_incoming(
  self : TopicAliasTable,
  topic_name : String,
  alias_id : Int32?,
) -> Result[String, String] {
  match alias_id {
    None =>
      if topic_name == "" {
        Err("publish: empty topic")
      } else {
        Ok(topic_name)
      }
    Some(a) => {
      if a < 1 || a > 65535 {
        return Err(
          "topic alias out of range: " + a.to_string() + " (expected 1..65535)",
        )
      }
      if a > self.maximum {
        return Err(
          "topic alias " +
          a.to_string() +
          " exceeds topic alias maximum " +
          self.maximum.to_string(),
        )
      }
      if topic_name == "" {
        match self.alias_to_topic.get(a) {
          Some(t) => Ok(t)
          None => Err("unmapped topic alias: " + a.to_string())
        }
      } else {
        match self.alias_to_topic.get(a) {
          Some(old_topic) =>
            if old_topic != topic_name {
              self.topic_to_alias.remove(old_topic)
            }
          None => ()
        }
        match self.topic_to_alias.get(topic_name) {
          Some(old_alias) =>
            if old_alias != a {
              self.alias_to_topic.remove(old_alias)
            }
          None => ()
        }
        self.alias_to_topic.set(a, topic_name)
        self.topic_to_alias.set(topic_name, a)
        Ok(topic_name)
      }
    }
  }
}

///|
/// 两个方向分开记的别名映射表：`client_to_server` 与 `server_to_client` 各自独立
/// （§3.3.2.3.4：Client 与 Server 使用的 Topic Alias 映射彼此独立）。
pub struct TopicAliasState {
  client_to_server : TopicAliasTable
  server_to_client : TopicAliasTable
}

///|
/// 构造双方向别名状态：`client_to_server_maximum` 是客户端向服务端发送别名的上限
/// （来自 CONNACK 的 0x22）；`server_to_client_maximum` 是客户端接收服务端别名的
/// 上限（来自本端 CONNECT 的 0x22）。
pub fn TopicAliasState::new(
  client_to_server_maximum : Int32,
  server_to_client_maximum : Int32,
) -> Result[TopicAliasState, String] {
  match TopicAliasTable::new(client_to_server_maximum) {
    Err(e) => Err(e)
    Ok(client_to_server) =>
      match TopicAliasTable::new(server_to_client_maximum) {
        Err(e) => Err(e)
        Ok(server_to_client) => Ok({ client_to_server, server_to_client, })
      }
  }
}

///|
/// 发送方向（客户端→服务端）规划；语义同 `TopicAliasTable::plan_outgoing`。
pub fn TopicAliasState::plan_outgoing_publish(
  self : TopicAliasState,
  topic : String,
) -> Result[(String, Int32?), String] {
  self.client_to_server.plan_outgoing(topic)
}

///|
/// 接收方向（服务端→客户端）应用；语义同 `TopicAliasTable::apply_incoming`。
pub fn TopicAliasState::apply_incoming_publish(
  self : TopicAliasState,
  topic_name : String,
  alias_id : Int32?,
) -> Result[String, String] {
  self.server_to_client.apply_incoming(topic_name, alias_id)
}

///|
/// 客户端→服务端方向的别名上限。
pub fn TopicAliasState::client_to_server_maximum(
  self : TopicAliasState,
) -> Int32 {
  self.client_to_server.maximum()
}

///|
/// 服务端→客户端方向的别名上限。
pub fn TopicAliasState::server_to_client_maximum(
  self : TopicAliasState,
) -> Int32 {
  self.server_to_client.maximum()
}

///|
/// 客户端→服务端方向某主题当前的别名映射。
pub fn TopicAliasState::client_to_server_mapping(
  self : TopicAliasState,
  topic : String,
) -> Int32? {
  self.client_to_server.mapping_for_topic(topic)
}

///|
/// 服务端→客户端方向某别名当前映射的主题。
pub fn TopicAliasState::server_to_client_topic(
  self : TopicAliasState,
  alias_id : Int32,
) -> String? {
  self.server_to_client.topic_for_alias(alias_id)
}

///|
/// 发送侧完整入口（仅 MQTT 5.0）：按 `outbound` 映射表规划（命中则省略主题名，
/// 未命中则带全名并建立映射；上限 0 时不带别名），再编码完整 PUBLISH 帧。
/// 返回 `Err` 表示主题非法/为空、等级不是 5.0 或规划失败；编码器内部的不变量
/// 失败仍按既有编码 API 的 abort 口径处理。
pub fn encode_publish_with_topic_alias(
  pkt : PublishPacket,
  level : Int32,
  outbound : TopicAliasTable,
) -> Result[Array[Int32], String] {
  if level != MQTT_5_LEVEL {
    return Err("topic alias requires MQTT 5.0 level 5")
  }
  if pkt.topic == "" {
    return Err("outgoing publish topic must not be empty")
  }
  match validate_topic_name(pkt.topic) {
    Err(e) => return Err("publish topic invalid: " + e)
    Ok(_) => ()
  }
  match outbound.plan_outgoing(pkt.topic) {
    Err(e) => Err(e)
    Ok((wire_topic, alias_id)) => {
      let out_pkt : PublishPacket = {
        ..pkt,
        topic: wire_topic,
        topic_alias: alias_id,
      }
      Ok(encode_publish_at_level(out_pkt, level))
    }
  }
}

///|
/// 接收侧完整入口：解码 PUBLISH 后按 `inbound` 映射表校验别名/还原主题名
/// （空主题名必须命中已建立映射；收到新主题名覆盖旧映射；别名超上限或未映射
/// 按协议错误返回 Err）。返回的报文中 `topic` 已还原为真实主题名，`topic_alias`
/// 保留线上是否带别名的信息。
pub fn decode_publish_with_topic_alias(
  data : Array[Int32],
  level : Int32,
  inbound : TopicAliasTable,
) -> Result[(PublishPacket, Array[Int32]), String] {
  match decode_publish_at_level(data, level) {
    Err(e) => Err(e)
    Ok((pkt, props)) =>
      match inbound.apply_incoming(pkt.topic, pkt.topic_alias) {
        Err(e) => Err(e)
        Ok(topic) => Ok(({ ..pkt, topic, }, props))
      }
  }
}
