///|
/// MQTT 5.0 M5.3 第五段：Message Expiry Interval（PUBLISH 侧 0x02）白盒。
///
/// 覆盖：0x02 编码边界（0/1/大端/0xFFFFFFFF）、往返解码与缺席、截断/重复/未知 id
/// 精确错误文本、PUBLISH 5.0 编码字节与默认不变、接收暴露属性值、0x02+0x0B 同帧、
/// 过期/未过期两条本地投递判定与缺失属性默认不过期、with_packet_id/with_dup 保留。

///|
test "message expiry encode boundaries" {
  assert_eq(@protocol.encode_message_expiry_interval(0U), [
    0x02, 0x00, 0x00, 0x00, 0x00,
  ])
  assert_eq(@protocol.encode_message_expiry_interval(1U), [
    0x02, 0x00, 0x00, 0x00, 0x01,
  ])
  assert_eq(@protocol.encode_message_expiry_interval(120U), [
    0x02, 0x00, 0x00, 0x00, 0x78,
  ])
  assert_eq(@protocol.encode_message_expiry_interval(0x01020304U), [
    0x02, 0x01, 0x02, 0x03, 0x04,
  ])
  assert_eq(@protocol.encode_message_expiry_interval(4294967295U), [
    0x02, 0xFF, 0xFF, 0xFF, 0xFF,
  ])
}

///|
test "message expiry decode roundtrip and absent" {
  match @protocol.decode_message_expiry_interval([]) {
    Ok(None) => ()
    Ok(Some(_)) => abort("empty properties must decode to None")
    Err(e) => abort(e)
  }
  let values : Array[UInt32] = [0U, 1U, 120U, 0x01020304U, 4294967295U]
  for v in values {
    let raw = @protocol.encode_message_expiry_interval(v)
    match @protocol.decode_message_expiry_interval(raw) {
      Ok(Some(decoded)) => assert_eq(decoded, v)
      Ok(None) => abort("encoded property must decode to Some")
      Err(e) => abort(e)
    }
  }
}

///|
test "message expiry decode rejects truncated with exact message" {
  match @protocol.decode_message_expiry_interval([0x02]) {
    Err(msg) =>
      assert_eq(
        msg, "message expiry interval truncated: need 4 value bytes, got 0",
      )
    Ok(_) => abort("0 value bytes must be rejected")
  }
  match @protocol.decode_message_expiry_interval([0x02, 0x00]) {
    Err(msg) =>
      assert_eq(
        msg, "message expiry interval truncated: need 4 value bytes, got 1",
      )
    Ok(_) => abort("1 value byte must be rejected")
  }
  match @protocol.decode_message_expiry_interval([0x02, 0x01, 0x02, 0x03]) {
    Err(msg) =>
      assert_eq(
        msg, "message expiry interval truncated: need 4 value bytes, got 3",
      )
    Ok(_) => abort("3 value bytes must be rejected")
  }
}

///|
test "message expiry decode rejects duplicate and unknown id" {
  match
    @protocol.decode_message_expiry_interval([
      0x02, 0, 0, 0, 1, 0x02, 0, 0, 0, 2,
    ]) {
    Err(msg) => assert_eq(msg, "duplicate message expiry interval property")
    Ok(_) => abort("duplicate 0x02 must be rejected")
  }
  match @protocol.decode_message_expiry_interval([0x11, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "unsupported property id 0x11 in message expiry parser")
    Ok(_) => abort("unknown property id must be rejected")
  }
}

///|
test "publish level 5 encodes message expiry property bytes" {
  let pkt = @protocol.PublishPacket::new(
    "t",
    [0x68, 0x69],
    @protocol.qos0(),
    false,
    false,
    0,
  ).with_message_expiry_interval(120U)
  let bytes = @protocol.encode_publish_at_level(pkt, 5)
  // topic(3) + props len(1=5) + 0x02 00000078(5) + payload(2) -> RL=11
  assert_eq(bytes, [
    0x30, 0x0B, 0x00, 0x01, 0x74, 0x05, 0x02, 0x00, 0x00, 0x00, 0x78, 0x68, 0x69,
  ])
}

///|
test "publish default and zero message expiry keep empty properties" {
  let base = @protocol.PublishPacket::new(
    "t",
    [0x68, 0x69],
    @protocol.qos1(),
    false,
    false,
    7,
  )
  let zero = base.with_message_expiry_interval(0U)
  // level 5 默认仍 Properties Length=0（与 0.7.6 逐字节相同），level 4 也逐字节相同
  assert_eq(@protocol.encode_publish_at_level(base, 5), [
    0x32, 0x08, 0x00, 0x01, 0x74, 0x00, 0x07, 0x00, 0x68, 0x69,
  ])
  assert_eq(@protocol.encode_publish_at_level(zero, 5), [
    0x32, 0x08, 0x00, 0x01, 0x74, 0x00, 0x07, 0x00, 0x68, 0x69,
  ])
  assert_eq(
    @protocol.encode_publish_at_level(base, 4),
    @protocol.encode_publish(base),
  )
}

///|
test "publish decode exposes message expiry interval" {
  let frame = [
    0x30, 0x0B, 0x00, 0x01, 0x74, 0x05, 0x02, 0x00, 0x00, 0x00, 0x78, 0x68, 0x69,
  ]
  match @protocol.decode_publish_at_level(frame, 5) {
    Ok((p, props)) => {
      assert_eq(p.topic, "t")
      assert_eq(p.payload, [0x68, 0x69])
      assert_eq(p.message_expiry_interval, 120U)
      assert_eq(props, [0x02, 0x00, 0x00, 0x00, 0x78])
    }
    Err(e) => abort(e)
  }
  // 属性缺失：默认 0（不过期）
  let absent = [0x30, 0x06, 0x00, 0x01, 0x74, 0x00, 0x68, 0x69]
  match @protocol.decode_publish_at_level(absent, 5) {
    Ok((p, _)) => assert_eq(p.message_expiry_interval, 0U)
    Err(e) => abort(e)
  }
  // 不透明属性段保持 M5.2 原样透传
  let raw_props = [
    0x32, 0x0A, 0x00, 0x01, 0x74, 0x00, 0x07, 0x02, 0xAA, 0xBB, 0x68, 0x69,
  ]
  match @protocol.decode_publish_at_level(raw_props, 5) {
    Ok((p, props)) => {
      assert_eq(p.payload, [0x68, 0x69])
      assert_eq(props, [0xAA, 0xBB])
      assert_eq(p.message_expiry_interval, 0U)
      assert_eq(p.subscription_identifiers, [])
    }
    Err(e) => abort(e)
  }
}

///|
test "publish decode exposes expiry and subscription identifiers together" {
  // topic "t" + props len 7 (02 00000005 0B 07) + payload "hi" -> RL=13
  let frame = [
    0x30, 0x0D, 0x00, 0x01, 0x74, 0x07, 0x02, 0x00, 0x00, 0x00, 0x05, 0x0B, 0x07,
    0x68, 0x69,
  ]
  match @protocol.decode_publish_at_level(frame, 5) {
    Ok((p, props)) => {
      assert_eq(p.message_expiry_interval, 5U)
      assert_eq(p.subscription_identifiers, [7])
      assert_eq(props, [0x02, 0x00, 0x00, 0x00, 0x05, 0x0B, 0x07])
      assert_eq(p.payload, [0x68, 0x69])
    }
    Err(e) => abort(e)
  }
}

///|
test "publish decode rejects malformed message expiry properties" {
  // props len 10: 02 00000001 02 00000002（重复）
  let dup = [
    0x30, 0x10, 0x00, 0x01, 0x74, 0x0A, 0x02, 0x00, 0x00, 0x00, 0x01, 0x02, 0x00,
    0x00, 0x00, 0x02, 0x68, 0x69,
  ]
  match @protocol.decode_publish_at_level(dup, 5) {
    Err(msg) => assert_eq(msg, "duplicate message expiry interval property")
    Ok(_) => abort("duplicate message expiry must be rejected")
  }
  // props len 3: [02 00 00]（截断 got 2）
  let trunc = [0x30, 0x09, 0x00, 0x01, 0x74, 0x03, 0x02, 0x00, 0x00, 0x68, 0x69]
  match @protocol.decode_publish_at_level(trunc, 5) {
    Err(msg) =>
      assert_eq(
        msg, "message expiry interval truncated: need 4 value bytes, got 2",
      )
    Ok(_) => abort("truncated message expiry must be rejected")
  }
}

///|
test "expiry delivery decision covers expired, live and absent" {
  // 过期：等待时间 >= 剩余寿命
  assert_true(@protocol.message_expiry_expired(5U, 4U) == false)
  assert_true(@protocol.message_expiry_expired(5U, 5U))
  assert_true(@protocol.message_expiry_expired(5U, 6U))
  // 0 表示不过期
  assert_true(@protocol.message_expiry_expired(0U, 4294967295U) == false)
  let pkt = @protocol.PublishPacket::new(
    "t",
    [0x01],
    @protocol.qos0(),
    false,
    false,
    0,
  ).with_message_expiry_interval(5U)
  assert_false(pkt.is_expired(4U))
  assert_eq(pkt.message_expiry_drop_reason(4U), None)
  assert_true(pkt.is_expired(5U))
  assert_eq(
    pkt.message_expiry_drop_reason(5U),
    Some("message expiry interval elapsed"),
  )
  // 属性缺失默认不过期：任意长等待都投递
  let no_expiry = @protocol.PublishPacket::new(
    "t",
    [0x01],
    @protocol.qos0(),
    false,
    false,
    0,
  )
  assert_false(no_expiry.is_expired(4294967295U))
  assert_eq(no_expiry.message_expiry_drop_reason(4294967295U), None)
}

///|
test "with_packet_id and with_dup preserve message expiry interval" {
  let pkt = @protocol.PublishPacket::new(
    "t",
    [0x01],
    @protocol.qos1(),
    false,
    false,
    0,
  ).with_message_expiry_interval(77U)
  let with_id = pkt.with_packet_id(9)
  assert_eq(with_id.message_expiry_interval, 77U)
  assert_eq(with_id.packet_id, 9)
  let with_dup = with_id.with_dup(true)
  assert_eq(with_dup.message_expiry_interval, 77U)
  assert_true(with_dup.dup)
}
