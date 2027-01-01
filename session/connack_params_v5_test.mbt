///|
/// MQTT 5.0 M5.3 第十四段：CONNACK 服务端分配 / 下发连接参数会话状态白盒。
///
/// 覆盖：空 ClientID 收到 Assigned Client Identifier（0x12）后采纳并用于重连
/// CONNECT；Server Keep Alive（0x13）覆盖请求值并在重连沿用生效值；缺席时沿用
/// 请求值；缺 0x12、非空 ClientID 收到 0x12、拒绝 CONNACK 带 0x12/0x13、阶段
/// 错误与畸形帧精确拒绝且不污染状态。

///|
fn connack_params_frame(props : Array[Int32], reason : Int32) -> Array[Int32] {
  let body : Array[Int32] = [0x00, reason]
  for b in @protocol.encode_properties(props) {
    body.push(b)
  }
  let frame : Array[Int32] = [0x20, body.length()]
  for b in body {
    frame.push(b)
  }
  frame
}

///|
test "connack params assigns empty client id and reuses on reconnect" {
  let session = @session.ConnectParamsV5Session::new("", 60)
  assert_eq(session.requested_client_id(), "")
  assert_eq(session.client_id(), "")
  assert_eq(session.requested_keep_alive(), 60)
  assert_eq(session.effective_keep_alive(), 60)
  assert_eq(session.ping_due_ms(), 30000)
  assert_true(session.phase() is @session.ConnackParamsPhase::AwaitingConnack)
  let props = @protocol.ConnackAssignmentV5Properties::new()
    .with_assigned_client_identifier("auto-abc-123")
    .with_server_keep_alive(10)
  match session.on_connack(true, props) {
    Ok(@session.ConnackParamsEvent::ConnackAccepted) => ()
    Ok(_) => abort("expected ConnackAccepted")
    Err(e) => abort(e)
  }
  assert_eq(session.client_id(), "auto-abc-123")
  assert_eq(session.requested_client_id(), "")
  assert_eq(session.effective_keep_alive(), 10)
  assert_eq(session.ping_due_ms(), 5000)
  assert_eq(session.assigned_client_identifier(), Some("auto-abc-123"))
  assert_eq(session.server_keep_alive(), Some(10))
  assert_true(session.uses_assigned_client_identifier())
  assert_true(session.phase() is @session.ConnackParamsPhase::Ready)
  assert_eq(session.accepted_connacks(), 1)
  let base = @protocol.ConnectPacket::new("").with_keep_alive(60)
  let reconnect = match session.reconnect_packet(base) {
    Ok(p) => p
    Err(e) => abort(e)
  }
  assert_eq(reconnect.client_id, "auto-abc-123")
  assert_eq(reconnect.keep_alive, 10)
  // 重连：begin_reconnect 后沿用生效 ClientID 与 Keep Alive 发送。
  match session.begin_reconnect() {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  assert_true(session.phase() is @session.ConnackParamsPhase::AwaitingConnack)
  assert_eq(session.reconnects(), 1)
  // begin_reconnect 之后也可构造重连 CONNECT（客户端发送阶段）。
  let reconnect_during = match session.reconnect_packet(base) {
    Ok(p) => p
    Err(e) => abort(e)
  }
  assert_eq(reconnect_during.client_id, "auto-abc-123")
  assert_eq(reconnect_during.keep_alive, 10)
  // 第二次 CONNACK 不再带 0x12/0x13：分配值保留、生效 Keep Alive 保持 10。
  match
    session.on_connack(true, @protocol.ConnackAssignmentV5Properties::new()) {
    Ok(@session.ConnackParamsEvent::ConnackAccepted) => ()
    Ok(_) => abort("expected ConnackAccepted on reconnect")
    Err(e) => abort(e)
  }
  assert_eq(session.client_id(), "auto-abc-123")
  assert_eq(session.effective_keep_alive(), 10)
  assert_eq(session.server_keep_alive(), None)
  assert_eq(session.assigned_client_identifier(), Some("auto-abc-123"))
  assert_true(session.uses_assigned_client_identifier())
  assert_eq(session.accepted_connacks(), 2)
  assert_true(session.phase() is @session.ConnackParamsPhase::Ready)
  let reconnect2 = match session.reconnect_packet(base) {
    Ok(p) => p
    Err(e) => abort(e)
  }
  assert_eq(reconnect2.client_id, "auto-abc-123")
  assert_eq(reconnect2.keep_alive, 10)
}

///|
test "connack params keeps request values and honors server keep alive" {
  let pkt = @protocol.ConnectPacket::new("client-a").with_keep_alive(60)
  let session = @session.ConnectParamsV5Session::from_connect_packet(pkt)
  assert_eq(session.requested_client_id(), "client-a")
  assert_eq(session.client_id(), "client-a")
  assert_eq(session.requested_keep_alive(), 60)
  assert_eq(session.effective_keep_alive(), 60)
  assert_eq(session.ping_due_ms(), 30000)
  match
    session.on_connack(true, @protocol.ConnackAssignmentV5Properties::new()) {
    Ok(@session.ConnackParamsEvent::ConnackAccepted) => ()
    Ok(_) => abort("expected ConnackAccepted")
    Err(e) => abort(e)
  }
  assert_eq(session.client_id(), "client-a")
  assert_eq(session.effective_keep_alive(), 60)
  assert_eq(session.assigned_client_identifier(), None)
  assert_eq(session.server_keep_alive(), None)
  assert_true(!session.uses_assigned_client_identifier())
  // 重连时服务端只回 0x13=5：ClientID 保持非空请求值，Keep Alive 被覆盖。
  match session.begin_reconnect() {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  let only_keep_alive = @protocol.ConnackAssignmentV5Properties::new().with_server_keep_alive(
    5,
  )
  match session.on_connack(true, only_keep_alive) {
    Ok(@session.ConnackParamsEvent::ConnackAccepted) => ()
    Ok(_) => abort("expected ConnackAccepted")
    Err(e) => abort(e)
  }
  assert_eq(session.client_id(), "client-a")
  assert_eq(session.effective_keep_alive(), 5)
  assert_eq(session.ping_due_ms(), 2500)
  assert_eq(session.server_keep_alive(), Some(5))
  assert_eq(session.accepted_connacks(), 2)
  let reconnect = match
    session.reconnect_packet(@protocol.ConnectPacket::new("client-a")) {
    Ok(p) => p
    Err(e) => abort(e)
  }
  assert_eq(reconnect.client_id, "client-a")
  assert_eq(reconnect.keep_alive, 5)
}

///|
test "connack params rejects missing unexpected and rejected properties" {
  let empty_id = @session.ConnectParamsV5Session::new("", 60)
  match
    empty_id.on_connack(true, @protocol.ConnackAssignmentV5Properties::new()) {
    Err(e) =>
      assert_eq(
        e, "empty client id requires assigned client identifier in accepted connack",
      )
    Ok(_) => abort("expected missing assigned client id to be rejected")
  }
  assert_true(empty_id.phase() is @session.ConnackParamsPhase::AwaitingConnack)
  assert_eq(empty_id.client_id(), "")
  assert_eq(empty_id.assigned_client_identifier(), None)
  match
    empty_id.on_connack(
      true,
      @protocol.ConnackAssignmentV5Properties::new().with_assigned_client_identifier(
        "",
      ),
    ) {
    Err(e) => assert_eq(e, "assigned client identifier must not be empty")
    Ok(_) => abort("expected empty assigned id to be rejected")
  }
  assert_eq(empty_id.client_id(), "")
  let named = @session.ConnectParamsV5Session::new("client-b", 60)
  match
    named.on_connack(
      true,
      @protocol.ConnackAssignmentV5Properties::new().with_assigned_client_identifier(
        "auto-x",
      ),
    ) {
    Err(e) =>
      assert_eq(
        e, "assigned client identifier received for non-empty client id",
      )
    Ok(_) => abort("expected unexpected assigned id to be rejected")
  }
  assert_true(named.phase() is @session.ConnackParamsPhase::AwaitingConnack)
  assert_eq(named.client_id(), "client-b")
  match
    named.on_connack(
      true,
      @protocol.ConnackAssignmentV5Properties::new().with_server_keep_alive(-1),
    ) {
    Err(e) =>
      assert_eq(e, "server keep alive out of range: -1 (expected 0..65535)")
    Ok(_) => abort("expected bad server keep alive to be rejected")
  }
  match
    named.on_connack(
      false,
      @protocol.ConnackAssignmentV5Properties::new().with_server_keep_alive(10),
    ) {
    Err(e) =>
      assert_eq(e, "assignment properties not allowed on rejected connack")
    Ok(_) => abort("expected assignment on rejected connack to be rejected")
  }
  assert_true(named.phase() is @session.ConnackParamsPhase::AwaitingConnack)
  match
    named.on_connack(false, @protocol.ConnackAssignmentV5Properties::new()) {
    Ok(@session.ConnackParamsEvent::ConnackRejected) => ()
    Ok(_) => abort("expected ConnackRejected")
    Err(e) => abort(e)
  }
  assert_true(named.phase() is @session.ConnackParamsPhase::Rejected)
  match named.on_connack(true, @protocol.ConnackAssignmentV5Properties::new()) {
    Err(e) => assert_eq(e, "connack received in phase Rejected")
    Ok(_) => abort("expected connack after rejection to be rejected")
  }
  match named.begin_reconnect() {
    Err(e) => assert_eq(e, "cannot reconnect after connack rejection")
    Ok(_) => abort("expected reconnect after rejection to be rejected")
  }
  match named.reconnect_packet(@protocol.ConnectPacket::new("client-b")) {
    Err(e) =>
      assert_eq(e, "reconnect packet requires ready session, phase=Rejected")
    Ok(_) => abort("expected reconnect packet in Rejected to be rejected")
  }
}

///|
test "connack params frame decode and phase errors" {
  let props = match
    @protocol.encode_connack_assignment_properties(
      @protocol.ConnackAssignmentV5Properties::new()
      .with_assigned_client_identifier("auto-frame")
      .with_server_keep_alive(10),
    ) {
    Err(e) => abort(e)
    Ok(v) => v
  }
  let mixed : Array[Int32] = [0x22, 0x00, 0x0A]
  for b in props {
    mixed.push(b)
  }
  let frame = connack_params_frame(mixed, 0)
  let session = @session.ConnectParamsV5Session::new("", 60)
  match session.on_connack_frame(frame) {
    Ok(@session.ConnackParamsEvent::ConnackAccepted) => ()
    Ok(_) => abort("expected ConnackAccepted from frame")
    Err(e) => abort(e)
  }
  assert_eq(session.client_id(), "auto-frame")
  assert_eq(session.effective_keep_alive(), 10)
  // Ready 阶段重复 CONNACK 拒绝
  match session.on_connack_frame(frame) {
    Err(e) => assert_eq(e, "connack received in phase Ready")
    Ok(_) => abort("expected duplicate connack to be rejected")
  }
  // AwaitingConnack 阶段不能 begin_reconnect / 不能构造重连包
  let waiting = @session.ConnectParamsV5Session::new("client-c", 60)
  match waiting.begin_reconnect() {
    Err(e) => assert_eq(e, "cannot begin reconnect while awaiting connack")
    Ok(_) => abort("expected begin_reconnect while awaiting to be rejected")
  }
  match waiting.reconnect_packet(@protocol.ConnectPacket::new("client-c")) {
    Err(e) =>
      assert_eq(
        e, "reconnect packet requires ready session, phase=AwaitingConnack",
      )
    Ok(_) => abort("expected reconnect packet while awaiting to be rejected")
  }
  // 畸形帧（重复 0x12）拒绝且不改变状态
  let dup = connack_params_frame(
    [0x12, 0x00, 0x01, 0x41, 0x12, 0x00, 0x01, 0x42],
    0,
  )
  match session.on_connack_frame(dup) {
    Err(e) => assert_eq(e, "duplicate assigned client identifier property")
    Ok(_) => abort("expected malformed connack to be rejected")
  }
  let malformed = @session.ConnectParamsV5Session::new("", 60)
  match malformed.on_connack_frame(dup) {
    Err(e) => assert_eq(e, "duplicate assigned client identifier property")
    Ok(_) => abort("expected malformed frame to be rejected")
  }
  assert_true(malformed.phase() is @session.ConnackParamsPhase::AwaitingConnack)
  assert_eq(malformed.client_id(), "")
}
