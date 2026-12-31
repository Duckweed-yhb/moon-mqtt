///|
/// MQTT 5.0 M5.3 第十段：Request Problem Information（CONNECT 0x17）白盒。
///
/// 覆盖：编码 0/1 边界与非法值、解码往返/缺省默认 1/截断/重复/越界/未知 id 的
/// 精确错误文本、CONNECT 5.0 可选写入与默认字节不变、与 0x19 同帧顺序、
/// 3.1.1 帧拒绝。

///|
fn unwrap_rpi_bytes(r : Result[Array[Int32], String]) -> Array[Int32] {
  match r {
    Ok(v) => v
    Err(e) => abort(e)
  }
}

///|
test "request problem information encode boundaries and invalid values" {
  assert_eq(unwrap_rpi_bytes(@protocol.encode_request_problem_information(0)), [
    0x17, 0x00,
  ])
  assert_eq(unwrap_rpi_bytes(@protocol.encode_request_problem_information(1)), [
    0x17, 0x01,
  ])
  match @protocol.encode_request_problem_information(2) {
    Err(msg) =>
      assert_eq(
        msg, "request problem information out of range: 2 (expected 0..1)",
      )
    Ok(_) => abort("value 2 must be rejected")
  }
  match @protocol.encode_request_problem_information(-1) {
    Err(msg) =>
      assert_eq(
        msg, "request problem information out of range: -1 (expected 0..1)",
      )
    Ok(_) => abort("value -1 must be rejected")
  }
}

///|
test "request problem information decode roundtrip absent and default" {
  match @protocol.decode_request_problem_information([]) {
    Ok(None) => ()
    Ok(Some(_)) => abort("empty properties must decode to None")
    Err(e) => abort(e)
  }
  assert_eq(@protocol.request_problem_information_default(), 1)
  assert_eq(@protocol.request_problem_information_effective(None), 1)
  for v in [0, 1] {
    let raw = unwrap_rpi_bytes(@protocol.encode_request_problem_information(v))
    match @protocol.decode_request_problem_information(raw) {
      Ok(Some(decoded)) => assert_eq(decoded, v)
      Ok(None) => abort("encoded property must decode to Some")
      Err(e) => abort(e)
    }
    assert_eq(@protocol.request_problem_information_effective(Some(v)), v)
  }
}

///|
test "request problem information decode rejects malformed with exact messages" {
  match @protocol.decode_request_problem_information([0x17]) {
    Err(msg) =>
      assert_eq(
        msg, "request problem information truncated: need 1 value byte, got 0",
      )
    Ok(_) => abort("missing value byte must be rejected")
  }
  match @protocol.decode_request_problem_information([0x17, 0x00, 0x17, 0x01]) {
    Err(msg) => assert_eq(msg, "duplicate request problem information property")
    Ok(_) => abort("duplicate 0x17 must be rejected")
  }
  match @protocol.decode_request_problem_information([0x17, 0x02]) {
    Err(msg) =>
      assert_eq(
        msg, "request problem information out of range: 2 (expected 0..1)",
      )
    Ok(_) => abort("out of range value must be rejected")
  }
  match @protocol.decode_request_problem_information([0x19, 0x01]) {
    Err(msg) =>
      assert_eq(
        msg, "unsupported property id 0x19 in request problem information parser",
      )
    Ok(_) => abort("unknown property id must be rejected")
  }
}

///|
test "connect level 5 encodes request problem information and default stays unchanged" {
  let base = @protocol.ConnectPacket::new("c")
  // 默认 level 5：Properties Length=0（与 0.7.15 逐字节相同）
  assert_eq(@protocol.encode_connect_at_level(base, 5), [
    0x10, 0x0E, 0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x05, 0x02, 0x00, 0x3C, 0x00,
    0x00, 0x01, 0x63,
  ])
  // level 4 与 encode_connect 逐字节相同
  assert_eq(
    @protocol.encode_connect_at_level(base, 4),
    @protocol.encode_connect(base),
  )
  // 带 0x17=0：Properties Length=2，属性 0x17 0x00
  let with_rpi0 = base.with_request_problem_information(0)
  let bytes0 = @protocol.encode_connect_at_level(with_rpi0, 5)
  assert_eq(bytes0, [
    0x10, 0x10, 0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x05, 0x02, 0x00, 0x3C, 0x02,
    0x17, 0x00, 0x00, 0x01, 0x63,
  ])
  match @protocol.decode_connect_request_problem_information(bytes0) {
    Ok(Some(v)) => assert_eq(v, 0)
    Ok(None) => abort("0x17 present must decode to Some")
    Err(e) => abort(e)
  }
  // 带 0x17=1
  let with_rpi1 = base.with_request_problem_information(1)
  let bytes1 = @protocol.encode_connect_at_level(with_rpi1, 5)
  assert_eq(bytes1, [
    0x10, 0x10, 0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x05, 0x02, 0x00, 0x3C, 0x02,
    0x17, 0x01, 0x00, 0x01, 0x63,
  ])
  match @protocol.decode_connect_request_problem_information(bytes1) {
    Ok(Some(v)) => assert_eq(v, 1)
    Ok(None) => abort("0x17 present must decode to Some")
    Err(e) => abort(e)
  }
  // 属性缺席：decode 返回 None，折算默认值为 1
  let absent = match
    @protocol.decode_connect_request_problem_information(
      @protocol.encode_connect_at_level(base, 5),
    ) {
    Ok(v) => v
    Err(e) => abort(e)
  }
  assert_eq(absent, None)
  assert_eq(@protocol.request_problem_information_effective(absent), 1)
}

///|
test "connect v5 combines request response and request problem information in order" {
  let pkt = @protocol.ConnectPacket::new("c")
    .with_request_response_information(1)
    .with_request_problem_information(0)
  let bytes = @protocol.encode_connect_at_level(pkt, 5)
  // props len=4：0x19 0x01 在前，0x17 0x00 在后
  assert_eq(bytes, [
    0x10, 0x12, 0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x05, 0x02, 0x00, 0x3C, 0x04,
    0x19, 0x01, 0x17, 0x00, 0x00, 0x01, 0x63,
  ])
}

///|
test "decode connect request problem information requires MQTT 5.0" {
  let pkt = @protocol.ConnectPacket::new("c")
  match
    @protocol.decode_connect_request_problem_information(
      @protocol.encode_connect(pkt),
    ) {
    Err(msg) =>
      assert_eq(
        msg, "connect request problem information requires MQTT 5.0 (level 5), got 4",
      )
    Ok(_) => abort("3.1.1 CONNECT must be rejected")
  }
}
