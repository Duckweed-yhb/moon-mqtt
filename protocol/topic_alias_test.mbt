///|
/// MQTT 5.0 M5.3 第八段：Topic Alias Maximum（0x22，CONNECT/CONNACK）与 Topic
/// Alias（0x23，PUBLISH）白盒。
///
/// 覆盖：0x22/0x23 编码边界与错误文本、CONNECT 5.0 写 0x22 与默认不变、
/// 与 0x11/0x19 同帧、CONNECT/CONNACK 整帧解码、0 别名拒绝、超上限拒绝、
/// 首帧带名建立映射、后续仅别名、映射覆盖、未映射别名报错、Topic Alias Maximum=0
/// 禁止发送别名、零长度主题名别名帧、双向映射表相互独立、stateful 编码/解码入口。

///|
fn unwrap_topic_alias_bytes(r : Result[Array[Int32], String]) -> Array[Int32] {
  match r {
    Ok(v) => v
    Err(e) => abort(e)
  }
}

///|
fn unwrap_topic_alias_table(
  r : Result[@protocol.TopicAliasTable, String],
) -> @protocol.TopicAliasTable {
  match r {
    Ok(t) => t
    Err(e) => abort(e)
  }
}

///|
test "topic alias maximum encode boundaries" {
  assert_eq(unwrap_topic_alias_bytes(@protocol.encode_topic_alias_maximum(0)), [
    0x22, 0x00, 0x00,
  ])
  assert_eq(unwrap_topic_alias_bytes(@protocol.encode_topic_alias_maximum(1)), [
    0x22, 0x00, 0x01,
  ])
  assert_eq(
    unwrap_topic_alias_bytes(@protocol.encode_topic_alias_maximum(256)),
    [0x22, 0x01, 0x00],
  )
  assert_eq(
    unwrap_topic_alias_bytes(@protocol.encode_topic_alias_maximum(65535)),
    [0x22, 0xFF, 0xFF],
  )
  match @protocol.encode_topic_alias_maximum(-1) {
    Err(msg) =>
      assert_eq(msg, "topic alias maximum out of range: -1 (expected 0..65535)")
    Ok(_) => abort("value -1 must be rejected")
  }
  match @protocol.encode_topic_alias_maximum(65536) {
    Err(msg) =>
      assert_eq(
        msg, "topic alias maximum out of range: 65536 (expected 0..65535)",
      )
    Ok(_) => abort("value 65536 must be rejected")
  }
}

///|
test "topic alias maximum decode roundtrip and errors" {
  match @protocol.decode_topic_alias_maximum([]) {
    Ok(None) => ()
    Ok(Some(_)) => abort("empty properties must decode to None")
    Err(e) => abort(e)
  }
  for v in [0, 1, 256, 65535] {
    let raw = unwrap_topic_alias_bytes(@protocol.encode_topic_alias_maximum(v))
    match @protocol.decode_topic_alias_maximum(raw) {
      Ok(Some(decoded)) => assert_eq(decoded, v)
      Ok(None) => abort("encoded property must decode to Some")
      Err(e) => abort(e)
    }
  }
  match @protocol.decode_topic_alias_maximum([0x22, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "topic alias maximum truncated: need 2 value bytes, got 1")
    Ok(_) => abort("truncated value must be rejected")
  }
  match
    @protocol.decode_topic_alias_maximum([0x22, 0x00, 0x01, 0x22, 0x00, 0x02]) {
    Err(msg) => assert_eq(msg, "duplicate topic alias maximum property")
    Ok(_) => abort("duplicate 0x22 must be rejected")
  }
  match @protocol.decode_topic_alias_maximum([0x23, 0x00, 0x01]) {
    Err(msg) =>
      assert_eq(
        msg, "unsupported property id 0x23 in topic alias maximum parser",
      )
    Ok(_) => abort("unknown property id must be rejected")
  }
}

///|
test "leading topic alias maximum handles mixed property segment" {
  match @protocol.decode_leading_topic_alias_maximum([]) {
    Ok(None) => ()
    Ok(Some(_)) => abort("empty segment must be None")
    Err(e) => abort(e)
  }
  match
    @protocol.decode_leading_topic_alias_maximum([
      0x22, 0x00, 0x0A, 0x27, 0x00, 0x00, 0x00, 0x01,
    ]) {
    Ok(Some(v)) => assert_eq(v, 10)
    Ok(None) => abort("leading 0x22 must decode")
    Err(e) => abort(e)
  }
  match
    @protocol.decode_leading_topic_alias_maximum([0x27, 0x00, 0x00, 0x00, 0x01]) {
    Ok(None) => ()
    Ok(Some(_)) => abort("non-leading 0x22 must not be guessed")
    Err(e) => abort(e)
  }
  match @protocol.decode_leading_topic_alias_maximum([0x22, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "topic alias maximum truncated: need 2 value bytes, got 1")
    Ok(_) => abort("truncated leading 0x22 must be rejected")
  }
}

///|
test "connect 5 encodes topic alias maximum and keeps defaults" {
  let base = @protocol.ConnectPacket::new("c")
  assert_eq(@protocol.encode_connect_at_level(base, 5), [
    0x10, 0x0E, 0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x05, 0x02, 0x00, 0x3C, 0x00,
    0x00, 0x01, 0x63,
  ])
  let with_max = base.with_topic_alias_maximum(10)
  let bytes = @protocol.encode_connect_at_level(with_max, 5)
  assert_eq(bytes, [
    0x10, 0x11, 0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x05, 0x02, 0x00, 0x3C, 0x03,
    0x22, 0x00, 0x0A, 0x00, 0x01, 0x63,
  ])
  match @protocol.decode_connect_topic_alias_maximum(bytes) {
    Ok(Some(v)) => assert_eq(v, 10)
    Ok(None) => abort("0x22 present must decode to Some")
    Err(e) => abort(e)
  }
  match
    @protocol.decode_connect_topic_alias_maximum(
      @protocol.encode_connect_at_level(base, 5),
    ) {
    Ok(None) => ()
    Ok(Some(_)) => abort("absent 0x22 must decode to None")
    Err(e) => abort(e)
  }
  match
    @protocol.decode_connect_topic_alias_maximum(@protocol.encode_connect(base)) {
    Err(msg) =>
      assert_eq(
        msg, "connect topic alias maximum requires MQTT 5.0 (level 5), got 4",
      )
    Ok(_) => abort("3.1.1 CONNECT must be rejected")
  }
  // 与 0x11 / 0x19 同帧：顺序 0x19 后 0x22，上限 0 也合法
  let combined = @protocol.encode_connect_at_level(
    base.with_request_response_information(1).with_topic_alias_maximum(0),
    5,
  )
  assert_eq(combined[12], 0x05)
  assert_eq(combined[13], 0x19)
  assert_eq(combined[14], 0x01)
  assert_eq(combined[15], 0x22)
  assert_eq(combined[16], 0x00)
  assert_eq(combined[17], 0x00)
  // encode_connect_v5_with_session_expiry 同时写 0x11 与 0x22
  let bytes_se = unwrap_topic_alias_bytes(
    @protocol.encode_connect_v5_with_session_expiry(with_max, 60L),
  )
  assert_eq(bytes_se[12], 0x08)
  assert_eq(bytes_se[13], 0x11)
  assert_eq(bytes_se[18], 0x22)
  assert_eq(bytes_se[19], 0x00)
  assert_eq(bytes_se[20], 0x0A)
}

///|
test "connack 5 decodes topic alias maximum" {
  let frame = [0x20, 0x06, 0x00, 0x00, 0x03, 0x22, 0x00, 0x05]
  match @protocol.decode_connack_at_level(frame, 5) {
    Err(e) => abort(e)
    Ok((_, props)) => {
      assert_eq(props, [0x22, 0x00, 0x05])
      match @protocol.decode_topic_alias_maximum(props) {
        Ok(Some(v)) => assert_eq(v, 5)
        Ok(None) => abort("0x22 present must decode to Some")
        Err(e) => abort(e)
      }
    }
  }
  match @protocol.decode_connack_topic_alias_maximum(frame) {
    Ok(Some(v)) => assert_eq(v, 5)
    Ok(None) => abort("0x22 present must decode to Some")
    Err(e) => abort(e)
  }
  // 缺席默认 0：属性段为空返回 None，调用方按 0 处理
  match
    @protocol.decode_connack_topic_alias_maximum([0x20, 0x03, 0x00, 0x00, 0x00]) {
    Ok(None) => ()
    Ok(Some(_)) => abort("absent 0x22 must decode to None")
    Err(e) => abort(e)
  }
  // 值 0 合法（表示客户端不得发送任何别名）
  match
    @protocol.decode_connack_topic_alias_maximum([
      0x20, 0x06, 0x00, 0x00, 0x03, 0x22, 0x00, 0x00,
    ]) {
    Ok(Some(0)) => ()
    Ok(_) => abort("0x22=0 must decode to Some(0)")
    Err(e) => abort(e)
  }
  // 混合属性段（0x22 后还有 0x27）：strict 解析器拒绝未知 id，leading 读取仅取首位
  let mixed = [
    0x20, 0x0B, 0x00, 0x00, 0x08, 0x22, 0x00, 0x0A, 0x27, 0x00, 0x00, 0x00, 0x00,
  ]
  match @protocol.decode_connack_topic_alias_maximum(mixed) {
    Err(msg) =>
      assert_eq(
        msg, "unsupported property id 0x27 in topic alias maximum parser",
      )
    Ok(_) => abort("strict parser must reject unknown trailing id")
  }
  match @protocol.decode_connack_at_level(mixed, 5) {
    Err(e) => abort(e)
    Ok((_, props)) =>
      match @protocol.decode_leading_topic_alias_maximum(props) {
        Ok(Some(v)) => assert_eq(v, 10)
        Ok(None) => abort("leading 0x22 must decode")
        Err(e) => abort(e)
      }
  }
}

///|
test "topic alias encode boundaries and decode errors" {
  assert_eq(unwrap_topic_alias_bytes(@protocol.encode_topic_alias(1)), [
    0x23, 0x00, 0x01,
  ])
  assert_eq(unwrap_topic_alias_bytes(@protocol.encode_topic_alias(256)), [
    0x23, 0x01, 0x00,
  ])
  assert_eq(unwrap_topic_alias_bytes(@protocol.encode_topic_alias(65535)), [
    0x23, 0xFF, 0xFF,
  ])
  match @protocol.encode_topic_alias(0) {
    Err(msg) =>
      assert_eq(msg, "topic alias out of range: 0 (expected 1..65535)")
    Ok(_) => abort("alias 0 must be rejected")
  }
  match @protocol.encode_topic_alias(-1) {
    Err(msg) =>
      assert_eq(msg, "topic alias out of range: -1 (expected 1..65535)")
    Ok(_) => abort("alias -1 must be rejected")
  }
  match @protocol.encode_topic_alias(65536) {
    Err(msg) =>
      assert_eq(msg, "topic alias out of range: 65536 (expected 1..65535)")
    Ok(_) => abort("alias 65536 must be rejected")
  }
  match @protocol.decode_topic_alias([]) {
    Ok(None) => ()
    Ok(Some(_)) => abort("empty properties must decode to None")
    Err(e) => abort(e)
  }
  match @protocol.decode_topic_alias([0x23, 0x00, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "topic alias out of range: 0 (expected 1..65535)")
    Ok(_) => abort("alias 0 must be rejected")
  }
  match @protocol.decode_topic_alias([0x23, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "topic alias truncated: need 2 value bytes, got 1")
    Ok(_) => abort("truncated alias must be rejected")
  }
  match @protocol.decode_topic_alias([0x23, 0x00, 0x01, 0x23, 0x00, 0x02]) {
    Err(msg) => assert_eq(msg, "duplicate topic alias property")
    Ok(_) => abort("duplicate 0x23 must be rejected")
  }
  match @protocol.decode_topic_alias([0x22, 0x00, 0x01]) {
    Err(msg) =>
      assert_eq(msg, "unsupported property id 0x22 in topic alias parser")
    Ok(_) => abort("unknown property id must be rejected")
  }
}

///|
test "publish 5 encodes and decodes topic alias frames" {
  let pkt = @protocol.PublishPacket::new(
    "t",
    [0x68, 0x69],
    @protocol.qos0(),
    false,
    false,
    0,
  ).with_topic_alias(1)
  let bytes = @protocol.encode_publish_at_level(pkt, 5)
  // topic(3) + props len(1=3) + 23 0001(3) + payload(2) -> RL=9
  assert_eq(bytes, [
    0x30, 0x09, 0x00, 0x01, 0x74, 0x03, 0x23, 0x00, 0x01, 0x68, 0x69,
  ])
  match @protocol.decode_publish_at_level(bytes, 5) {
    Ok((p, props)) => {
      assert_eq(p.topic, "t")
      assert_eq(p.topic_alias, Some(1))
      assert_eq(props, [0x23, 0x00, 0x01])
      assert_eq(p.payload, [0x68, 0x69])
    }
    Err(e) => abort(e)
  }
  // 别名复用帧：零长度主题名 + 0x23
  let alias_only = @protocol.PublishPacket::new(
    "",
    [0x68, 0x69],
    @protocol.qos0(),
    false,
    false,
    0,
  ).with_topic_alias(1)
  let bytes_only = @protocol.encode_publish_at_level(alias_only, 5)
  assert_eq(bytes_only, [
    0x30, 0x08, 0x00, 0x00, 0x03, 0x23, 0x00, 0x01, 0x68, 0x69,
  ])
  match @protocol.decode_publish_at_level(bytes_only, 5) {
    Ok((p, _)) => {
      assert_eq(p.topic, "")
      assert_eq(p.topic_alias, Some(1))
    }
    Err(e) => abort(e)
  }
  // 零长度主题名且无别名（5.0 与 3.1.1）都是协议错误
  let empty_no_alias = [0x30, 0x05, 0x00, 0x00, 0x00, 0x68, 0x69]
  match @protocol.decode_publish_at_level(empty_no_alias, 5) {
    Err(msg) => assert_eq(msg, "publish: empty topic")
    Ok(_) => abort("empty topic without alias must be rejected")
  }
  match
    @protocol.decode_publish_at_level([0x30, 0x04, 0x00, 0x00, 0x68, 0x69], 4) {
    Err(msg) => assert_eq(msg, "publish: empty topic")
    Ok(_) => abort("3.1.1 empty topic must be rejected")
  }
  // 与既有属性同帧：0x01 + 0x02 + 0x03 + 0x08 + 0x09 + 0x23 + 0x26
  let combined = @protocol.PublishPacket::new(
      "t",
      [0x68, 0x69],
      @protocol.qos0(),
      false,
      false,
      0,
    )
    .with_payload_format_indicator(1)
    .with_message_expiry_interval(120U)
    .with_content_type("text/plain")
    .with_response_topic("reply/1")
    .with_correlation_data([0xCA, 0xFE])
    .with_topic_alias(3)
    .with_user_property("k", "v")
  let combined_bytes = @protocol.encode_publish_at_level(combined, 5)
  match @protocol.decode_publish_at_level(combined_bytes, 5) {
    Ok((p, props)) => {
      assert_eq(p.topic, "t")
      assert_eq(p.topic_alias, Some(3))
      assert_eq(p.payload_format_indicator, Some(1))
      assert_eq(p.message_expiry_interval, 120U)
      assert_eq(p.content_type, Some("text/plain"))
      assert_eq(p.response_topic, Some("reply/1"))
      assert_eq(p.correlation_data, Some([0xCA, 0xFE]))
      assert_eq(p.user_properties, [("k", "v")])
      assert_true(props.length() > 0)
    }
    Err(e) => abort(e)
  }
}

///|
test "publish decode rejects duplicate zero and overlength topic alias" {
  let props_dup = [
    0x30, 0x0C, 0x00, 0x01, 0x74, 0x06, 0x23, 0x00, 0x01, 0x23, 0x00, 0x02, 0x68,
    0x69,
  ]
  match @protocol.decode_publish_at_level(props_dup, 5) {
    Err(msg) => assert_eq(msg, "duplicate topic alias property")
    Ok(_) => abort("duplicate 0x23 must be rejected")
  }
  let props_zero = [
    0x30, 0x09, 0x00, 0x01, 0x74, 0x03, 0x23, 0x00, 0x00, 0x68, 0x69,
  ]
  match @protocol.decode_publish_at_level(props_zero, 5) {
    Err(msg) =>
      assert_eq(msg, "topic alias out of range: 0 (expected 1..65535)")
    Ok(_) => abort("alias 0 must be rejected")
  }
}

///|
test "topic alias table outgoing plan establishes reuses and overwrites" {
  assert_true(@protocol.TopicAliasTable::new(-1) is Err(_))
  assert_true(@protocol.TopicAliasTable::new(65536) is Err(_))
  let zero = unwrap_topic_alias_table(@protocol.TopicAliasTable::new(0))
  assert_eq(zero.maximum(), 0)
  match zero.plan_outgoing("a/b") {
    Ok((wire, alias_id)) => {
      assert_eq(wire, "a/b")
      assert_eq(alias_id, None)
    }
    Err(e) => abort(e)
  }
  assert_eq(zero.alias_count(), 0)
  match zero.plan_outgoing("") {
    Err(msg) => assert_eq(msg, "topic alias plan requires a non-empty topic")
    Ok(_) => abort("empty topic planning must be rejected")
  }
  let table = unwrap_topic_alias_table(@protocol.TopicAliasTable::new(2))
  assert_eq(table.maximum(), 2)
  // 首次未命中：带全名 + 分配 alias 1
  match table.plan_outgoing("a/b") {
    Ok((wire, alias_id)) => {
      assert_eq(wire, "a/b")
      assert_eq(alias_id, Some(1))
    }
    Err(e) => abort(e)
  }
  assert_eq(table.mapping_for_topic("a/b"), Some(1))
  assert_eq(table.topic_for_alias(1), Some("a/b"))
  assert_eq(table.alias_count(), 1)
  // 命中：省略主题名
  match table.plan_outgoing("a/b") {
    Ok((wire, alias_id)) => {
      assert_eq(wire, "")
      assert_eq(alias_id, Some(1))
    }
    Err(e) => abort(e)
  }
  // 新主题分配 alias 2
  match table.plan_outgoing("c/d") {
    Ok((wire, alias_id)) => {
      assert_eq(wire, "c/d")
      assert_eq(alias_id, Some(2))
    }
    Err(e) => abort(e)
  }
  // 超过上限循环覆盖 alias 1：旧主题反向映射被清除
  match table.plan_outgoing("e/f") {
    Ok((wire, alias_id)) => {
      assert_eq(wire, "e/f")
      assert_eq(alias_id, Some(1))
    }
    Err(e) => abort(e)
  }
  assert_eq(table.topic_for_alias(1), Some("e/f"))
  assert_eq(table.mapping_for_topic("a/b"), None)
  assert_eq(table.mapping_for_topic("c/d"), Some(2))
  assert_eq(table.alias_count(), 2)
  match table.plan_outgoing("c/d") {
    Ok((wire, alias_id)) => {
      assert_eq(wire, "")
      assert_eq(alias_id, Some(2))
    }
    Err(e) => abort(e)
  }
}

///|
test "topic alias table incoming resolves overwrites and rejects errors" {
  let table = unwrap_topic_alias_table(@protocol.TopicAliasTable::new(2))
  // 首帧带主题名建立映射
  match table.apply_incoming("topic/a", Some(1)) {
    Ok(t) => assert_eq(t, "topic/a")
    Err(e) => abort(e)
  }
  assert_eq(table.topic_for_alias(1), Some("topic/a"))
  // 后续仅别名还原主题名
  match table.apply_incoming("", Some(1)) {
    Ok(t) => assert_eq(t, "topic/a")
    Err(e) => abort(e)
  }
  // 新主题名覆盖同一别名
  match table.apply_incoming("topic/b", Some(1)) {
    Ok(t) => assert_eq(t, "topic/b")
    Err(e) => abort(e)
  }
  assert_eq(table.topic_for_alias(1), Some("topic/b"))
  assert_eq(table.mapping_for_topic("topic/a"), None)
  match table.apply_incoming("", Some(1)) {
    Ok(t) => assert_eq(t, "topic/b")
    Err(e) => abort(e)
  }
  // 未映射别名拒绝
  match table.apply_incoming("", Some(2)) {
    Err(msg) => assert_eq(msg, "unmapped topic alias: 2")
    Ok(_) => abort("unmapped alias must be rejected")
  }
  // 超上限拒绝且不写映射
  match table.apply_incoming("topic/c", Some(3)) {
    Err(msg) => assert_eq(msg, "topic alias 3 exceeds topic alias maximum 2")
    Ok(_) => abort("over-max alias must be rejected")
  }
  assert_eq(table.mapping_for_topic("topic/c"), None)
  // 别名 0 拒绝
  match table.apply_incoming("topic/c", Some(0)) {
    Err(msg) =>
      assert_eq(msg, "topic alias out of range: 0 (expected 1..65535)")
    Ok(_) => abort("alias 0 must be rejected")
  }
  // 空主题无别名 / 非空无别名
  match table.apply_incoming("", None) {
    Err(msg) => assert_eq(msg, "publish: empty topic")
    Ok(_) => abort("empty topic without alias must be rejected")
  }
  match table.apply_incoming("topic/d", None) {
    Ok(t) => assert_eq(t, "topic/d")
    Err(e) => abort(e)
  }
  // 上限 0 时任何别名都超过上限
  let zero = unwrap_topic_alias_table(@protocol.TopicAliasTable::new(0))
  match zero.apply_incoming("topic/a", Some(1)) {
    Err(msg) => assert_eq(msg, "topic alias 1 exceeds topic alias maximum 0")
    Ok(_) => abort("alias with max 0 must be rejected")
  }
  match zero.apply_incoming("topic/a", None) {
    Ok(t) => assert_eq(t, "topic/a")
    Err(e) => abort(e)
  }
}

///|
test "topic alias state keeps client and server directions independent" {
  let state = match @protocol.TopicAliasState::new(2, 3) {
    Ok(s) => s
    Err(e) => abort(e)
  }
  assert_eq(state.client_to_server_maximum(), 2)
  assert_eq(state.server_to_client_maximum(), 3)
  // 客户端→服务端：plan 发出的 alias 1 对应 client/topic
  match state.plan_outgoing_publish("client/topic") {
    Ok((wire, alias_id)) => {
      assert_eq(wire, "client/topic")
      assert_eq(alias_id, Some(1))
    }
    Err(e) => abort(e)
  }
  // 服务端→客户端：收到 alias 1 建立的是 server/topic，互不干扰
  match state.apply_incoming_publish("server/topic", Some(1)) {
    Ok(t) => assert_eq(t, "server/topic")
    Err(e) => abort(e)
  }
  assert_eq(state.client_to_server_mapping("client/topic"), Some(1))
  assert_eq(state.server_to_client_topic(1), Some("server/topic"))
  // 服务端→客户端上限是 3：alias 3 可接受，alias 4 超上限
  match state.apply_incoming_publish("server/three", Some(3)) {
    Ok(t) => assert_eq(t, "server/three")
    Err(e) => abort(e)
  }
  match state.apply_incoming_publish("server/four", Some(4)) {
    Err(msg) => assert_eq(msg, "topic alias 4 exceeds topic alias maximum 3")
    Ok(_) => abort("alias 4 exceeds server_to_client max 3")
  }
  // 客户端→服务端上限是 2：第二个新主题拿 alias 2，第三个覆盖回 alias 1
  match state.plan_outgoing_publish("client/two") {
    Ok((wire, alias_id)) => {
      assert_eq(wire, "client/two")
      assert_eq(alias_id, Some(2))
    }
    Err(e) => abort(e)
  }
  match state.plan_outgoing_publish("client/topic") {
    Ok((wire, alias_id)) => {
      assert_eq(wire, "")
      assert_eq(alias_id, Some(1))
    }
    Err(e) => abort(e)
  }
}

///|
test "stateful publish encode and decode with topic alias tables" {
  let outbound = unwrap_topic_alias_table(@protocol.TopicAliasTable::new(2))
  let inbound = unwrap_topic_alias_table(@protocol.TopicAliasTable::new(2))
  let pkt_a = @protocol.PublishPacket::new(
    "topic/alpha",
    [0x41],
    @protocol.qos0(),
    false,
    false,
    0,
  )
  // 首帧：带全名 + alias 1 建立映射
  let frame1 = match
    @protocol.encode_publish_with_topic_alias(pkt_a, 5, outbound) {
    Ok(f) => f
    Err(e) => abort(e)
  }
  match @protocol.decode_publish_at_level(frame1, 5) {
    Ok((wire_p, _)) => {
      assert_eq(wire_p.topic, "topic/alpha")
      assert_eq(wire_p.topic_alias, Some(1))
    }
    Err(e) => abort(e)
  }
  match @protocol.decode_publish_with_topic_alias(frame1, 5, inbound) {
    Ok((p, _)) => {
      assert_eq(p.topic, "topic/alpha")
      assert_eq(p.topic_alias, Some(1))
      assert_eq(p.payload, [0x41])
    }
    Err(e) => abort(e)
  }
  // 第二帧同一主题：命中映射，线上省略主题名，接收侧还原
  let frame2 = match
    @protocol.encode_publish_with_topic_alias(pkt_a, 5, outbound) {
    Ok(f) => f
    Err(e) => abort(e)
  }
  match @protocol.decode_publish_at_level(frame2, 5) {
    Ok((wire_p, _)) => {
      assert_eq(wire_p.topic, "")
      assert_eq(wire_p.topic_alias, Some(1))
    }
    Err(e) => abort(e)
  }
  match @protocol.decode_publish_with_topic_alias(frame2, 5, inbound) {
    Ok((p, _)) => {
      assert_eq(p.topic, "topic/alpha")
      assert_eq(p.payload, [0x41])
    }
    Err(e) => abort(e)
  }
  // 第三帧新主题：分配 alias 2 带全名；随后覆盖 alias 1 指向新主题
  let pkt_b = @protocol.PublishPacket::new(
    "topic/beta",
    [0x42],
    @protocol.qos0(),
    false,
    false,
    0,
  )
  let frame3 = match
    @protocol.encode_publish_with_topic_alias(pkt_b, 5, outbound) {
    Ok(f) => f
    Err(e) => abort(e)
  }
  match @protocol.decode_publish_with_topic_alias(frame3, 5, inbound) {
    Ok((p, _)) => assert_eq(p.topic, "topic/beta")
    Err(e) => abort(e)
  }
  // 收到新主题名 + 同一 alias：入站映射被覆盖
  let overwrite_frame = @protocol.encode_publish_at_level(
    @protocol.PublishPacket::new(
      "topic/gamma",
      [0x43],
      @protocol.qos0(),
      false,
      false,
      0,
    ).with_topic_alias(1),
    5,
  )
  match @protocol.decode_publish_with_topic_alias(overwrite_frame, 5, inbound) {
    Ok((p, _)) => assert_eq(p.topic, "topic/gamma")
    Err(e) => abort(e)
  }
  // 之后仅别名 alias 1 还原为覆盖后的新主题
  let alias_only_frame = @protocol.encode_publish_at_level(
    @protocol.PublishPacket::new("", [0x43], @protocol.qos0(), false, false, 0).with_topic_alias(
      1,
    ),
    5,
  )
  match
    @protocol.decode_publish_with_topic_alias(alias_only_frame, 5, inbound) {
    Ok((p, _)) => {
      assert_eq(p.topic, "topic/gamma")
      assert_eq(p.topic_alias, Some(1))
    }
    Err(e) => abort(e)
  }
  // 未映射别名 / 超上限拒绝
  let fresh_inbound = unwrap_topic_alias_table(
    @protocol.TopicAliasTable::new(1),
  )
  match
    @protocol.decode_publish_with_topic_alias(
      alias_only_frame, 5, fresh_inbound,
    ) {
    Err(msg) => assert_eq(msg, "unmapped topic alias: 1")
    Ok(_) => abort("unmapped alias must be rejected")
  }
  let two_inbound = unwrap_topic_alias_table(@protocol.TopicAliasTable::new(1))
  let establish_two = @protocol.encode_publish_at_level(
    @protocol.PublishPacket::new(
      "topic/x",
      [0x58],
      @protocol.qos0(),
      false,
      false,
      0,
    ).with_topic_alias(2),
    5,
  )
  match
    @protocol.decode_publish_with_topic_alias(establish_two, 5, two_inbound) {
    Err(msg) => assert_eq(msg, "topic alias 2 exceeds topic alias maximum 1")
    Ok(_) => abort("over-max alias must be rejected")
  }
  // Topic Alias Maximum=0：发送侧自动不带别名，接收侧按普通主题
  let zero_out = unwrap_topic_alias_table(@protocol.TopicAliasTable::new(0))
  let plain = @protocol.PublishPacket::new(
    "topic/plain",
    [0x50],
    @protocol.qos0(),
    false,
    false,
    0,
  )
  let plain_frame = match
    @protocol.encode_publish_with_topic_alias(plain, 5, zero_out) {
    Ok(f) => f
    Err(e) => abort(e)
  }
  match @protocol.decode_publish_at_level(plain_frame, 5) {
    Ok((p, _)) => {
      assert_eq(p.topic, "topic/plain")
      assert_eq(p.topic_alias, None)
    }
    Err(e) => abort(e)
  }
  // level 4 / 非法主题在 stateful 入口返回 Err
  match @protocol.encode_publish_with_topic_alias(plain, 4, zero_out) {
    Err(msg) => assert_eq(msg, "topic alias requires MQTT 5.0 level 5")
    Ok(_) => abort("level 4 must be rejected")
  }
  let bad = @protocol.PublishPacket::new(
    "bad/+",
    [0x50],
    @protocol.qos0(),
    false,
    false,
    0,
  )
  match @protocol.encode_publish_with_topic_alias(bad, 5, outbound) {
    Err(msg) => assert_true(msg.has_prefix("publish topic invalid: "))
    Ok(_) => abort("wildcard topic must be rejected")
  }
}

///|
test "with_packet_id and with_dup preserve topic alias" {
  let pkt = @protocol.PublishPacket::new(
    "t",
    [0x01],
    @protocol.qos1(),
    false,
    false,
    0,
  ).with_topic_alias(7)
  let with_id = pkt.with_packet_id(9)
  assert_eq(with_id.topic_alias, Some(7))
  assert_eq(with_id.packet_id, 9)
  let with_dup = with_id.with_dup(true)
  assert_true(with_dup.dup)
  assert_eq(with_dup.topic_alias, Some(7))
}
