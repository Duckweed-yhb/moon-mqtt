///|
/// MQTT 5.0 M5.3 第十一段：PUBREC（0x50）/ PUBREL（0x62）/ PUBCOMP（0x70）
/// 编解码白盒。
///
/// 覆盖：默认/非默认编码边界、Reason Code 合法值表与越界/非法值精确错误文本、
/// RL=2/3/属性形态解码、0x1F Reason String（最多一次）与 0x26 User Property
/// （可重复保序）编解码、截断/重复/未知 id/非法 UTF-8/NUL、level = 4 逐字节
/// 不变与拒绝 5.0 字段。

///|
fn unwrap_q2_bytes(r : Result[Array[Int32], String]) -> Array[Int32] {
  match r {
    Ok(v) => v
    Err(e) => abort(e)
  }
}

///|
fn q2_new_props() -> @protocol.Qos2AckProperties {
  @protocol.Qos2AckProperties::new()
}

///|
test "pubrec encode default matches legacy and writes reason plus properties" {
  // 默认（reason 0 + 无属性）与 3.1.1 旧入口逐字节相同
  assert_eq(unwrap_q2_bytes(@protocol.encode_pubrec_v5(7, 0, q2_new_props())), [
    0x50, 0x02, 0x00, 0x07,
  ])
  assert_eq(
    unwrap_q2_bytes(@protocol.encode_pubrec_v5(7, 0, q2_new_props())),
    @protocol.encode_pubrec(7),
  )
  // reason 非 0 且无属性：reason 后写 Property Length = 0
  assert_eq(
    unwrap_q2_bytes(@protocol.encode_pubrec_v5(7, 0x87, q2_new_props())),
    [0x50, 0x04, 0x00, 0x07, 0x87, 0x00],
  )
  // reason 0 + 属性：写 reason 0x00 + 属性段
  let props = q2_new_props().with_reason_string("ok")
  assert_eq(unwrap_q2_bytes(@protocol.encode_pubrec_v5(7, 0, props)), [
    0x50, 0x09, 0x00, 0x07, 0x00, 0x05, 0x1F, 0x00, 0x02, 0x6F, 0x6B,
  ])
}

///|
test "pubrec reason string and user properties roundtrip in order" {
  let props = q2_new_props()
    .with_reason_string("denied")
    .with_user_property("k", "v")
    .with_user_property("k", "v2")
  let frame = unwrap_q2_bytes(@protocol.encode_pubrec_v5(7, 0x87, props))
  assert_eq(frame, [
    0x50, 0x1C, 0x00, 0x07, 0x87, 0x18, 0x1F, 0x00, 0x06, 0x64, 0x65, 0x6E, 0x69,
    0x65, 0x64, 0x26, 0x00, 0x01, 0x6B, 0x00, 0x01, 0x76, 0x26, 0x00, 0x01, 0x6B,
    0x00, 0x02, 0x76, 0x32,
  ])
  match @protocol.decode_pubrec_v5(frame) {
    Ok((pid, reason, decoded)) => {
      assert_eq(pid, 7)
      assert_eq(reason, 0x87)
      assert_eq(decoded.reason_string, Some("denied"))
      assert_eq(decoded.user_properties, [("k", "v"), ("k", "v2")])
    }
    Err(e) => abort(e)
  }
}

///|
test "pubrel and pubcomp encode default and reason 0x92" {
  assert_eq(unwrap_q2_bytes(@protocol.encode_pubrel_v5(5, 0, q2_new_props())), [
    0x62, 0x02, 0x00, 0x05,
  ])
  assert_eq(
    unwrap_q2_bytes(@protocol.encode_pubrel_v5(5, 0, q2_new_props())),
    @protocol.encode_pubrel(5),
  )
  assert_eq(
    unwrap_q2_bytes(@protocol.encode_pubcomp_v5(5, 0, q2_new_props())),
    @protocol.encode_pubcomp(5),
  )
  assert_eq(
    unwrap_q2_bytes(@protocol.encode_pubrel_v5(5, 0x92, q2_new_props())),
    [0x62, 0x04, 0x00, 0x05, 0x92, 0x00],
  )
  assert_eq(
    unwrap_q2_bytes(@protocol.encode_pubcomp_v5(5, 0x92, q2_new_props())),
    [0x70, 0x04, 0x00, 0x05, 0x92, 0x00],
  )
  // PUBCOMP 带 Reason String + User Property 往返
  let props = q2_new_props()
    .with_reason_string("not found")
    .with_user_property("trace", "t1")
  let frame = unwrap_q2_bytes(@protocol.encode_pubcomp_v5(9, 0x92, props))
  match @protocol.decode_pubcomp_v5(frame) {
    Ok((pid, reason, decoded)) => {
      assert_eq(pid, 9)
      assert_eq(reason, 0x92)
      assert_eq(decoded.reason_string, Some("not found"))
      assert_eq(decoded.user_properties, [("trace", "t1")])
    }
    Err(e) => abort(e)
  }
}

///|
test "decode accepts remaining length 2 3 and property length forms" {
  // RL=2：省略 reason 与属性
  match @protocol.decode_pubrec_v5([0x50, 0x02, 0x00, 0x07]) {
    Ok((pid, reason, props)) => {
      assert_eq(pid, 7)
      assert_eq(reason, 0)
      assert_eq(props.reason_string, None)
      assert_eq(props.user_properties, [])
    }
    Err(e) => abort(e)
  }
  // RL=3：只带 reason，没有 Property Length（按空属性处理）
  match @protocol.decode_pubrec_v5([0x50, 0x03, 0x00, 0x07, 0x10]) {
    Ok((pid, reason, props)) => {
      assert_eq(pid, 7)
      assert_eq(reason, 0x10)
      assert_eq(props.reason_string, None)
      assert_eq(props.user_properties, [])
    }
    Err(e) => abort(e)
  }
  // RL=4：reason 0 + Property Length 0
  match @protocol.decode_pubrel_v5([0x62, 0x04, 0x00, 0x07, 0x00, 0x00]) {
    Ok((pid, reason, props)) => {
      assert_eq(pid, 7)
      assert_eq(reason, 0)
      assert_eq(props.reason_string, None)
      assert_eq(props.user_properties, [])
    }
    Err(e) => abort(e)
  }
  // PUBREL RL=3 reason 0x92
  match @protocol.decode_pubrel_v5([0x62, 0x03, 0x00, 0x07, 0x92]) {
    Ok((pid, reason, props)) => {
      assert_eq(pid, 7)
      assert_eq(reason, 0x92)
      assert_eq(props.user_properties, [])
    }
    Err(e) => abort(e)
  }
  // PUBCOMP RL=3 reason 0x92
  match @protocol.decode_pubcomp_v5([0x70, 0x03, 0x00, 0x07, 0x92]) {
    Ok((pid, reason, props)) => {
      assert_eq(pid, 7)
      assert_eq(reason, 0x92)
      assert_eq(props.reason_string, None)
    }
    Err(e) => abort(e)
  }
}

///|
test "reason code validation rejects out of range and invalid values" {
  for
    r in [
      @protocol.validate_pubrec_reason_code(0x00),
      @protocol.validate_pubrec_reason_code(0x10),
      @protocol.validate_pubrec_reason_code(0x80),
      @protocol.validate_pubrec_reason_code(0x83),
      @protocol.validate_pubrec_reason_code(0x87),
      @protocol.validate_pubrec_reason_code(0x90),
      @protocol.validate_pubrec_reason_code(0x91),
      @protocol.validate_pubrec_reason_code(0x97),
      @protocol.validate_pubrec_reason_code(0x99),
      @protocol.validate_pubrel_reason_code(0x00),
      @protocol.validate_pubrel_reason_code(0x92),
      @protocol.validate_pubcomp_reason_code(0x00),
      @protocol.validate_pubcomp_reason_code(0x92),
    ] {
    match r {
      Ok(_) => ()
      Err(e) => abort("valid reason code rejected: " + e)
    }
  }
  match @protocol.validate_pubrec_reason_code(-1) {
    Err(msg) =>
      assert_eq(msg, "pubrec reason code out of range: -1 (expected 0..255)")
    Ok(_) => abort("negative reason code must be rejected")
  }
  match @protocol.validate_pubrec_reason_code(256) {
    Err(msg) =>
      assert_eq(msg, "pubrec reason code out of range: 256 (expected 0..255)")
    Ok(_) => abort("256 must be rejected")
  }
  match @protocol.validate_pubrec_reason_code(0x92) {
    Err(msg) =>
      assert_eq(
        msg, "pubrec reason code invalid: 0x92 (expected 0x00, 0x10, 0x80, 0x83, 0x87, 0x90, 0x91, 0x97 or 0x99)",
      )
    Ok(_) => abort("0x92 is not a PUBREC reason code")
  }
  match @protocol.validate_pubrel_reason_code(0x87) {
    Err(msg) =>
      assert_eq(msg, "pubrel reason code invalid: 0x87 (expected 0x00 or 0x92)")
    Ok(_) => abort("0x87 is not a PUBREL reason code")
  }
  match @protocol.validate_pubcomp_reason_code(0x91) {
    Err(msg) =>
      assert_eq(
        msg, "pubcomp reason code invalid: 0x91 (expected 0x00 or 0x92)",
      )
    Ok(_) => abort("0x91 is not a PUBCOMP reason code")
  }
  match @protocol.encode_pubrec_v5(1, 0x92, q2_new_props()) {
    Err(msg) =>
      assert_eq(
        msg, "pubrec reason code invalid: 0x92 (expected 0x00, 0x10, 0x80, 0x83, 0x87, 0x90, 0x91, 0x97 or 0x99)",
      )
    Ok(_) => abort("encode must reject invalid PUBREC reason")
  }
  match @protocol.encode_pubrel_v5(1, 0x87, q2_new_props()) {
    Err(msg) =>
      assert_eq(msg, "pubrel reason code invalid: 0x87 (expected 0x00 or 0x92)")
    Ok(_) => abort("encode must reject invalid PUBREL reason")
  }
  match @protocol.encode_pubcomp_v5(1, 0x91, q2_new_props()) {
    Err(msg) =>
      assert_eq(
        msg, "pubcomp reason code invalid: 0x91 (expected 0x00 or 0x92)",
      )
    Ok(_) => abort("encode must reject invalid PUBCOMP reason")
  }
}

///|
test "decode rejects malformed frames with exact messages" {
  match @protocol.decode_pubrec_v5([0x50, 0x02, 0x00]) {
    Err(msg) => assert_eq(msg, "pubrec too short")
    Ok(_) => abort("short frame must be rejected")
  }
  match @protocol.decode_pubrec_v5([0x62, 0x02, 0x00, 0x01]) {
    Err(msg) => assert_eq(msg, "pubrec type mismatch")
    Ok(_) => abort("wrong fixed header must be rejected")
  }
  match @protocol.decode_pubrel_v5([0x50, 0x02, 0x00, 0x01]) {
    Err(msg) => assert_eq(msg, "pubrel type mismatch")
    Ok(_) => abort("PUBREL flags/type must be exact 0x62")
  }
  match @protocol.decode_pubcomp_v5([0x70, 0x01, 0x00, 0x01]) {
    Err(msg) => assert_eq(msg, "pubcomp remaining length too small")
    Ok(_) => abort("RL < 2 must be rejected")
  }
  match @protocol.decode_pubrec_v5([0x50, 0x02, 0x00, 0x01, 0x00]) {
    Err(msg) => assert_eq(msg, "pubrec length mismatch")
    Ok(_) => abort("trailing bytes must be rejected")
  }
  match @protocol.decode_pubrec_v5([0x50, 0x02, 0x00, 0x00]) {
    Err(msg) => assert_eq(msg, "packet id must not be zero")
    Ok(_) => abort("zero packet id must be rejected")
  }
  match @protocol.decode_pubrec_v5([0x50, 0x03, 0x00, 0x01, 0x92]) {
    Err(msg) =>
      assert_eq(
        msg, "pubrec reason code invalid: 0x92 (expected 0x00, 0x10, 0x80, 0x83, 0x87, 0x90, 0x91, 0x97 or 0x99)",
      )
    Ok(_) => abort("invalid PUBREC reason must be rejected")
  }
  match @protocol.decode_pubrel_v5([0x62, 0x03, 0x00, 0x01, 0x87]) {
    Err(msg) =>
      assert_eq(msg, "pubrel reason code invalid: 0x87 (expected 0x00 or 0x92)")
    Ok(_) => abort("invalid PUBREL reason must be rejected")
  }
  match @protocol.decode_pubcomp_v5([0x70, 0x03, 0x00, 0x01, 0x91]) {
    Err(msg) =>
      assert_eq(
        msg, "pubcomp reason code invalid: 0x91 (expected 0x00 or 0x92)",
      )
    Ok(_) => abort("invalid PUBCOMP reason must be rejected")
  }
  match @protocol.encode_pubrec_v5(0, 0, q2_new_props()) {
    Err(msg) => assert_eq(msg, "control packet id must be in 1..65535, got 0")
    Ok(_) => abort("pid 0 must be rejected")
  }
  match @protocol.encode_pubrec_v5(65536, 0, q2_new_props()) {
    Err(msg) =>
      assert_eq(msg, "control packet id must be in 1..65535, got 65536")
    Ok(_) => abort("pid 65536 must be rejected")
  }
  match @protocol.encode_pubrec_v5(1, -1, q2_new_props()) {
    Err(msg) =>
      assert_eq(msg, "pubrec reason code out of range: -1 (expected 0..255)")
    Ok(_) => abort("reason -1 must be rejected")
  }
}

///|
test "decode rejects truncated or malformed properties with exact messages" {
  // 属性长度声明超出可用字节
  match @protocol.decode_pubrec_v5([0x50, 0x05, 0x00, 0x07, 0x00, 0x05, 0x1F]) {
    Err(msg) => assert_eq(msg, "properties length exceeds available bytes")
    Ok(_) => abort("truncated properties must be rejected")
  }
  // 属性段没用完剩余长度
  match @protocol.decode_pubrec_v5([0x50, 0x05, 0x00, 0x07, 0x00, 0x00, 0xAA]) {
    Err(msg) =>
      assert_eq(msg, "pubrec properties length does not match remaining length")
    Ok(_) => abort("mismatched properties length must be rejected")
  }
  // Reason String 截断
  match
    @protocol.decode_pubrec_v5([0x50, 0x06, 0x00, 0x07, 0x00, 0x02, 0x1F, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "reason string truncated: need 2 length bytes, got 1")
    Ok(_) => abort("truncated reason string must be rejected")
  }
  // 重复 Reason String
  match
    @protocol.decode_qos2_ack_properties([
      0x1F, 0x00, 0x01, 0x61, 0x1F, 0x00, 0x01, 0x62,
    ]) {
    Err(msg) => assert_eq(msg, "duplicate reason string property")
    Ok(_) => abort("duplicate 0x1F must be rejected")
  }
  // 未知属性 id
  match @protocol.decode_qos2_ack_properties([0x21, 0x00, 0x0A]) {
    Err(msg) =>
      assert_eq(msg, "unsupported property id 0x21 in qos2 ack property parser")
    Ok(_) => abort("unknown property id must be rejected")
  }
  match
    @protocol.decode_reason_string([0x26, 0x00, 0x01, 0x61, 0x00, 0x01, 0x62]) {
    Err(msg) =>
      assert_eq(msg, "unsupported property id 0x26 in reason string parser")
    Ok(_) => abort("unknown id in reason string parser must be rejected")
  }
  // User Property 截断
  match @protocol.decode_qos2_ack_properties([0x26, 0x00, 0x01, 0x61]) {
    Err(msg) =>
      assert_eq(
        msg, "user property value truncated: need 2 length bytes, got 0",
      )
    Ok(_) => abort("truncated user property value must be rejected")
  }
  // 非法 UTF-8 / NUL
  match @protocol.decode_qos2_ack_properties([0x1F, 0x00, 0x01, 0xFF]) {
    Err(msg) => assert_true(msg.contains("reason string invalid UTF-8"))
    Ok(_) => abort("invalid UTF-8 must be rejected")
  }
  match @protocol.decode_qos2_ack_properties([0x1F, 0x00, 0x01, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "reason string invalid UTF-8: utf8 NUL character")
    Ok(_) => abort("NUL in reason string must be rejected")
  }
  match @protocol.encode_reason_string("a\u{0000}b") {
    Err(msg) => assert_eq(msg, "reason string contains NUL")
    Ok(_) => abort("NUL encode must be rejected")
  }
}

///|
test "reason string encode and decode single-property roundtrip" {
  assert_eq(unwrap_q2_bytes(@protocol.encode_reason_string("")), [
    0x1F, 0x00, 0x00,
  ])
  let raw = unwrap_q2_bytes(@protocol.encode_reason_string("ok"))
  assert_eq(raw, [0x1F, 0x00, 0x02, 0x6F, 0x6B])
  match @protocol.decode_reason_string(raw) {
    Ok(Some(s)) => assert_eq(s, "ok")
    Ok(None) => abort("encoded reason string must decode to Some")
    Err(e) => abort(e)
  }
  match @protocol.decode_reason_string([]) {
    Ok(None) => ()
    Ok(Some(_)) => abort("empty properties must decode to None")
    Err(e) => abort(e)
  }
}

///|
test "level 4 path stays byte-identical and rejects 5.0 fields" {
  let empty = q2_new_props()
  assert_eq(
    unwrap_q2_bytes(@protocol.encode_pubrec_at_level(5, 0, empty, 4)),
    @protocol.encode_pubrec(5),
  )
  assert_eq(
    unwrap_q2_bytes(@protocol.encode_pubrel_at_level(5, 0, empty, 4)),
    @protocol.encode_pubrel(5),
  )
  assert_eq(
    unwrap_q2_bytes(@protocol.encode_pubcomp_at_level(5, 0, empty, 4)),
    @protocol.encode_pubcomp(5),
  )
  match @protocol.encode_pubrec_at_level(5, 0x10, empty, 4) {
    Err(msg) =>
      assert_eq(
        msg, "pubrec reason code or properties require MQTT 5.0 level 5",
      )
    Ok(_) => abort("level 4 must reject PUBREC reason code")
  }
  match
    @protocol.encode_pubrel_at_level(5, 0, empty.with_reason_string("x"), 4) {
    Err(msg) =>
      assert_eq(
        msg, "pubrel reason code or properties require MQTT 5.0 level 5",
      )
    Ok(_) => abort("level 4 must reject PUBREL properties")
  }
  match @protocol.encode_pubcomp_at_level(5, 0x92, empty, 4) {
    Err(msg) =>
      assert_eq(
        msg, "pubcomp reason code or properties require MQTT 5.0 level 5",
      )
    Ok(_) => abort("level 4 must reject PUBCOMP reason code")
  }
  match @protocol.decode_pubrec_at_level([0x50, 0x02, 0x00, 0x05], 4) {
    Ok((pid, reason, props)) => {
      assert_eq(pid, 5)
      assert_eq(reason, 0)
      assert_eq(props.reason_string, None)
      assert_eq(props.user_properties, [])
    }
    Err(e) => abort(e)
  }
  // level 4 不接受 5.0 布局的帧
  match
    @protocol.decode_pubrec_at_level(
      unwrap_q2_bytes(@protocol.encode_pubrec_v5(5, 0x87, empty)),
      4,
    ) {
    Err(_) => ()
    Ok(_) => abort("level 4 must reject 5.0 PUBREC frame")
  }
  match @protocol.encode_pubrec_at_level(5, 0, empty, 6) {
    Err(msg) => assert_eq(msg, "unsupported protocol level: 6")
    Ok(_) => abort("unknown level must be rejected")
  }
  match @protocol.decode_pubrel_at_level([0x62, 0x02, 0x00, 0x05], 6) {
    Err(msg) => assert_eq(msg, "unsupported protocol level: 6")
    Ok(_) => abort("unknown level must be rejected")
  }
}
