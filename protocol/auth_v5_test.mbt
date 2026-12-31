///|
/// MQTT 5.0 M5.3 第十三段：AUTH（0xF0）与 CONNECT/CONNACK 认证属性白盒。
///
/// 覆盖：Reason Code 合法值表与越界/非法值精确错误文本、最小 RL（0 与 2）与
/// RL=1/截断/尾随字节拒绝、0x15/0x16/0x1F/0x26 属性编解码与顺序、重复/截断/
/// 未知 id/非法 UTF-8/NUL、CONNECT 5.0 认证属性写入顺序与默认字节不变、
/// CONNACK 认证属性解码、level = 4 拒绝 AUTH。

///|
fn unwrap_auth_bytes(r : Result[Array[Int32], String]) -> Array[Int32] {
  match r {
    Ok(v) => v
    Err(e) => abort(e)
  }
}

///|
fn auth_empty_props() -> @protocol.AuthV5Properties {
  @protocol.AuthV5Properties::new()
}

///|
test "auth encode minimal forms and decode roundtrip" {
  let empty = auth_empty_props()
  // 最小形态：reason 0x00 Success 且无属性 → RL=0 的 [0xF0, 0x00]
  assert_eq(unwrap_auth_bytes(@protocol.encode_auth_v5(0x00, empty)), [
    0xF0, 0x00,
  ])
  assert_eq(unwrap_auth_bytes(@protocol.encode_auth_properties(empty)), [])
  // 非 0 reason 或带属性时必须有 Authentication Method（§3.15.2.2.2）
  match @protocol.encode_auth_v5(0x18, empty) {
    Err(msg) =>
      assert_eq(msg, "authentication method is required in auth packet")
    Ok(_) => abort("AUTH 0x18 without method must be rejected")
  }
  match @protocol.encode_auth_v5(0x19, empty) {
    Err(msg) =>
      assert_eq(msg, "authentication method is required in auth packet")
    Ok(_) => abort("AUTH 0x19 without method must be rejected")
  }
  // RL=0 的 Success 最小报文解码为 reason 0 + 空属性
  match @protocol.decode_auth_v5([0xF0, 0x00]) {
    Ok((reason, props)) => {
      assert_eq(reason, 0)
      assert_eq(props.authentication_method, None)
      assert_eq(props.authentication_data, None)
      assert_eq(props.reason_string, None)
      assert_eq(props.user_properties, [])
    }
    Err(e) => abort(e)
  }
  // 显式 reason 0 + Property Length 0 省略了 Authentication Method，拒绝
  match @protocol.decode_auth_v5([0xF0, 0x02, 0x00, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "authentication method is required in auth packet")
    Ok(_) => abort("AUTH properties without method must be rejected")
  }
  match @protocol.decode_auth_v5([0xF0, 0x02, 0x18, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "authentication method is required in auth packet")
    Ok(_) => abort("AUTH 0x18 without method must be rejected")
  }
  // reason code 名字与未知值不猜
  assert_eq(@protocol.auth_reason_code_name(0x00), Some("Success"))
  assert_eq(
    @protocol.auth_reason_code_name(0x18),
    Some("Continue authentication"),
  )
  assert_eq(@protocol.auth_reason_code_name(0x19), Some("Re-authenticate"))
  assert_eq(@protocol.auth_reason_code_name(0x01), None)
}

///|
test "auth reason code validation legal table and exact errors" {
  for
    r in [
      @protocol.validate_auth_reason_code(0x00),
      @protocol.validate_auth_reason_code(0x18),
      @protocol.validate_auth_reason_code(0x19),
    ] {
    match r {
      Ok(_) => ()
      Err(e) => abort("valid auth reason code rejected: " + e)
    }
  }
  match @protocol.validate_auth_reason_code(-1) {
    Err(msg) =>
      assert_eq(msg, "auth reason code out of range: -1 (expected 0..255)")
    Ok(_) => abort("negative auth reason code must be rejected")
  }
  match @protocol.validate_auth_reason_code(256) {
    Err(msg) =>
      assert_eq(msg, "auth reason code out of range: 256 (expected 0..255)")
    Ok(_) => abort("256 must be rejected")
  }
  match @protocol.validate_auth_reason_code(0x01) {
    Err(msg) =>
      assert_eq(
        msg, "auth reason code invalid: 0x01 (expected 0x00, 0x18 or 0x19)",
      )
    Ok(_) => abort("0x01 is not an AUTH reason code")
  }
  match @protocol.validate_auth_reason_code(0x80) {
    Err(msg) =>
      assert_eq(
        msg, "auth reason code invalid: 0x80 (expected 0x00, 0x18 or 0x19)",
      )
    Ok(_) => abort("0x80 is not an AUTH reason code")
  }
  match @protocol.encode_auth_v5(0x01, auth_empty_props()) {
    Err(msg) =>
      assert_eq(
        msg, "auth reason code invalid: 0x01 (expected 0x00, 0x18 or 0x19)",
      )
    Ok(_) => abort("encode must reject invalid AUTH reason")
  }
}

///|
test "auth properties encode in order and decode roundtrip" {
  let props = auth_empty_props()
    .with_authentication_method("moon-auth-v1")
    .with_authentication_data([0xAA, 0xBB])
    .with_reason_string("ok")
    .with_user_property("k", "v")
    .with_user_property("k", "v2")
  let raw = unwrap_auth_bytes(@protocol.encode_auth_properties(props))
  assert_eq(raw, [
    0x15, 0x00, 0x0C, 0x6D, 0x6F, 0x6F, 0x6E, 0x2D, 0x61, 0x75, 0x74, 0x68, 0x2D,
    0x76, 0x31, 0x16, 0x00, 0x02, 0xAA, 0xBB, 0x1F, 0x00, 0x02, 0x6F, 0x6B, 0x26,
    0x00, 0x01, 0x6B, 0x00, 0x01, 0x76, 0x26, 0x00, 0x01, 0x6B, 0x00, 0x02, 0x76,
    0x32,
  ])
  match @protocol.decode_auth_properties(raw) {
    Ok(decoded) => {
      assert_eq(decoded.authentication_method, Some("moon-auth-v1"))
      assert_eq(decoded.authentication_data, Some([0xAA, 0xBB]))
      assert_eq(decoded.reason_string, Some("ok"))
      assert_eq(decoded.user_properties, [("k", "v"), ("k", "v2")])
    }
    Err(e) => abort(e)
  }
  // 带 method 的 AUTH 帧精确字节：reason 0x18 + Properties Length 4 + 0x15
  let method_only = auth_empty_props().with_authentication_method("m")
  assert_eq(unwrap_auth_bytes(@protocol.encode_auth_v5(0x18, method_only)), [
    0xF0, 0x06, 0x18, 0x04, 0x15, 0x00, 0x01, 0x6D,
  ])
  // AUTH 0x18/0x19 带 method 的往返
  for reason in [0x18, 0x19] {
    let frame = unwrap_auth_bytes(@protocol.encode_auth_v5(reason, method_only))
    match @protocol.decode_auth_v5(frame) {
      Ok((decoded_reason, decoded)) => {
        assert_eq(decoded_reason, reason)
        assert_eq(decoded.authentication_method, Some("m"))
      }
      Err(e) => abort(e)
    }
  }
  // reason 0x00 + 非空属性：仍写 reason 0x00 + 属性段
  assert_eq(unwrap_auth_bytes(@protocol.encode_auth_v5(0x00, method_only)), [
    0xF0, 0x06, 0x00, 0x04, 0x15, 0x00, 0x01, 0x6D,
  ])
  // AUTH 报文里的 Authentication Data 也不能脱离 method 单独出现
  match @protocol.decode_auth_properties([0x16, 0x00, 0x01, 0xAA]) {
    Err(msg) =>
      assert_eq(msg, "authentication method is required in auth packet")
    Ok(_) => abort("AUTH properties without method must be rejected")
  }
}

///|
test "auth properties reject malformed duplicate and unknown ids" {
  // 编码侧：data 没有 method、非法 method、越界 data 字节
  match
    @protocol.encode_auth_properties(
      auth_empty_props().with_authentication_data([1]),
    ) {
    Err(msg) =>
      assert_eq(msg, "authentication method is required in auth packet")
    Ok(_) => abort("data without method must be rejected")
  }
  match
    @protocol.encode_auth_properties(
      auth_empty_props().with_authentication_method("a\u{0000}b"),
    ) {
    Err(msg) => assert_eq(msg, "authentication method contains NUL")
    Ok(_) => abort("NUL method must be rejected")
  }
  match @protocol.encode_authentication_data([300]) {
    Err(msg) =>
      assert_eq(
        msg, "invalid authentication data: byte out of range at index 0: 300",
      )
    Ok(_) => abort("out of range data byte must be rejected")
  }
  // 解码侧：截断、非法 UTF-8、重复、未知 id
  match @protocol.decode_auth_properties([0x15, 0x00]) {
    Err(msg) =>
      assert_eq(
        msg, "authentication method truncated: need 2 length bytes, got 1",
      )
    Ok(_) => abort("truncated method length must be rejected")
  }
  match @protocol.decode_auth_properties([0x15, 0x00, 0x03, 0x61]) {
    Err(msg) =>
      assert_eq(
        msg, "authentication method truncated: need 3 value bytes, got 1",
      )
    Ok(_) => abort("truncated method value must be rejected")
  }
  match @protocol.decode_auth_properties([0x15, 0x00, 0x01, 0xFF]) {
    Err(msg) =>
      assert_true(msg.has_prefix("authentication method invalid UTF-8: "))
    Ok(_) => abort("invalid UTF-8 method must be rejected")
  }
  match @protocol.decode_auth_properties([0x15, 0x00, 0x01, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "authentication method invalid UTF-8: utf8 NUL character")
    Ok(_) => abort("NUL method must be rejected")
  }
  match @protocol.decode_auth_properties([0x16, 0x00]) {
    Err(msg) =>
      assert_eq(
        msg, "authentication data truncated: need 2 length bytes, got 1",
      )
    Ok(_) => abort("truncated data length must be rejected")
  }
  match @protocol.decode_auth_properties([0x16, 0x00, 0x02, 0xAA]) {
    Err(msg) =>
      assert_eq(msg, "authentication data truncated: need 2 value bytes, got 1")
    Ok(_) => abort("truncated data value must be rejected")
  }
  match
    @protocol.decode_auth_properties([
      0x15, 0x00, 0x01, 0x61, 0x15, 0x00, 0x01, 0x62,
    ]) {
    Err(msg) => assert_eq(msg, "duplicate authentication method property")
    Ok(_) => abort("duplicate method must be rejected")
  }
  match
    @protocol.decode_auth_properties([
      0x16, 0x00, 0x01, 0xAA, 0x16, 0x00, 0x01, 0xBB,
    ]) {
    Err(msg) => assert_eq(msg, "duplicate authentication data property")
    Ok(_) => abort("duplicate data must be rejected")
  }
  match
    @protocol.decode_auth_properties([
      0x1F, 0x00, 0x01, 0x61, 0x1F, 0x00, 0x01, 0x62,
    ]) {
    Err(msg) => assert_eq(msg, "duplicate reason string property")
    Ok(_) => abort("duplicate reason string must be rejected")
  }
  match @protocol.decode_auth_properties([0x11, 0x00, 0x00, 0x00, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "unsupported property id 0x11 in auth property parser")
    Ok(_) => abort("unknown auth property id must be rejected")
  }
  match @protocol.decode_auth_properties([0x26, 0x00, 0x01, 0x61]) {
    Err(msg) =>
      assert_eq(
        msg, "user property value truncated: need 2 length bytes, got 0",
      )
    Ok(_) => abort("truncated user property must be rejected")
  }
  // 连接属性解析器只认 0x15/0x16，且 data 必须伴随 method
  match
    @protocol.decode_connection_authentication_properties([
      0x16, 0x00, 0x01, 0xAA,
    ]) {
    Err(msg) =>
      assert_eq(msg, "authentication data requires authentication method")
    Ok(_) => abort("connection data without method must be rejected")
  }
  match
    @protocol.decode_connection_authentication_properties([
      0x1F, 0x00, 0x01, 0x61,
    ]) {
    Err(msg) =>
      assert_eq(
        msg, "unsupported property id 0x1f in authentication property parser",
      )
    Ok(_) => abort("unsupported connection auth id must be rejected")
  }
}

///|
test "auth framing minimum remaining length and malformed errors" {
  match @protocol.decode_auth_v5([0xF0]) {
    Err(msg) => assert_eq(msg, "auth too short")
    Ok(_) => abort("short auth must be rejected")
  }
  match @protocol.decode_auth_v5([0xF1, 0x00]) {
    Err(msg) => assert_eq(msg, "not an auth")
    Ok(_) => abort("wrong fixed header must be rejected")
  }
  match @protocol.decode_auth_v5([0xF0, 0x01, 0x18]) {
    Err(msg) =>
      assert_eq(
        msg, "auth remaining length 1 is invalid: reason code requires a properties length",
      )
    Ok(_) => abort("RL=1 must be rejected")
  }
  match @protocol.decode_auth_v5([0xF0, 0x02, 0x18, 0x00, 0xAA]) {
    Err(msg) => assert_eq(msg, "auth has trailing bytes")
    Ok(_) => abort("trailing byte must be rejected")
  }
  match @protocol.decode_auth_v5([0xF0, 0x05, 0x18]) {
    Err(msg) => assert_eq(msg, "auth length exceeds data")
    Ok(_) => abort("truncated payload must be rejected")
  }
  match @protocol.decode_auth_v5([0xF0, 0x04, 0x18, 0x00, 0x00, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "auth properties length does not match remaining length")
    Ok(_) => abort("property length mismatch must be rejected")
  }
  match @protocol.decode_auth_v5([0xF0, 0x02, 0x01, 0x00]) {
    Err(msg) =>
      assert_eq(
        msg, "auth reason code invalid: 0x01 (expected 0x00, 0x18 or 0x19)",
      )
    Ok(_) => abort("invalid reason code in frame must be rejected")
  }
  // 按级别入口：level 4 一律拒绝 AUTH，level 5 走 5.0 编解码
  assert_eq(
    @protocol.encode_auth_at_level(0x00, auth_empty_props(), 4),
    Err("auth packet requires MQTT 5.0 level 5"),
  )
  match @protocol.decode_auth_at_level([0xF0, 0x00], 4) {
    Err(msg) => assert_eq(msg, "auth packet requires MQTT 5.0 level 5")
    Ok(_) => abort("level 4 decode must be rejected")
  }
  assert_eq(
    @protocol.encode_auth_at_level(0x00, auth_empty_props(), 3),
    Err("unsupported protocol level: 3"),
  )
  match @protocol.decode_auth_at_level([0xF0, 0x00], 5) {
    Ok((reason, props)) => {
      assert_eq(reason, 0)
      assert_eq(props.authentication_method, None)
    }
    Err(e) => abort(e)
  }
}

///|
test "connect level 5 encodes authentication method and data in order" {
  let base = @protocol.ConnectPacket::new("c")
  // 默认 level 5：Properties Length=0，与既有输出逐字节相同
  assert_eq(@protocol.encode_connect_at_level(base, 5), [
    0x10, 0x0E, 0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x05, 0x02, 0x00, 0x3C, 0x00,
    0x00, 0x01, 0x63,
  ])
  // 只带 Authentication Method（0x15）：
  let method_pkt = base.with_authentication_method("moon-auth-v1")
  let method_frame = @protocol.encode_connect_at_level(method_pkt, 5)
  assert_eq(method_frame, [
    0x10, 0x1D, 0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x05, 0x02, 0x00, 0x3C, 0x0F,
    0x15, 0x00, 0x0C, 0x6D, 0x6F, 0x6F, 0x6E, 0x2D, 0x61, 0x75, 0x74, 0x68, 0x2D,
    0x76, 0x31, 0x00, 0x01, 0x63,
  ])
  match @protocol.decode_connect_authentication_properties(method_frame) {
    Ok((auth_method, data)) => {
      assert_eq(auth_method, Some("moon-auth-v1"))
      assert_eq(data, None)
    }
    Err(e) => abort(e)
  }
  // Method + Data（0x15 在前、0x16 在后）：
  let both_pkt = method_pkt.with_authentication_data([0xAA, 0xBB])
  let both_frame = @protocol.encode_connect_at_level(both_pkt, 5)
  assert_eq(both_frame, [
    0x10, 0x22, 0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x05, 0x02, 0x00, 0x3C, 0x14,
    0x15, 0x00, 0x0C, 0x6D, 0x6F, 0x6F, 0x6E, 0x2D, 0x61, 0x75, 0x74, 0x68, 0x2D,
    0x76, 0x31, 0x16, 0x00, 0x02, 0xAA, 0xBB, 0x00, 0x01, 0x63,
  ])
  match @protocol.decode_connect_authentication_properties(both_frame) {
    Ok((auth_method, data)) => {
      assert_eq(auth_method, Some("moon-auth-v1"))
      assert_eq(data, Some([0xAA, 0xBB]))
    }
    Err(e) => abort(e)
  }
  // 认证属性缺席时解码得到 (None, None)（默认字节不变）
  match
    @protocol.decode_connect_authentication_properties(
      @protocol.encode_connect_at_level(base, 5),
    ) {
    Ok((auth_method, data)) => {
      assert_eq(auth_method, None)
      assert_eq(data, None)
    }
    Err(e) => abort(e)
  }
  // 与既有属性同帧：既有属性（0x17）在前，0x15/0x16 接在其后
  let combined = base
    .with_request_problem_information(0)
    .with_authentication_method("moon-auth-v1")
    .with_authentication_data([0xAA, 0xBB])
  let combined_frame = @protocol.encode_connect_at_level(combined, 5)
  // fixed 2 + proto/level/flags/keep 10 = 12，后面是 Properties Length 0x16 (2+15+5)
  assert_eq(combined_frame[12], 0x16)
  assert_eq(combined_frame[13:15], [0x17, 0x00])
  assert_eq(combined_frame[15], 0x15)
  assert_true(combined_frame.contains(0x16))
  // 3.1.1 默认入口仍与旧字节相同
  assert_eq(
    @protocol.encode_connect_at_level(base, 4),
    @protocol.encode_connect(base),
  )
  // 3.1.1 的 CONNECT 解码认证属性入口明确拒绝
  assert_eq(
    @protocol.decode_connect_authentication_properties(
      @protocol.encode_connect(base),
    ),
    Err("connect authentication properties requires MQTT 5.0 (level 5), got 4"),
  )
}

///|
test "connack auth properties decode roundtrip and missing" {
  // CONNACK 5.0: ackflags 0, reason 0x00, props = method(15) + data(5) = 20 字节
  let props_raw = unwrap_auth_bytes(
    @protocol.encode_auth_properties(
      auth_empty_props()
      .with_authentication_method("moon-auth-v1")
      .with_authentication_data([0x01, 0x02]),
    ),
  )
  let body : Array[Int32] = [0x20, 0x17, 0x00, 0x00, 0x14]
  for b in props_raw {
    body.push(b)
  }
  match @protocol.decode_connack_at_level(body, 5) {
    Ok((connack, props)) => {
      assert_true(is_accepted(connack.return_code))
      assert_eq(props, props_raw)
      match @protocol.decode_connack_authentication_properties(props) {
        Ok((auth_method, data)) => {
          assert_eq(auth_method, Some("moon-auth-v1"))
          assert_eq(data, Some([0x01, 0x02]))
        }
        Err(e) => abort(e)
      }
    }
    Err(e) => abort(e)
  }
  // 认证属性缺席
  match @protocol.decode_connack_authentication_properties([]) {
    Ok((auth_method, data)) => {
      assert_eq(auth_method, None)
      assert_eq(data, None)
    }
    Err(e) => abort(e)
  }
  // 重复 method 精确拒绝
  match
    @protocol.decode_connack_authentication_properties([
      0x15, 0x00, 0x01, 0x61, 0x15, 0x00, 0x01, 0x62,
    ]) {
    Err(msg) => assert_eq(msg, "duplicate authentication method property")
    Ok(_) => abort("duplicate connack method must be rejected")
  }
}
