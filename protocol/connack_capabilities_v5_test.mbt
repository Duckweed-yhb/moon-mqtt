///|
/// MQTT 5.0 M5.3 第十五段：CONNACK 服务器能力标志编解码白盒。
///
/// 覆盖 Maximum QoS（0x24）、Retain Available（0x25）、Wildcard Subscription
/// Available（0x28）、Subscription Identifiers Available（0x29）、Shared
/// Subscription Available（0x2A）的合法/非法/缺省/重复/截断/混合段解析，以及
/// 与既有 0x12/0x13 和 flow_control 混合解析的兼容性。

///|
fn[A] cap_test_expect_err(
  result : Result[A, String],
  expected : String,
) -> Unit raise {
  match result {
    Err(e) => assert_eq(e, expected)
    Ok(_) => fail("expected error: " + expected)
  }
}

///|
test "connack capabilities encode and decode roundtrip" {
  let props = @protocol.ConnackCapabilitiesV5Properties::new()
    .with_maximum_qos(1)
    .with_retain_available(0)
    .with_wildcard_subscription_available(0)
    .with_subscription_identifier_available(0)
    .with_shared_subscription_available(0)
  let raw = match @protocol.encode_connack_capabilities_properties(props) {
    Ok(r) => r
    Err(e) => fail(e)
  }
  assert_eq(raw, [0x24, 0x01, 0x25, 0x00, 0x28, 0x00, 0x29, 0x00, 0x2A, 0x00])
  let decoded = match @protocol.decode_connack_capabilities_properties(raw) {
    Ok(v) => v
    Err(e) => fail(e)
  }
  assert_eq(decoded.maximum_qos, Some(1))
  assert_eq(decoded.retain_available, Some(0))
  assert_eq(decoded.wildcard_subscription_available, Some(0))
  assert_eq(decoded.subscription_identifier_available, Some(0))
  assert_eq(decoded.shared_subscription_available, Some(0))
  let empty = match @protocol.decode_connack_capabilities_properties([]) {
    Ok(v) => v
    Err(e) => fail(e)
  }
  assert_eq(empty.maximum_qos, None)
  assert_eq(empty.retain_available, None)
  assert_eq(empty.wildcard_subscription_available, None)
  assert_eq(empty.subscription_identifier_available, None)
  assert_eq(empty.shared_subscription_available, None)
  assert_eq(
    match @protocol.encode_connack_capabilities_properties(empty) {
      Ok(v) => v
      Err(e) => fail(e)
    },
    [],
  )
  assert_eq(@protocol.maximum_qos_default(), 2)
  assert_eq(@protocol.maximum_qos_effective(None), 2)
  assert_eq(@protocol.maximum_qos_effective(Some(0)), 0)
  assert_eq(@protocol.maximum_qos_effective(Some(1)), 1)
  assert_eq(
    match @protocol.encode_maximum_qos(0) {
      Ok(v) => v
      Err(e) => fail(e)
    },
    [0x24, 0x00],
  )
  assert_eq(
    match @protocol.decode_maximum_qos([0x24, 0x01]) {
      Ok(v) => v
      Err(e) => fail(e)
    },
    Some(1),
  )
  assert_eq(
    match @protocol.encode_retain_available(1) {
      Ok(v) => v
      Err(e) => fail(e)
    },
    [0x25, 0x01],
  )
  assert_eq(
    match @protocol.decode_retain_available([0x25, 0x00]) {
      Ok(v) => v
      Err(e) => fail(e)
    },
    Some(0),
  )
  assert_eq(
    match @protocol.encode_wildcard_subscription_available(0) {
      Ok(v) => v
      Err(e) => fail(e)
    },
    [0x28, 0x00],
  )
  assert_eq(
    match @protocol.decode_wildcard_subscription_available([0x28, 0x01]) {
      Ok(v) => v
      Err(e) => fail(e)
    },
    Some(1),
  )
  assert_eq(
    match @protocol.encode_subscription_identifier_available(1) {
      Ok(v) => v
      Err(e) => fail(e)
    },
    [0x29, 0x01],
  )
  assert_eq(
    match @protocol.decode_subscription_identifier_available([0x29, 0x00]) {
      Ok(v) => v
      Err(e) => fail(e)
    },
    Some(0),
  )
  assert_eq(
    match @protocol.encode_shared_subscription_available(0) {
      Ok(v) => v
      Err(e) => fail(e)
    },
    [0x2A, 0x00],
  )
  assert_eq(
    match @protocol.decode_shared_subscription_available([0x2A, 0x01]) {
      Ok(v) => v
      Err(e) => fail(e)
    },
    Some(1),
  )
}

///|
test "connack maximum qos validation and exact errors" {
  cap_test_expect_err(
    @protocol.encode_maximum_qos(-1),
    "maximum qos out of range: -1 (expected 0..1)",
  )
  cap_test_expect_err(
    @protocol.encode_maximum_qos(2),
    "maximum qos out of range: 2 (expected 0..1)",
  )
  cap_test_expect_err(
    @protocol.decode_maximum_qos([0x24]),
    "maximum qos truncated: need 1 value byte, got 0",
  )
  cap_test_expect_err(
    @protocol.decode_maximum_qos([0x24, 0x02]),
    "maximum qos out of range: 2 (expected 0..1)",
  )
  cap_test_expect_err(
    @protocol.decode_maximum_qos([0x24, 0x01, 0x24, 0x00]),
    "duplicate maximum qos property",
  )
  cap_test_expect_err(
    @protocol.decode_maximum_qos([0x25, 0x01]),
    "unsupported property id 0x25 in maximum qos parser",
  )
}

///|
test "connack availability flags validation and exact errors" {
  cap_test_expect_err(
    @protocol.encode_retain_available(2),
    "retain available out of range: 2 (expected 0..1)",
  )
  cap_test_expect_err(
    @protocol.encode_retain_available(-1),
    "retain available out of range: -1 (expected 0..1)",
  )
  cap_test_expect_err(
    @protocol.decode_retain_available([0x25]),
    "retain available truncated: need 1 value byte, got 0",
  )
  cap_test_expect_err(
    @protocol.decode_retain_available([0x25, 0x02]),
    "retain available out of range: 2 (expected 0..1)",
  )
  cap_test_expect_err(
    @protocol.decode_retain_available([0x25, 0x00, 0x25, 0x01]),
    "duplicate retain available property",
  )
  cap_test_expect_err(
    @protocol.decode_retain_available([0x24, 0x01]),
    "unsupported property id 0x24 in retain available parser",
  )
  cap_test_expect_err(
    @protocol.encode_wildcard_subscription_available(2),
    "wildcard subscription available out of range: 2 (expected 0..1)",
  )
  cap_test_expect_err(
    @protocol.encode_wildcard_subscription_available(-1),
    "wildcard subscription available out of range: -1 (expected 0..1)",
  )
  cap_test_expect_err(
    @protocol.decode_wildcard_subscription_available([0x28]),
    "wildcard subscription available truncated: need 1 value byte, got 0",
  )
  cap_test_expect_err(
    @protocol.decode_wildcard_subscription_available([0x28, 0x02]),
    "wildcard subscription available out of range: 2 (expected 0..1)",
  )
  cap_test_expect_err(
    @protocol.decode_wildcard_subscription_available([0x28, 0x00, 0x28, 0x01]),
    "duplicate wildcard subscription available property",
  )
  cap_test_expect_err(
    @protocol.decode_wildcard_subscription_available([0x24, 0x01]),
    "unsupported property id 0x24 in wildcard subscription available parser",
  )
  cap_test_expect_err(
    @protocol.encode_subscription_identifier_available(2),
    "subscription identifier available out of range: 2 (expected 0..1)",
  )
  cap_test_expect_err(
    @protocol.encode_subscription_identifier_available(-1),
    "subscription identifier available out of range: -1 (expected 0..1)",
  )
  cap_test_expect_err(
    @protocol.decode_subscription_identifier_available([0x29]),
    "subscription identifier available truncated: need 1 value byte, got 0",
  )
  cap_test_expect_err(
    @protocol.decode_subscription_identifier_available([0x29, 0x02]),
    "subscription identifier available out of range: 2 (expected 0..1)",
  )
  cap_test_expect_err(
    @protocol.decode_subscription_identifier_available([0x29, 0x00, 0x29, 0x01]),
    "duplicate subscription identifier available property",
  )
  cap_test_expect_err(
    @protocol.decode_subscription_identifier_available([0x24, 0x01]),
    "unsupported property id 0x24 in subscription identifier available parser",
  )
  cap_test_expect_err(
    @protocol.encode_shared_subscription_available(2),
    "shared subscription available out of range: 2 (expected 0..1)",
  )
  cap_test_expect_err(
    @protocol.encode_shared_subscription_available(-1),
    "shared subscription available out of range: -1 (expected 0..1)",
  )
  cap_test_expect_err(
    @protocol.decode_shared_subscription_available([0x2A]),
    "shared subscription available truncated: need 1 value byte, got 0",
  )
  cap_test_expect_err(
    @protocol.decode_shared_subscription_available([0x2A, 0x02]),
    "shared subscription available out of range: 2 (expected 0..1)",
  )
  cap_test_expect_err(
    @protocol.decode_shared_subscription_available([0x2A, 0x00, 0x2A, 0x01]),
    "duplicate shared subscription available property",
  )
  cap_test_expect_err(
    @protocol.decode_shared_subscription_available([0x24, 0x01]),
    "unsupported property id 0x24 in shared subscription available parser",
  )
}

///|
test "connack capabilities strict parser errors" {
  cap_test_expect_err(
    @protocol.decode_connack_capabilities_properties([0x12, 0x00, 0x01, 0x41]),
    "unsupported property id 0x12 in connack capabilities property parser",
  )
  cap_test_expect_err(
    @protocol.decode_connack_capabilities_properties([0x24, 0x01, 0x24, 0x00]),
    "duplicate maximum qos property",
  )
  cap_test_expect_err(
    @protocol.decode_connack_capabilities_properties([0x28]),
    "wildcard subscription available truncated: need 1 value byte, got 0",
  )
  cap_test_expect_err(
    @protocol.decode_connack_capabilities_properties([0x30, 0x00]),
    "unsupported property id 0x30 in connack capabilities property parser",
  )
  cap_test_expect_err(
    @protocol.encode_connack_capabilities_properties(
      @protocol.ConnackCapabilitiesV5Properties::new().with_maximum_qos(2),
    ),
    "maximum qos out of range: 2 (expected 0..1)",
  )
}

///|
test "connack capabilities mixed parser preserves 0x12 0x13 chain" {
  let mixed : Array[Int32] = [
    0x11, 0x00, 0x00, 0x00, 0x3C, 0x19, 0x01, 0x22, 0x00, 0x0A, 0x21, 0x00, 0x14,
    0x27, 0x00, 0x1E, 0x84, 0x80, 0x12, 0x00, 0x06, 0x61, 0x75, 0x74, 0x6F, 0x2D,
    0x31, 0x13, 0x00, 0x0A, 0x24, 0x01, 0x25, 0x00, 0x28, 0x00, 0x29, 0x00, 0x2A,
    0x00,
  ]
  let caps = match @protocol.decode_connack_capabilities_mixed(mixed) {
    Ok(v) => v
    Err(e) => fail(e)
  }
  assert_eq(caps.maximum_qos, Some(1))
  assert_eq(caps.retain_available, Some(0))
  assert_eq(caps.wildcard_subscription_available, Some(0))
  assert_eq(caps.subscription_identifier_available, Some(0))
  assert_eq(caps.shared_subscription_available, Some(0))
  let assignment = match @protocol.decode_connack_assignment_mixed(mixed) {
    Ok(v) => v
    Err(e) => fail(e)
  }
  assert_eq(assignment.assigned_client_identifier, Some("auto-1"))
  assert_eq(assignment.server_keep_alive, Some(10))
  cap_test_expect_err(
    @protocol.decode_connack_capabilities_mixed([0x30, 0x00]),
    "unsupported property id 0x30 in connack capabilities parser",
  )
  cap_test_expect_err(
    @protocol.decode_connack_capabilities_mixed([0x11, 0x00, 0x00]),
    "property 0x11 truncated: need 4 value bytes, got 2",
  )
  cap_test_expect_err(
    @protocol.decode_connack_capabilities_mixed([0x12, 0x00, 0x05, 0x41]),
    "assigned client identifier truncated: need 5 value bytes, got 1",
  )
  cap_test_expect_err(
    @protocol.decode_connack_capabilities_mixed([0x12, 0x00, 0x00]),
    "assigned client identifier must not be empty",
  )
}

///|
test "connack capabilities frame decode and flow control compatibility" {
  let props : Array[Int32] = [
    0x22, 0x00, 0x0A, 0x24, 0x01, 0x25, 0x00, 0x28, 0x00, 0x29, 0x01, 0x2A, 0x00,
    0x27, 0x00, 0x1E, 0x84, 0x80, 0x21, 0x00, 0x14,
  ]
  let body : Array[Int32] = [0x00, 0x00]
  for b in @protocol.encode_properties(props) {
    body.push(b)
  }
  let frame : Array[Int32] = [0x20, body.length()]
  for b in body {
    frame.push(b)
  }
  let caps = match @protocol.decode_connack_capabilities_frame(frame) {
    Ok(v) => v
    Err(e) => fail(e)
  }
  assert_eq(caps.maximum_qos, Some(1))
  assert_eq(caps.retain_available, Some(0))
  assert_eq(caps.wildcard_subscription_available, Some(0))
  assert_eq(caps.subscription_identifier_available, Some(1))
  assert_eq(caps.shared_subscription_available, Some(0))
  let flow = match @protocol.decode_connack_flow_control(frame) {
    Ok(v) => v
    Err(e) => fail(e)
  }
  assert_eq(flow.0, Some(20))
  assert_eq(flow.1, Some(2000000U))
}
