///|
/// MQTT 5.0 M5.3 第十三段：增强认证会话状态机白盒。
///
/// 覆盖：CONNECT→AUTH 0x18→客户端 AUTH 0x18→CONNACK 成功；AUTH 0x19
/// 重新认证→0x18 交换→AUTH 0x00 成功回到正常阶段；收到对端 0x19；
/// 方法名不匹配、响应数据非法、阶段错误、拒绝后冻结与帧解码错误。

///|
fn auth_data_bytes(text : String) -> Array[Int32] {
  @protocol.utf8_encode(text)
}

///|
fn auth_challenge_frame(
  auth_method : String?,
  data_text : String,
) -> Array[Int32] {
  let mut props = @protocol.AuthV5Properties::new().with_authentication_data(
    auth_data_bytes(data_text),
  )
  match auth_method {
    Some(m) => props = props.with_authentication_method(m)
    None => ()
  }
  match @protocol.encode_auth_v5(0x18, props) {
    Ok(frame) => frame
    Err(e) => abort(e)
  }
}

///|
test "session initial enhanced auth completes with continue and connack" {
  let session = @session.AuthV5Session::new("moon-auth-v1")
  assert_eq(session.authentication_method(), "moon-auth-v1")
  assert_true(session.phase() is @session.AuthV5Phase::AwaitingConnack)
  assert_true(!session.is_authenticated())
  // 服务端 AUTH 0x18 challenge（带同一 method 与 challenge data）
  let challenge = auth_challenge_frame(Some("moon-auth-v1"), "server-challenge")
  match session.on_auth_frame(challenge) {
    Ok(@session.AuthV5Event::ContinueAuthentication) => ()
    Ok(_) => abort("expected ContinueAuthentication")
    Err(e) => abort(e)
  }
  assert_true(session.phase() is @session.AuthV5Phase::ContinueRequired)
  assert_eq(session.continue_requests(), 1)
  // 客户端用 respond_continue 回 AUTH 0x18，带同一 method 与 proof data
  let response = match
    session.respond_continue(Some(auth_data_bytes("client-proof"))) {
    Ok(f) => f
    Err(e) => abort(e)
  }
  assert_true(session.phase() is @session.AuthV5Phase::AwaitingServer)
  match @protocol.decode_auth_v5(response) {
    Ok((reason, props)) => {
      assert_eq(reason, 0x18)
      assert_eq(props.authentication_method, Some("moon-auth-v1"))
      assert_eq(
        props.authentication_data,
        Some(auth_data_bytes("client-proof")),
      )
    }
    Err(e) => abort(e)
  }
  // 服务端 CONNACK 成功并带认证 method/data → 初始认证完成
  match
    session.on_connack(
      true,
      Some("moon-auth-v1"),
      Some(auth_data_bytes("server-final")),
    ) {
    Ok(@session.AuthV5Event::ConnackAccepted) => ()
    Ok(_) => abort("expected ConnackAccepted")
    Err(e) => abort(e)
  }
  assert_true(session.phase() is @session.AuthV5Phase::Authenticated)
  assert_true(session.is_authenticated())
}

///|
test "session reauthentication sends 0x19 and finishes on auth 0x00 success" {
  let session = @session.AuthV5Session::new("moon-auth-v1")
  // 先直接以 CONNACK 成功进入已认证阶段（不强制要求 CONNACK 带 auth method）
  match session.on_connack(true, Some("moon-auth-v1"), None) {
    Ok(@session.AuthV5Event::ConnackAccepted) => ()
    Ok(_) => abort("expected ConnackAccepted")
    Err(e) => abort(e)
  }
  assert_true(session.is_authenticated())
  let start = match
    session.start_reauthentication(Some(auth_data_bytes("reauth-start"))) {
    Ok(f) => f
    Err(e) => abort(e)
  }
  assert_true(session.phase() is @session.AuthV5Phase::AwaitingServer)
  assert_eq(session.reauth_starts(), 1)
  match @protocol.decode_auth_v5(start) {
    Ok((reason, props)) => {
      assert_eq(reason, 0x19)
      assert_eq(props.authentication_method, Some("moon-auth-v1"))
      assert_eq(
        props.authentication_data,
        Some(auth_data_bytes("reauth-start")),
      )
    }
    Err(e) => abort(e)
  }
  // 服务端 AUTH 0x18 continuation
  match
    session.on_auth_frame(
      auth_challenge_frame(Some("moon-auth-v1"), "reauth-challenge"),
    ) {
    Ok(@session.AuthV5Event::ContinueAuthentication) => ()
    Ok(_) => abort("expected ContinueAuthentication")
    Err(e) => abort(e)
  }
  assert_true(session.phase() is @session.AuthV5Phase::ContinueRequired)
  let proof = match
    session.respond_continue(Some(auth_data_bytes("reauth-proof"))) {
    Ok(f) => f
    Err(e) => abort(e)
  }
  match @protocol.decode_auth_v5(proof) {
    Ok((reason, props)) => {
      assert_eq(reason, 0x18)
      assert_eq(
        props.authentication_data,
        Some(auth_data_bytes("reauth-proof")),
      )
    }
    Err(e) => abort(e)
  }
  // 服务端 AUTH 0x00 Success（带 method 与最终 data）→ 重新认证成功
  let success_props = @protocol.AuthV5Properties::new()
    .with_authentication_method("moon-auth-v1")
    .with_authentication_data(auth_data_bytes("reauth-done"))
  let success_frame = match @protocol.encode_auth_v5(0x00, success_props) {
    Ok(f) => f
    Err(e) => abort(e)
  }
  match session.on_auth_frame(success_frame) {
    Ok(@session.AuthV5Event::Success) => ()
    Ok(_) => abort("expected Success")
    Err(e) => abort(e)
  }
  assert_true(session.phase() is @session.AuthV5Phase::Authenticated)
  assert_true(session.is_authenticated())
  assert_eq(session.successes(), 1)
  // 成功后仍可再次发起重新认证（回到正常流程后可重复）
  match session.start_reauthentication(None) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  assert_true(session.phase() is @session.AuthV5Phase::AwaitingServer)
  assert_eq(session.reauth_starts(), 2)
}

///|
test "session recognizes received reauthenticate reason and absent method" {
  let session = @session.AuthV5Session::new("moon-auth-v1")
  // 收到 AUTH 0x19（对端要求重新认证）→ Reauthenticate，并需要回 0x18
  let reauth_props = @protocol.AuthV5Properties::new().with_authentication_method(
    "moon-auth-v1",
  )
  let reauth_frame = match @protocol.encode_auth_v5(0x19, reauth_props) {
    Ok(f) => f
    Err(e) => abort(e)
  }
  match session.on_auth_frame(reauth_frame) {
    Ok(@session.AuthV5Event::Reauthenticate) => ()
    Ok(_) => abort("expected Reauthenticate")
    Err(e) => abort(e)
  }
  assert_true(session.phase() is @session.AuthV5Phase::ContinueRequired)
  assert_eq(session.reauth_requests(), 1)
  match session.respond_continue(None) {
    Ok(f) =>
      match @protocol.decode_auth_v5(f) {
        Ok((reason, props)) => {
          assert_eq(reason, 0x18)
          // 客户端应答总是带上会话 method，即使服务端挑战省略了 method
          assert_eq(props.authentication_method, Some("moon-auth-v1"))
          assert_eq(props.authentication_data, None)
        }
        Err(e) => abort(e)
      }
    Err(e) => abort(e)
  }
  // AUTH 0x18 挑战省略 method（沿用 CONNECT method）也接受
  match session.on_auth_frame([0xF0, 0x02, 0x18, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "authentication method is required in auth packet")
    Ok(_) => abort("AUTH without method must be rejected")
  }
  assert_eq(session.continue_requests(), 0)
}

///|
test "session rejects method mismatch, bad phase and malformed frames" {
  let session = @session.AuthV5Session::new("moon-auth-v1")
  // 方法名不匹配
  match session.on_auth_frame(auth_challenge_frame(Some("other"), "x")) {
    Err(msg) =>
      assert_eq(
        msg, "authentication method mismatch: expected moon-auth-v1, got other",
      )
    Ok(_) => abort("method mismatch must be rejected")
  }
  assert_true(session.phase() is @session.AuthV5Phase::AwaitingConnack)
  // 尚未收到 0x18 时不能 respond_continue
  match session.respond_continue(None) {
    Err(msg) =>
      assert_eq(msg, "cannot send auth continue in phase AwaitingConnack")
    Ok(_) => abort("continue before challenge must be rejected")
  }
  // 尚未认证时不能发起重新认证
  match session.start_reauthentication(None) {
    Err(msg) =>
      assert_eq(
        msg, "re-authentication requires authenticated session, phase=AwaitingConnack",
      )
    Ok(_) => abort("reauth before connect must be rejected")
  }
  // 帧解码错误按原错误文本传播
  match session.on_auth_frame([0xF0, 0x01, 0x18]) {
    Err(msg) =>
      assert_eq(
        msg, "auth remaining length 1 is invalid: reason code requires a properties length",
      )
    Ok(_) => abort("malformed auth frame must be rejected")
  }
  // 成功 CONNACK 后再次 CONNACK 被拒绝
  match session.on_connack(true, Some("moon-auth-v1"), None) {
    Ok(@session.AuthV5Event::ConnackAccepted) => ()
    Ok(_) => abort("expected ConnackAccepted")
    Err(e) => abort(e)
  }
  match session.on_connack(true, None, None) {
    Err(msg) => assert_eq(msg, "connack received in phase Authenticated")
    Ok(_) => abort("second connack must be rejected")
  }
  // 方法名不匹配 / data 无 method 的 CONNACK 错误
  let fresh1 = @session.AuthV5Session::new("moon-auth-v1")
  match fresh1.on_connack(true, Some("other"), None) {
    Err(msg) =>
      assert_eq(
        msg, "authentication method mismatch: expected moon-auth-v1, got other",
      )
    Ok(_) => abort("connack method mismatch must be rejected")
  }
  let fresh2 = @session.AuthV5Session::new("moon-auth-v1")
  match fresh2.on_connack(true, None, Some([0x01])) {
    Err(msg) =>
      assert_eq(msg, "authentication data requires authentication method")
    Ok(_) => abort("connack data without method must be rejected")
  }
  let fresh3 = @session.AuthV5Session::new("moon-auth-v1")
  match fresh3.on_connack(true, None, None) {
    Err(msg) =>
      assert_eq(msg, "authentication method is required in accepted connack")
    Ok(_) => abort("accepted connack without method must be rejected")
  }
  // 拒绝 CONNACK → Rejected，之后 AUTH 被冻结
  let rejected = @session.AuthV5Session::new("moon-auth-v1")
  match rejected.on_connack(false, Some("moon-auth-v1"), None) {
    Ok(@session.AuthV5Event::ConnackRejected) => ()
    Ok(_) => abort("expected ConnackRejected")
    Err(e) => abort(e)
  }
  assert_true(rejected.phase() is @session.AuthV5Phase::Rejected)
  match
    rejected.on_auth_frame(auth_challenge_frame(Some("moon-auth-v1"), "x")) {
    Err(msg) =>
      assert_eq(msg, "auth packet received after authentication rejection")
    Ok(_) => abort("auth after rejection must be rejected")
  }
}
