///|
/// MQTT 5.0 M5.3 第一段：Session Expiry Interval（0x11）语义白盒。
///
/// 覆盖：0 / 60 / 4 字节边界与非法值；缺席与往返；截断、重复、未知属性 id；
/// CONNECT/CONNACK/DISCONNECT 三个报文的接入；旧 3.1.1 与空属性入口不变。

///|
test "session expiry encode boundaries" {
  assert_eq(
    @protocol.encode_session_expiry_interval(0L),
    Ok([@protocol.SESSION_EXPIRY_INTERVAL_ID, 0x00, 0x00, 0x00, 0x00]),
  )
  assert_eq(
    @protocol.encode_session_expiry_interval(60L),
    Ok([@protocol.SESSION_EXPIRY_INTERVAL_ID, 0x00, 0x00, 0x00, 0x3C]),
  )
  assert_eq(
    @protocol.encode_session_expiry_interval(0x01020304L),
    Ok([@protocol.SESSION_EXPIRY_INTERVAL_ID, 0x01, 0x02, 0x03, 0x04]),
  )
  // 4 字节无符号上限 = 不过期。
  assert_eq(
    @protocol.encode_session_expiry_interval(4294967295L),
    Ok([@protocol.SESSION_EXPIRY_INTERVAL_ID, 0xFF, 0xFF, 0xFF, 0xFF]),
  )
}

///|
test "session expiry encode rejects negative with exact message" {
  match @protocol.encode_session_expiry_interval(-1L) {
    Err(msg) =>
      assert_eq(
        msg, "session expiry interval out of range: -1 (expected 0..4294967295)",
      )
    Ok(_) => fail("negative session expiry must be rejected")
  }
}

///|
test "session expiry encode rejects above uint32 max with exact message" {
  match @protocol.encode_session_expiry_interval(4294967296L) {
    Err(msg) =>
      assert_eq(
        msg, "session expiry interval out of range: 4294967296 (expected 0..4294967295)",
      )
    Ok(_) => fail("session expiry above 0xFFFFFFFF must be rejected")
  }
}

///|
test "session expiry decode absent returns none and values round-trip" {
  match @protocol.decode_session_expiry_interval([]) {
    Ok(None) => ()
    Ok(Some(_)) => fail("absent property must decode as None")
    Err(e) => fail(e)
  }
  for v in [0L, 60L, 4294967295L] {
    let raw = match @protocol.encode_session_expiry_interval(v) {
      Ok(x) => x
      Err(e) => fail(e)
    }
    match @protocol.decode_session_expiry_interval(raw) {
      Ok(Some(got)) => assert_eq(got, v)
      Ok(None) => fail("encoded property must decode as Some")
      Err(e) => fail(e)
    }
  }
}

///|
test "session expiry decode rejects truncated values with exact message" {
  match @protocol.decode_session_expiry_interval([0x11, 0x00, 0x00, 0x00]) {
    Err(msg) =>
      assert_eq(
        msg, "session expiry interval truncated: need 4 value bytes, got 3",
      )
    Ok(_) => fail("truncated value must be rejected")
  }
  match @protocol.decode_session_expiry_interval([0x11]) {
    Err(msg) =>
      assert_eq(
        msg, "session expiry interval truncated: need 4 value bytes, got 0",
      )
    Ok(_) => fail("header-only property must be rejected")
  }
}

///|
test "session expiry decode rejects duplicate property with exact message" {
  match
    @protocol.decode_session_expiry_interval([
      0x11, 0x00, 0x00, 0x00, 0x01, 0x11, 0x00, 0x00, 0x00, 0x02,
    ]) {
    Err(msg) => assert_eq(msg, "duplicate session expiry interval property")
    Ok(_) => fail("duplicate session expiry must be rejected")
  }
}

///|
test "session expiry decode rejects unknown property id with exact message" {
  match @protocol.decode_session_expiry_interval([0x21, 0x00, 0x0A]) {
    Err(msg) =>
      assert_eq(msg, "unsupported property id 0x21 in session expiry parser")
    Ok(_) => fail("unknown property id must be rejected")
  }
}

///|
test "connect v5 with session expiry injects property and leaves legacy entries unchanged" {
  let pkt = @protocol.ConnectPacket::new("c6")
  let bytes = match @protocol.encode_connect_v5_with_session_expiry(pkt, 60L) {
    Ok(x) => x
    Err(e) => fail(e)
  }
  assert_eq(bytes, [
    0x10, 0x14, 0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x05, 0x02, 0x00, 0x3C, 0x05,
    0x11, 0x00, 0x00, 0x00, 0x3C, 0x00, 0x02, 0x63, 0x36,
  ])
  // 旧的 level 5 入口仍是空的 Properties Length（0x00）。
  assert_eq(@protocol.encode_connect_at_level(pkt, 5), [
    0x10, 0x0F, 0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x05, 0x02, 0x00, 0x3C, 0x00,
    0x00, 0x02, 0x63, 0x36,
  ])
  // 3.1.1 默认入口与 level=4 逐字节相同。
  assert_eq(
    @protocol.encode_connect(pkt),
    @protocol.encode_connect_at_level(pkt, 4),
  )
  // 非法秒数不产出报文。
  match @protocol.encode_connect_v5_with_session_expiry(pkt, -5L) {
    Err(msg) =>
      assert_eq(
        msg, "session expiry interval out of range: -5 (expected 0..4294967295)",
      )
    Ok(_) => fail("invalid session expiry must not produce a CONNECT")
  }
}

///|
test "connack v5 session expiry property decodes through the property helper" {
  // ack flags 0, reason 0, properties length 5, 0x11 + 60
  let frame = [0x20, 0x08, 0x00, 0x00, 0x05, 0x11, 0x00, 0x00, 0x00, 0x3C]
  match @protocol.decode_connack_at_level(frame, 5) {
    Ok((connack, props)) => {
      assert_false(connack.session_present)
      assert_eq(props, [0x11, 0x00, 0x00, 0x00, 0x3C])
      match @protocol.decode_session_expiry_interval(props) {
        Ok(Some(v)) => assert_eq(v, 60L)
        Ok(None) => fail("expected Some(60)")
        Err(e) => fail(e)
      }
    }
    Err(e) => fail(e)
  }
}

///|
test "disconnect v5 with session expiry encodes and decodes; legacy disconnect unchanged" {
  let frame = match @protocol.encode_disconnect_v5_with_session_expiry(60L) {
    Ok(x) => x
    Err(e) => fail(e)
  }
  // 0xE0 + RL=7 + reason 0x00 + properties len 5 + 0x11 + 60
  assert_eq(frame, [0xE0, 0x07, 0x00, 0x05, 0x11, 0x00, 0x00, 0x00, 0x3C])
  match @protocol.decode_disconnect_v5_session_expiry(frame) {
    Ok((reason, expiry)) => {
      assert_eq(reason, 0)
      match expiry {
        Some(v) => assert_eq(v, 60L)
        None => fail("expected Some(60) in DISCONNECT")
      }
    }
    Err(e) => fail(e)
  }
  // 3.1.1 旧入口不变；同一条 [0xE0,0x00] 在 5.0 解码里是 Normal disconnection + 无属性。
  assert_eq(@protocol.encode_disconnect(), [0xE0, 0x00])
  match @protocol.decode_disconnect_v5_session_expiry([0xE0, 0x00]) {
    Ok((reason, expiry)) => {
      assert_eq(reason, 0)
      match expiry {
        None => ()
        Some(_) => fail("absent expiry must decode as None")
      }
    }
    Err(e) => fail(e)
  }
  // 非法秒数同样被拒，错误文本与属性编码一致。
  match @protocol.encode_disconnect_v5_with_session_expiry(-1L) {
    Err(msg) =>
      assert_eq(
        msg, "session expiry interval out of range: -1 (expected 0..4294967295)",
      )
    Ok(_) => fail("invalid session expiry must not produce a DISCONNECT")
  }
}
