/// MQTT 5.0 增强认证会话状态机（M5.3 第十三段，0.7.23）。
///
/// 只服务 5.0 增强认证路径；3.1.1 默认路径与既有 `client/` / `core/` 行为不动。
/// 条款按 MQTT 5.0 §4.12 Enhanced authentication 与 §3.15 AUTH：
/// - 客户端在 CONNECT 携带 Authentication Method（0x15）与可选初始
///   Authentication Data（0x16）后进入 `AwaitingConnack`。
/// - 服务端可以回 AUTH 0x18 Continue authentication（携带 challenge 数据）；
///   客户端用 `respond_continue(data)` 回 AUTH 0x18（带同一 method 与应答
///   data），继续等待服务端下一次 AUTH / CONNACK。
/// - 初始认证以 CONNACK 成功结束（`on_connack(accepted=true, …)`），进入
///   `Authenticated`；若 CONNACK 被拒绝则进入 `Rejected`。
/// - 连接建立后客户端可以用 `start_reauthentication(data)` 发 AUTH 0x19
///   Re-authenticate 发起重新认证；服务端回 AUTH 0x18 继续交换，最终回
///   AUTH 0x00 Success（`on_auth` 返回 `Success`）后重新进入 `Authenticated`
///   并回到正常 MQTT 流程。
/// - 对端发来的 AUTH 0x19 也会被识别（返回 `Reauthenticate`，需要客户端用
///   `respond_continue` 回 AUTH 0x18）。
///
/// 状态机只做纯计算（不碰 socket / 定时器）；帧字节由 `protocol/auth_v5.mbt`
/// 编解码，方法名不匹配、阶段不对或响应数据非法都返回精确错误文本。

///|
/// 增强认证会话阶段。
#derive(Eq, Debug)
pub enum AuthV5Phase {
  /// 已发出带 Authentication Method 的 CONNECT，等待服务端 AUTH/CONNACK。
  AwaitingConnack
  /// 已收到 AUTH 0x18/0x19，等待调用方用 `respond_continue` 回 AUTH 0x18。
  ContinueRequired
  /// 已发出客户端 AUTH 0x18/0x19，等待服务端下一次 AUTH/CONNACK。
  AwaitingServer
  /// 认证成功（CONNACK 成功或 AUTH 0x00 Success），可进入正常 MQTT 流程。
  Authenticated
  /// 服务端拒绝 CONNACK，会话不可继续。
  Rejected
}

///|
pub extend AuthV5Phase with Eq::{not_equal, equal}

///|
pub extend AuthV5Phase with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// 收到一帧 AUTH/CONNACK 后的结果事件。
#derive(Eq, Debug)
pub enum AuthV5Event {
  /// 收到 AUTH 0x18 Continue authentication：调用 `respond_continue` 应答。
  ContinueAuthentication
  /// 收到 AUTH 0x19 Re-authenticate：调用 `respond_continue` 应答。
  Reauthenticate
  /// 收到 AUTH 0x00 Success：重新认证成功，进入正常流程。
  Success
  /// 收到成功 CONNACK：初始认证完成。
  ConnackAccepted
  /// 收到拒绝 CONNACK：初始认证失败。
  ConnackRejected
}

///|
pub extend AuthV5Event with Eq::{not_equal, equal}

///|
pub extend AuthV5Event with @moonbitlang/core/debug.Debug::{to_repr}

///|
fn auth_phase_name(phase : AuthV5Phase) -> String {
  match phase {
    AuthV5Phase::AwaitingConnack => "AwaitingConnack"
    AuthV5Phase::ContinueRequired => "ContinueRequired"
    AuthV5Phase::AwaitingServer => "AwaitingServer"
    AuthV5Phase::Authenticated => "Authenticated"
    AuthV5Phase::Rejected => "Rejected"
  }
}

///|
/// 5.0 增强认证会话状态。
pub struct AuthV5Session {
  auth_method : String
  mut phase : AuthV5Phase
  mut continue_requests : Int32
  mut reauth_requests : Int32
  mut reauth_starts : Int32
  mut successes : Int32
}

///|
/// 新建增强认证会话：记录 CONNECT 里协商的 Authentication Method，初始阶段
/// 为 `AwaitingConnack`。
pub fn AuthV5Session::new(auth_method : String) -> AuthV5Session {
  {
    auth_method,
    phase: AuthV5Phase::AwaitingConnack,
    continue_requests: 0,
    reauth_requests: 0,
    reauth_starts: 0,
    successes: 0,
  }
}

///|
pub fn AuthV5Session::authentication_method(self : AuthV5Session) -> String {
  self.auth_method
}

///|
pub fn AuthV5Session::phase(self : AuthV5Session) -> AuthV5Phase {
  self.phase
}

///|
pub fn AuthV5Session::is_authenticated(self : AuthV5Session) -> Bool {
  match self.phase {
    AuthV5Phase::Authenticated => true
    _ => false
  }
}

///|
pub fn AuthV5Session::continue_requests(self : AuthV5Session) -> Int32 {
  self.continue_requests
}

///|
pub fn AuthV5Session::reauth_requests(self : AuthV5Session) -> Int32 {
  self.reauth_requests
}

///|
pub fn AuthV5Session::reauth_starts(self : AuthV5Session) -> Int32 {
  self.reauth_starts
}

///|
pub fn AuthV5Session::successes(self : AuthV5Session) -> Int32 {
  self.successes
}

///|
/// 核对服务端帧里的 Authentication Method：缺席表示沿用会话 method；
/// 出现时必须与 CONNECT 里的 method 完全一致。
fn AuthV5Session::check_received_method(
  self : AuthV5Session,
  received : String?,
  context : String,
) -> Result[Unit, String] {
  match received {
    Some(m) =>
      if m != self.auth_method {
        Err(
          "authentication method mismatch: expected " +
          self.auth_method +
          ", got " +
          m,
        )
      } else {
        Ok(())
      }
    None => Err("authentication method is required in " + context)
  }
}

///|
/// 编码客户端发出的 AUTH 帧（reason 0x18 或 0x19）：带会话 method 与可选 data。
fn AuthV5Session::build_auth_frame(
  self : AuthV5Session,
  reason_code : Int32,
  data : Array[Int32]?,
) -> Result[Array[Int32], String] {
  let mut props = @protocol.AuthV5Properties::new().with_authentication_method(
    self.auth_method,
  )
  match data {
    Some(d) => props = props.with_authentication_data(d)
    None => ()
  }
  @protocol.encode_auth_v5(reason_code, props)
}

///|
/// 处理解码后的 AUTH 报文（reason_code + properties）。
/// - 0x18 Continue authentication → `ContinueAuthentication`，进入
///   `ContinueRequired`（调用方用 `respond_continue` 应答）；
/// - 0x19 Re-authenticate → `Reauthenticate`，进入 `ContinueRequired`；
/// - 0x00 Success → `Success`，进入 `Authenticated`。
/// 方法名与 CONNECT 不一致、原因码非法或 `Rejected` 阶段收到 AUTH 返回 Err。
pub fn AuthV5Session::on_auth(
  self : AuthV5Session,
  reason_code : Int32,
  props : @protocol.AuthV5Properties,
) -> Result[AuthV5Event, String] {
  match @protocol.validate_auth_reason_code(reason_code) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match self.check_received_method(props.authentication_method, "auth packet") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match self.phase {
    AuthV5Phase::Rejected =>
      return Err("auth packet received after authentication rejection")
    _ => ()
  }
  if reason_code == @protocol.AUTH_REASON_CONTINUE_AUTHENTICATION {
    self.phase = AuthV5Phase::ContinueRequired
    self.continue_requests = self.continue_requests + 1
    Ok(AuthV5Event::ContinueAuthentication)
  } else if reason_code == @protocol.AUTH_REASON_REAUTHENTICATE {
    self.phase = AuthV5Phase::ContinueRequired
    self.reauth_requests = self.reauth_requests + 1
    Ok(AuthV5Event::Reauthenticate)
  } else {
    self.phase = AuthV5Phase::Authenticated
    self.successes = self.successes + 1
    Ok(AuthV5Event::Success)
  }
}

///|
/// 处理一帧完整 AUTH 报文：先按 5.0 编解码解码，再推进状态机。
pub fn AuthV5Session::on_auth_frame(
  self : AuthV5Session,
  frame : Array[Int32],
) -> Result[AuthV5Event, String] {
  match @protocol.decode_auth_v5(frame) {
    Err(e) => Err(e)
    Ok((reason_code, props)) => self.on_auth(reason_code, props)
  }
}

///|
/// 应答服务端的 AUTH 0x18/0x19：发送带同一 Authentication Method 与可选
/// data 的 AUTH 0x18 Continue authentication，并进入 `AwaitingServer`。
/// 只有在 `ContinueRequired` 阶段调用才合法。
pub fn AuthV5Session::respond_continue(
  self : AuthV5Session,
  data : Array[Int32]?,
) -> Result[Array[Int32], String] {
  match self.phase {
    AuthV5Phase::ContinueRequired => ()
    other =>
      return Err("cannot send auth continue in phase " + auth_phase_name(other))
  }
  let frame = match
    self.build_auth_frame(@protocol.AUTH_REASON_CONTINUE_AUTHENTICATION, data) {
    Err(e) => return Err(e)
    Ok(f) => f
  }
  self.phase = AuthV5Phase::AwaitingServer
  Ok(frame)
}

///|
/// 连接建立后发起重新认证：发送 AUTH 0x19 Re-authenticate（带同一 method 与
/// 可选 data），进入 `AwaitingServer`。只有在 `Authenticated` 阶段可调用。
pub fn AuthV5Session::start_reauthentication(
  self : AuthV5Session,
  data : Array[Int32]?,
) -> Result[Array[Int32], String] {
  match self.phase {
    AuthV5Phase::Authenticated => ()
    other =>
      return Err(
        "re-authentication requires authenticated session, phase=" +
        auth_phase_name(other),
      )
  }
  let frame = match
    self.build_auth_frame(@protocol.AUTH_REASON_REAUTHENTICATE, data) {
    Err(e) => return Err(e)
    Ok(f) => f
  }
  self.phase = AuthV5Phase::AwaitingServer
  self.reauth_starts = self.reauth_starts + 1
  Ok(frame)
}

///|
/// 处理 CONNACK 的成功/拒绝与其中的 Authentication Method / Data。
/// 只允许在 `AwaitingConnack` 阶段调用；成功时进入 `Authenticated`，
/// 拒绝时进入 `Rejected`。方法名不匹配或 data 没有 method 返回 Err。
pub fn AuthV5Session::on_connack(
  self : AuthV5Session,
  accepted : Bool,
  auth_method : String?,
  auth_data : Array[Int32]?,
) -> Result[AuthV5Event, String] {
  match self.phase {
    AuthV5Phase::AwaitingConnack | AuthV5Phase::AwaitingServer => ()
    other => return Err("connack received in phase " + auth_phase_name(other))
  }
  match (auth_method, auth_data) {
    (None, Some(_)) =>
      return Err("authentication data requires authentication method")
    _ => ()
  }
  if !accepted {
    self.phase = AuthV5Phase::Rejected
    return Ok(AuthV5Event::ConnackRejected)
  }
  match self.check_received_method(auth_method, "accepted connack") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  self.phase = AuthV5Phase::Authenticated
  Ok(AuthV5Event::ConnackAccepted)
}
