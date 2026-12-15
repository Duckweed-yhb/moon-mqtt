///|
/// M5.1 版本协商 + M5.2 Properties 框架的白盒。
///
/// 重点三件事：
/// 1. Properties Length 的边界（0 / 127 / 128 / 四字节 / 超长 / 截断）；
/// 2. 跳读与透传是「只搬字节」：属性字节原样进出，不解释；
/// 3. level = 4 的每一个入口都与原 3.1.1 编解码逐字节相同。

///|
test "properties length: 0 / 127 / 128 / four-byte boundaries" {
  assert_eq(@protocol.read_properties_length([0x00], 0), Ok((0, 1)))
  assert_eq(@protocol.read_properties_length([0x7F], 0), Ok((127, 1)))
  assert_eq(@protocol.read_properties_length([0x80, 0x01], 0), Ok((128, 2)))
  assert_eq(
    @protocol.read_properties_length([0x80, 0x80, 0x01], 0),
    Ok((16384, 3)),
  )
  // 四字节变长：268435455 是 4 字节能表示的上限。
  assert_eq(
    @protocol.read_properties_length([0xFF, 0xFF, 0xFF, 0x7F], 0),
    Ok((268435455, 4)),
  )
  // 起始偏移不为 0 时按同样规则读。
  assert_eq(
    @protocol.read_properties_length([0xAA, 0x80, 0x01], 1),
    Ok((128, 3)),
  )
}

///|
test "properties length: overlong (5 bytes) and truncated are rejected" {
  // 第五个字节才收尾 → 超过 4 字节上限。
  assert_true(
    match @protocol.read_properties_length([0x80, 0x80, 0x80, 0x80, 0x01], 0) {
      Err(msg) => msg.contains("exceeds 4 bytes")
      Ok(_) => false
    },
  )
  // 空数组 / 起始位置越界 / 续传位之后没有字节 → 截断。
  assert_true(
    match @protocol.read_properties_length([], 0) {
      Err(msg) => msg.contains("truncated")
      Ok(_) => false
    },
  )
  assert_true(
    match @protocol.read_properties_length([0x80], 0) {
      Err(msg) => msg.contains("truncated")
      Ok(_) => false
    },
  )
  assert_true(
    match @protocol.read_properties_length([0x01], 5) {
      Err(msg) => msg.contains("truncated")
      Ok(_) => false
    },
  )
}

///|
test "skip properties returns the raw bytes untouched (passthrough)" {
  // 长度 3 + 3 字节属性 + 一个后续字节（不属于属性段）。
  assert_eq(
    @protocol.skip_properties([0x03, 0x21, 0x00, 0x0A, 0xEE], 0),
    Ok(([0x21, 0x00, 0x0A], 4)),
  )
  // 长度 0：返回空数组，位置前进 1。
  assert_eq(@protocol.skip_properties([0x00], 0), Ok(([], 1)))
  // 两字节长度（128 字节属性段）也能跳过。
  let raw : Array[Int32] = []
  for i in 0..<128 {
    raw.push(i)
  }
  let framed = @protocol.encode_properties(raw)
  assert_eq(framed[:2], [0x80, 0x01])
  assert_eq(@protocol.skip_properties(framed, 0), Ok((raw, 130)))
}

///|
test "skip properties rejects lengths that exceed the available bytes" {
  assert_true(
    match @protocol.skip_properties([0x05, 0x01, 0x02], 0) {
      Err(msg) => msg.contains("exceeds available bytes")
      Ok(_) => false
    },
  )
  // 截断的长度字段同样按 Err 传播。
  assert_true(
    match @protocol.skip_properties([0x80], 0) {
      Err(msg) => msg.contains("truncated")
      Ok(_) => false
    },
  )
}

///|
test "encode_properties wraps length and raw bytes without interpreting them" {
  assert_eq(@protocol.encode_properties_length(0), [0x00])
  assert_eq(@protocol.encode_properties_length(127), [0x7F])
  assert_eq(@protocol.encode_properties_length(128), [0x80, 0x01])
  assert_eq(@protocol.encode_properties([0xAA, 0xBB]), [0x02, 0xAA, 0xBB])
  // 任意字节序列都原样保留，包括 0x00 与 >= 0x80 的值。
  assert_eq(@protocol.encode_properties([0x00, 0x7F, 0x80, 0xFF]), [
    0x04, 0x00, 0x7F, 0x80, 0xFF,
  ])
}

///|
test "connect at level 5 only adds the empty properties length" {
  let pkt = @protocol.ConnectPacket::new("c5")
  let v4 = @protocol.encode_connect_at_level(pkt, @protocol.MQTT_311_LEVEL)
  let v5 = @protocol.encode_connect_at_level(pkt, @protocol.MQTT_5_LEVEL)
  // 3.1.1：0x10 0x0E 00 04 M Q T T 04 02 00 3C 00 02 c 5
  assert_eq(v4, [
    0x10, 0x0E, 0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x04, 0x02, 0x00, 0x3C, 0x00,
    0x02, 0x63, 0x35,
  ])
  // 5.0：级别字节变 05，keep_alive 之后多一个 0x00（Properties Length = 0）。
  assert_eq(v5, [
    0x10, 0x0F, 0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x05, 0x02, 0x00, 0x3C, 0x00,
    0x00, 0x02, 0x63, 0x35,
  ])
  // 5.0 带遗嘱：遗嘱属性段（0x00）在遗嘱主题之前。
  let will_pkt = @protocol.ConnectPacket::new("c5").with_will(
    "w",
    [0x41],
    @protocol.qos1(),
    false,
  )
  let will_v5 = @protocol.encode_connect_at_level(
    will_pkt,
    @protocol.MQTT_5_LEVEL,
  )
  // 末尾 11 字节：client_id 长度前缀 + "c5"、遗嘱属性 0x00、遗嘱主题长度 + 'w'、
  // 遗嘱消息长度 + 0x41。
  let tail_start = will_v5.length() - 11
  assert_eq(will_v5[tail_start:], [
    0x00, 0x02, 0x63, 0x35, 0x00, 0x00, 0x01, 0x77, 0x00, 0x01, 0x41,
  ])
}

///|
test "connack level 4 path is unchanged and returns no properties" {
  match @protocol.decode_connack_at_level([0x20, 0x02, 0x00, 0x00], 4) {
    Ok((connack, props)) => {
      assert_true(is_accepted(connack.return_code))
      assert_false(connack.session_present)
      assert_eq(props, [])
    }
    Err(e) => fail(e)
  }
}

///|
test "connack level 5 decodes reason and passes properties through" {
  // ack flags 0x00, reason 0x00, properties length 3 + [0x22 0x00 0x0A]
  match
    @protocol.decode_connack_at_level(
      [0x20, 0x06, 0x00, 0x00, 0x03, 0x22, 0x00, 0x0A],
      5,
    ) {
    Ok((connack, props)) => {
      assert_true(is_accepted(connack.return_code))
      assert_eq(props, [0x22, 0x00, 0x0A])
    }
    Err(e) => fail(e)
  }
  // 132 = 0x84 Unsupported Protocol Version → UnacceptableProtocolVersion。
  match @protocol.decode_connack_at_level([0x20, 0x03, 0x00, 132, 0x00], 5) {
    Ok((connack, props)) => {
      assert_true(is_unacceptable_version(connack.return_code))
      assert_eq(props, [])
    }
    Err(e) => fail(e)
  }
}

///|
test "connack level 5 rejects unmapped reason codes and truncated properties" {
  assert_true(
    match @protocol.decode_connack_at_level([0x20, 0x03, 0x00, 135, 0x00], 5) {
      Err(msg) => msg.contains("not mapped")
      Ok(_) => false
    },
  )
  // 属性长度声明 5 字节，实际只有 1 字节。
  assert_true(
    match
      @protocol.decode_connack_at_level([0x20, 0x04, 0x00, 0x00, 0x05, 0x22], 5) {
      Err(msg) => msg.contains("exceeds available bytes")
      Ok(_) => false
    },
  )
}

///|
fn is_accepted(code : @protocol.ConnectReturnCode) -> Bool {
  match code {
    @protocol.ConnectReturnCode::ConnectionAccepted => true
    _ => false
  }
}

///|
fn is_unacceptable_version(code : @protocol.ConnectReturnCode) -> Bool {
  match code {
    @protocol.ConnectReturnCode::UnacceptableProtocolVersion => true
    _ => false
  }
}

///|
test "protocol level negotiation follows the connack" {
  let accepted = match @protocol.decode_connack([0x20, 0x02, 0x00, 0x00]) {
    Ok(c) => c
    Err(e) => fail(e)
  }
  let refused = match
    @protocol.decode_connack_at_level([0x20, 0x03, 0x00, 132, 0x00], 5) {
    Ok((c, _)) => c
    Err(e) => fail(e)
  }
  assert_eq(@protocol.negotiate_protocol_level(5, accepted), Ok(5))
  // 5.0 被拒 → 退回 3.1.1
  assert_eq(@protocol.negotiate_protocol_level(5, refused), Ok(4))
  assert_eq(@protocol.negotiate_protocol_level(4, accepted), Ok(4))
  assert_true(
    match @protocol.negotiate_protocol_level(4, refused) {
      Err(msg) => msg.contains("refused MQTT 3.1.1")
      Ok(_) => false
    },
  )
  assert_true(
    match @protocol.negotiate_protocol_level(3, accepted) {
      Err(msg) => msg.contains("unsupported sent protocol level")
      Ok(_) => false
    },
  )
}

///|
test "publish level 5 round-trips with opaque properties and level 4 is unchanged" {
  let pkt = @protocol.PublishPacket::new(
    "t",
    [0x68, 0x69],
    @protocol.qos1(),
    false,
    false,
    7,
  )
  let v4 = @protocol.encode_publish_at_level(pkt, 4)
  assert_eq(v4, @protocol.encode_publish(pkt))
  let v5 = @protocol.encode_publish_at_level(pkt, 5)
  // topic(3) + pid(2) + properties length(1, =0) + payload(2) = 8
  assert_eq(v5, [0x32, 0x08, 0x00, 0x01, 0x74, 0x00, 0x07, 0x00, 0x68, 0x69])
  match @protocol.decode_publish_at_level(v5, 5) {
    Ok((decoded, props)) => {
      assert_eq(decoded.topic, "t")
      assert_eq(decoded.payload, [0x68, 0x69])
      assert_eq(decoded.packet_id, 7)
      assert_eq(props, [])
    }
    Err(e) => fail(e)
  }
  // 带非空属性段：属性字节原样透传，载荷不被污染。
  let with_props = [
    0x32, 0x0A, 0x00, 0x01, 0x74, 0x00, 0x07, 0x02, 0xAA, 0xBB, 0x68, 0x69,
  ]
  match @protocol.decode_publish_at_level(with_props, 5) {
    Ok((decoded, props)) => {
      assert_eq(decoded.payload, [0x68, 0x69])
      assert_eq(props, [0xAA, 0xBB])
    }
    Err(e) => fail(e)
  }
  // 同一个帧走 3.1.1 解码会把属性字节吃进载荷（证明两条路确实分开）。
  match @protocol.decode_publish(with_props) {
    Ok(decoded) => assert_eq(decoded.payload, [0x02, 0xAA, 0xBB, 0x68, 0x69])
    Err(e) => fail(e)
  }
}

///|
test "subscribe/suback level 5 framing and level 4 identity" {
  let pkt = @protocol.SubscribePacket::new(3, [
    @protocol.Subscription::new("a/b", @protocol.qos1()),
  ])
  let v4 = @protocol.encode_subscribe_at_level(pkt, 4)
  assert_eq(v4, @protocol.encode_subscribe(pkt))
  let v5 = @protocol.encode_subscribe_at_level(pkt, 5)
  // pid(2) + properties length(1, =0) + topic(2+3) + qos(1) = 9
  assert_eq(v5, [
    0x82, 0x09, 0x00, 0x03, 0x00, 0x00, 0x03, 0x61, 0x2F, 0x62, 0x01,
  ])
  // SUBACK 5.0：pid + properties length(1) + 1 字节属性(0x55) + code 0x01
  match
    @protocol.decode_suback_at_level(
      [0x90, 0x05, 0x00, 0x03, 0x01, 0x55, 0x01],
      5,
    ) {
    Ok((suback, props)) => {
      assert_eq(suback.packet_id, 3)
      assert_eq(props, [0x55])
      assert_true(suback.all_accepted())
    }
    Err(e) => fail(e)
  }
  // 5.0 的失败原因码（>= 0x80）本层只记作 Failure。
  match
    @protocol.decode_suback_at_level([0x90, 0x04, 0x00, 0x03, 0x00, 135], 5) {
    Ok((suback, _)) => assert_eq(suback.rejected_count(), 1)
    Err(e) => fail(e)
  }
  // 3.1.1 路径不变。
  match @protocol.decode_suback([0x90, 0x04, 0x00, 0x07, 0x01, 0x80]) {
    Ok(suback) => {
      assert_eq(suback.packet_id, 7)
      assert_eq(suback.rejected_count(), 1)
    }
    Err(e) => fail(e)
  }
}

///|
test "puback level 5 accepts omitted or present reason and properties" {
  // level 4 仍是 4 字节形态
  assert_eq(
    @protocol.decode_puback_at_level([0x40, 0x02, 0x00, 0x07], 4),
    Ok((7, 0, [])),
  )
  // RL = 2：省略 reason 与 properties
  assert_eq(
    @protocol.decode_puback_at_level([0x40, 0x02, 0x00, 0x07], 5),
    Ok((7, 0, [])),
  )
  // RL = 3：只带 reason
  assert_eq(
    @protocol.decode_puback_at_level([0x40, 0x03, 0x00, 0x07, 0x10], 5),
    Ok((7, 0x10, [])),
  )
  // reason + properties
  assert_eq(
    @protocol.decode_puback_at_level(
      [0x40, 0x05, 0x00, 0x07, 0x00, 0x01, 0x99],
      5,
    ),
    Ok((7, 0, [0x99])),
  )
  // 截断的属性长度
  assert_true(
    match
      @protocol.decode_puback_at_level([0x40, 0x04, 0x00, 0x07, 0x00, 0x05], 5) {
      Err(_) => true
      Ok(_) => false
    },
  )
}

///|
test "5.0 connack 0x84 decodes to the refusal branch and negotiation falls back to 4" {
  // ack flags 0x00, reason 0x84 (132 Unsupported Protocol Version), properties length 0
  match @protocol.decode_connack_at_level([0x20, 0x03, 0x00, 132, 0x00], 5) {
    Ok((connack, props)) => {
      assert_true(is_unacceptable_version(connack.return_code))
      assert_eq(props, [])
      // 被拒分支 → 判版把 5.0 降回 3.1.1
      assert_eq(@protocol.negotiate_protocol_level(5, connack), Ok(4))
    }
    Err(e) => fail(e)
  }
}

///|
test "sent level 4 with a 0x84 connack is an error, not a fallback" {
  // 同一个 0x84 CONNACK，但客户端本来就发的是级别 4：没有更低版本可退，必须 Err。
  match @protocol.decode_connack_at_level([0x20, 0x03, 0x00, 132, 0x00], 5) {
    Ok((connack, _)) =>
      match @protocol.negotiate_protocol_level(4, connack) {
        Ok(level) => fail("expected Err, got Ok(" + level.to_string() + ")")
        Err(msg) => assert_true(msg.contains("refused MQTT 3.1.1"))
      }
    Err(e) => fail(e)
  }
}
