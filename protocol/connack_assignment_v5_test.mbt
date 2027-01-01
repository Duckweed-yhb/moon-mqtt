///|
test "connack assignment encode and decode roundtrip" {
  let props = @protocol.ConnackAssignmentV5Properties::new()
    .with_assigned_client_identifier("auto-abc-123")
    .with_server_keep_alive(10)
  let raw = match @protocol.encode_connack_assignment_properties(props) {
    Ok(r) => r
    Err(e) => fail(e)
  }
  assert_eq(raw, [
    0x12, 0x00, 0x0C, 0x61, 0x75, 0x74, 0x6F, 0x2D, 0x61, 0x62, 0x63, 0x2D, 0x31,
    0x32, 0x33, 0x13, 0x00, 0x0A,
  ])
  let decoded = match @protocol.decode_connack_assignment_properties(raw) {
    Ok(v) => v
    Err(e) => fail(e)
  }
  assert_eq(decoded.assigned_client_identifier, Some("auto-abc-123"))
  assert_eq(decoded.server_keep_alive, Some(10))
  let empty = match @protocol.decode_connack_assignment_properties([]) {
    Ok(v) => v
    Err(e) => fail(e)
  }
  assert_eq(empty.assigned_client_identifier, None)
  assert_eq(empty.server_keep_alive, None)
  assert_eq(
    match @protocol.encode_connack_assignment_properties(empty) {
      Ok(v) => v
      Err(e) => fail(e)
    },
    [],
  )
  let id_only = match
    @protocol.decode_assigned_client_identifier([
      0x12, 0x00, 0x06, 0x61, 0x75, 0x74, 0x6F, 0x2D, 0x31,
    ]) {
    Ok(v) => v
    Err(e) => fail(e)
  }
  assert_eq(id_only, Some("auto-1"))
  assert_eq(
    match @protocol.encode_assigned_client_identifier("auto-1") {
      Ok(v) => v
      Err(e) => fail(e)
    },
    [0x12, 0x00, 0x06, 0x61, 0x75, 0x74, 0x6F, 0x2D, 0x31],
  )
  assert_eq(
    match @protocol.encode_server_keep_alive(0) {
      Ok(v) => v
      Err(e) => fail(e)
    },
    [0x13, 0x00, 0x00],
  )
  assert_eq(
    match @protocol.encode_server_keep_alive(65535) {
      Ok(v) => v
      Err(e) => fail(e)
    },
    [0x13, 0xFF, 0xFF],
  )
  assert_eq(
    match @protocol.decode_server_keep_alive([0x13, 0x00, 0x00]) {
      Ok(v) => v
      Err(e) => fail(e)
    },
    Some(0),
  )
  assert_eq(
    match @protocol.decode_server_keep_alive([0x13, 0xFF, 0xFF]) {
      Ok(v) => v
      Err(e) => fail(e)
    },
    Some(65535),
  )
}

///|
test "connack assigned client identifier validation and exact errors" {
  match @protocol.encode_assigned_client_identifier("") {
    Err(e) => assert_eq(e, "assigned client identifier must not be empty")
    Ok(_) => fail("expected empty assigned client identifier to be rejected")
  }
  match @protocol.encode_assigned_client_identifier("a\u{0000}b") {
    Err(e) => assert_eq(e, "assigned client identifier contains NUL")
    Ok(_) => fail("expected NUL assigned client identifier to be rejected")
  }
  match @protocol.decode_assigned_client_identifier([0x12, 0x00]) {
    Err(e) =>
      assert_eq(
        e, "assigned client identifier truncated: need 2 length bytes, got 1",
      )
    Ok(_) => fail("expected truncated length to be rejected")
  }
  match
    @protocol.decode_assigned_client_identifier([0x12, 0x00, 0x05, 0x41, 0x42]) {
    Err(e) =>
      assert_eq(
        e, "assigned client identifier truncated: need 5 value bytes, got 2",
      )
    Ok(_) => fail("expected truncated value to be rejected")
  }
  match @protocol.decode_assigned_client_identifier([0x12, 0x00, 0x00]) {
    Err(e) => assert_eq(e, "assigned client identifier must not be empty")
    Ok(_) => fail("expected empty assigned client identifier to be rejected")
  }
  match
    @protocol.decode_assigned_client_identifier([
      0x12, 0x00, 0x01, 0x41, 0x12, 0x00, 0x01, 0x42,
    ]) {
    Err(e) => assert_eq(e, "duplicate assigned client identifier property")
    Ok(_) => fail("expected duplicate to be rejected")
  }
  match @protocol.decode_assigned_client_identifier([0x13, 0x00, 0x01]) {
    Err(e) =>
      assert_eq(
        e, "unsupported property id 0x13 in assigned client identifier parser",
      )
    Ok(_) => fail("expected unknown property id to be rejected")
  }
  match
    @protocol.decode_assigned_client_identifier([0x12, 0x00, 0x02, 0xC3, 0x28]) {
    Err(e) =>
      assert_true(e.has_prefix("assigned client identifier invalid UTF-8:"))
    Ok(_) => fail("expected invalid UTF-8 to be rejected")
  }
}

///|
test "connack server keep alive validation and exact errors" {
  match @protocol.encode_server_keep_alive(-1) {
    Err(e) =>
      assert_eq(e, "server keep alive out of range: -1 (expected 0..65535)")
    Ok(_) => fail("expected -1 server keep alive to be rejected")
  }
  match @protocol.encode_server_keep_alive(65536) {
    Err(e) =>
      assert_eq(e, "server keep alive out of range: 65536 (expected 0..65535)")
    Ok(_) => fail("expected 65536 server keep alive to be rejected")
  }
  match @protocol.decode_server_keep_alive([0x13]) {
    Err(e) =>
      assert_eq(e, "server keep alive truncated: need 2 value bytes, got 0")
    Ok(_) => fail("expected missing value to be rejected")
  }
  match
    @protocol.decode_server_keep_alive([0x13, 0x00, 0x01, 0x13, 0x00, 0x02]) {
    Err(e) => assert_eq(e, "duplicate server keep alive property")
    Ok(_) => fail("expected duplicate server keep alive to be rejected")
  }
  match @protocol.decode_server_keep_alive([0x12, 0x00, 0x01, 0x41]) {
    Err(e) =>
      assert_eq(e, "unsupported property id 0x12 in server keep alive parser")
    Ok(_) => fail("expected unknown property id to be rejected")
  }
  match @protocol.decode_server_keep_alive([0x13, 0x00]) {
    Err(e) =>
      assert_eq(e, "server keep alive truncated: need 2 value bytes, got 1")
    Ok(_) => fail("expected one-byte value to be rejected")
  }
}

///|
test "connack assignment strict and mixed parsers" {
  match @protocol.decode_connack_assignment_properties([0x21, 0x00, 0x0A]) {
    Err(e) =>
      assert_eq(
        e, "unsupported property id 0x21 in connack assignment property parser",
      )
    Ok(_) => fail("expected unknown property in strict parser to be rejected")
  }
  match
    @protocol.decode_connack_assignment_properties([
      0x12, 0x00, 0x01, 0x41, 0x12, 0x00, 0x01, 0x42,
    ]) {
    Err(e) => assert_eq(e, "duplicate assigned client identifier property")
    Ok(_) => fail("expected duplicate 0x12 in strict parser to be rejected")
  }
  match
    @protocol.decode_connack_assignment_properties([
      0x13, 0x00, 0x01, 0x13, 0x00, 0x02,
    ]) {
    Err(e) => assert_eq(e, "duplicate server keep alive property")
    Ok(_) => fail("expected duplicate 0x13 in strict parser to be rejected")
  }
  let mixed = match
    @protocol.decode_connack_assignment_mixed([
      0x11, 0x00, 0x00, 0x00, 0x3C, 0x19, 0x01, 0x22, 0x00, 0x05, 0x21, 0x00, 0x14,
      0x27, 0x00, 0x1E, 0x84, 0x80, 0x12, 0x00, 0x06, 0x61, 0x75, 0x74, 0x6F, 0x2D,
      0x31, 0x13, 0x00, 0x0A,
    ]) {
    Ok(v) => v
    Err(e) => fail(e)
  }
  assert_eq(mixed.assigned_client_identifier, Some("auto-1"))
  assert_eq(mixed.server_keep_alive, Some(10))
  match @protocol.decode_connack_assignment_mixed([0x1F, 0x00, 0x01, 0x41]) {
    Err(e) =>
      assert_eq(e, "unsupported property id 0x1f in connack assignment parser")
    Ok(_) => fail("expected unknown property in mixed parser to be rejected")
  }
  match @protocol.decode_connack_assignment_mixed([0x11, 0x00, 0x00]) {
    Err(e) => assert_eq(e, "property 0x11 truncated: need 4 value bytes, got 2")
    Ok(_) => fail("expected truncated skipped property to be rejected")
  }
}

///|
fn test_contains_bytes(data : Array[Int32], needle : Array[Int32]) -> Bool {
  if needle.length() == 0 {
    return true
  }
  if data.length() < needle.length() {
    return false
  }
  let limit = data.length() - needle.length() + 1
  for start in 0..<limit {
    let mut same = true
    for j in 0..<needle.length() {
      if data[start + j] != needle[j] {
        same = false
        break
      }
    }
    if same {
      return true
    }
  }
  false
}

///|
test "connack assignment frame decode and with_client_id" {
  let props = match
    @protocol.encode_connack_assignment_properties(
      @protocol.ConnackAssignmentV5Properties::new()
      .with_assigned_client_identifier("auto-1")
      .with_server_keep_alive(10),
    ) {
    Err(e) => fail(e)
    Ok(v) => v
  }
  // 混合段加入 0x22 Topic Alias Maximum = 10，模拟真实 Mosquitto 2.1.4。
  let mixed : Array[Int32] = [0x22, 0x00, 0x0A]
  for b in props {
    mixed.push(b)
  }
  let body : Array[Int32] = [0x00, 0x00]
  for b in @protocol.encode_properties(mixed) {
    body.push(b)
  }
  let frame : Array[Int32] = [0x20, body.length()]
  for b in body {
    frame.push(b)
  }
  let parsed = match @protocol.decode_connack_assignment_frame(frame) {
    Ok(v) => v
    Err(e) => fail(e)
  }
  assert_eq(parsed.assigned_client_identifier, Some("auto-1"))
  assert_eq(parsed.server_keep_alive, Some(10))
  let base = @protocol.ConnectPacket::new("").with_keep_alive(10)
  let reassigned = base.with_client_id("auto-1")
  assert_eq(base.client_id, "")
  assert_eq(reassigned.client_id, "auto-1")
  assert_eq(reassigned.keep_alive, 10)
  let encoded = @protocol.encode_connect_at_level(reassigned, 5)
  assert_true(
    test_contains_bytes(encoded, [0x61, 0x75, 0x74, 0x6F, 0x2D, 0x31]),
  )
}
