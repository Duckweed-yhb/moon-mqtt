/// MQTT 5.0 CONNACK 服务端下发 / 分配连接参数的会话状态
/// （M5.3 第十四段：Assigned Client Identifier 0x12 与 Server Keep Alive 0x13）。
///
/// 只服务显式 5.0 路径；3.1.1 默认 `client/` / `core/` / `browser/` / `async/`
/// 行为不动（仍只发级别 4）。本层负责把协议层解码出的 CONNACK 属性真正落成
/// 连接参数语义：
/// - **Assigned Client Identifier（§3.2.2.3.7 / [MQTT-3.2.2-16]）**：客户端以
///   空 Client Identifier（且 Clean Start=1）连接时，接受的 CONNACK 必须带
///   非空 0x12；会话采纳该值作为当前 Client Identifier，随后 `reconnect_packet`
///   构造的重连 CONNECT 自动使用服务端分配值（不再发送空 ClientID）。客户端
///   自己提供了非空 ClientID 的连接上出现 0x12 视为不符合语义并拒绝。
/// - **Server Keep Alive（§3.2.2.3.14 / [MQTT-3.2.2-21]）**：出现时用服务端
///   值替代 CONNECT 里发送的 Keep Alive（生效值 = 服务端值）；缺席时沿用本次
///   CONNECT 发送的 Keep Alive（[MQTT-3.2.2-22]）。`effective_keep_alive` 与
///   `ping_due_ms` 供调用方保活定时使用（阈值与 `core/keep_alive.mbt` 的
///   `keep_alive_secs * 1000 / 2` 一致），`reconnect_packet` 也把生效值写入下次
///   CONNECT（本仓策略：重连沿用已生效值，避免重新请求更大的 Keep Alive）。
///
/// 状态机只做纯计算（不碰 socket / 定时器）；属性解编码在
/// `protocol/connack_assignment_v5.mbt`，错误文本与阶段错误返回 `Err`，出错时
/// 不修改会话状态。

///|
/// CONNACK 连接参数会话阶段。
#derive(Eq, Debug)
pub enum ConnackParamsPhase {
  /// 已发出 CONNECT，等待 CONNACK（初始连接或重连）。
  AwaitingConnack
  /// 收到接受的 CONNACK，连接参数已生效，可构造重连包。
  Ready
  /// 收到拒绝的 CONNACK，会话不可继续。
  Rejected
}

///|
pub extend ConnackParamsPhase with Eq::{not_equal, equal}

///|
pub extend ConnackParamsPhase with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// 收到一帧 CONNACK 后的事件。
#derive(Eq, Debug)
pub enum ConnackParamsEvent {
  /// 接受的 CONNACK：0x12 / 0x13 已应用到会话。
  ConnackAccepted
  /// 拒绝的 CONNACK：会话进入 Rejected。
  ConnackRejected
}

///|
pub extend ConnackParamsEvent with Eq::{not_equal, equal}

///|
pub extend ConnackParamsEvent with @moonbitlang/core/debug.Debug::{to_repr}

///|
fn connack_params_phase_name(phase : ConnackParamsPhase) -> String {
  match phase {
    ConnackParamsPhase::AwaitingConnack => "AwaitingConnack"
    ConnackParamsPhase::Ready => "Ready"
    ConnackParamsPhase::Rejected => "Rejected"
  }
}

///|
/// 5.0 连接参数会话状态。
pub struct ConnectParamsV5Session {
  requested_client_id : String
  /// 当前生效的 Client Identifier（空 ClientID 连接收到 0x12 后变为分配值）。
  mut client_id : String
  requested_keep_alive : Int32
  /// 本次连接实际发送的 Client Identifier（重连时取当前生效值）。
  mut connect_client_id : String
  /// 本次连接实际发送的 Keep Alive（重连时取上次生效值）。
  mut connect_keep_alive : Int32
  /// 当前连接生效的 Keep Alive（服务端 0x13 优先，否则为本次发送值）。
  mut keep_alive : Int32
  /// 服务端分配过的 Client Identifier（首次 0x12 后保留，供调用方审计）。
  mut assigned_client_identifier : String?
  /// 最近一次 CONNACK 的 Server Keep Alive（缺席为 None）。
  mut server_keep_alive : Int32?
  mut phase : ConnackParamsPhase
  mut accepted_connacks : Int32
  mut reconnects : Int32
}

///|
/// 新建连接参数会话：记录客户端初始请求的 Client Identifier 与 Keep Alive，
/// 初始阶段 `AwaitingConnack`。
pub fn ConnectParamsV5Session::new(
  requested_client_id : String,
  requested_keep_alive : Int32,
) -> ConnectParamsV5Session {
  {
    requested_client_id,
    client_id: requested_client_id,
    requested_keep_alive,
    connect_client_id: requested_client_id,
    connect_keep_alive: requested_keep_alive,
    keep_alive: requested_keep_alive,
    assigned_client_identifier: None,
    server_keep_alive: None,
    phase: ConnackParamsPhase::AwaitingConnack,
    accepted_connacks: 0,
    reconnects: 0,
  }
}

///|
/// 从客户端 CONNECT 包创建连接参数会话（读取其 client_id 与 keep_alive）。
pub fn ConnectParamsV5Session::from_connect_packet(
  pkt : @protocol.ConnectPacket,
) -> ConnectParamsV5Session {
  ConnectParamsV5Session::new(pkt.client_id, pkt.keep_alive)
}

///|
/// 客户端最初请求的 Client Identifier。
pub fn ConnectParamsV5Session::requested_client_id(
  self : ConnectParamsV5Session,
) -> String {
  self.requested_client_id
}

///|
/// 当前生效的 Client Identifier（空 ClientID 连接在收到 0x12 后为分配值）。
pub fn ConnectParamsV5Session::client_id(
  self : ConnectParamsV5Session,
) -> String {
  self.client_id
}

///|
/// 客户端最初请求的 Keep Alive（秒）。
pub fn ConnectParamsV5Session::requested_keep_alive(
  self : ConnectParamsV5Session,
) -> Int32 {
  self.requested_keep_alive
}

///|
/// 当前连接生效的 Keep Alive（秒）：CONNACK 0x13 优先，缺席沿用本次 CONNECT 值。
pub fn ConnectParamsV5Session::effective_keep_alive(
  self : ConnectParamsV5Session,
) -> Int32 {
  self.keep_alive
}

///|
/// 生效 Keep Alive 对应的 PING 阈值（毫秒）：`keep_alive * 1000 / 2`，与
/// `core/keep_alive.mbt` `next_action` 的半周期判定一致。
pub fn ConnectParamsV5Session::ping_due_ms(
  self : ConnectParamsV5Session,
) -> Int32 {
  self.keep_alive * 1000 / 2
}

///|
/// 服务端分配过的 Client Identifier（0x12）；从未分配为 None。
pub fn ConnectParamsV5Session::assigned_client_identifier(
  self : ConnectParamsV5Session,
) -> String? {
  self.assigned_client_identifier
}

///|
/// 最近一次 CONNACK 的 Server Keep Alive（0x13）；缺席为 None。
pub fn ConnectParamsV5Session::server_keep_alive(
  self : ConnectParamsV5Session,
) -> Int32? {
  self.server_keep_alive
}

///|
pub fn ConnectParamsV5Session::phase(
  self : ConnectParamsV5Session,
) -> ConnackParamsPhase {
  self.phase
}

///|
/// 已接受的 CONNACK 数量（初始连接 + 重连）。
pub fn ConnectParamsV5Session::accepted_connacks(
  self : ConnectParamsV5Session,
) -> Int32 {
  self.accepted_connacks
}

///|
/// 已开始的重新连接次数（`begin_reconnect` 成功次数）。
pub fn ConnectParamsV5Session::reconnects(
  self : ConnectParamsV5Session,
) -> Int32 {
  self.reconnects
}

///|
/// 当前 Client Identifier 是否来自服务端分配（0x12）。
pub fn ConnectParamsV5Session::uses_assigned_client_identifier(
  self : ConnectParamsV5Session,
) -> Bool {
  match self.assigned_client_identifier {
    Some(id) => id == self.client_id
    None => false
  }
}

///|
/// 应用解码后的 CONNACK 参数：
/// - 必须处于 `AwaitingConnack`；
/// - 拒绝的 CONNACK 不得携带 0x12/0x13，成功后进入 `Rejected`；
/// - 接受的 CONNACK：
///   - 本次 CONNECT 发送的是空 ClientID 时必须带非空 0x12，采纳为当前
///     Client Identifier；发送非空 ClientID 时不得带 0x12；
///   - 0x13 存在时覆盖 Keep Alive，否则沿用本次 CONNECT 发送值；
///   - 进入 `Ready`。
/// 任一项不满足返回 Err 且不改变状态。
pub fn ConnectParamsV5Session::on_connack(
  self : ConnectParamsV5Session,
  accepted : Bool,
  props : @protocol.ConnackAssignmentV5Properties,
) -> Result[ConnackParamsEvent, String] {
  match self.phase {
    ConnackParamsPhase::AwaitingConnack => ()
    other =>
      return Err(
        "connack received in phase " + connack_params_phase_name(other),
      )
  }
  if !accepted {
    match (props.assigned_client_identifier, props.server_keep_alive) {
      (None, None) => ()
      _ => return Err("assignment properties not allowed on rejected connack")
    }
    self.phase = ConnackParamsPhase::Rejected
    return Ok(ConnackParamsEvent::ConnackRejected)
  }
  // 先校验再提交，保证出错时状态不变。
  match self.connect_client_id {
    "" =>
      match props.assigned_client_identifier {
        Some(id) =>
          if id == "" {
            return Err("assigned client identifier must not be empty")
          }
        None =>
          return Err(
            "empty client id requires assigned client identifier in accepted connack",
          )
      }
    _ =>
      match props.assigned_client_identifier {
        Some(_) =>
          return Err(
            "assigned client identifier received for non-empty client id",
          )
        None => ()
      }
  }
  match props.server_keep_alive {
    Some(v) =>
      if v < 0 || v > 65535 {
        return Err(
          "server keep alive out of range: " +
          v.to_string() +
          " (expected 0..65535)",
        )
      }
    None => ()
  }
  // 提交：空 ClientID 采纳 0x12；非空 ClientID 保持当前值。
  match props.assigned_client_identifier {
    Some(id) => {
      self.client_id = id
      self.assigned_client_identifier = Some(id)
    }
    None => ()
  }
  // 提交 Keep Alive：0x13 存在覆盖本次 CONNECT 发送值，缺席沿用发送值。
  match props.server_keep_alive {
    Some(v) => {
      self.keep_alive = v
      self.server_keep_alive = Some(v)
    }
    None => {
      self.keep_alive = self.connect_keep_alive
      self.server_keep_alive = None
    }
  }
  self.accepted_connacks = self.accepted_connacks + 1
  self.phase = ConnackParamsPhase::Ready
  Ok(ConnackParamsEvent::ConnackAccepted)
}

///|
/// 处理一帧完整 5.0 CONNACK：按 `decode_connack_at_level(…, 5)` 判断接受/拒绝，
/// 并用 `decode_connack_assignment_frame` 解析当前已映射的属性。其它未映射
/// 5.0 原因码仍按既有 `decode_connack_at_level` 口径报错。
pub fn ConnectParamsV5Session::on_connack_frame(
  self : ConnectParamsV5Session,
  frame : Array[Int32],
) -> Result[ConnackParamsEvent, String] {
  let accepted = match @protocol.decode_connack_at_level(frame, 5) {
    Err(e) => return Err(e)
    Ok((connack, _)) =>
      match connack.return_code {
        @protocol.ConnectReturnCode::ConnectionAccepted => true
        _ => false
      }
  }
  let props = match @protocol.decode_connack_assignment_frame(frame) {
    Err(e) => return Err(e)
    Ok(p) => p
  }
  self.on_connack(accepted, props)
}

///|
/// 结束当前连接并进入下一次重连的等待阶段：保留生效的 Client Identifier /
/// Keep Alive，把它们作为下次 CONNECT 的发送值；`reconnects` 加 1。
/// 仅 `Ready` 阶段可调用。
pub fn ConnectParamsV5Session::begin_reconnect(
  self : ConnectParamsV5Session,
) -> Result[Unit, String] {
  match self.phase {
    ConnackParamsPhase::Ready => ()
    ConnackParamsPhase::AwaitingConnack =>
      return Err("cannot begin reconnect while awaiting connack")
    ConnackParamsPhase::Rejected =>
      return Err("cannot reconnect after connack rejection")
  }
  self.connect_client_id = self.client_id
  self.connect_keep_alive = self.keep_alive
  self.phase = ConnackParamsPhase::AwaitingConnack
  self.reconnects = self.reconnects + 1
  Ok(())
}

///|
/// 基于调用方原始 CONNECT 参数构造重连 CONNECT：Client Identifier 使用当前
/// 生效值（含服务端分配值），Keep Alive 使用当前生效值。`Ready` 阶段可用，
/// 或 `begin_reconnect` 之后（`AwaitingConnack` 且已开始过分重连）；
/// Client Identifier 为空时报错（尚未获得服务端分配值）。
pub fn ConnectParamsV5Session::reconnect_packet(
  self : ConnectParamsV5Session,
  base : @protocol.ConnectPacket,
) -> Result[@protocol.ConnectPacket, String] {
  match self.phase {
    ConnackParamsPhase::Ready => ()
    ConnackParamsPhase::AwaitingConnack =>
      if self.reconnects == 0 {
        return Err(
          "reconnect packet requires ready session, phase=AwaitingConnack",
        )
      }
    ConnackParamsPhase::Rejected =>
      return Err("reconnect packet requires ready session, phase=Rejected")
  }
  if self.client_id == "" {
    return Err("reconnect requires a non-empty client id")
  }
  Ok(base.with_client_id(self.client_id).with_keep_alive(self.keep_alive))
}
