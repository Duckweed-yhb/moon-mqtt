/// MQTT 5.0 QoS 2 会话/客户端状态机（M5.3 第十一段，0.7.17）。
///
/// 只服务 5.0 路径；3.1.1 的 `Qos2Send` / `Qos2Recv`（`session/session.mbt`）
/// 与 `core/` 的既有行为完全不动，5.0 QoS 0/1 路径也不经过这里。
///
/// 出站（发送方）状态机，按 MQTT 5.0 §4.3.3：
/// 1. `begin_publish` 发送 QoS 2 PUBLISH（DUP=0），记录 packet id 为 `WaitPubrec`；
///    packet id 必须在 1..65535 且当前不在途（同一 id 在途重复 begin 返回
///    `packet id already in flight: N`，完成后可复用）。
/// 2. 收到 PUBREC：
///    - Reason Code < 0x80（0x00 Success / 0x10 No matching subscribers）→ 发
///      PUBREL（同 packet id）并进入 `WaitPubcomp`；重复 PUBREC（已在 WaitPubcomp）
///      幂等重发 PUBREL，不重复计数。
///    - Reason Code >= 0x80（如 0x87 Not Authorized、0x91 Packet Identifier in
///      use）→ 不发 PUBREL，释放 packet id（§4.3.3 / §4.9），返回 `Rejected(code)`；
///      packet id 立即可复用。
/// 3. 收到 PUBCOMP：0x00 → `Completed`；0x92 Packet Identifier not found →
///    握手同样结束并释放 packet id，但返回 `Rejected(0x92)`；重复 PUBCOMP 幂等
///    返回 `Ignored`。
/// 4. 重发：`retransmit_publish` 只允许 `WaitPubrec`，返回 DUP=1 的重发 PUBLISH；
///    已发 PUBREL 之后拒绝重发 PUBLISH（[MQTT-4.3.3-6]），改由 `retransmit_pubrel`
///    重发 PUBREL。
///
/// 入站（接收方）状态机：
/// 1. `on_publish` 收到 QoS 2 PUBLISH：首次记录 packet id 并向上交付一次（返回
///    `delivered=true` 并发 PUBREC 0x00）；同一 packet id 在收到 PUBREL 前的
///    重复 PUBLISH 只重发 PUBREC、`delivered=false`（[MQTT-4.3.3-10]），保证只
///    向上交付一次。
/// 2. `on_pubrel` 收到 PUBREL：已知 packet id → 清状态并发 PUBCOMP 0x00；未知
///    packet id（含重复 PUBREL）→ 发 PUBCOMP 0x92 Packet Identifier not found，
///    不产生任何重复交付；收到 PUBCOMP 后同一 id 再来的 PUBLISH 按新消息处理
///    （[MQTT-4.3.3-12]）。
/// 3. `on_publish_with_reason` 允许应用以非成功 Reason Code（如 0x87 Not
///    Authorized）拒绝：不交付、不记录该 id，后续同一 id 的 PUBLISH 按新消息
///    处理（[MQTT-4.3.3-9]）。

///|
/// 出站 QoS 2 握手的进行中阶段。
#derive(Eq, Debug)
pub enum Qos2V5SendPhase {
  WaitPubrec
  WaitPubcomp
}

///|
pub extend Qos2V5SendPhase with Eq::{not_equal, equal}

///|
pub extend Qos2V5SendPhase with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// 出站回调/确认处理的结果事件。
pub enum Qos2V5OutboundEvent {
  /// 需要把这段 PUBREL 帧发出去（首次收到成功 PUBREC 或重复 PUBREC 重发）。
  SendPubrel(Array[Int32])
  /// PUBCOMP 0x00：QoS 2 握手完成，packet id 已释放。
  Completed
  /// 非成功 Reason Code（PUBREC >= 0x80 或 PUBCOMP 0x92）：握手终止，packet id
  /// 已释放，不发送 PUBREL。
  Rejected(Int32)
  /// 没有匹配的在途报文或重复的终态确认，幂等忽略。
  Ignored
}

///|
/// 5.0 QoS 2 会话状态：出站 packet id 表、入站去重表与幂等/交付计数。
pub struct Qos2V5Session {
  outbound_phases : Map[Int32, Qos2V5SendPhase]
  outbound_packets : Map[Int32, @protocol.PublishPacket]
  inbound_waiting : Map[Int32, Bool]
  mut next_packet_id : Int32
  mut completed : Int32
  mut rejected : Int32
  mut delivered : Int32
  mut duplicate_publish : Int32
  mut duplicate_pubrec : Int32
  mut duplicate_pubrel : Int32
}

///|
/// 新建空会话状态（没有在途报文、没有入站等待 PUBREL 的 id）。
pub fn Qos2V5Session::new() -> Qos2V5Session {
  {
    outbound_phases: Map([]),
    outbound_packets: Map([]),
    inbound_waiting: Map([]),
    next_packet_id: 1,
    completed: 0,
    rejected: 0,
    delivered: 0,
    duplicate_publish: 0,
    duplicate_pubrec: 0,
    duplicate_pubrel: 0,
  }
}

///|
/// 分配一个当前未在出站使用的 packet id（1..65535 循环，跳过在途 id）。
/// 65535 个 id 全在途时返回 `no free packet id`。
pub fn Qos2V5Session::allocate_packet_id(
  self : Qos2V5Session,
) -> Result[Int32, String] {
  let mut tries = 0
  while tries < 65535 {
    let candidate = self.next_packet_id
    self.next_packet_id = if candidate >= 65535 { 1 } else { candidate + 1 }
    if !self.outbound_phases.contains(candidate) {
      return Ok(candidate)
    }
    tries += 1
  }
  Err("no free packet id")
}

///|
/// 当前出站阶段；没有该 packet id 的在途握手时返回 None。
pub fn Qos2V5Session::outbound_phase(
  self : Qos2V5Session,
  packet_id : Int32,
) -> Qos2V5SendPhase? {
  self.outbound_phases.get(packet_id)
}

///|
/// 该入站 packet id 是否正在等待 PUBREL（已回 PUBREC、尚未收到 PUBREL）。
pub fn Qos2V5Session::inbound_waiting(
  self : Qos2V5Session,
  packet_id : Int32,
) -> Bool {
  self.inbound_waiting.contains(packet_id)
}

///|
pub fn Qos2V5Session::outbound_in_flight_count(self : Qos2V5Session) -> Int32 {
  self.outbound_phases.length()
}

///|
pub fn Qos2V5Session::inbound_waiting_count(self : Qos2V5Session) -> Int32 {
  self.inbound_waiting.length()
}

///|
pub fn Qos2V5Session::outbound_completed_count(self : Qos2V5Session) -> Int32 {
  self.completed
}

///|
pub fn Qos2V5Session::outbound_rejected_count(self : Qos2V5Session) -> Int32 {
  self.rejected
}

///|
pub fn Qos2V5Session::inbound_delivered_count(self : Qos2V5Session) -> Int32 {
  self.delivered
}

///|
pub fn Qos2V5Session::duplicate_publish_count(self : Qos2V5Session) -> Int32 {
  self.duplicate_publish
}

///|
pub fn Qos2V5Session::duplicate_pubrec_count(self : Qos2V5Session) -> Int32 {
  self.duplicate_pubrec
}

///|
pub fn Qos2V5Session::duplicate_pubrel_count(self : Qos2V5Session) -> Int32 {
  self.duplicate_pubrel
}

///|
fn qos2_empty_ack_props() -> @protocol.Qos2AckProperties {
  @protocol.Qos2AckProperties::new()
}

///|
/// 编码 5.0 PUBREL（REASON 0x00，无属性；RL=2 与 3.1.1 同字节）。
fn qos2_pubrel_success(packet_id : Int32) -> Result[Array[Int32], String] {
  @protocol.encode_pubrel_v5(packet_id, 0, qos2_empty_ack_props())
}

///|
/// 编码 5.0 PUBREC（指定 Reason Code，无属性）。
fn qos2_pubrec_frame(
  packet_id : Int32,
  reason_code : Int32,
) -> Result[Array[Int32], String] {
  @protocol.encode_pubrec_v5(packet_id, reason_code, qos2_empty_ack_props())
}

///|
/// 编码 5.0 PUBCOMP（指定 Reason Code，无属性）。
fn qos2_pubcomp_frame(
  packet_id : Int32,
  reason_code : Int32,
) -> Result[Array[Int32], String] {
  @protocol.encode_pubcomp_v5(packet_id, reason_code, qos2_empty_ack_props())
}

///|
/// 出站第一步：发送 QoS 2 PUBLISH（必须 qos == ExactlyOnce、packet_id 非零且
/// 未在途、DUP=0），记录为 `WaitPubrec`，返回完整 5.0 PUBLISH 帧。
pub fn Qos2V5Session::begin_publish(
  self : Qos2V5Session,
  pkt : @protocol.PublishPacket,
) -> Result[Array[Int32], String] {
  if pkt.qos != @protocol.qos2() {
    return Err(
      "qos2 publish required, got qos " +
      @protocol.qos_value(pkt.qos).to_string(),
    )
  }
  if pkt.packet_id < 1 || pkt.packet_id > 65535 {
    return Err(
      "control packet id must be in 1..65535, got " + pkt.packet_id.to_string(),
    )
  }
  if pkt.dup {
    return Err(
      "initial qos2 publish must not set dup: packet id " +
      pkt.packet_id.to_string(),
    )
  }
  if self.outbound_phases.contains(pkt.packet_id) {
    return Err("packet id already in flight: " + pkt.packet_id.to_string())
  }
  let frame = @protocol.encode_publish_at_level(pkt, 5)
  self.outbound_phases.set(pkt.packet_id, Qos2V5SendPhase::WaitPubrec)
  self.outbound_packets.set(pkt.packet_id, pkt)
  Ok(frame)
}

///|
/// 重发 QoS 2 PUBLISH：只允许在 `WaitPubrec` 阶段，返回 DUP=1 的同 packet id
/// 帧；已进入 `WaitPubcomp` 后按 [MQTT-4.3.3-6] 拒绝重发 PUBLISH。
pub fn Qos2V5Session::retransmit_publish(
  self : Qos2V5Session,
  packet_id : Int32,
) -> Result[Array[Int32], String] {
  match self.outbound_phases.get(packet_id) {
    Some(Qos2V5SendPhase::WaitPubrec) =>
      match self.outbound_packets.get(packet_id) {
        Some(pkt) =>
          Ok(@protocol.encode_publish_at_level(pkt.with_dup(true), 5))
        None =>
          Err(
            "missing stored qos2 publish for packet id: " +
            packet_id.to_string(),
          )
      }
    Some(Qos2V5SendPhase::WaitPubcomp) =>
      Err(
        "must not resend publish after pubrel: packet id " +
        packet_id.to_string(),
      )
    None => Err("unknown in-flight packet id: " + packet_id.to_string())
  }
}

///|
/// 重发 PUBREL：只允许在 `WaitPubcomp` 阶段，返回同一 packet id 的 5.0 PUBREL。
pub fn Qos2V5Session::retransmit_pubrel(
  self : Qos2V5Session,
  packet_id : Int32,
) -> Result[Array[Int32], String] {
  match self.outbound_phases.get(packet_id) {
    Some(Qos2V5SendPhase::WaitPubcomp) => qos2_pubrel_success(packet_id)
    Some(Qos2V5SendPhase::WaitPubrec) =>
      Err("no pubrel sent yet for packet id: " + packet_id.to_string())
    None => Err("no active qos2 outbound: packet id " + packet_id.to_string())
  }
}

///|
/// 收到 PUBREC（出站）：
/// - 校验 PUBREC Reason Code 合法值表；
/// - Reason Code >= 0x80 → 不发 PUBREL、释放 packet id，返回 `Rejected(code)`；
/// - Reason Code < 0x80：
///   - `WaitPubrec` → 进入 `WaitPubcomp` 并返回 `SendPubrel(frame)`；
///   - `WaitPubcomp`（重复 PUBREC）→ 幂等重发 PUBREL，阶段不变；
/// - 没有该 id 的在途握手（含已完成后的重复 PUBREC）→ `Ignored`。
pub fn Qos2V5Session::on_pubrec(
  self : Qos2V5Session,
  packet_id : Int32,
  reason_code : Int32,
) -> Result[Qos2V5OutboundEvent, String] {
  match @protocol.validate_pubrec_reason_code(reason_code) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if reason_code >= 0x80 {
    match self.outbound_phases.get(packet_id) {
      None => Ok(Qos2V5OutboundEvent::Ignored)
      Some(_) => {
        self.outbound_phases.remove(packet_id)
        self.outbound_packets.remove(packet_id)
        self.rejected += 1
        Ok(Qos2V5OutboundEvent::Rejected(reason_code))
      }
    }
  } else {
    match self.outbound_phases.get(packet_id) {
      None => Ok(Qos2V5OutboundEvent::Ignored)
      Some(Qos2V5SendPhase::WaitPubrec) => {
        self.outbound_phases.set(packet_id, Qos2V5SendPhase::WaitPubcomp)
        match qos2_pubrel_success(packet_id) {
          Err(e) => Err(e)
          Ok(frame) => Ok(Qos2V5OutboundEvent::SendPubrel(frame))
        }
      }
      Some(Qos2V5SendPhase::WaitPubcomp) => {
        self.duplicate_pubrec += 1
        match qos2_pubrel_success(packet_id) {
          Err(e) => Err(e)
          Ok(frame) => Ok(Qos2V5OutboundEvent::SendPubrel(frame))
        }
      }
    }
  }
}

///|
/// 收到 PUBCOMP（出站）：
/// - 校验 PUBCOMP Reason Code 合法值表（0x00 / 0x92）；
/// - `WaitPubcomp` 下 0x00 → 释放 packet id 返回 `Completed`；0x92 → 释放
///   packet id 返回 `Rejected(0x92)`；
/// - 重复 PUBCOMP / 无在途握手 → `Ignored`；未发 PUBREL 就收到 PUBCOMP →
///   幂等忽略（阶段不变）。
pub fn Qos2V5Session::on_pubcomp(
  self : Qos2V5Session,
  packet_id : Int32,
  reason_code : Int32,
) -> Result[Qos2V5OutboundEvent, String] {
  match @protocol.validate_pubcomp_reason_code(reason_code) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match self.outbound_phases.get(packet_id) {
    Some(Qos2V5SendPhase::WaitPubcomp) => {
      self.outbound_phases.remove(packet_id)
      self.outbound_packets.remove(packet_id)
      if reason_code == 0 {
        self.completed += 1
        Ok(Qos2V5OutboundEvent::Completed)
      } else {
        self.rejected += 1
        Ok(Qos2V5OutboundEvent::Rejected(reason_code))
      }
    }
    Some(Qos2V5SendPhase::WaitPubrec) => Ok(Qos2V5OutboundEvent::Ignored)
    None => Ok(Qos2V5OutboundEvent::Ignored)
  }
}

///|
/// 入站收到 QoS 2 PUBLISH（以成功 Reason Code 0x00 接受）：
/// 首次返回 `(true, PUBREC 帧)`（向上交付一次）；同一 packet id 在 PUBREL 之前
/// 重复到达时返回 `(false, PUBREC 帧)`，只重发 PUBREC 不再交付。
pub fn Qos2V5Session::on_publish(
  self : Qos2V5Session,
  pkt : @protocol.PublishPacket,
) -> Result[(Bool, Array[Int32]), String] {
  self.on_publish_with_reason(pkt, 0)
}

///|
/// 入站收到 QoS 2 PUBLISH 并指定回复的 PUBREC Reason Code：
/// - 成功 Reason Code（0x00 / 0x10）：按 packet id 去重，只交付一次（见 `on_publish`）；
/// - 非成功 Reason Code（>= 0x80，如 0x87 Not Authorized）：不交付、不记录该 id
///   （[MQTT-4.3.3-9] 后续同一 id 的 PUBLISH 视为新消息），回复对应 PUBREC。
pub fn Qos2V5Session::on_publish_with_reason(
  self : Qos2V5Session,
  pkt : @protocol.PublishPacket,
  reason_code : Int32,
) -> Result[(Bool, Array[Int32]), String] {
  if pkt.qos != @protocol.qos2() {
    return Err(
      "qos2 publish required, got qos " +
      @protocol.qos_value(pkt.qos).to_string(),
    )
  }
  if pkt.packet_id < 1 || pkt.packet_id > 65535 {
    return Err(
      "control packet id must be in 1..65535, got " + pkt.packet_id.to_string(),
    )
  }
  match @protocol.validate_pubrec_reason_code(reason_code) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if reason_code >= 0x80 {
    // [MQTT-4.3.3-9]：已回 >=0x80 的 PUBREC 后，同一 id 的后续 PUBLISH 视为新消息。
    if self.inbound_waiting.contains(pkt.packet_id) {
      self.inbound_waiting.remove(pkt.packet_id)
    }
    match qos2_pubrec_frame(pkt.packet_id, reason_code) {
      Err(e) => Err(e)
      Ok(frame) => Ok((false, frame))
    }
  } else if self.inbound_waiting.contains(pkt.packet_id) {
    self.duplicate_publish += 1
    match qos2_pubrec_frame(pkt.packet_id, reason_code) {
      Err(e) => Err(e)
      Ok(frame) => Ok((false, frame))
    }
  } else {
    self.inbound_waiting.set(pkt.packet_id, true)
    self.delivered += 1
    match qos2_pubrec_frame(pkt.packet_id, reason_code) {
      Err(e) => Err(e)
      Ok(frame) => Ok((true, frame))
    }
  }
}

///|
/// 入站收到 PUBREL：返回要回给对端的 PUBCOMP 帧。
/// - 已知 packet id（正在等 PUBREL）→ 清状态并回 PUBCOMP 0x00；
/// - 未知 packet id（含重复 PUBREL）→ 回 PUBCOMP 0x92 Packet Identifier not
///   found（[MQTT-4.3.3-11] 仍回同 id，只是原因码标明未找到；不重复交付）。
pub fn Qos2V5Session::on_pubrel(
  self : Qos2V5Session,
  packet_id : Int32,
  reason_code : Int32,
) -> Result[Array[Int32], String] {
  match @protocol.validate_pubrel_reason_code(reason_code) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if self.inbound_waiting.contains(packet_id) {
    self.inbound_waiting.remove(packet_id)
    qos2_pubcomp_frame(packet_id, 0)
  } else {
    self.duplicate_pubrel += 1
    qos2_pubcomp_frame(packet_id, 0x92)
  }
}
