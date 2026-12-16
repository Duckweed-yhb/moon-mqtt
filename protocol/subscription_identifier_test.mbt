///|
/// MQTT 5.0 M5.3 第三段：Subscription Identifier（0x0B）与 reason code 增量白盒。
///
/// 覆盖：0x0B varint 边界与五类非法输入、PUBLISH 多 id 顺序、SUBSCRIBE 带 id
/// 字节、与订阅选项同帧字节、PUBLISH 解码把 id 暴露给上层、reason code 白名单
/// 14 条与未知码保留原始数值（Unknown，不猜名字）。

///|
test "subscription identifier encode boundaries" {
  assert_eq(@protocol.encode_subscription_identifier(1), Ok([0x0B, 0x01]))
  assert_eq(@protocol.encode_subscription_identifier(127), Ok([0x0B, 0x7F]))
  assert_eq(
    @protocol.encode_subscription_identifier(128),
    Ok([0x0B, 0x80, 0x01]),
  )
  assert_eq(
    @protocol.encode_subscription_identifier(16384),
    Ok([0x0B, 0x80, 0x80, 0x01]),
  )
  assert_eq(
    @protocol.encode_subscription_identifier(268435455),
    Ok([0x0B, 0xFF, 0xFF, 0xFF, 0x7F]),
  )
}

///|
test "subscription identifier rejects zero with exact message" {
  match @protocol.encode_subscription_identifier(0) {
    Err(msg) =>
      assert_eq(
        msg, "subscription identifier out of range: 0 (expected 1..268435455)",
      )
    Ok(_) => fail("0 must be rejected")
  }
  match @protocol.decode_subscription_identifier([0x0B, 0x00]) {
    Err(msg) =>
      assert_eq(
        msg, "subscription identifier out of range: 0 (expected 1..268435455)",
      )
    Ok(_) => fail("0 on wire must be rejected")
  }
}

///|
test "subscription identifier rejects out of range with exact message" {
  match @protocol.encode_subscription_identifier(268435456) {
    Err(msg) =>
      assert_eq(
        msg, "subscription identifier out of range: 268435456 (expected 1..268435455)",
      )
    Ok(_) => fail("268435456 must be rejected")
  }
  match
    @protocol.decode_subscription_identifier([
      0x0B, 0x80, 0x80, 0x80, 0x80, 0x01,
    ]) {
    Err(msg) => assert_eq(msg, "subscription identifier varint exceeds 4 bytes")
    Ok(_) => fail("5-byte varint must be rejected")
  }
}

///|
test "subscription identifier rejects non-minimal varint with exact message" {
  match @protocol.decode_subscription_identifier([0x0B, 0x81, 0x00]) {
    Err(msg) =>
      assert_eq(
        msg, "subscription identifier varint not minimal: value 1 encoded in 2 bytes",
      )
    Ok(_) => fail("non-minimal 1 must be rejected")
  }
  match @protocol.decode_subscription_identifier([0x0B, 0x80, 0x80, 0x00]) {
    Err(msg) =>
      assert_eq(
        msg, "subscription identifier varint not minimal: value 0 encoded in 3 bytes",
      )
    Ok(_) => fail("non-minimal 0 must be rejected")
  }
}

///|
test "subscription identifier rejects duplicate property with exact message" {
  match @protocol.decode_subscription_identifier([0x0B, 0x01, 0x0B, 0x02]) {
    Err(msg) => assert_eq(msg, "duplicate subscription identifier property")
    Ok(_) => fail("duplicate 0x0B must be rejected")
  }
}

///|
test "subscription identifier rejects unknown id and truncated varint" {
  match @protocol.decode_subscription_identifier([0x11, 0x01]) {
    Err(msg) =>
      assert_eq(
        msg, "unsupported property id 0x11 in subscription identifier parser",
      )
    Ok(_) => fail("unknown property id must be rejected")
  }
  match @protocol.decode_subscription_identifier([0x0B, 0x80]) {
    Err(msg) => assert_eq(msg, "subscription identifier varint truncated")
    Ok(_) => fail("truncated varint must be rejected")
  }
}

///|
test "publish properties decode preserves multiple subscription identifiers in order" {
  let ids = match
    @protocol.decode_subscription_identifiers([0x0B, 0x07, 0x0B, 0x80, 0x01]) {
    Ok(x) => x
    Err(e) => fail(e)
  }
  assert_eq(ids, [7, 128])
  match @protocol.decode_subscription_identifiers([]) {
    Ok(empty) => assert_eq(empty, [])
    Err(e) => fail(e)
  }
}

///|
test "subscribe packet with identifier encodes exact bytes; default unchanged" {
  let pkt = @protocol.SubscribePacket::new(3, [
    @protocol.Subscription::new("a/b", @protocol.qos1()),
  ]).with_subscription_identifier(7)
  let v5 = @protocol.encode_subscribe_at_level(pkt, 5)
  // pid(2) + props len(1=2) + 0B 07 + topic(2+3) + qos(1) -> RL=11
  assert_eq(v5, [
    0x82, 0x0B, 0x00, 0x03, 0x02, 0x0B, 0x07, 0x00, 0x03, 0x61, 0x2F, 0x62, 0x01,
  ])
  let plain = @protocol.SubscribePacket::new(3, [
    @protocol.Subscription::new("a/b", @protocol.qos1()),
  ])
  assert_eq(@protocol.encode_subscribe_at_level(plain, 5), [
    0x82, 0x09, 0x00, 0x03, 0x00, 0x00, 0x03, 0x61, 0x2F, 0x62, 0x01,
  ])
  assert_eq(@protocol.encode_subscribe_at_level(plain, 4), [
    0x82, 0x08, 0x00, 0x03, 0x00, 0x03, 0x61, 0x2F, 0x62, 0x01,
  ])
}

///|
test "subscribe options and subscription identifier share one 5.0 frame layout" {
  let sub = @protocol.Subscription::new("a/b", @protocol.qos1())
    .with_no_local(true)
    .with_retain_as_published(true)
    .with_retain_handling(@protocol.retain_handling2())
  let pkt = @protocol.SubscribePacket::new(3, [sub]).with_subscription_identifier(
    300,
  )
  let bytes = @protocol.encode_subscribe_at_level(pkt, 5)
  // pid 0003 + props len 03 (0B AC 02) + topic 0003 612F62 + options 2D -> RL=12
  assert_eq(bytes, [
    0x82, 0x0C, 0x00, 0x03, 0x03, 0x0B, 0xAC, 0x02, 0x00, 0x03, 0x61, 0x2F, 0x62,
    0x2D,
  ])
}

///|
test "publish decode exposes subscription identifiers to the upper layer" {
  // topic "t" + props len 2 (0B 07) + payload 68 69 -> RL=8
  let frame = [0x30, 0x08, 0x00, 0x01, 0x74, 0x02, 0x0B, 0x07, 0x68, 0x69]
  match @protocol.decode_publish_at_level(frame, 5) {
    Ok((p, props)) => {
      assert_eq(p.topic, "t")
      assert_eq(p.payload, [0x68, 0x69])
      assert_eq(p.subscription_identifiers, [7])
      assert_eq(props, [0x0B, 0x07])
    }
    Err(e) => fail(e)
  }
  // 未带该属性时为 empty。
  let no_props = [0x30, 0x06, 0x00, 0x01, 0x74, 0x00, 0x68, 0x69]
  match @protocol.decode_publish_at_level(no_props, 5) {
    Ok((p, _)) => assert_eq(p.subscription_identifiers, [])
    Err(e) => fail(e)
  }
}

///|
fn expect_known(
  code : @protocol.ReasonCode,
  raw : Int32,
  expected_name : String,
) -> Unit raise {
  assert_eq(code.raw(), raw)
  assert_false(code.is_unknown())
  match code.known() {
    Some(_) => ()
    None => fail("expected a whitelisted reason code")
  }
  assert_eq(code.name(), Some(expected_name))
}

///|
test "reason code whitelist maps the 14 entries across three contexts" {
  expect_known(@protocol.classify_suback_reason(0x00), 0x00, "Granted QoS 0")
  expect_known(@protocol.classify_suback_reason(0x01), 0x01, "Granted QoS 1")
  expect_known(@protocol.classify_suback_reason(0x02), 0x02, "Granted QoS 2")
  expect_known(
    @protocol.classify_puback_pubrec_reason(0x10),
    0x10,
    "No matching subscribers",
  )
  expect_known(
    @protocol.classify_puback_pubrec_reason(0x80),
    0x80,
    "Unspecified error",
  )
  expect_known(
    @protocol.classify_puback_pubrec_reason(0x83),
    0x83,
    "Implementation specific error",
  )
  expect_known(
    @protocol.classify_puback_pubrec_reason(0x87),
    0x87,
    "Not authorized",
  )
  expect_known(
    @protocol.classify_puback_pubrec_reason(0x97),
    0x97,
    "Quota exceeded",
  )
  expect_known(
    @protocol.classify_disconnect_reason(0x00),
    0x00,
    "Normal disconnection",
  )
  expect_known(
    @protocol.classify_disconnect_reason(0x8B),
    0x8B,
    "Server shutting down",
  )
  expect_known(
    @protocol.classify_disconnect_reason(0x8D),
    0x8D,
    "Keep Alive timeout",
  )
  expect_known(
    @protocol.classify_disconnect_reason(0x93),
    0x93,
    "Receive Maximum exceeded",
  )
  expect_known(
    @protocol.classify_disconnect_reason(0x9C),
    0x9C,
    "Use another server",
  )
  expect_known(@protocol.classify_disconnect_reason(0x9D), 0x9D, "Server moved")
}

///|
test "reason code unknown keeps raw value and is classified Unknown without a name" {
  let codes = [
    @protocol.classify_suback_reason(0x7F),
    @protocol.classify_puback_pubrec_reason(0x99),
    @protocol.classify_disconnect_reason(0x81),
  ]
  let raws = [0x7F, 0x99, 0x81]
  for i in 0..<codes.length() {
    let code = codes[i]
    assert_eq(code.raw(), raws[i])
    assert_true(code.is_unknown())
    match code.known() {
      None => ()
      Some(_) => fail("unknown code must not map to a known enum")
    }
    match code.name() {
      None => ()
      Some(_) => fail("unknown code must not guess a name")
    }
  }
}
