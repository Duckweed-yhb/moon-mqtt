///|
/// MQTT 5.0 M5.3 第十六段：DISCONNECT（0xE0）完整语义白盒。
///
/// 覆盖：表 3-10 全部 29 个合法 Reason Code（名字/发送方）、越界/非法值精确错误、
/// RL=0 / RL=1 / RL>=2 形态与属性长度省略、0x11/0x1C/0x1F/0x26 单独与组合、
/// User Property 多条保序、重复/未知/截断/非法 UTF-8/NUL、level 4 拒绝、
/// 默认 `encode_disconnect()` 字节不变、发送方方向与原因码适用限制。

///|
fn[A] disconnect_test_expect_err(
  result : Result[A, String],
  expected : String,
) -> Unit raise {
  match result {
    Err(e) => assert_eq(e, expected)
    Ok(_) => fail("expected error: " + expected)
  }
}

///|
fn disconnect_test_bytes(
  result : Result[Array[Int32], String],
) -> Array[Int32] raise {
  match result {
    Ok(v) => v
    Err(e) => fail(e)
  }
}

///|
test "disconnect reason code table names senders and exact validation errors" {
  let table : Array[(Int32, String, @protocol.DisconnectReasonSender)] = [
    (
      0x00,
      "Normal disconnection",
      @protocol.DisconnectReasonSender::ClientOrServer,
    ),
    (
      0x04,
      "Disconnect with Will Message",
      @protocol.DisconnectReasonSender::ClientOnly,
    ),
    (
      0x80,
      "Unspecified error",
      @protocol.DisconnectReasonSender::ClientOrServer,
    ),
    (0x81, "Malformed Packet", @protocol.DisconnectReasonSender::ClientOrServer),
    (0x82, "Protocol Error", @protocol.DisconnectReasonSender::ClientOrServer),
    (
      0x83,
      "Implementation specific error",
      @protocol.DisconnectReasonSender::ClientOrServer,
    ),
    (0x87, "Not authorized", @protocol.DisconnectReasonSender::ServerOnly),
    (0x89, "Server busy", @protocol.DisconnectReasonSender::ServerOnly),
    (0x8B, "Server shutting down", @protocol.DisconnectReasonSender::ServerOnly),
    (0x8D, "Keep Alive timeout", @protocol.DisconnectReasonSender::ServerOnly),
    (0x8E, "Session taken over", @protocol.DisconnectReasonSender::ServerOnly),
    (0x8F, "Topic Filter invalid", @protocol.DisconnectReasonSender::ServerOnly),
    (
      0x90,
      "Topic Name invalid",
      @protocol.DisconnectReasonSender::ClientOrServer,
    ),
    (
      0x93,
      "Receive Maximum exceeded",
      @protocol.DisconnectReasonSender::ClientOrServer,
    ),
    (
      0x94,
      "Topic Alias invalid",
      @protocol.DisconnectReasonSender::ClientOrServer,
    ),
    (0x95, "Packet too large", @protocol.DisconnectReasonSender::ClientOrServer),
    (
      0x96,
      "Message rate too high",
      @protocol.DisconnectReasonSender::ClientOrServer,
    ),
    (0x97, "Quota exceeded", @protocol.DisconnectReasonSender::ClientOrServer),
    (
      0x98,
      "Administrative action",
      @protocol.DisconnectReasonSender::ClientOrServer,
    ),
    (
      0x99,
      "Payload format invalid",
      @protocol.DisconnectReasonSender::ClientOrServer,
    ),
    (0x9A, "Retain not supported", @protocol.DisconnectReasonSender::ServerOnly),
    (0x9B, "QoS not supported", @protocol.DisconnectReasonSender::ServerOnly),
    (0x9C, "Use another server", @protocol.DisconnectReasonSender::ServerOnly),
    (0x9D, "Server moved", @protocol.DisconnectReasonSender::ServerOnly),
    (
      0x9E,
      "Shared Subscriptions not supported",
      @protocol.DisconnectReasonSender::ServerOnly,
    ),
    (
      0x9F,
      "Connection rate exceeded",
      @protocol.DisconnectReasonSender::ServerOnly,
    ),
    (0xA0, "Maximum connect time", @protocol.DisconnectReasonSender::ServerOnly),
    (
      0xA1,
      "Subscription Identifiers not supported",
      @protocol.DisconnectReasonSender::ServerOnly,
    ),
    (
      0xA2,
      "Wildcard Subscriptions not supported",
      @protocol.DisconnectReasonSender::ServerOnly,
    ),
  ]
  for row in table {
    let (code, name, sender_kind) = row
    assert_eq(@protocol.disconnect_reason_code_name(code), Some(name))
    assert_eq(@protocol.disconnect_reason_sender(code), Some(sender_kind))
    match @protocol.validate_disconnect_reason_code(code) {
      Ok(_) => ()
      Err(e) => fail("valid reason code rejected: " + e)
    }
  }
  assert_eq(@protocol.disconnect_reason_code_name(0x01), None)
  assert_eq(@protocol.disconnect_reason_sender(0xA3), None)
  disconnect_test_expect_err(
    @protocol.validate_disconnect_reason_code(-1),
    "disconnect reason code out of range: -1 (expected 0..255)",
  )
  disconnect_test_expect_err(
    @protocol.validate_disconnect_reason_code(256),
    "disconnect reason code out of range: 256 (expected 0..255)",
  )
  let invalid_expected = "disconnect reason code invalid: 0x01 (expected 0x00, 0x04, 0x80, 0x81, 0x82, 0x83, 0x87, 0x89, 0x8b, 0x8d, 0x8e, 0x8f, 0x90, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a, 0x9b, 0x9c, 0x9d, 0x9e, 0x9f, 0xa0, 0xa1 or 0xa2)"
  disconnect_test_expect_err(
    @protocol.validate_disconnect_reason_code(0x01),
    invalid_expected,
  )
  match @protocol.validate_disconnect_reason_code(0xA3) {
    Err(msg) =>
      assert_true(msg.has_prefix("disconnect reason code invalid: 0xa3 "))
    Ok(_) => fail("0xA3 is not a DISCONNECT reason code")
  }
}

///|
test "disconnect encode minimal rl forms and all legal reason roundtrip" {
  let empty = @protocol.DisconnectV5Properties::new()
  // 默认 3.1.1 encode_disconnect() 仍逐字节输出 E0 00
  assert_eq(@protocol.encode_disconnect(), [0xE0, 0x00])
  // RL=0 最小形态
  assert_eq(
    disconnect_test_bytes(@protocol.encode_disconnect_v5(0x00, empty)),
    [0xE0, 0x00],
  )
  // RL=1 仅原因码（无属性长度）
  assert_eq(
    disconnect_test_bytes(@protocol.encode_disconnect_v5(0x04, empty)),
    [0xE0, 0x01, 0x04],
  )
  assert_eq(
    disconnect_test_bytes(@protocol.encode_disconnect_v5(0x80, empty)),
    [0xE0, 0x01, 0x80],
  )
  // 全部 29 个合法原因码往返
  let legal : Array[Int32] = [
    0x00, 0x04, 0x80, 0x81, 0x82, 0x83, 0x87, 0x89, 0x8B, 0x8D, 0x8E, 0x8F, 0x90,
    0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9A, 0x9B, 0x9C, 0x9D, 0x9E, 0x9F,
    0xA0, 0xA1, 0xA2,
  ]
  for code in legal {
    let frame = disconnect_test_bytes(
      @protocol.encode_disconnect_v5(code, empty),
    )
    if code == 0x00 {
      assert_eq(frame, [0xE0, 0x00])
    } else {
      assert_eq(frame, [0xE0, 0x01, code])
    }
    match @protocol.decode_disconnect_v5(frame) {
      Ok((decoded, props)) => {
        assert_eq(decoded, code)
        assert_eq(props.session_expiry_interval, None)
        assert_eq(props.server_reference, None)
        assert_eq(props.reason_string, None)
        assert_eq(props.user_properties, [])
      }
      Err(e) => fail("decode reason code failed: " + e)
    }
  }
  // RL=0 解码为 reason 0 + 空属性
  match @protocol.decode_disconnect_v5([0xE0, 0x00]) {
    Ok((code, props)) => {
      assert_eq(code, 0)
      assert_eq(props.reason_string, None)
    }
    Err(e) => fail(e)
  }
  // RL=1 解码（含 reason 0 的显式原因码形态）
  match @protocol.decode_disconnect_v5([0xE0, 0x01, 0x00]) {
    Ok((code, props)) => {
      assert_eq(code, 0)
      assert_eq(props.reason_string, None)
    }
    Err(e) => fail(e)
  }
  // RL>=2 且属性长度为 0（非最小但合法）
  match @protocol.decode_disconnect_v5([0xE0, 0x02, 0x00, 0x00]) {
    Ok((code, props)) => {
      assert_eq(code, 0)
      assert_eq(props.user_properties, [])
    }
    Err(e) => fail(e)
  }
  // 与 0.7.3 的旧辅助入口逐字节兼容
  let via_old = match @protocol.encode_disconnect_v5_with_session_expiry(60L) {
    Ok(v) => v
    Err(e) => fail(e)
  }
  let via_new = disconnect_test_bytes(
    @protocol.encode_disconnect_v5(
      0x00,
      empty.with_session_expiry_interval(60L),
    ),
  )
  assert_eq(via_old, via_new)
  assert_eq(via_old, [0xE0, 0x07, 0x00, 0x05, 0x11, 0x00, 0x00, 0x00, 0x3C])
}

///|
test "disconnect properties encode order and roundtrip" {
  let props = @protocol.DisconnectV5Properties::new()
    .with_session_expiry_interval(60L)
    .with_server_reference("bak")
    .with_reason_string("bye")
    .with_user_property("k", "1")
    .with_user_property("k", "2")
  let raw = disconnect_test_bytes(@protocol.encode_disconnect_properties(props))
  assert_eq(raw, [
    0x11, 0x00, 0x00, 0x00, 0x3C, 0x1C, 0x00, 0x03, 0x62, 0x61, 0x6B, 0x1F, 0x00,
    0x03, 0x62, 0x79, 0x65, 0x26, 0x00, 0x01, 0x6B, 0x00, 0x01, 0x31, 0x26, 0x00,
    0x01, 0x6B, 0x00, 0x01, 0x32,
  ])
  match @protocol.decode_disconnect_properties(raw) {
    Ok(decoded) => {
      assert_eq(decoded.session_expiry_interval, Some(60L))
      assert_eq(decoded.server_reference, Some("bak"))
      assert_eq(decoded.reason_string, Some("bye"))
      assert_eq(decoded.user_properties, [("k", "1"), ("k", "2")])
    }
    Err(e) => fail(e)
  }
  // 完整 5.0 帧：reason 0x00 + Properties Length 0x1F + 31 字节属性
  let frame = disconnect_test_bytes(@protocol.encode_disconnect_v5(0x00, props))
  assert_eq(frame.length(), 35)
  assert_eq(frame[:5], [0xE0, 0x21, 0x00, 0x1F, 0x11])
  match @protocol.decode_disconnect_v5(frame) {
    Ok((code, decoded)) => {
      assert_eq(code, 0)
      assert_eq(decoded.session_expiry_interval, Some(60L))
      assert_eq(decoded.server_reference, Some("bak"))
      assert_eq(decoded.reason_string, Some("bye"))
      assert_eq(decoded.user_properties, [("k", "1"), ("k", "2")])
    }
    Err(e) => fail(e)
  }
  // 单独属性与多条 User Property 保序
  let only_user = @protocol.DisconnectV5Properties::new()
    .with_user_property("a", "1")
    .with_user_property("b", "2")
    .with_user_property("a", "3")
  let user_raw = disconnect_test_bytes(
    @protocol.encode_disconnect_properties(only_user),
  )
  assert_eq(user_raw, [
    0x26, 0x00, 0x01, 0x61, 0x00, 0x01, 0x31, 0x26, 0x00, 0x01, 0x62, 0x00, 0x01,
    0x32, 0x26, 0x00, 0x01, 0x61, 0x00, 0x01, 0x33,
  ])
  match @protocol.decode_disconnect_properties(user_raw) {
    Ok(decoded) =>
      assert_eq(decoded.user_properties, [("a", "1"), ("b", "2"), ("a", "3")])
    Err(e) => fail(e)
  }
  // Server Reference 单属性编解码
  assert_eq(disconnect_test_bytes(@protocol.encode_server_reference("bak")), [
    0x1C, 0x00, 0x03, 0x62, 0x61, 0x6B,
  ])
  match
    @protocol.decode_server_reference([0x1C, 0x00, 0x03, 0x62, 0x61, 0x6B]) {
    Ok(Some(s)) => assert_eq(s, "bak")
    Ok(None) => fail("server reference should be present")
    Err(e) => fail(e)
  }
  match @protocol.decode_server_reference([]) {
    Ok(None) => ()
    Ok(Some(_)) => fail("empty server reference props should be absent")
    Err(e) => fail(e)
  }
  // Server 方向 0x9C + 0x1C 组合帧
  let redirect = @protocol.DisconnectV5Properties::new().with_server_reference(
    "bak",
  )
  let server_frame = disconnect_test_bytes(
    @protocol.encode_disconnect_v5_for(
      @protocol.DisconnectSender::Server,
      0x9C,
      redirect,
      None,
    ),
  )
  assert_eq(server_frame, [
    0xE0, 0x08, 0x9C, 0x06, 0x1C, 0x00, 0x03, 0x62, 0x61, 0x6B,
  ])
  match
    @protocol.decode_disconnect_v5_for(
      server_frame,
      @protocol.DisconnectSender::Server,
      None,
    ) {
    Ok((code, decoded)) => {
      assert_eq(code, 0x9C)
      assert_eq(decoded.server_reference, Some("bak"))
    }
    Err(e) => fail(e)
  }
}

///|
test "disconnect properties reject duplicates unknown truncated utf8 and NUL" {
  let empty = @protocol.DisconnectV5Properties::new()
  // 编码侧越界 / NUL
  disconnect_test_expect_err(
    @protocol.encode_disconnect_properties(
      empty.with_session_expiry_interval(-1L),
    ),
    "session expiry interval out of range: -1 (expected 0..4294967295)",
  )
  disconnect_test_expect_err(
    @protocol.encode_disconnect_properties(
      empty.with_session_expiry_interval(4294967296L),
    ),
    "session expiry interval out of range: 4294967296 (expected 0..4294967295)",
  )
  disconnect_test_expect_err(
    @protocol.encode_disconnect_properties(
      empty.with_server_reference("a\u{0000}b"),
    ),
    "server reference contains NUL",
  )
  disconnect_test_expect_err(
    @protocol.encode_disconnect_properties(
      empty.with_reason_string("a\u{0000}b"),
    ),
    "reason string contains NUL",
  )
  disconnect_test_expect_err(
    @protocol.encode_disconnect_properties(
      empty.with_user_property("a\u{0000}b", "v"),
    ),
    "user property name contains NUL",
  )
  disconnect_test_expect_err(
    @protocol.encode_disconnect_properties(
      empty.with_user_property("n", "v\u{0000}"),
    ),
    "user property value contains NUL",
  )
  // 重复属性
  disconnect_test_expect_err(
    @protocol.decode_disconnect_properties([
      0x11, 0x00, 0x00, 0x00, 0x01, 0x11, 0x00, 0x00, 0x00, 0x02,
    ]),
    "duplicate session expiry interval property",
  )
  disconnect_test_expect_err(
    @protocol.decode_disconnect_properties([
      0x1C, 0x00, 0x01, 0x61, 0x1C, 0x00, 0x01, 0x62,
    ]),
    "duplicate server reference property",
  )
  disconnect_test_expect_err(
    @protocol.decode_disconnect_properties([
      0x1F, 0x00, 0x01, 0x61, 0x1F, 0x00, 0x01, 0x62,
    ]),
    "duplicate reason string property",
  )
  // 未知属性 id（含 0x12 等其它报文的已实现属性也必须拒绝）
  disconnect_test_expect_err(
    @protocol.decode_disconnect_properties([0x12]),
    "unsupported property id 0x12 in disconnect property parser",
  )
  disconnect_test_expect_err(
    @protocol.decode_disconnect_properties([0x1C, 0x00, 0x01, 0x61, 0x0B, 0x01]),
    "unsupported property id 0x0b in disconnect property parser",
  )
  // 截断
  disconnect_test_expect_err(
    @protocol.decode_disconnect_properties([0x11, 0x00, 0x00]),
    "session expiry interval truncated: need 4 value bytes, got 2",
  )
  disconnect_test_expect_err(
    @protocol.decode_disconnect_properties([0x1C]),
    "server reference truncated: need 2 length bytes, got 0",
  )
  disconnect_test_expect_err(
    @protocol.decode_disconnect_properties([0x1C, 0x00, 0x03, 0x61]),
    "server reference truncated: need 3 value bytes, got 1",
  )
  disconnect_test_expect_err(
    @protocol.decode_disconnect_properties([0x1F]),
    "reason string truncated: need 2 length bytes, got 0",
  )
  disconnect_test_expect_err(
    @protocol.decode_disconnect_properties([0x1F, 0x00, 0x01]),
    "reason string truncated: need 1 value bytes, got 0",
  )
  disconnect_test_expect_err(
    @protocol.decode_disconnect_properties([0x26]),
    "user property name truncated: need 2 length bytes, got 0",
  )
  disconnect_test_expect_err(
    @protocol.decode_disconnect_properties([0x26, 0x00, 0x01, 0x61]),
    "user property value truncated: need 2 length bytes, got 0",
  )
  disconnect_test_expect_err(
    @protocol.decode_disconnect_properties([0x26, 0x00, 0x01, 0x61, 0x00, 0x01]),
    "user property value truncated: need 1 value bytes, got 0",
  )
  // 非法 UTF-8 与 NUL
  match @protocol.decode_disconnect_properties([0x1F, 0x00, 0x01, 0xFF]) {
    Err(msg) => assert_true(msg.has_prefix("reason string invalid UTF-8: "))
    Ok(_) => fail("invalid UTF-8 reason string must be rejected")
  }
  disconnect_test_expect_err(
    @protocol.decode_disconnect_properties([0x1F, 0x00, 0x01, 0x00]),
    "reason string invalid UTF-8: utf8 NUL character",
  )
  disconnect_test_expect_err(
    @protocol.decode_disconnect_properties([0x1C, 0x00, 0x01, 0x00]),
    "server reference invalid UTF-8: utf8 NUL character",
  )
  match @protocol.decode_disconnect_properties([0x1C, 0x00, 0x01, 0xFF]) {
    Err(msg) => assert_true(msg.has_prefix("server reference invalid UTF-8: "))
    Ok(_) => fail("invalid UTF-8 server reference must be rejected")
  }
  disconnect_test_expect_err(
    @protocol.decode_disconnect_properties([
      0x26, 0x00, 0x01, 0x00, 0x00, 0x01, 0x61,
    ]),
    "user property name invalid UTF-8: utf8 NUL character",
  )
  disconnect_test_expect_err(
    @protocol.decode_disconnect_properties([
      0x26, 0x00, 0x01, 0x61, 0x00, 0x01, 0x00,
    ]),
    "user property value invalid UTF-8: utf8 NUL character",
  )
  // Server Reference 单属性解析器
  disconnect_test_expect_err(
    @protocol.decode_server_reference([
      0x1C, 0x00, 0x01, 0x61, 0x1C, 0x00, 0x01, 0x62,
    ]),
    "duplicate server reference property",
  )
  disconnect_test_expect_err(
    @protocol.decode_server_reference([0x11, 0x00, 0x00, 0x00, 0x01]),
    "unsupported property id 0x11 in server reference parser",
  )
}

///|
test "disconnect frame malformed length and flag errors" {
  disconnect_test_expect_err(
    @protocol.decode_disconnect_v5([0xE0]),
    "disconnect too short",
  )
  disconnect_test_expect_err(
    @protocol.decode_disconnect_v5([0xD0, 0x00]),
    "not a disconnect",
  )
  disconnect_test_expect_err(
    @protocol.decode_disconnect_v5([0xE1, 0x00]),
    "disconnect fixed header flags must be 0",
  )
  disconnect_test_expect_err(
    @protocol.decode_disconnect_v5([0xE0, 0x00, 0x00]),
    "disconnect has trailing bytes",
  )
  disconnect_test_expect_err(
    @protocol.decode_disconnect_v5([0xE0, 0x05, 0x00]),
    "disconnect length exceeds data",
  )
  let invalid_expected = "disconnect reason code invalid: 0x01 (expected 0x00, 0x04, 0x80, 0x81, 0x82, 0x83, 0x87, 0x89, 0x8b, 0x8d, 0x8e, 0x8f, 0x90, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a, 0x9b, 0x9c, 0x9d, 0x9e, 0x9f, 0xa0, 0xa1 or 0xa2)"
  disconnect_test_expect_err(
    @protocol.decode_disconnect_v5([0xE0, 0x01, 0x01]),
    invalid_expected,
  )
  // 属性长度与 RL 不匹配
  disconnect_test_expect_err(
    @protocol.decode_disconnect_v5([0xE0, 0x04, 0x00, 0x01, 0x1F, 0x00]),
    "disconnect properties length does not match remaining length",
  )
  // 属性声明长度超过剩余字节
  disconnect_test_expect_err(
    @protocol.decode_disconnect_v5([0xE0, 0x03, 0x00, 0x05, 0x11]),
    "properties length exceeds available bytes",
  )
  // 帧内属性内容错误（截断被精确上报）
  disconnect_test_expect_err(
    @protocol.decode_disconnect_v5([0xE0, 0x03, 0x00, 0x01, 0x1F]),
    "reason string truncated: need 2 length bytes, got 0",
  )
}

///|
test "disconnect level 4 rejection default bytes and at_level roundtrip" {
  let empty = @protocol.DisconnectV5Properties::new()
  // level 4 默认路径逐字节不变
  assert_eq(
    disconnect_test_bytes(@protocol.encode_disconnect_at_level(0x00, empty, 4)),
    [0xE0, 0x00],
  )
  assert_eq(@protocol.encode_disconnect(), [0xE0, 0x00])
  // level 4 非默认原因码拒绝
  disconnect_test_expect_err(
    @protocol.encode_disconnect_at_level(0x04, empty, 4),
    "disconnect reason code requires MQTT 5.0 level 5",
  )
  // level 4 5.0 属性拒绝
  let with_reason = empty.with_reason_string("bye")
  disconnect_test_expect_err(
    @protocol.encode_disconnect_at_level(0x00, with_reason, 4),
    "disconnect properties require MQTT 5.0 level 5",
  )
  disconnect_test_expect_err(
    @protocol.encode_disconnect_at_level(0x00, empty, 6),
    "unsupported protocol level: 6",
  )
  // level 4 解码只接受 E0 00
  match @protocol.decode_disconnect_at_level([0xE0, 0x00], 4) {
    Ok((code, props)) => {
      assert_eq(code, 0)
      assert_eq(props.reason_string, None)
    }
    Err(e) => fail(e)
  }
  disconnect_test_expect_err(
    @protocol.decode_disconnect_at_level([0xE0, 0x01, 0x00], 4),
    "disconnect reason code or properties require MQTT 5.0 level 5",
  )
  disconnect_test_expect_err(
    @protocol.decode_disconnect_at_level([0xE0, 0x02, 0x00, 0x00], 4),
    "disconnect reason code or properties require MQTT 5.0 level 5",
  )
  disconnect_test_expect_err(
    @protocol.decode_disconnect_at_level([0xE0, 0x00], 6),
    "unsupported protocol level: 6",
  )
  // level 5 编码/解码往返
  let props = empty
    .with_session_expiry_interval(30L)
    .with_reason_string("bye")
    .with_user_property("k", "1")
    .with_user_property("k", "2")
  let frame = disconnect_test_bytes(
    @protocol.encode_disconnect_at_level(0x00, props, 5),
  )
  assert_eq(frame, [
    0xE0, 0x1B, 0x00, 0x19, 0x11, 0x00, 0x00, 0x00, 0x1E, 0x1F, 0x00, 0x03, 0x62,
    0x79, 0x65, 0x26, 0x00, 0x01, 0x6B, 0x00, 0x01, 0x31, 0x26, 0x00, 0x01, 0x6B,
    0x00, 0x01, 0x32,
  ])
  match @protocol.decode_disconnect_at_level(frame, 5) {
    Ok((code, decoded)) => {
      assert_eq(code, 0)
      assert_eq(decoded.session_expiry_interval, Some(30L))
      assert_eq(decoded.reason_string, Some("bye"))
      assert_eq(decoded.user_properties, [("k", "1"), ("k", "2")])
    }
    Err(e) => fail(e)
  }
}

///|
test "disconnect sender direction and reason applicability validation" {
  let empty = @protocol.DisconnectV5Properties::new()
  // 合法方向
  match
    @protocol.validate_disconnect_reason_for_sender(
      0x00,
      @protocol.DisconnectSender::Client,
    ) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  match
    @protocol.validate_disconnect_reason_for_sender(
      0x04,
      @protocol.DisconnectSender::Client,
    ) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  match
    @protocol.validate_disconnect_reason_for_sender(
      0x8B,
      @protocol.DisconnectSender::Server,
    ) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  // 方向违规
  disconnect_test_expect_err(
    @protocol.validate_disconnect_reason_for_sender(
      0x04,
      @protocol.DisconnectSender::Server,
    ),
    "disconnect reason code 0x04 is client-only",
  )
  disconnect_test_expect_err(
    @protocol.validate_disconnect_reason_for_sender(
      0x8B,
      @protocol.DisconnectSender::Client,
    ),
    "disconnect reason code 0x8b is server-only",
  )
  disconnect_test_expect_err(
    @protocol.validate_disconnect_reason_for_sender(
      0xFF,
      @protocol.DisconnectSender::Client,
    ),
    "disconnect reason code invalid: 0xff (expected 0x00, 0x04, 0x80, 0x81, 0x82, 0x83, 0x87, 0x89, 0x8b, 0x8d, 0x8e, 0x8f, 0x90, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a, 0x9b, 0x9c, 0x9d, 0x9e, 0x9f, 0xa0, 0xa1 or 0xa2)",
  )
  // 0x11 不得由 Server 发送
  let sei = empty.with_session_expiry_interval(60L)
  disconnect_test_expect_err(
    @protocol.validate_disconnect_properties_for_sender(
      0x00,
      sei,
      @protocol.DisconnectSender::Server,
      None,
    ),
    "session expiry interval must not be sent on a disconnect by the server",
  )
  // CONNECT Session Expiry 为 0 时 Client 不得在 DISCONNECT 设非零
  disconnect_test_expect_err(
    @protocol.validate_disconnect_properties_for_sender(
      0x00,
      sei,
      @protocol.DisconnectSender::Client,
      Some(0L),
    ),
    "session expiry interval on disconnect must be 0 when connect session expiry interval was 0",
  )
  match
    @protocol.validate_disconnect_properties_for_sender(
      0x00,
      empty.with_session_expiry_interval(0L),
      @protocol.DisconnectSender::Client,
      Some(0L),
    ) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  match
    @protocol.validate_disconnect_properties_for_sender(
      0x00,
      sei,
      @protocol.DisconnectSender::Client,
      Some(60L),
    ) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  match
    @protocol.validate_disconnect_properties_for_sender(
      0x00,
      sei,
      @protocol.DisconnectSender::Client,
      None,
    ) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  // 0x1C 仅 Server 且仅 0x9C/0x9D
  let ref_props = empty.with_server_reference("bak")
  disconnect_test_expect_err(
    @protocol.validate_disconnect_properties_for_sender(
      0x00,
      ref_props,
      @protocol.DisconnectSender::Client,
      None,
    ),
    "server reference can only be sent by the server",
  )
  disconnect_test_expect_err(
    @protocol.validate_disconnect_properties_for_sender(
      0x00,
      ref_props,
      @protocol.DisconnectSender::Server,
      None,
    ),
    "server reference requires disconnect reason code 0x9C or 0x9D",
  )
  disconnect_test_expect_err(
    @protocol.validate_disconnect_properties_for_sender(
      0x8B,
      ref_props,
      @protocol.DisconnectSender::Server,
      None,
    ),
    "server reference requires disconnect reason code 0x9C or 0x9D",
  )
  for code in [0x9C, 0x9D] {
    match
      @protocol.validate_disconnect_properties_for_sender(
        code,
        ref_props,
        @protocol.DisconnectSender::Server,
        None,
      ) {
      Ok(_) => ()
      Err(e) => fail(e)
    }
  }
  // encode/decode_for 方向校验
  disconnect_test_expect_err(
    @protocol.encode_disconnect_v5_for(
      @protocol.DisconnectSender::Client,
      0x00,
      ref_props,
      None,
    ),
    "server reference can only be sent by the server",
  )
  let server_frame = disconnect_test_bytes(
    @protocol.encode_disconnect_v5_for(
      @protocol.DisconnectSender::Server,
      0x9C,
      ref_props,
      None,
    ),
  )
  disconnect_test_expect_err(
    @protocol.decode_disconnect_v5_for(
      server_frame,
      @protocol.DisconnectSender::Client,
      None,
    ),
    "disconnect reason code 0x9c is server-only",
  )
  let client_frame = disconnect_test_bytes(
    @protocol.encode_disconnect_v5(0x00, sei),
  )
  disconnect_test_expect_err(
    @protocol.decode_disconnect_v5_for(
      client_frame,
      @protocol.DisconnectSender::Client,
      Some(0L),
    ),
    "session expiry interval on disconnect must be 0 when connect session expiry interval was 0",
  )
  match
    @protocol.decode_disconnect_v5_for(
      client_frame,
      @protocol.DisconnectSender::Client,
      Some(60L),
    ) {
    Ok((code, decoded)) => {
      assert_eq(code, 0)
      assert_eq(decoded.session_expiry_interval, Some(60L))
    }
    Err(e) => fail(e)
  }
}
