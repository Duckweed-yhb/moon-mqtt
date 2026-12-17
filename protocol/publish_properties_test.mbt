///|
/// MQTT 5.0 M5.3 第七段：PUBLISH 属性 Payload Format Indicator（0x01）、
/// Content Type（0x03）、User Property（0x26）白盒。
///
/// 覆盖：0x01 0/1 边界、非 0/1 拒绝、截断/重复/未知 id；0x03 UTF-8 编解码、空串、
/// 截断/非法 UTF-8/NUL/重复/未知 id；0x26 键值对编码、可重复保序、40 条顺序保持、
/// 截断/非法 UTF-8/NUL/未知 id；PUBLISH 5.0 带三项属性的完整字节与往返；
/// 0x01+0x02+0x03+0x08+0x09+0x0B+0x26 任意同帧解码；默认 3.1.1/5.0 字节不变；
/// with_packet_id/with_dup 保留新字段。

///|
fn unwrap_pubprop_bytes(r : Result[Array[Int32], String]) -> Array[Int32] {
  match r {
    Ok(v) => v
    Err(e) => abort(e)
  }
}

///|
fn append_pubprop_bytes(dst : Array[Int32], src : Array[Int32]) -> Unit {
  for b in src {
    dst.push(b)
  }
}

///|
fn make_pubprop_publish_frame(
  props : Array[Int32],
  payload : Array[Int32],
) -> Array[Int32] {
  if props.length() >= 128 {
    abort("test frame helper only supports one-byte property length")
  }
  let body : Array[Int32] = [0x00, 0x01, 0x74]
  body.push(props.length())
  append_pubprop_bytes(body, props)
  append_pubprop_bytes(body, payload)
  let out : Array[Int32] = [0x30, body.length()]
  append_pubprop_bytes(out, body)
  out
}

///|
test "payload format indicator encode boundaries" {
  assert_eq(
    unwrap_pubprop_bytes(@protocol.encode_payload_format_indicator(0)),
    [0x01, 0x00],
  )
  assert_eq(
    unwrap_pubprop_bytes(@protocol.encode_payload_format_indicator(1)),
    [0x01, 0x01],
  )
  match @protocol.encode_payload_format_indicator(-1) {
    Err(msg) =>
      assert_eq(
        msg, "payload format indicator out of range: -1 (expected 0..1)",
      )
    Ok(_) => abort("value -1 must be rejected")
  }
  match @protocol.encode_payload_format_indicator(2) {
    Err(msg) =>
      assert_eq(msg, "payload format indicator out of range: 2 (expected 0..1)")
    Ok(_) => abort("value 2 must be rejected")
  }
  match @protocol.encode_payload_format_indicator(255) {
    Err(msg) =>
      assert_eq(
        msg, "payload format indicator out of range: 255 (expected 0..1)",
      )
    Ok(_) => abort("value 255 must be rejected")
  }
}

///|
test "payload format indicator decode roundtrip and absent" {
  match @protocol.decode_payload_format_indicator([]) {
    Ok(None) => ()
    Ok(Some(_)) => abort("empty properties must decode to None")
    Err(e) => abort(e)
  }
  for v in [0, 1] {
    let raw = unwrap_pubprop_bytes(@protocol.encode_payload_format_indicator(v))
    match @protocol.decode_payload_format_indicator(raw) {
      Ok(Some(decoded)) => assert_eq(decoded, v)
      Ok(None) => abort("encoded property must decode to Some")
      Err(e) => abort(e)
    }
  }
}

///|
test "payload format indicator decode rejects malformed" {
  match @protocol.decode_payload_format_indicator([0x01]) {
    Err(msg) =>
      assert_eq(
        msg, "payload format indicator truncated: need 1 value byte, got 0",
      )
    Ok(_) => abort("missing value byte must be rejected")
  }
  match @protocol.decode_payload_format_indicator([0x01, 0x02]) {
    Err(msg) =>
      assert_eq(msg, "payload format indicator out of range: 2 (expected 0..1)")
    Ok(_) => abort("value 2 must be rejected")
  }
  match @protocol.decode_payload_format_indicator([0x01, 0x01, 0x01, 0x00]) {
    Err(msg) => assert_eq(msg, "duplicate payload format indicator property")
    Ok(_) => abort("duplicate 0x01 must be rejected")
  }
  match @protocol.decode_payload_format_indicator([0x03, 0x00, 0x00]) {
    Err(msg) =>
      assert_eq(
        msg, "unsupported property id 0x03 in payload format indicator parser",
      )
    Ok(_) => abort("unknown property id must be rejected")
  }
}

///|
test "content type encode and decode roundtrip" {
  assert_eq(unwrap_pubprop_bytes(@protocol.encode_content_type("ok")), [
    0x03, 0x00, 0x02, 0x6F, 0x6B,
  ])
  assert_eq(unwrap_pubprop_bytes(@protocol.encode_content_type("")), [
    0x03, 0x00, 0x00,
  ])
  let values = [
    "application/json;charset=utf-8", "text/plain", "", "内容类型",
  ]
  for v in values {
    let raw = unwrap_pubprop_bytes(@protocol.encode_content_type(v))
    match @protocol.decode_content_type(raw) {
      Ok(Some(decoded)) => assert_eq(decoded, v)
      Ok(None) => abort("encoded property must decode to Some")
      Err(e) => abort(e)
    }
  }
  match @protocol.decode_content_type([]) {
    Ok(None) => ()
    Ok(Some(_)) => abort("empty properties must decode to None")
    Err(e) => abort(e)
  }
  match @protocol.encode_content_type("a\u{0000}b") {
    Err(msg) => assert_eq(msg, "content type contains NUL")
    Ok(_) => abort("NUL must be rejected")
  }
}

///|
test "content type decode rejects malformed with exact messages" {
  match @protocol.decode_content_type([0x03, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "content type truncated: need 2 length bytes, got 1")
    Ok(_) => abort("truncated length must be rejected")
  }
  match @protocol.decode_content_type([0x03, 0x00, 0x05, 0x41]) {
    Err(msg) =>
      assert_eq(msg, "content type truncated: need 5 value bytes, got 1")
    Ok(_) => abort("truncated value must be rejected")
  }
  match @protocol.decode_content_type([0x03, 0x00, 0x01, 0xFF]) {
    Err(msg) => assert_true(msg.has_prefix("content type invalid UTF-8: "))
    Ok(_) => abort("invalid UTF-8 must be rejected")
  }
  match @protocol.decode_content_type([0x03, 0x00, 0x01, 0x00]) {
    Err(msg) => assert_eq(msg, "content type invalid UTF-8: utf8 NUL character")
    Ok(_) => abort("NUL must be rejected")
  }
  match
    @protocol.decode_content_type([
      0x03, 0x00, 0x01, 0x41, 0x03, 0x00, 0x01, 0x42,
    ]) {
    Err(msg) => assert_eq(msg, "duplicate content type property")
    Ok(_) => abort("duplicate 0x03 must be rejected")
  }
  match @protocol.decode_content_type([0x01, 0x01]) {
    Err(msg) =>
      assert_eq(msg, "unsupported property id 0x01 in content type parser")
    Ok(_) => abort("unknown property id must be rejected")
  }
}

///|
test "user property encode and decode boundaries" {
  assert_eq(unwrap_pubprop_bytes(@protocol.encode_user_property("a", "1")), [
    0x26, 0x00, 0x01, 0x61, 0x00, 0x01, 0x31,
  ])
  assert_eq(unwrap_pubprop_bytes(@protocol.encode_user_property("", "")), [
    0x26, 0x00, 0x00, 0x00, 0x00,
  ])
  let pairs : Array[(String, String)] = [
    ("trace-id", "abc-123"),
    ("trace-id", "second"),
    ("空", "值"),
    ("", ""),
  ]
  for pair in pairs {
    let raw = unwrap_pubprop_bytes(
      @protocol.encode_user_property(pair.0, pair.1),
    )
    match @protocol.decode_user_properties(raw) {
      Ok(decoded) =>
        if decoded.length() == 1 &&
          decoded[0].0 == pair.0 &&
          decoded[0].1 == pair.1 {
          ()
        } else {
          abort("single user property roundtrip mismatch")
        }
      Err(e) => abort(e)
    }
  }
  match @protocol.decode_user_properties([]) {
    Ok(decoded) => assert_eq(decoded.length(), 0)
    Err(e) => abort(e)
  }
  match @protocol.encode_user_property("a\u{0000}b", "v") {
    Err(msg) => assert_eq(msg, "user property name contains NUL")
    Ok(_) => abort("NUL name must be rejected")
  }
  match @protocol.encode_user_property("n", "a\u{0000}b") {
    Err(msg) => assert_eq(msg, "user property value contains NUL")
    Ok(_) => abort("NUL value must be rejected")
  }
}

///|
test "user property decode rejects malformed and keeps repeat order" {
  let raw : Array[Int32] = []
  append_pubprop_bytes(
    raw,
    unwrap_pubprop_bytes(@protocol.encode_user_property("k", "1")),
  )
  append_pubprop_bytes(
    raw,
    unwrap_pubprop_bytes(@protocol.encode_user_property("k", "2")),
  )
  append_pubprop_bytes(
    raw,
    unwrap_pubprop_bytes(@protocol.encode_user_property("z", "3")),
  )
  match @protocol.decode_user_properties(raw) {
    Ok(decoded) => {
      assert_eq(decoded.length(), 3)
      assert_eq(decoded[0], ("k", "1"))
      assert_eq(decoded[1], ("k", "2"))
      assert_eq(decoded[2], ("z", "3"))
    }
    Err(e) => abort(e)
  }
  match @protocol.decode_user_properties([0x26, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "user property name truncated: need 2 length bytes, got 1")
    Ok(_) => abort("truncated name length must be rejected")
  }
  match @protocol.decode_user_properties([0x26, 0x00, 0x01, 0x61, 0x00]) {
    Err(msg) =>
      assert_eq(
        msg, "user property value truncated: need 2 length bytes, got 1",
      )
    Ok(_) => abort("truncated value length must be rejected")
  }
  match
    @protocol.decode_user_properties([0x26, 0x00, 0x01, 0x61, 0x00, 0x05, 0x31]) {
    Err(msg) =>
      assert_eq(msg, "user property value truncated: need 5 value bytes, got 1")
    Ok(_) => abort("truncated value bytes must be rejected")
  }
  match
    @protocol.decode_user_properties([0x26, 0x00, 0x01, 0x61, 0x00, 0x01, 0xFF]) {
    Err(msg) =>
      assert_true(msg.has_prefix("user property value invalid UTF-8: "))
    Ok(_) => abort("invalid UTF-8 must be rejected")
  }
  match @protocol.decode_user_properties([0x03, 0x00, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "unsupported property id 0x03 in user property parser")
    Ok(_) => abort("unknown property id must be rejected")
  }
}

///|
test "many user properties preserve exact order in PUBLISH roundtrip" {
  let mut pkt = @protocol.PublishPacket::new(
    "t",
    [0x01],
    @protocol.qos0(),
    false,
    false,
    0,
  )
  let expected : Array[(String, String)] = []
  for i in 0..<40 {
    let name = if i % 3 == 0 { "dup" } else { "k" + i.to_string() }
    let value = "v" + i.to_string()
    pkt = pkt.with_user_property(name, value)
    expected.push((name, value))
  }
  let bytes = @protocol.encode_publish_at_level(pkt, 5)
  match @protocol.decode_publish_at_level(bytes, 5) {
    Ok((p, props)) => {
      assert_eq(p.user_properties.length(), 40)
      for i in 0..<40 {
        assert_eq(p.user_properties[i], expected[i])
      }
      match @protocol.decode_user_properties(props) {
        Ok(decoded) => {
          assert_eq(decoded.length(), 40)
          for i in 0..<40 {
            assert_eq(decoded[i], expected[i])
          }
        }
        Err(e) => abort(e)
      }
    }
    Err(e) => abort(e)
  }
}

///|
test "publish level 5 encodes new properties bytes and roundtrip" {
  let pkt = @protocol.PublishPacket::new(
      "t",
      [0x68, 0x69],
      @protocol.qos0(),
      false,
      false,
      0,
    )
    .with_payload_format_indicator(1)
    .with_content_type("text/plain")
    .with_user_property("a", "1")
  let bytes = @protocol.encode_publish_at_level(pkt, 5)
  // topic(3) + props len(1=22) + 01 01(2) + 03 000A text/plain(13) + 26 0001 a 0001 1(7) + payload(2) -> RL=1+1+22+2=28? topic 3+1+22+2=28
  assert_eq(bytes, [
    0x30, 0x1C, 0x00, 0x01, 0x74, 0x16, 0x01, 0x01, 0x03, 0x00, 0x0A, 0x74, 0x65,
    0x78, 0x74, 0x2F, 0x70, 0x6C, 0x61, 0x69, 0x6E, 0x26, 0x00, 0x01, 0x61, 0x00,
    0x01, 0x31, 0x68, 0x69,
  ])
  match @protocol.decode_publish_at_level(bytes, 5) {
    Ok((p, props)) => {
      assert_eq(p.payload_format_indicator, Some(1))
      assert_eq(p.content_type, Some("text/plain"))
      assert_eq(p.user_properties, [("a", "1")])
      assert_eq(props.length(), 22)
      assert_eq(props[0], 0x01)
      assert_eq(props[2], 0x03)
      assert_eq(props[15], 0x26)
    }
    Err(e) => abort(e)
  }
}

///|
test "publish level 5 decodes all seven known properties in one frame" {
  let props : Array[Int32] = []
  // 故意交错顺序，验证任意同帧与 User Property 保序
  append_pubprop_bytes(
    props,
    unwrap_pubprop_bytes(@protocol.encode_user_property("u1", "v1")),
  )
  append_pubprop_bytes(
    props,
    unwrap_pubprop_bytes(@protocol.encode_payload_format_indicator(1)),
  )
  append_pubprop_bytes(
    props,
    unwrap_pubprop_bytes(@protocol.encode_content_type("text/plain")),
  )
  append_pubprop_bytes(
    props,
    unwrap_pubprop_bytes(@protocol.encode_subscription_identifier(7)),
  )
  append_pubprop_bytes(props, @protocol.encode_message_expiry_interval(120U))
  append_pubprop_bytes(
    props,
    unwrap_pubprop_bytes(@protocol.encode_correlation_data([0xCA, 0xFE])),
  )
  append_pubprop_bytes(
    props,
    unwrap_pubprop_bytes(@protocol.encode_response_topic("reply/1")),
  )
  append_pubprop_bytes(
    props,
    unwrap_pubprop_bytes(@protocol.encode_user_property("u1", "v2")),
  )
  let frame = make_pubprop_publish_frame(props, [0x68, 0x69])
  match @protocol.decode_publish_at_level(frame, 5) {
    Ok((p, raw)) => {
      assert_eq(p.payload_format_indicator, Some(1))
      assert_eq(p.message_expiry_interval, 120U)
      assert_eq(p.content_type, Some("text/plain"))
      assert_eq(p.subscription_identifiers, [7])
      assert_eq(p.response_topic, Some("reply/1"))
      assert_eq(p.correlation_data, Some([0xCA, 0xFE]))
      assert_eq(p.user_properties, [("u1", "v1"), ("u1", "v2")])
      assert_eq(raw.length(), props.length())
      assert_eq(p.payload, [0x68, 0x69])
    }
    Err(e) => abort(e)
  }
}

///|
test "publish decode rejects duplicate and malformed new properties" {
  // duplicate 0x01
  let dup_pfi : Array[Int32] = []
  append_pubprop_bytes(
    dup_pfi,
    unwrap_pubprop_bytes(@protocol.encode_payload_format_indicator(1)),
  )
  append_pubprop_bytes(
    dup_pfi,
    unwrap_pubprop_bytes(@protocol.encode_payload_format_indicator(0)),
  )
  match
    @protocol.decode_publish_at_level(
      make_pubprop_publish_frame(dup_pfi, [0x68, 0x69]),
      5,
    ) {
    Err(msg) => assert_eq(msg, "duplicate payload format indicator property")
    Ok(_) => abort("duplicate 0x01 must be rejected")
  }
  // duplicate 0x03
  let dup_ct : Array[Int32] = []
  append_pubprop_bytes(
    dup_ct,
    unwrap_pubprop_bytes(@protocol.encode_content_type("a")),
  )
  append_pubprop_bytes(
    dup_ct,
    unwrap_pubprop_bytes(@protocol.encode_content_type("b")),
  )
  match
    @protocol.decode_publish_at_level(
      make_pubprop_publish_frame(dup_ct, [0x68, 0x69]),
      5,
    ) {
    Err(msg) => assert_eq(msg, "duplicate content type property")
    Ok(_) => abort("duplicate 0x03 must be rejected")
  }
  // 0x01 value 2
  match
    @protocol.decode_publish_at_level(
      make_pubprop_publish_frame([0x01, 0x02], [0x68, 0x69]),
      5,
    ) {
    Err(msg) =>
      assert_eq(msg, "payload format indicator out of range: 2 (expected 0..1)")
    Ok(_) => abort("0x01=2 must be rejected")
  }
  // content type invalid UTF-8
  match
    @protocol.decode_publish_at_level(
      make_pubprop_publish_frame([0x03, 0x00, 0x01, 0xFF], [0x68, 0x69]),
      5,
    ) {
    Err(msg) => assert_true(msg.has_prefix("content type invalid UTF-8: "))
    Ok(_) => abort("invalid UTF-8 content type must be rejected")
  }
  // user property truncated value
  match
    @protocol.decode_publish_at_level(
      make_pubprop_publish_frame([0x26, 0x00, 0x01, 0x61, 0x00, 0x05, 0x31], [
        0x68, 0x69,
      ]),
      5,
    ) {
    Err(msg) =>
      assert_eq(msg, "user property value truncated: need 5 value bytes, got 1")
    Ok(_) => abort("truncated user property value must be rejected")
  }
}

///|
test "publish defaults and absent decode stay unchanged" {
  let base = @protocol.PublishPacket::new(
    "t",
    [0x68, 0x69],
    @protocol.qos1(),
    false,
    false,
    7,
  )
  assert_eq(@protocol.encode_publish_at_level(base, 5), [
    0x32, 0x08, 0x00, 0x01, 0x74, 0x00, 0x07, 0x00, 0x68, 0x69,
  ])
  assert_eq(
    @protocol.encode_publish_at_level(base, 4),
    @protocol.encode_publish(base),
  )
  match
    @protocol.decode_publish_at_level(
      @protocol.encode_publish_at_level(base, 5),
      5,
    ) {
    Ok((p, props)) => {
      assert_eq(p.payload_format_indicator, None)
      assert_eq(p.content_type, None)
      assert_eq(p.user_properties.length(), 0)
      assert_eq(p.response_topic, None)
      assert_eq(p.correlation_data, None)
      assert_eq(props.length(), 0)
    }
    Err(e) => abort(e)
  }
}

///|
test "with_packet_id and with_dup preserve new publish properties" {
  let pkt = @protocol.PublishPacket::new(
      "t",
      [0x01],
      @protocol.qos1(),
      false,
      false,
      0,
    )
    .with_payload_format_indicator(0)
    .with_content_type("application/octet-stream")
    .with_user_property("k1", "v1")
    .with_user_property("k2", "v2")
  let with_id = pkt.with_packet_id(9)
  assert_eq(with_id.packet_id, 9)
  assert_eq(with_id.payload_format_indicator, Some(0))
  assert_eq(with_id.content_type, Some("application/octet-stream"))
  assert_eq(with_id.user_properties, [("k1", "v1"), ("k2", "v2")])
  let with_dup = with_id.with_dup(true)
  assert_true(with_dup.dup)
  assert_eq(with_dup.payload_format_indicator, Some(0))
  assert_eq(with_dup.content_type, Some("application/octet-stream"))
  assert_eq(with_dup.user_properties, [("k1", "v1"), ("k2", "v2")])
}
