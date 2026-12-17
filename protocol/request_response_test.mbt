///|
/// MQTT 5.0 M5.3 第六段：Request Response Information（0x19）、Response
/// Information（0x1A）、Response Topic（0x08）、Correlation Data（0x09）白盒。
///
/// 覆盖：四个属性的编码边界与往返、截断/重复/越界/非法 UTF-8/NUL/通配符/未知
/// id 的精确错误文本、CONNECT 5.0 带 0x19 的完整字节与默认不变、与 0x11 同帧、
/// CONNACK props 的 0x1A 解码、PUBLISH 5.0 带 0x08/0x09 的字节与往返、
/// 0x02+0x08+0x09+0x0B 同帧、with_packet_id/with_dup 保留字段。

///|
fn unwrap_bytes(r : Result[Array[Int32], String]) -> Array[Int32] {
  match r {
    Ok(v) => v
    Err(e) => abort(e)
  }
}

///|
test "request response information encode boundaries" {
  assert_eq(unwrap_bytes(@protocol.encode_request_response_information(0)), [
    0x19, 0x00,
  ])
  assert_eq(unwrap_bytes(@protocol.encode_request_response_information(1)), [
    0x19, 0x01,
  ])
  match @protocol.encode_request_response_information(2) {
    Err(msg) =>
      assert_eq(
        msg, "request response information out of range: 2 (expected 0..1)",
      )
    Ok(_) => abort("value 2 must be rejected")
  }
  match @protocol.encode_request_response_information(-1) {
    Err(msg) =>
      assert_eq(
        msg, "request response information out of range: -1 (expected 0..1)",
      )
    Ok(_) => abort("value -1 must be rejected")
  }
}

///|
test "request response information decode roundtrip and absent" {
  match @protocol.decode_request_response_information([]) {
    Ok(None) => ()
    Ok(Some(_)) => abort("empty properties must decode to None")
    Err(e) => abort(e)
  }
  for v in [0, 1] {
    let raw = unwrap_bytes(@protocol.encode_request_response_information(v))
    match @protocol.decode_request_response_information(raw) {
      Ok(Some(decoded)) => assert_eq(decoded, v)
      Ok(None) => abort("encoded property must decode to Some")
      Err(e) => abort(e)
    }
  }
}

///|
test "request response information decode rejects truncated duplicate and unknown" {
  match @protocol.decode_request_response_information([0x19]) {
    Err(msg) =>
      assert_eq(
        msg, "request response information truncated: need 1 value byte, got 0",
      )
    Ok(_) => abort("missing value byte must be rejected")
  }
  match
    @protocol.decode_request_response_information([0x19, 0x00, 0x19, 0x01]) {
    Err(msg) =>
      assert_eq(msg, "duplicate request response information property")
    Ok(_) => abort("duplicate 0x19 must be rejected")
  }
  match @protocol.decode_request_response_information([0x19, 0x02]) {
    Err(msg) =>
      assert_eq(
        msg, "request response information out of range: 2 (expected 0..1)",
      )
    Ok(_) => abort("out of range value must be rejected")
  }
  match @protocol.decode_request_response_information([0x11, 0x00]) {
    Err(msg) =>
      assert_eq(
        msg, "unsupported property id 0x11 in request response information parser",
      )
    Ok(_) => abort("unknown property id must be rejected")
  }
}

///|
test "response information encode and decode roundtrip" {
  assert_eq(unwrap_bytes(@protocol.encode_response_information("ok")), [
    0x1A, 0x00, 0x02, 0x6F, 0x6B,
  ])
  let empty = unwrap_bytes(@protocol.encode_response_information(""))
  assert_eq(empty, [0x1A, 0x00, 0x00])
  match @protocol.decode_response_information(empty) {
    Ok(Some("")) => ()
    Ok(_) => abort("empty response information must roundtrip")
    Err(e) => abort(e)
  }
  let values = ["mqtt5/response/1", "ok", ""]
  for v in values {
    let raw = unwrap_bytes(@protocol.encode_response_information(v))
    match @protocol.decode_response_information(raw) {
      Ok(Some(decoded)) => assert_eq(decoded, v)
      Ok(None) => abort("encoded property must decode to Some")
      Err(e) => abort(e)
    }
  }
  match @protocol.decode_response_information([]) {
    Ok(None) => ()
    Ok(Some(_)) => abort("empty properties must decode to None")
    Err(e) => abort(e)
  }
  match @protocol.encode_response_information("a\u{0000}b") {
    Err(msg) => assert_eq(msg, "response information contains NUL")
    Ok(_) => abort("NUL must be rejected")
  }
}

///|
test "response information decode rejects malformed with exact messages" {
  match @protocol.decode_response_information([0x1A, 0x00]) {
    Err(msg) =>
      assert_eq(
        msg, "response information truncated: need 2 length bytes, got 1",
      )
    Ok(_) => abort("truncated length must be rejected")
  }
  match @protocol.decode_response_information([0x1A, 0x00, 0x05, 0x41]) {
    Err(msg) =>
      assert_eq(
        msg, "response information truncated: need 5 value bytes, got 1",
      )
    Ok(_) => abort("truncated value must be rejected")
  }
  match @protocol.decode_response_information([0x1A, 0x00, 0x01, 0xFF]) {
    Err(msg) =>
      assert_true(msg.has_prefix("response information invalid UTF-8: "))
    Ok(_) => abort("invalid UTF-8 must be rejected")
  }
  match @protocol.decode_response_information([0x1A, 0x00, 0x01, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "response information invalid UTF-8: utf8 NUL character")
    Ok(_) => abort("NUL must be rejected")
  }
  match
    @protocol.decode_response_information([
      0x1A, 0x00, 0x01, 0x41, 0x1A, 0x00, 0x01, 0x42,
    ]) {
    Err(msg) => assert_eq(msg, "duplicate response information property")
    Ok(_) => abort("duplicate 0x1A must be rejected")
  }
  match @protocol.decode_response_information([0x1C, 0x00]) {
    Err(msg) =>
      assert_eq(
        msg, "unsupported property id 0x1c in response information parser",
      )
    Ok(_) => abort("unknown property id must be rejected")
  }
}

///|
test "response topic encode boundaries and roundtrip" {
  assert_eq(unwrap_bytes(@protocol.encode_response_topic("reply/1")), [
    0x08, 0x00, 0x07, 0x72, 0x65, 0x70, 0x6C, 0x79, 0x2F, 0x31,
  ])
  for v in ["reply/1", "moon/mqtt5/reqresp/reply/1"] {
    let raw = unwrap_bytes(@protocol.encode_response_topic(v))
    match @protocol.decode_response_topic(raw) {
      Ok(Some(decoded)) => assert_eq(decoded, v)
      Ok(None) => abort("encoded property must decode to Some")
      Err(e) => abort(e)
    }
  }
  match @protocol.decode_response_topic([]) {
    Ok(None) => ()
    Ok(Some(_)) => abort("empty properties must decode to None")
    Err(e) => abort(e)
  }
  for bad in ["reply/+", "reply/#", ""] {
    match @protocol.encode_response_topic(bad) {
      Err(msg) => assert_true(msg.has_prefix("invalid response topic: "))
      Ok(_) => abort("invalid response topic must be rejected: " + bad)
    }
  }
  match @protocol.encode_response_topic("reply/\u{0000}1") {
    Err(msg) => assert_eq(msg, "response topic contains NUL")
    Ok(_) => abort("NUL response topic must be rejected")
  }
  match @protocol.encode_response_topic("reply/+") {
    Err(msg) =>
      assert_eq(
        msg, "invalid response topic: publish topic must not contain wildcards",
      )
    Ok(_) => abort("wildcard response topic must be rejected")
  }
}

///|
test "response topic decode rejects malformed with exact messages" {
  match @protocol.decode_response_topic([0x08, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "response topic truncated: need 2 length bytes, got 1")
    Ok(_) => abort("truncated length must be rejected")
  }
  match @protocol.decode_response_topic([0x08, 0x00, 0x03, 0x61]) {
    Err(msg) =>
      assert_eq(msg, "response topic truncated: need 3 value bytes, got 1")
    Ok(_) => abort("truncated value must be rejected")
  }
  match @protocol.decode_response_topic([0x08, 0x00, 0x01, 0xFF]) {
    Err(msg) => assert_true(msg.has_prefix("response topic invalid UTF-8: "))
    Ok(_) => abort("invalid UTF-8 must be rejected")
  }
  match @protocol.decode_response_topic([0x08, 0x00, 0x01, 0x2B]) {
    Err(msg) =>
      assert_eq(
        msg, "invalid response topic: publish topic must not contain wildcards",
      )
    Ok(_) => abort("wildcard + must be rejected")
  }
  match @protocol.decode_response_topic([0x08, 0x00, 0x01, 0x23]) {
    Err(msg) =>
      assert_eq(
        msg, "invalid response topic: publish topic must not contain wildcards",
      )
    Ok(_) => abort("wildcard # must be rejected")
  }
  match
    @protocol.decode_response_topic([
      0x08, 0x00, 0x01, 0x61, 0x08, 0x00, 0x01, 0x62,
    ]) {
    Err(msg) => assert_eq(msg, "duplicate response topic property")
    Ok(_) => abort("duplicate 0x08 must be rejected")
  }
  match @protocol.decode_response_topic([0x09, 0x00, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "unsupported property id 0x09 in response topic parser")
    Ok(_) => abort("unknown property id must be rejected")
  }
}

///|
test "correlation data encode and decode boundaries" {
  assert_eq(
    unwrap_bytes(@protocol.encode_correlation_data([0xCA, 0xFE, 0x01, 0x02])),
    [0x09, 0x00, 0x04, 0xCA, 0xFE, 0x01, 0x02],
  )
  assert_eq(unwrap_bytes(@protocol.encode_correlation_data([])), [
    0x09, 0x00, 0x00,
  ])
  for v in [[], [0x00], [0xCA, 0xFE, 0x01, 0x02], [0xFF, 0x00, 0x7F]] {
    let raw = unwrap_bytes(@protocol.encode_correlation_data(v))
    match @protocol.decode_correlation_data(raw) {
      Ok(Some(decoded)) => assert_eq(decoded, v)
      Ok(None) => abort("encoded property must decode to Some")
      Err(e) => abort(e)
    }
  }
  match @protocol.decode_correlation_data([]) {
    Ok(None) => ()
    Ok(Some(_)) => abort("empty properties must decode to None")
    Err(e) => abort(e)
  }
  match @protocol.encode_correlation_data([0x100]) {
    Err(msg) => assert_true(msg.has_prefix("invalid correlation data: "))
    Ok(_) => abort("out of byte range must be rejected")
  }
}

///|
test "correlation data decode rejects malformed with exact messages" {
  match @protocol.decode_correlation_data([0x09, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "correlation data truncated: need 2 length bytes, got 1")
    Ok(_) => abort("truncated length must be rejected")
  }
  match @protocol.decode_correlation_data([0x09, 0x00, 0x04, 0x01]) {
    Err(msg) =>
      assert_eq(msg, "correlation data truncated: need 4 value bytes, got 1")
    Ok(_) => abort("truncated value must be rejected")
  }
  match
    @protocol.decode_correlation_data([
      0x09, 0x00, 0x01, 0x01, 0x09, 0x00, 0x01, 0x02,
    ]) {
    Err(msg) => assert_eq(msg, "duplicate correlation data property")
    Ok(_) => abort("duplicate 0x09 must be rejected")
  }
  match @protocol.decode_correlation_data([0x08, 0x00, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "unsupported property id 0x08 in correlation data parser")
    Ok(_) => abort("unknown property id must be rejected")
  }
}

///|
test "connect level 5 encodes request response information and default stays unchanged" {
  let base = @protocol.ConnectPacket::new("c")
  // 默认 level 5：Properties Length=0（与 0.7.7 逐字节相同）
  assert_eq(@protocol.encode_connect_at_level(base, 5), [
    0x10, 0x0E, 0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x05, 0x02, 0x00, 0x3C, 0x00,
    0x00, 0x01, 0x63,
  ])
  // level 4 与 encode_connect 逐字节相同
  assert_eq(
    @protocol.encode_connect_at_level(base, 4),
    @protocol.encode_connect(base),
  )
  // 带 0x19=1：Properties Length=2，属性 0x19 0x01
  let with_req = base.with_request_response_information(1)
  let bytes = @protocol.encode_connect_at_level(with_req, 5)
  assert_eq(bytes, [
    0x10, 0x10, 0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x05, 0x02, 0x00, 0x3C, 0x02,
    0x19, 0x01, 0x00, 0x01, 0x63,
  ])
  match @protocol.decode_connect_request_response_information(bytes) {
    Ok(Some(v)) => assert_eq(v, 1)
    Ok(None) => abort("0x19 present must decode to Some")
    Err(e) => abort(e)
  }
  match
    @protocol.decode_connect_request_response_information(
      @protocol.encode_connect_at_level(base, 5),
    ) {
    Ok(None) => ()
    Ok(Some(_)) => abort("absent 0x19 must decode to None")
    Err(e) => abort(e)
  }
  match
    @protocol.decode_connect_request_response_information(
      @protocol.encode_connect(base),
    ) {
    Err(msg) =>
      assert_eq(
        msg, "connect request response information requires MQTT 5.0 (level 5), got 4",
      )
    Ok(_) => abort("3.1.1 CONNECT must be rejected")
  }
}

///|
test "connect v5 combines session expiry and request response information" {
  let pkt = @protocol.ConnectPacket::new("c").with_request_response_information(
    1,
  )
  let bytes = unwrap_bytes(
    @protocol.encode_connect_v5_with_session_expiry(pkt, 60L),
  )
  // proto(6)+level+flags+keepalive=10 → 可变头起点 12；props len=7；
  // 0x11 4字节(5) 在前，0x19 0x01(2) 在后。
  assert_eq(bytes[12], 0x07)
  assert_eq(bytes[13], 0x11)
  assert_eq(bytes[14], 0x00)
  assert_eq(bytes[15], 0x00)
  assert_eq(bytes[16], 0x00)
  assert_eq(bytes[17], 0x3C)
  assert_eq(bytes[18], 0x19)
  assert_eq(bytes[19], 0x01)
  // 同帧属性段完整字节：0x11 在前、0x19 在后
  let props : Array[Int32] = []
  for i in 13..<20 {
    props.push(bytes[i])
  }
  assert_eq(props, [0x11, 0x00, 0x00, 0x00, 0x3C, 0x19, 0x01])
  match @protocol.decode_request_response_information([0x19, 0x01]) {
    Ok(Some(v)) => assert_eq(v, 1)
    Ok(None) => abort("0x19 present must decode to Some")
    Err(e) => abort(e)
  }
}

///|
test "connack level 5 exposes response information" {
  // props: 0x1A + 2字节长(10) + "mqtt5/resp" = 13 字节；RL=1+1+1+13=16
  let frame = [
    0x20, 0x10, 0x00, 0x00, 0x0D, 0x1A, 0x00, 0x0A, 0x6D, 0x71, 0x74, 0x74, 0x35,
    0x2F, 0x72, 0x65, 0x73, 0x70,
  ]
  match @protocol.decode_connack_at_level(frame, 5) {
    Err(e) => abort(e)
    Ok((connack, props)) => {
      match connack.return_code {
        @protocol.ConnectReturnCode::ConnectionAccepted => ()
        _ => abort("connack must be accepted")
      }
      assert_eq(props[0], 0x1A)
      match @protocol.decode_response_information(props) {
        Ok(Some(v)) => assert_eq(v, "mqtt5/resp")
        Ok(None) => abort("0x1A present must decode to Some")
        Err(e) => abort(e)
      }
    }
  }
  // 无属性的 CONNACK：props 为空 → None
  match @protocol.decode_connack_at_level([0x20, 0x03, 0x00, 0x00, 0x00], 5) {
    Err(e) => abort(e)
    Ok((_, props)) =>
      match @protocol.decode_response_information(props) {
        Ok(None) => ()
        Ok(Some(_)) => abort("absent 0x1A must decode to None")
        Err(e) => abort(e)
      }
  }
}

///|
test "publish level 5 encodes response topic and correlation data bytes" {
  let pkt = @protocol.PublishPacket::new(
      "t",
      [0x68, 0x69],
      @protocol.qos0(),
      false,
      false,
      0,
    )
    .with_response_topic("r")
    .with_correlation_data([0xCA, 0xFE])
  let bytes = @protocol.encode_publish_at_level(pkt, 5)
  // topic(3) + props len(1=9) + 08 0001 72(4) + 09 0002 CAFE(5) + payload(2) -> RL=15
  assert_eq(bytes, [
    0x30, 0x0F, 0x00, 0x01, 0x74, 0x09, 0x08, 0x00, 0x01, 0x72, 0x09, 0x00, 0x02,
    0xCA, 0xFE, 0x68, 0x69,
  ])
  match @protocol.decode_publish_at_level(bytes, 5) {
    Ok((p, props)) => {
      assert_eq(p.topic, "t")
      assert_eq(p.payload, [0x68, 0x69])
      assert_eq(p.response_topic, Some("r"))
      assert_eq(p.correlation_data, Some([0xCA, 0xFE]))
      assert_eq(p.message_expiry_interval, 0U)
      assert_eq(p.subscription_identifiers, [])
      assert_eq(props, [0x08, 0x00, 0x01, 0x72, 0x09, 0x00, 0x02, 0xCA, 0xFE])
    }
    Err(e) => abort(e)
  }
}

///|
test "publish level 5 roundtrips expiry response topic correlation data together" {
  let pkt = @protocol.PublishPacket::new(
      "t",
      [0x68, 0x69],
      @protocol.qos1(),
      false,
      false,
      7,
    )
    .with_message_expiry_interval(120U)
    .with_response_topic("moon/mqtt5/reqresp/reply/1")
    .with_correlation_data([0xCA, 0xFE, 0x01, 0x02])
  let bytes = @protocol.encode_publish_at_level(pkt, 5)
  match @protocol.decode_publish_at_level(bytes, 5) {
    Ok((p, props)) => {
      assert_eq(p.packet_id, 7)
      assert_eq(p.message_expiry_interval, 120U)
      assert_eq(p.response_topic, Some("moon/mqtt5/reqresp/reply/1"))
      assert_eq(p.correlation_data, Some([0xCA, 0xFE, 0x01, 0x02]))
      assert_eq(props[0], 0x02)
      assert_eq(props[5], 0x08)
      assert_eq(props.length(), 41)
      let rt_raw : Array[Int32] = []
      for i in 5..<34 {
        rt_raw.push(props[i])
      }
      match @protocol.decode_response_topic(rt_raw) {
        Ok(Some(t)) => assert_eq(t, "moon/mqtt5/reqresp/reply/1")
        Ok(None) => abort("0x08 present must decode to Some")
        Err(e) => abort(e)
      }
      let cd_raw : Array[Int32] = []
      for i in 34..<props.length() {
        cd_raw.push(props[i])
      }
      match @protocol.decode_correlation_data(cd_raw) {
        Ok(Some(v)) => assert_eq(v, [0xCA, 0xFE, 0x01, 0x02])
        Ok(None) => abort("0x09 present must decode to Some")
        Err(e) => abort(e)
      }
    }
    Err(e) => abort(e)
  }
}

///|
test "publish level 5 decodes 02 08 09 0b in one frame" {
  // topic "t" + props len 22:
  // 02 00000078(5) + 08 0007 "reply/1"(10) + 09 0002 CAFE(5) + 0B 07(2)
  // payload "hi"(2) -> RL=3+1+22+2=28 (0x1C)
  let frame = [
    0x30, 0x1C, 0x00, 0x01, 0x74, 0x16, 0x02, 0x00, 0x00, 0x00, 0x78, 0x08, 0x00,
    0x07, 0x72, 0x65, 0x70, 0x6C, 0x79, 0x2F, 0x31, 0x09, 0x00, 0x02, 0xCA, 0xFE,
    0x0B, 0x07, 0x68, 0x69,
  ]
  match @protocol.decode_publish_at_level(frame, 5) {
    Ok((p, props)) => {
      assert_eq(p.message_expiry_interval, 120U)
      assert_eq(p.subscription_identifiers, [7])
      assert_eq(p.response_topic, Some("reply/1"))
      assert_eq(p.correlation_data, Some([0xCA, 0xFE]))
      assert_eq(p.payload, [0x68, 0x69])
      assert_eq(props.length(), 22)
    }
    Err(e) => abort(e)
  }
}

///|
test "publish default level 4 and 5 bytes unchanged" {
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
  // 未知首位属性仍保持 M5.2 透传
  let raw_props = [
    0x32, 0x0A, 0x00, 0x01, 0x74, 0x00, 0x07, 0x02, 0xAA, 0xBB, 0x68, 0x69,
  ]
  match @protocol.decode_publish_at_level(raw_props, 5) {
    Ok((p, props)) => {
      assert_eq(p.response_topic, None)
      assert_eq(p.correlation_data, None)
      assert_eq(props, [0xAA, 0xBB])
    }
    Err(e) => abort(e)
  }
}

///|
test "publish decode rejects malformed response topic and correlation data" {
  // props: 08 0001 2B（通配符 +）→ props len 4；RL=3+1+4+2=10
  let wildcard = [
    0x30, 0x0A, 0x00, 0x01, 0x74, 0x04, 0x08, 0x00, 0x01, 0x2B, 0x68, 0x69,
  ]
  match @protocol.decode_publish_at_level(wildcard, 5) {
    Err(msg) =>
      assert_eq(
        msg, "invalid response topic: publish topic must not contain wildcards",
      )
    Ok(_) => abort("wildcard response topic must be rejected")
  }
  // props: 08 0001 61 两次 → props len 8；RL=3+1+8+2=14
  let dup_topic = [
    0x30, 0x0E, 0x00, 0x01, 0x74, 0x08, 0x08, 0x00, 0x01, 0x61, 0x08, 0x00, 0x01,
    0x62, 0x68, 0x69,
  ]
  match @protocol.decode_publish_at_level(dup_topic, 5) {
    Err(msg) => assert_eq(msg, "duplicate response topic property")
    Ok(_) => abort("duplicate response topic must be rejected")
  }
  // props: 09 0004 01（截断 got 1）→ props len 4；RL=3+1+4+2=10
  let trunc_corr = [
    0x30, 0x0A, 0x00, 0x01, 0x74, 0x04, 0x09, 0x00, 0x04, 0x01, 0x68, 0x69,
  ]
  match @protocol.decode_publish_at_level(trunc_corr, 5) {
    Err(msg) =>
      assert_eq(msg, "correlation data truncated: need 4 value bytes, got 1")
    Ok(_) => abort("truncated correlation data must be rejected")
  }
}

///|
test "with_packet_id and with_dup preserve response topic and correlation data" {
  let pkt = @protocol.PublishPacket::new(
      "t",
      [0x01],
      @protocol.qos1(),
      false,
      false,
      0,
    )
    .with_response_topic("reply/9")
    .with_correlation_data([0x01, 0x02])
  let with_id = pkt.with_packet_id(9)
  assert_eq(with_id.packet_id, 9)
  assert_eq(with_id.response_topic, Some("reply/9"))
  assert_eq(with_id.correlation_data, Some([0x01, 0x02]))
  let with_dup = with_id.with_dup(true)
  assert_true(with_dup.dup)
  assert_eq(with_dup.response_topic, Some("reply/9"))
  assert_eq(with_dup.correlation_data, Some([0x01, 0x02]))
}
