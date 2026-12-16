///|
/// MQTT 5.0 M5.3 第四段：Will Properties 白名单（0x18 / 0x01 / 0x03 / 0x08 /
/// 0x09 / 0x26）编码、解码与 CONNECT 接线白盒。
///
/// 覆盖：六项属性字节级编码、往返解码、User Property 多条保序、未知属性原样
/// 保留不猜、非法值/截断/非法 UTF-8/非法 topic/重复精确错误文本、CONNECT 5.0
/// 遗嘱属性字节与 `decode_connect_will_properties` 从整帧取回。

///|
test "will properties encode all six whitelisted properties" {
  let props = @protocol.WillProperties::new()
    .with_will_delay_interval(3L)
    .with_payload_format_indicator(1)
    .with_content_type("text/plain")
    .with_response_topic("resp/t")
    .with_correlation_data([0xDE, 0xAD])
    .with_user_property("k", "v")
  let raw = match @protocol.encode_will_properties(props) {
    Ok(r) => r
    Err(e) => fail(e)
  }
  assert_eq(raw, [
    0x18, 0x00, 0x00, 0x00, 0x03, 0x01, 0x01, 0x03, 0x00, 0x0A, 0x74, 0x65, 0x78,
    0x74, 0x2F, 0x70, 0x6C, 0x61, 0x69, 0x6E, 0x08, 0x00, 0x06, 0x72, 0x65, 0x73,
    0x70, 0x2F, 0x74, 0x09, 0x00, 0x02, 0xDE, 0xAD, 0x26, 0x00, 0x01, 0x6B, 0x00,
    0x01, 0x76,
  ])
}

///|
test "will properties decode roundtrip all fields and user property order" {
  let input = [
    0x18, 0x00, 0x00, 0x00, 0x03, 0x01, 0x00, 0x03, 0x00, 0x05, 0x61, 0x2F, 0x62,
    0x63, 0x64, 0x08, 0x00, 0x06, 0x72, 0x65, 0x73, 0x70, 0x2F, 0x74, 0x09, 0x00,
    0x02, 0xDE, 0xAD, 0x26, 0x00, 0x01, 0x61, 0x00, 0x01, 0x31, 0x26, 0x00, 0x01,
    0x62, 0x00, 0x01, 0x32,
  ]
  let props = match @protocol.decode_will_properties(input) {
    Ok(p) => p
    Err(e) => fail(e)
  }
  assert_eq(props.will_delay_interval, Some(3L))
  assert_eq(props.payload_format_indicator, Some(0))
  assert_eq(props.content_type, Some("a/bcd"))
  assert_eq(props.response_topic, Some("resp/t"))
  assert_eq(props.correlation_data, Some([0xDE, 0xAD]))
  assert_eq(props.user_properties.length(), 2)
  assert_eq(props.user_properties[0].0, "a")
  assert_eq(props.user_properties[0].1, "1")
  assert_eq(props.user_properties[1].0, "b")
  assert_eq(props.user_properties[1].1, "2")
  assert_eq(props.unknown_raw, [])
  match @protocol.encode_will_properties(props) {
    Ok(again) => assert_eq(again, input)
    Err(e) => fail(e)
  }
}

///|
test "will properties decode empty input and encode empty properties" {
  let props = match @protocol.decode_will_properties([]) {
    Ok(p) => p
    Err(e) => fail(e)
  }
  assert_eq(props.will_delay_interval, None)
  assert_eq(props.payload_format_indicator, None)
  assert_eq(props.content_type, None)
  assert_eq(props.response_topic, None)
  assert_eq(props.correlation_data, None)
  assert_eq(props.user_properties.length(), 0)
  assert_eq(props.unknown_raw, [])
  assert_eq(
    @protocol.encode_will_properties(@protocol.WillProperties::new()),
    Ok([]),
  )
}

///|
test "will properties preserve unknown ids raw without guessing" {
  // 0x21 是白名单外属性（这里后面跟了任意字节）；解码不猜其长度/语义，
  // 从 0x21 起整段原样收进 unknown_raw，重编码逐字节写回。
  let input = [0x18, 0x00, 0x00, 0x00, 0x03, 0x21, 0x00, 0x0A]
  let props = match @protocol.decode_will_properties(input) {
    Ok(p) => p
    Err(e) => fail(e)
  }
  assert_eq(props.will_delay_interval, Some(3L))
  assert_eq(props.unknown_raw, [0x21, 0x00, 0x0A])
  match @protocol.encode_will_properties(props) {
    Ok(raw) => assert_eq(raw, input)
    Err(e) => fail(e)
  }
  // 未知属性在最前面时整段保留，不向下乱解析。
  let only_unknown = match
    @protocol.decode_will_properties([0x21, 0xFF, 0x00]) {
    Ok(p) => p
    Err(e) => fail(e)
  }
  assert_eq(only_unknown.will_delay_interval, None)
  assert_eq(only_unknown.unknown_raw, [0x21, 0xFF, 0x00])
  assert_eq(
    @protocol.encode_will_properties(
      @protocol.WillProperties::new().with_unknown_raw([0x21, 0xFF, 0x00]),
    ),
    Ok([0x21, 0xFF, 0x00]),
  )
}

///|
test "will delay interval encode range and decode truncated" {
  match
    @protocol.encode_will_properties(
      @protocol.WillProperties::new().with_will_delay_interval(-1L),
    ) {
    Err(msg) =>
      assert_eq(
        msg, "will delay interval out of range: -1 (expected 0..4294967295)",
      )
    Ok(_) => fail("negative will delay must be rejected")
  }
  match
    @protocol.encode_will_properties(
      @protocol.WillProperties::new().with_will_delay_interval(4294967296L),
    ) {
    Err(msg) =>
      assert_eq(
        msg, "will delay interval out of range: 4294967296 (expected 0..4294967295)",
      )
    Ok(_) => fail("out of range will delay must be rejected")
  }
  match
    @protocol.encode_will_properties(
      @protocol.WillProperties::new().with_will_delay_interval(4294967295L),
    ) {
    Ok(raw) => assert_eq(raw, [0x18, 0xFF, 0xFF, 0xFF, 0xFF])
    Err(e) => fail(e)
  }
  match @protocol.decode_will_properties([0x18, 0x00, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "will delay interval truncated: need 4 value bytes, got 2")
    Ok(_) => fail("truncated will delay must be rejected")
  }
}

///|
test "payload format indicator validation and errors" {
  match
    @protocol.encode_will_properties(
      @protocol.WillProperties::new().with_payload_format_indicator(2),
    ) {
    Err(msg) =>
      assert_eq(msg, "payload format indicator out of range: 2 (expected 0..1)")
    Ok(_) => fail("payload format 2 must be rejected")
  }
  match @protocol.decode_will_properties([0x01]) {
    Err(msg) =>
      assert_eq(
        msg, "payload format indicator truncated: need 1 value byte, got 0",
      )
    Ok(_) => fail("missing value must be rejected")
  }
  match @protocol.decode_will_properties([0x01, 0x02]) {
    Err(msg) =>
      assert_eq(msg, "payload format indicator out of range: 2 (expected 0..1)")
    Ok(_) => fail("wire payload format 2 must be rejected")
  }
  assert_eq(
    @protocol.encode_will_properties(
      @protocol.WillProperties::new().with_payload_format_indicator(1),
    ),
    Ok([0x01, 0x01]),
  )
}

///|
test "content type truncation and invalid utf8 errors" {
  match @protocol.decode_will_properties([0x03, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "content type truncated: need 2 length bytes, got 1")
    Ok(_) => fail("truncated length must be rejected")
  }
  match @protocol.decode_will_properties([0x03, 0x00, 0x05, 0x41]) {
    Err(msg) =>
      assert_eq(msg, "content type truncated: need 5 value bytes, got 1")
    Ok(_) => fail("truncated value must be rejected")
  }
  match @protocol.decode_will_properties([0x03, 0x00, 0x01, 0xFF]) {
    Err(msg) =>
      assert_eq(msg, "content type invalid UTF-8: utf8 invalid lead byte")
    Ok(_) => fail("invalid UTF-8 must be rejected")
  }
  // NUL 也不是合法 UTF-8 字符串
  match @protocol.decode_will_properties([0x03, 0x00, 0x01, 0x00]) {
    Err(msg) => assert_eq(msg, "content type invalid UTF-8: utf8 NUL character")
    Ok(_) => fail("NUL content type must be rejected")
  }
}

///|
test "response topic validates topic name on encode and decode" {
  match
    @protocol.encode_will_properties(
      @protocol.WillProperties::new().with_response_topic("resp/+"),
    ) {
    Err(msg) => {
      assert_true(msg.has_prefix("invalid response topic: "))
      assert_true(msg.contains("wildcard"))
    }
    Ok(_) => fail("wildcard response topic must be rejected")
  }
  match
    @protocol.decode_will_properties([
      0x08, 0x00, 0x06, 0x72, 0x65, 0x73, 0x70, 0x2F, 0x23,
    ]) {
    Err(msg) => {
      assert_true(msg.has_prefix("invalid response topic: "))
      assert_true(msg.contains("wildcard"))
    }
    Ok(_) => fail("wildcard response topic on wire must be rejected")
  }
  // 合法 response topic 往返
  let props = match
    @protocol.decode_will_properties([
      0x08, 0x00, 0x06, 0x72, 0x65, 0x73, 0x70, 0x2F, 0x74,
    ]) {
    Ok(p) => p
    Err(e) => fail(e)
  }
  assert_eq(props.response_topic, Some("resp/t"))
}

///|
test "correlation data binary roundtrip and truncation" {
  let props = match
    @protocol.decode_will_properties([0x09, 0x00, 0x03, 0x01, 0x02, 0x03]) {
    Ok(p) => p
    Err(e) => fail(e)
  }
  assert_eq(props.correlation_data, Some([0x01, 0x02, 0x03]))
  match @protocol.decode_will_properties([0x09, 0x00, 0x04, 0x01]) {
    Err(msg) =>
      assert_eq(msg, "correlation data truncated: need 4 value bytes, got 1")
    Ok(_) => fail("truncated correlation data must be rejected")
  }
  match @protocol.decode_will_properties([0x09, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "correlation data truncated: need 2 length bytes, got 1")
    Ok(_) => fail("truncated correlation length must be rejected")
  }
}

///|
test "user property truncation and repeated encoding" {
  match @protocol.decode_will_properties([0x26, 0x00, 0x01, 0x6B]) {
    Err(msg) =>
      assert_eq(
        msg, "user property value truncated: need 2 length bytes, got 0",
      )
    Ok(_) => fail("missing user property value must be rejected")
  }
  match @protocol.decode_will_properties([0x26]) {
    Err(msg) =>
      assert_eq(msg, "user property name truncated: need 2 length bytes, got 0")
    Ok(_) => fail("missing user property name must be rejected")
  }
  let props = @protocol.WillProperties::new()
    .with_user_property("a", "1")
    .with_user_property("b", "2")
  assert_eq(
    @protocol.encode_will_properties(props),
    Ok([
      0x26, 0x00, 0x01, 0x61, 0x00, 0x01, 0x31, 0x26, 0x00, 0x01, 0x62, 0x00, 0x01,
      0x32,
    ]),
  )
}

///|
test "will properties reject duplicates for single-value ids" {
  match @protocol.decode_will_properties([0x18, 0, 0, 0, 1, 0x18, 0, 0, 0, 2]) {
    Err(msg) => assert_eq(msg, "duplicate will delay interval property")
    Ok(_) => fail("duplicate will delay must be rejected")
  }
  match @protocol.decode_will_properties([0x01, 0, 0x01, 1]) {
    Err(msg) => assert_eq(msg, "duplicate payload format indicator property")
    Ok(_) => fail("duplicate payload format must be rejected")
  }
  match
    @protocol.decode_will_properties([
      0x03, 0x00, 0x01, 0x61, 0x03, 0x00, 0x01, 0x62,
    ]) {
    Err(msg) => assert_eq(msg, "duplicate content type property")
    Ok(_) => fail("duplicate content type must be rejected")
  }
  match
    @protocol.decode_will_properties([
      0x08, 0x00, 0x01, 0x61, 0x08, 0x00, 0x01, 0x62,
    ]) {
    Err(msg) => assert_eq(msg, "duplicate response topic property")
    Ok(_) => fail("duplicate response topic must be rejected")
  }
  match @protocol.decode_will_properties([0x09, 0, 0, 0x09, 0x00, 0x00]) {
    Err(msg) => assert_eq(msg, "duplicate correlation data property")
    Ok(_) => fail("duplicate correlation data must be rejected")
  }
}

///|
test "connect 5.0 with will properties encodes exact bytes" {
  let props = @protocol.WillProperties::new().with_will_delay_interval(3L)
  let pkt = @protocol.ConnectPacket::new("wc")
    .with_will("w/t", [0x41], @protocol.qos0(), false)
    .with_will_properties(props)
  let bytes = @protocol.encode_connect_at_level(pkt, @protocol.MQTT_5_LEVEL)
  // 固定头 10 1D；可变头：MQTT 05 06 003C 00；
  // 载荷：client_id "wc"、will props 长度 5 + 18 00000003、will topic "w/t"、payload 41。
  assert_eq(bytes, [
    0x10, 0x1D, 0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x05, 0x06, 0x00, 0x3C, 0x00,
    0x00, 0x02, 0x77, 0x63, 0x05, 0x18, 0x00, 0x00, 0x00, 0x03, 0x00, 0x03, 0x77,
    0x2F, 0x74, 0x00, 0x01, 0x41,
  ])
}

///|
test "decode_connect_will_properties extracts fields from full 5.0 frame" {
  let props = @protocol.WillProperties::new()
    .with_will_delay_interval(3L)
    .with_payload_format_indicator(1)
    .with_content_type("text/plain")
    .with_response_topic("resp/t")
    .with_correlation_data([0xCA, 0xFE])
    .with_user_property("source", "moon-mqtt")
  let pkt = @protocol.ConnectPacket::new("will-full")
    .with_will("w/t", [0x41], @protocol.qos0(), false)
    .with_will_properties(props)
  let bytes = @protocol.encode_connect_at_level(pkt, @protocol.MQTT_5_LEVEL)
  let decoded = match @protocol.decode_connect_will_properties(bytes) {
    Ok(p) => p
    Err(e) => fail(e)
  }
  assert_eq(decoded.will_delay_interval, Some(3L))
  assert_eq(decoded.payload_format_indicator, Some(1))
  assert_eq(decoded.content_type, Some("text/plain"))
  assert_eq(decoded.response_topic, Some("resp/t"))
  assert_eq(decoded.correlation_data, Some([0xCA, 0xFE]))
  assert_eq(decoded.user_properties[0].0, "source")
  assert_eq(decoded.user_properties[0].1, "moon-mqtt")
  assert_eq(decoded.unknown_raw, [])
}

///|
test "connect session expiry + will properties both encoded and decoded" {
  let props = @protocol.WillProperties::new().with_will_delay_interval(3L)
  let pkt = @protocol.ConnectPacket::new("we")
    .with_will("w/e", [0x42], @protocol.qos0(), false)
    .with_will_properties(props)
  let bytes = match @protocol.encode_connect_v5_with_session_expiry(pkt, 60L) {
    Ok(b) => b
    Err(e) => fail(e)
  }
  // CONNECT 可变头属性段含 0x11 60，随后 client_id "we" 之后是遗嘱属性段 0x18 3。
  assert_eq(bytes[12], 0x05)
  assert_eq(bytes[13:18], [0x11, 0x00, 0x00, 0x00, 0x3C])
  assert_eq(bytes[18:24], [0x00, 0x02, 0x77, 0x65, 0x05, 0x18])
  let decoded = match @protocol.decode_connect_will_properties(bytes) {
    Ok(p) => p
    Err(e) => fail(e)
  }
  assert_eq(decoded.will_delay_interval, Some(3L))
}

///|
test "decode_connect_will_properties rejects 3.1.1 and no-will frames" {
  let will_pkt = @protocol.ConnectPacket::new("w4").with_will(
    "w/t",
    [0x41],
    @protocol.qos0(),
    false,
  )
  let v4 = @protocol.encode_connect_at_level(will_pkt, @protocol.MQTT_311_LEVEL)
  match @protocol.decode_connect_will_properties(v4) {
    Err(msg) =>
      assert_eq(
        msg, "connect will properties require MQTT 5.0 (level 5), got 4",
      )
    Ok(_) => fail("3.1.1 CONNECT must be rejected")
  }
  let no_will = @protocol.encode_connect_at_level(
    @protocol.ConnectPacket::new("n4"),
    @protocol.MQTT_5_LEVEL,
  )
  match @protocol.decode_connect_will_properties(no_will) {
    Err(msg) => assert_eq(msg, "connect has no will flag")
    Ok(_) => fail("CONNECT without will must be rejected")
  }
}

///|
test "connect 5.0 without will properties still emits empty will properties" {
  let pkt = @protocol.ConnectPacket::new("c5").with_will(
    "w",
    [0x41],
    @protocol.qos1(),
    false,
  )
  let v5 = @protocol.encode_connect_at_level(pkt, @protocol.MQTT_5_LEVEL)
  let tail_start = v5.length() - 11
  assert_eq(v5[tail_start:], [
    0x00, 0x02, 0x63, 0x35, 0x00, 0x00, 0x01, 0x77, 0x00, 0x01, 0x41,
  ])
}
