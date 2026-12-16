///|
/// MQTT 5.0 M5.3 第二段：SUBSCRIBE 订阅选项（No Local / Retain As Published /
/// Retain Handling）白盒。
///
/// 覆盖：选项字节编解码与保留位 / QoS / Retain Handling 非法值；属性式接口的
/// 长度不是 1、重复 id、未知 id、0..2 之外的值精确错误文本；带选项的 5.0
/// SUBSCRIBE 字节；不传选项时与 0.7.3 逐字节一致；RH 0/1/2 与 RAP 客户端判定。

///|
test "subscription options byte round-trips all three flags" {
  let sub = @protocol.Subscription::new("a/b", @protocol.qos1())
    .with_no_local(true)
    .with_retain_as_published(true)
    .with_retain_handling(@protocol.retain_handling2())
  // QoS1 (0x01) | No Local (0x04) | RAP (0x08) | RH=2 << 4 (0x20) = 0x2D
  assert_eq(@protocol.subscription_options_byte(sub), 0x2D)
  match @protocol.decode_subscription_options(0x2D) {
    Ok((qos, no_local, rap, rh)) => {
      assert_eq(qos, @protocol.qos1())
      assert_true(no_local)
      assert_true(rap)
      assert_eq(rh, @protocol.retain_handling2())
    }
    Err(e) => fail(e)
  }
  // 默认选项：只有 QoS 位。
  assert_eq(
    @protocol.subscription_options_byte(
      @protocol.Subscription::new("a/b", @protocol.qos0()),
    ),
    0,
  )
  match @protocol.decode_subscription_options(0x00) {
    Ok((qos, no_local, rap, rh)) => {
      assert_eq(qos, @protocol.qos0())
      assert_false(no_local)
      assert_false(rap)
      assert_eq(rh, @protocol.retain_handling0())
    }
    Err(e) => fail(e)
  }
}

///|
test "subscription options rejects retain handling out of range with exact message" {
  // RH bits = 3 (0x30) + QoS1 (0x01) = 0x31
  match @protocol.decode_subscription_options(0x31) {
    Err(msg) =>
      assert_eq(msg, "retain handling out of range: 3 (expected 0..2)")
    Ok(_) => fail("retain handling 3 must be rejected")
  }
}

///|
test "subscription options rejects reserved bits with exact message" {
  match @protocol.decode_subscription_options(0x41) {
    Err(msg) => assert_eq(msg, "subscribe options reserved bits must be zero")
    Ok(_) => fail("reserved bits must be rejected")
  }
}

///|
test "subscription options rejects qos 3 with exact message" {
  match @protocol.decode_subscription_options(0x03) {
    Err(msg) => assert_eq(msg, "subscribe options bad qos")
    Ok(_) => fail("qos 3 must be rejected")
  }
}

///|
test "subscribe option property rejects value length not 1 with exact message" {
  match @protocol.encode_subscribe_option_property(0x04, []) {
    Err(msg) =>
      assert_eq(msg, "subscribe option 0x04 value must be 1 byte, got 0")
    Ok(_) => fail("empty value must be rejected")
  }
  match @protocol.encode_subscribe_option_property(0x08, [0, 1]) {
    Err(msg) =>
      assert_eq(msg, "subscribe option 0x08 value must be 1 byte, got 2")
    Ok(_) => fail("2-byte value must be rejected")
  }
  match @protocol.decode_subscribe_option_properties([0x04]) {
    Err(msg) =>
      assert_eq(msg, "subscribe option 0x04 value must be 1 byte, got 0")
    Ok(_) => fail("truncated property must be rejected")
  }
}

///|
test "subscribe option property rejects out of range values with exact messages" {
  match @protocol.encode_subscribe_option_property(0x09, [3]) {
    Err(msg) =>
      assert_eq(msg, "retain handling out of range: 3 (expected 0..2)")
    Ok(_) => fail("retain handling 3 must be rejected")
  }
  match @protocol.encode_subscribe_option_property(0x04, [2]) {
    Err(msg) => assert_eq(msg, "subscribe option 0x04 must be 0 or 1, got 2")
    Ok(_) => fail("boolean property value 2 must be rejected")
  }
}

///|
test "subscribe option properties reject duplicate id with exact message" {
  match @protocol.decode_subscribe_option_properties([0x04, 0x01, 0x04, 0x00]) {
    Err(msg) => assert_eq(msg, "duplicate subscribe option 0x04")
    Ok(_) => fail("duplicate 0x04 must be rejected")
  }
  match @protocol.decode_subscribe_option_properties([0x09, 0x00, 0x09, 0x01]) {
    Err(msg) => assert_eq(msg, "duplicate subscribe option 0x09")
    Ok(_) => fail("duplicate 0x09 must be rejected")
  }
}

///|
test "subscribe option properties reject unknown id with exact message" {
  match @protocol.decode_subscribe_option_properties([0x0B, 0x01]) {
    Err(msg) =>
      assert_eq(msg, "unsupported property id 0x0b in subscribe options parser")
    Ok(_) => fail("unknown property 0x0b must be rejected")
  }
  match @protocol.encode_subscribe_option_property(0x0B, [1]) {
    Err(msg) =>
      assert_eq(msg, "unsupported property id 0x0b in subscribe options parser")
    Ok(_) => fail("unknown property 0x0b must be rejected on encode")
  }
}

///|
test "subscribe option properties round-trip all three ids" {
  let raw = match
    @protocol.encode_subscribe_option_properties(
      true,
      true,
      @protocol.retain_handling2(),
    ) {
    Ok(x) => x
    Err(e) => fail(e)
  }
  assert_eq(raw, [0x04, 0x01, 0x08, 0x01, 0x09, 0x02])
  match @protocol.decode_subscribe_option_properties(raw) {
    Ok((no_local, rap, rh)) => {
      assert_true(no_local)
      assert_true(rap)
      assert_eq(rh, @protocol.retain_handling2())
    }
    Err(e) => fail(e)
  }
  let default_raw = match
    @protocol.encode_subscribe_option_properties(
      false,
      false,
      @protocol.retain_handling0(),
    ) {
    Ok(x) => x
    Err(e) => fail(e)
  }
  assert_eq(default_raw, [0x04, 0x00, 0x08, 0x00, 0x09, 0x00])
  match @protocol.decode_subscribe_option_properties(default_raw) {
    Ok((no_local, rap, rh)) => {
      assert_false(no_local)
      assert_false(rap)
      assert_eq(rh, @protocol.retain_handling0())
    }
    Err(e) => fail(e)
  }
}

///|
test "subscribe level 5 carries options byte bits" {
  let sub = @protocol.Subscription::new("a/b", @protocol.qos1())
    .with_no_local(true)
    .with_retain_as_published(true)
    .with_retain_handling(@protocol.retain_handling2())
  let pkt = @protocol.SubscribePacket::new(3, [sub])
  let v5 = @protocol.encode_subscribe_at_level(pkt, 5)
  // pid(2) + props len(1, =0) + topic(2+3) + options(1, =0x2D) → RL=9
  assert_eq(v5, [
    0x82, 0x09, 0x00, 0x03, 0x00, 0x00, 0x03, 0x61, 0x2F, 0x62, 0x2D,
  ])
}

///|
test "subscribe without options keeps 0.7.3 bytes unchanged" {
  let pkt = @protocol.SubscribePacket::new(3, [
    @protocol.Subscription::new("a/b", @protocol.qos1()),
  ])
  let v4 = @protocol.encode_subscribe_at_level(pkt, 4)
  let v5 = @protocol.encode_subscribe_at_level(pkt, 5)
  // 3.1.1 帧与 0.7.3 完全相同。
  assert_eq(v4, [0x82, 0x08, 0x00, 0x03, 0x00, 0x03, 0x61, 0x2F, 0x62, 0x01])
  assert_eq(@protocol.encode_subscribe(pkt), v4)
  // 5.0 默认选项只有 QoS 位，与 0.7.3 的 5.0 帧字节完全相同。
  assert_eq(v5, [
    0x82, 0x09, 0x00, 0x03, 0x00, 0x00, 0x03, 0x61, 0x2F, 0x62, 0x01,
  ])
}

///|
test "retain handling 0 / 1 / 2 decides retained delivery" {
  assert_true(
    @protocol.retain_handling_allows_retained(
      @protocol.retain_handling0(),
      false,
    ),
  )
  assert_true(
    @protocol.retain_handling_allows_retained(
      @protocol.retain_handling0(),
      true,
    ),
  )
  assert_true(
    @protocol.retain_handling_allows_retained(
      @protocol.retain_handling1(),
      false,
    ),
  )
  assert_false(
    @protocol.retain_handling_allows_retained(
      @protocol.retain_handling1(),
      true,
    ),
  )
  assert_false(
    @protocol.retain_handling_allows_retained(
      @protocol.retain_handling2(),
      false,
    ),
  )
  assert_false(
    @protocol.retain_handling_allows_retained(
      @protocol.retain_handling2(),
      true,
    ),
  )
}

///|
test "retain as published controls forwarded retain flag" {
  assert_true(@protocol.retain_flag_on_forward(true, true))
  assert_false(@protocol.retain_flag_on_forward(true, false))
  assert_false(@protocol.retain_flag_on_forward(false, true))
  assert_false(@protocol.retain_flag_on_forward(false, false))
}
