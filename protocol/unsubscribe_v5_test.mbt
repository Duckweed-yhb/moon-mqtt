///|
/// MQTT 5.0 M5.3 第十二段：UNSUBSCRIBE / UNSUBACK 白盒。
///
/// 覆盖：UNSUBSCRIBE 5.0 字节（Packet Identifier + Properties + 非空 Topic
/// Filter 列表）与 level 4 逐字节不变、Topic Filter 校验、0x26 User Property
/// 可重复保序、0x0B Subscription Identifier 按规范（只属于 PUBLISH/SUBSCRIBE）
/// 在 UNSUBSCRIBE 中精确拒绝、UNSUBACK 5.0 Reason Code 合法值表（表 3-9）与
/// 0x1F Reason String/0x26 User Property、RL 规则（5.0 最小 RL=4，3.1.1 的 RL=2
/// 只在 level 4 接受）、截断/错长/重复/未知 id/非法原因码精确错误文本。

///|
fn unsub_bytes(r : Result[Array[Int32], String]) -> Array[Int32] {
  match r {
    Ok(v) => v
    Err(e) => abort(e)
  }
}

///|
fn unsuback_props() -> @protocol.UnsubackProperties {
  @protocol.UnsubackProperties::new()
}

///|
test "unsubscribe level 5 exact bytes, user properties, and level 4 identity" {
  let pkt = @protocol.UnsubscribePacket::new(3, ["a/b"])
  let v4 = unsub_bytes(@protocol.encode_unsubscribe_at_level(pkt, 4))
  assert_eq(v4, @protocol.encode_unsubscribe(pkt))
  // 3.1.1：0xA2 + RL=2+5=7 + pid(2) + filter(2+3)
  assert_eq(v4, [0xA2, 0x07, 0x00, 0x03, 0x00, 0x03, 0x61, 0x2F, 0x62])
  // 5.0 默认：pid 之后多一个 Property Length = 0
  let v5 = unsub_bytes(@protocol.encode_unsubscribe_at_level(pkt, 5))
  assert_eq(v5, [0xA2, 0x08, 0x00, 0x03, 0x00, 0x00, 0x03, 0x61, 0x2F, 0x62])
  // 带 0x26 User Property ("k","v")：属性原始字节 7 字节
  let with_prop = pkt.with_user_property("k", "v")
  let v5_prop = unsub_bytes(@protocol.encode_unsubscribe_at_level(with_prop, 5))
  assert_eq(v5_prop, [
    0xA2, 0x0F, 0x00, 0x03, 0x07, 0x26, 0x00, 0x01, 0x6B, 0x00, 0x01, 0x76, 0x00,
    0x03, 0x61, 0x2F, 0x62,
  ])
  match @protocol.decode_unsubscribe_at_level(v5_prop, 5) {
    Ok((decoded, props_raw)) => {
      assert_eq(decoded.packet_id, 3)
      assert_eq(decoded.topics, ["a/b"])
      assert_eq(decoded.user_properties, [("k", "v")])
      assert_eq(props_raw, [0x26, 0x00, 0x01, 0x6B, 0x00, 0x01, 0x76])
    }
    Err(e) => abort(e)
  }
}

///|
test "unsubscribe multiple filters and repeated user properties roundtrip" {
  let pkt = @protocol.UnsubscribePacket::new(7, ["a/+", "#"])
    .with_user_property("x", "1")
    .with_user_property("x", "2")
  let frame = unsub_bytes(@protocol.encode_unsubscribe_v5(pkt))
  match @protocol.decode_unsubscribe_v5(frame) {
    Ok(decoded) => {
      assert_eq(decoded.packet_id, 7)
      assert_eq(decoded.topics, ["a/+", "#"])
      assert_eq(decoded.user_properties, [("x", "1"), ("x", "2")])
    }
    Err(e) => abort(e)
  }
  // level 4 默认与旧 encode_unsubscribe 一致，且 level 4 拒绝 5.0 属性
  let legacy = @protocol.UnsubscribePacket::new(7, ["a/+", "#"])
  assert_eq(
    unsub_bytes(@protocol.encode_unsubscribe_at_level(legacy, 4)),
    @protocol.encode_unsubscribe(legacy),
  )
  match @protocol.encode_unsubscribe_at_level(pkt, 4) {
    Err(msg) =>
      assert_eq(msg, "unsubscribe user property requires MQTT 5.0 level 5")
    Ok(_) => abort("level 4 must reject user property")
  }
  // level 4 解码旧布局：无 5.0 属性
  match
    @protocol.decode_unsubscribe_at_level(
      @protocol.encode_unsubscribe(legacy),
      4,
    ) {
    Ok((decoded, props_raw)) => {
      assert_eq(decoded.packet_id, 7)
      assert_eq(decoded.topics, ["a/+", "#"])
      assert_eq(decoded.user_properties, [])
      assert_eq(props_raw, [])
    }
    Err(e) => abort(e)
  }
}

///|
test "unsubscribe rejects empty filter list, invalid filters and bad ids" {
  match
    @protocol.encode_unsubscribe_v5(@protocol.UnsubscribePacket::new(1, [])) {
    Err(msg) =>
      assert_eq(msg, "unsubscribe must contain at least one topic filter")
    Ok(_) => abort("empty filter list must be rejected")
  }
  match
    @protocol.encode_unsubscribe_v5(
      @protocol.UnsubscribePacket::new(1, ["a/#/b"]),
    ) {
    Err(msg) =>
      assert_eq(
        msg, "unsubscribe topic filter invalid: '#' must be the last level of a filter",
      )
    Ok(_) => abort("invalid '#' filter must be rejected")
  }
  match
    @protocol.encode_unsubscribe_v5(
      @protocol.UnsubscribePacket::new(1, ["a/x+"]),
    ) {
    Err(msg) =>
      assert_eq(
        msg, "unsubscribe topic filter invalid: '+' must occupy an entire level",
      )
    Ok(_) => abort("invalid '+' filter must be rejected")
  }
  match
    @protocol.encode_unsubscribe_v5(@protocol.UnsubscribePacket::new(1, [""])) {
    Err(msg) =>
      assert_eq(msg, "unsubscribe topic filter invalid: empty topic filter")
    Ok(_) => abort("empty filter must be rejected")
  }
  match
    @protocol.encode_unsubscribe_v5(
      @protocol.UnsubscribePacket::new(0, ["a/b"]),
    ) {
    Err(msg) =>
      assert_eq(msg, "unsubscribe packet id must be in 1..65535, got 0")
    Ok(_) => abort("pid 0 must be rejected")
  }
  match
    @protocol.encode_unsubscribe_v5(
      @protocol.UnsubscribePacket::new(65536, ["a/b"]),
    ) {
    Err(msg) =>
      assert_eq(msg, "unsubscribe packet id must be in 1..65535, got 65536")
    Ok(_) => abort("pid 65536 must be rejected")
  }
  match
    @protocol.encode_unsubscribe_at_level(
      @protocol.UnsubscribePacket::new(1, ["a/b"]),
      6,
    ) {
    Err(msg) => assert_eq(msg, "unsupported protocol level: 6")
    Ok(_) => abort("unknown level must be rejected")
  }
}

///|
test "unsubscribe decode rejects malformed frames with exact messages" {
  match @protocol.decode_unsubscribe_at_level([0xA2], 5) {
    Err(msg) => assert_eq(msg, "unsubscribe too short")
    Ok(_) => abort("short frame must be rejected")
  }
  match @protocol.decode_unsubscribe_at_level([0x82, 0x02, 0x00, 0x01], 5) {
    Err(msg) => assert_eq(msg, "not an unsubscribe")
    Ok(_) => abort("wrong fixed header must be rejected")
  }
  match @protocol.decode_unsubscribe_at_level([0xA2, 0x01, 0x00, 0x01], 5) {
    Err(msg) => assert_eq(msg, "unsubscribe remaining length too small")
    Ok(_) => abort("RL < 2 must be rejected")
  }
  match
    @protocol.decode_unsubscribe_at_level(
      [0xA2, 0x08, 0x00, 0x03, 0x00, 0x00, 0x03, 0x61, 0x2F],
      5,
    ) {
    Err(msg) => assert_eq(msg, "unsubscribe length mismatch")
    Ok(_) => abort("length mismatch must be rejected")
  }
  match
    @protocol.decode_unsubscribe_at_level(
      [0xA2, 0x04, 0x00, 0x00, 0x00, 0x00],
      5,
    ) {
    Err(msg) => assert_eq(msg, "unsubscribe packet id must be nonzero")
    Ok(_) => abort("zero packet id must be rejected")
  }
  // Property Length 0 之后没有任何 Topic Filter
  match
    @protocol.decode_unsubscribe_at_level([0xA2, 0x03, 0x00, 0x01, 0x00], 5) {
    Err(msg) =>
      assert_eq(msg, "unsubscribe must contain at least one topic filter")
    Ok(_) => abort("empty payload must be rejected")
  }
  // 过滤器非法
  match
    @protocol.decode_unsubscribe_at_level(
      [0xA2, 0x0A, 0x00, 0x01, 0x00, 0x00, 0x05, 0x61, 0x2F, 0x23, 0x2F, 0x62],
      5,
    ) {
    Err(msg) =>
      assert_eq(
        msg, "unsubscribe topic filter invalid: '#' must be the last level of a filter",
      )
    Ok(_) => abort("invalid filter in frame must be rejected")
  }
  // 过滤器字符串截断
  match
    @protocol.decode_unsubscribe_at_level(
      [0xA2, 0x06, 0x00, 0x01, 0x00, 0x00, 0x05, 0x61],
      5,
    ) {
    Err(msg) =>
      assert_eq(msg, "topic filter truncated: need 5 value bytes, got 1")
    Ok(_) => abort("truncated topic filter must be rejected")
  }
}

///|
test "unsubscribe properties reject 0x0b subscription identifier per spec" {
  let exact = "property 0x0b subscription identifier is not allowed in unsubscribe (only PUBLISH and SUBSCRIBE)"
  match @protocol.decode_unsubscribe_properties([0x0B, 0x07]) {
    Err(msg) => assert_eq(msg, exact)
    Ok(_) => abort("0x0b must be rejected in unsubscribe properties")
  }
  // 重复 0x0b 同样按规范拒绝（UNSUBSCRIBE 不允许该属性，不存在“第二个”）
  match @protocol.decode_unsubscribe_properties([0x0B, 0x07, 0x0B, 0x07]) {
    Err(msg) => assert_eq(msg, exact)
    Ok(_) => abort("duplicate 0x0b must be rejected in unsubscribe properties")
  }
  // 非法值 0/截断 varint 也不因值而被接受：属性本身不允许
  match @protocol.decode_unsubscribe_properties([0x0B, 0x00]) {
    Err(msg) => assert_eq(msg, exact)
    Ok(_) => abort("0x0b with value 0 must be rejected")
  }
  match @protocol.decode_unsubscribe_properties([0x0B, 0x80]) {
    Err(msg) => assert_eq(msg, exact)
    Ok(_) => abort("0x0b truncated varint must be rejected")
  }
  // 0x0b 出现在完整 UNSUBSCRIBE 5.0 帧里同样拒绝
  match
    @protocol.decode_unsubscribe_v5([
      0xA2, 0x0A, 0x00, 0x01, 0x02, 0x0B, 0x07, 0x00, 0x03, 0x61, 0x2F, 0x62,
    ]) {
    Err(msg) => assert_eq(msg, exact)
    Ok(_) => abort("frame with 0x0b must be rejected")
  }
  // 其它未知 id
  match @protocol.decode_unsubscribe_properties([0x1F, 0x00, 0x00]) {
    Err(msg) =>
      assert_eq(
        msg, "unsupported property id 0x1f in unsubscribe property parser",
      )
    Ok(_) => abort("unknown id must be rejected")
  }
  // User Property 截断与 NUL 校验
  match @protocol.decode_unsubscribe_properties([0x26, 0x00, 0x01, 0x61]) {
    Err(msg) =>
      assert_eq(
        msg, "user property value truncated: need 2 length bytes, got 0",
      )
    Ok(_) => abort("truncated user property must be rejected")
  }
  match @protocol.encode_unsubscribe_properties([("a\u{0000}b", "v")]) {
    Err(msg) => assert_eq(msg, "user property name contains NUL")
    Ok(_) => abort("NUL user property name must be rejected")
  }
  // 合法的多条 0x26 顺序保持
  match
    @protocol.decode_unsubscribe_properties([
      0x26, 0x00, 0x01, 0x61, 0x00, 0x01, 0x31, 0x26, 0x00, 0x01, 0x62, 0x00, 0x01,
      0x32,
    ]) {
    Ok(props) => assert_eq(props, [("a", "1"), ("b", "2")])
    Err(e) => abort(e)
  }
}

///|
test "unsuback reason codes and encoding follow table 3-9" {
  for c in [0x00, 0x11, 0x80, 0x83, 0x87, 0x8F, 0x91] {
    match @protocol.validate_unsuback_reason_code(c) {
      Ok(_) => ()
      Err(e) => abort("valid UNSUBACK reason rejected: " + e)
    }
  }
  match @protocol.validate_unsuback_reason_code(-1) {
    Err(msg) =>
      assert_eq(msg, "unsuback reason code out of range: -1 (expected 0..255)")
    Ok(_) => abort("negative reason code must be rejected")
  }
  match @protocol.validate_unsuback_reason_code(256) {
    Err(msg) =>
      assert_eq(msg, "unsuback reason code out of range: 256 (expected 0..255)")
    Ok(_) => abort("256 must be rejected")
  }
  match @protocol.validate_unsuback_reason_code(0x10) {
    Err(msg) =>
      assert_eq(
        msg, "unsuback reason code invalid: 0x10 (expected 0x00, 0x11, 0x80, 0x83, 0x87, 0x8F or 0x91)",
      )
    Ok(_) => abort("0x10 is not an UNSUBACK reason code")
  }
  // 最小 5.0 UNSUBACK：0xB0 + RL=4 + pid + Property Length 0 + reason 0x00
  let minimal = unsub_bytes(
    @protocol.encode_unsuback_v5(3, [0x00], unsuback_props()),
  )
  assert_eq(minimal, [0xB0, 0x04, 0x00, 0x03, 0x00, 0x00])
  match @protocol.decode_unsuback_v5(minimal) {
    Ok(packet) => {
      assert_eq(packet.packet_id, 3)
      assert_eq(packet.reason_codes, [0x00])
      assert_eq(packet.properties.reason_string, None)
      assert_eq(packet.properties.user_properties, [])
    }
    Err(e) => abort(e)
  }
  // 多个 reason codes 顺序保持
  let two = unsub_bytes(
    @protocol.encode_unsuback_v5(3, [0x00, 0x11], unsuback_props()),
  )
  assert_eq(two, [0xB0, 0x05, 0x00, 0x03, 0x00, 0x00, 0x11])
  match @protocol.decode_unsuback_v5(two) {
    Ok(packet) => assert_eq(packet.reason_codes, [0x00, 0x11])
    Err(e) => abort(e)
  }
  // 非法 Reason Code 编码/解码精确拒绝
  match @protocol.encode_unsuback_v5(3, [0x92], unsuback_props()) {
    Err(msg) =>
      assert_eq(
        msg, "unsuback reason code invalid: 0x92 (expected 0x00, 0x11, 0x80, 0x83, 0x87, 0x8F or 0x91)",
      )
    Ok(_) => abort("invalid reason must be rejected on encode")
  }
  match @protocol.decode_unsuback_v5([0xB0, 0x04, 0x00, 0x03, 0x00, 0x10]) {
    Err(msg) =>
      assert_eq(
        msg, "unsuback reason code invalid: 0x10 (expected 0x00, 0x11, 0x80, 0x83, 0x87, 0x8F or 0x91)",
      )
    Ok(_) => abort("invalid reason must be rejected on decode")
  }
  match @protocol.encode_unsuback_v5(3, [], unsuback_props()) {
    Err(msg) => assert_eq(msg, "unsuback must contain at least one reason code")
    Ok(_) => abort("empty reason code list must be rejected")
  }
  match @protocol.encode_unsuback_v5(0, [0x00], unsuback_props()) {
    Err(msg) => assert_eq(msg, "unsuback packet id must be in 1..65535, got 0")
    Ok(_) => abort("pid 0 must be rejected")
  }
}

///|
test "unsuback properties reason string and user properties roundtrip" {
  let props = unsuback_props()
    .with_reason_string("ok")
    .with_user_property("k", "v")
    .with_user_property("k", "v2")
  let frame = unsub_bytes(@protocol.encode_unsuback_v5(9, [0x00, 0x8F], props))
  match @protocol.decode_unsuback_v5(frame) {
    Ok(packet) => {
      assert_eq(packet.packet_id, 9)
      assert_eq(packet.reason_codes, [0x00, 0x8F])
      assert_eq(packet.properties.reason_string, Some("ok"))
      assert_eq(packet.properties.user_properties, [("k", "v"), ("k", "v2")])
    }
    Err(e) => abort(e)
  }
  // 只带 Reason String "ok" 的精确字节
  let only_reason = unsub_bytes(
    @protocol.encode_unsuback_v5(
      3,
      [0x00],
      unsuback_props().with_reason_string("ok"),
    ),
  )
  assert_eq(only_reason, [
    0xB0, 0x09, 0x00, 0x03, 0x05, 0x1F, 0x00, 0x02, 0x6F, 0x6B, 0x00,
  ])
  // 属性解析器自身错误（重复 Reason String / 未知 id / 截断）
  match
    @protocol.decode_unsuback_properties([
      0x1F, 0x00, 0x01, 0x61, 0x1F, 0x00, 0x01, 0x62,
    ]) {
    Err(msg) => assert_eq(msg, "duplicate reason string property")
    Ok(_) => abort("duplicate 0x1F must be rejected")
  }
  match @protocol.decode_unsuback_properties([0x0B, 0x07]) {
    Err(msg) =>
      assert_eq(msg, "unsupported property id 0x0b in unsuback property parser")
    Ok(_) => abort("0x0b is not a valid UNSUBACK property")
  }
  match @protocol.decode_unsuback_properties([0x1F, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "reason string truncated: need 2 length bytes, got 1")
    Ok(_) => abort("truncated reason string must be rejected")
  }
  match @protocol.decode_unsuback_properties([0x1F, 0x00, 0x01, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "reason string invalid UTF-8: utf8 NUL character")
    Ok(_) => abort("NUL reason string must be rejected")
  }
  match @protocol.decode_unsuback_properties([0x26, 0x00, 0x01, 0x61]) {
    Err(msg) =>
      assert_eq(
        msg, "user property value truncated: need 2 length bytes, got 0",
      )
    Ok(_) => abort("truncated user property must be rejected")
  }
}

///|
test "unsuback level 4 path unchanged and 5.0 rejects omitted property length or RL2" {
  // 旧 decode_unsuback 公开函数与 level 4 路径一致
  assert_eq(@protocol.decode_unsuback([0xB0, 0x02, 0x00, 0x07]), Ok(7))
  match @protocol.decode_unsuback_at_level([0xB0, 0x02, 0x00, 0x07], 4) {
    Ok(packet) => {
      assert_eq(packet.packet_id, 7)
      assert_eq(packet.reason_codes, [])
      assert_eq(packet.properties.reason_string, None)
    }
    Err(e) => abort(e)
  }
  assert_eq(
    unsub_bytes(@protocol.encode_unsuback_at_level(7, [], unsuback_props(), 4)),
    [0xB0, 0x02, 0x00, 0x07],
  )
  match @protocol.encode_unsuback_at_level(7, [0x00], unsuback_props(), 4) {
    Err(msg) =>
      assert_eq(
        msg, "unsuback reason code or properties require MQTT 5.0 level 5",
      )
    Ok(_) => abort("level 4 must reject reason code")
  }
  match
    @protocol.encode_unsuback_at_level(
      7,
      [],
      unsuback_props().with_reason_string("x"),
      4,
    ) {
    Err(msg) =>
      assert_eq(
        msg, "unsuback reason code or properties require MQTT 5.0 level 5",
      )
    Ok(_) => abort("level 4 must reject properties")
  }
  // 5.0 UNSUBACK 没有 RL 省略规则：3.1.1 的 RL=2 帧在 level 5 被拒
  match @protocol.decode_unsuback_at_level([0xB0, 0x02, 0x00, 0x07], 5) {
    Err(msg) => assert_eq(msg, "unsuback remaining length too small")
    Ok(_) => abort("3.1.1 RL=2 shape must be rejected at level 5")
  }
  // RL=3（pid + property length 0，缺 reason code）也小于 5.0 最小值 4
  match @protocol.decode_unsuback_at_level([0xB0, 0x03, 0x00, 0x07, 0x00], 5) {
    Err(msg) => assert_eq(msg, "unsuback remaining length too small")
    Ok(_) => abort("RL=3 must be rejected at level 5")
  }
  // 错长/截断/zero pid/属性长度越界
  match @protocol.decode_unsuback_v5([0xB0, 0x05, 0x00, 0x07, 0x00, 0x00]) {
    Err(msg) => assert_eq(msg, "unsuback length mismatch")
    Ok(_) => abort("length mismatch must be rejected")
  }
  match @protocol.decode_unsuback_v5([0xB0, 0x04, 0x00, 0x00, 0x00, 0x00]) {
    Err(msg) => assert_eq(msg, "unsuback packet id must be nonzero")
    Ok(_) => abort("zero pid must be rejected")
  }
  match
    @protocol.decode_unsuback_v5([0xB0, 0x05, 0x00, 0x07, 0x05, 0x1F, 0x00]) {
    Err(msg) => assert_eq(msg, "properties length exceeds available bytes")
    Ok(_) => abort("truncated properties must be rejected")
  }
  match @protocol.decode_unsuback_v5([0xB0]) {
    Err(msg) => assert_eq(msg, "unsuback too short")
    Ok(_) => abort("short unsuback must be rejected")
  }
  match @protocol.decode_unsuback_v5([0xB1, 0x04, 0x00, 0x07, 0x00, 0x00]) {
    Err(msg) => assert_eq(msg, "not an unsuback")
    Ok(_) => abort("wrong fixed header must be rejected")
  }
  match @protocol.decode_unsuback_at_level([0xB0, 0x02, 0x00, 0x07], 6) {
    Err(msg) => assert_eq(msg, "unsupported protocol level: 6")
    Ok(_) => abort("unknown level must be rejected")
  }
}

///|
test "unsubscribe rejects truncated properties and malformed user property frame" {
  // 属性长度声明 5 字节但属性段只有 2 字节可用
  match
    @protocol.decode_unsubscribe_v5([0xA2, 0x05, 0x00, 0x01, 0x05, 0x1F, 0x00]) {
    Err(msg) => assert_eq(msg, "properties length exceeds available bytes")
    Ok(_) => abort("truncated properties must be rejected")
  }
  // 属性段只有一个 0x26（缺少 name 的长度字节）
  match
    @protocol.decode_unsubscribe_v5([
      0xA2, 0x09, 0x00, 0x01, 0x01, 0x26, 0x00, 0x03, 0x61, 0x2F, 0x62,
    ]) {
    Err(msg) =>
      assert_eq(msg, "user property name truncated: need 2 length bytes, got 0")
    Ok(_) => abort("truncated user property in frame must be rejected")
  }
  // 合法带 0x26 的帧往返（属性与过滤器互不干扰）
  let pkt = @protocol.UnsubscribePacket::new(4, ["a/b", "c/#"]).with_user_property(
    "k", "v",
  )
  let frame = unsub_bytes(@protocol.encode_unsubscribe_v5(pkt))
  match @protocol.decode_unsubscribe_at_level(frame, 5) {
    Ok((decoded, props_raw)) => {
      assert_eq(decoded.packet_id, 4)
      assert_eq(decoded.topics, ["a/b", "c/#"])
      assert_eq(decoded.user_properties, [("k", "v")])
      assert_eq(props_raw, [0x26, 0x00, 0x01, 0x6B, 0x00, 0x01, 0x76])
    }
    Err(e) => abort(e)
  }
}
