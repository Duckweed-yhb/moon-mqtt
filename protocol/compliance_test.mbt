/// MQTT 3.1.1 协议合规性边界回归。
///
/// 覆盖五类对端违规字节流：畸形剩余长度、非法固定头 flags、UTF-8 禁止字符、
/// Topic Name / Topic Filter 边界、帧长与资源上限。每条用例都是可独立复跑的
/// 字节流断言，不依赖网络或 broker。

///|
/// 合法的 QoS0 PUBLISH 帧：topic "a"，payload [0x01]。
/// body = 00 01 61 + 01 → rlen=4。
fn qos0_publish_frame() -> Array[Int32] {
  return [0x30, 0x04, 0x00, 0x01, 0x61, 0x01]
}

///|
test "remaining length: declared longer than the frame is rejected" {
  // 声明 rlen=6，实际 body 只有 4 字节。
  let data = [0x30, 0x06, 0x00, 0x01, 0x61, 0x01]
  assert_true(
    match @protocol.decode_publish(data) {
      Err(_) => true
      Ok(_) => false
    },
  )
}

///|
test "remaining length: trailing bytes after payload are rejected" {
  let frame = qos0_publish_frame()
  let data : Array[Int32] = []
  for b in frame {
    data.push(b)
  }
  data.push(0x00) // 尾部多出来的字节
  assert_true(
    match @protocol.decode_publish(data) {
      Err(e) => e.contains("trailing")
      Ok(_) => false
    },
  )
}

///|
test "remaining length: five continuation bytes are rejected" {
  // 剩余长度占 5 个续传字节，超过 §2.2.3 的 4 字节上限。
  let data = [0x30, 0x80, 0x80, 0x80, 0x80, 0x01, 0x00, 0x00]
  assert_true(
    match @protocol.decode_packet(data) {
      Err(_) => true
      Ok(_) => false
    },
  )
}

///|
test "remaining length: zero-length publish is rejected" {
  assert_true(
    match @protocol.decode_publish([0x30, 0x00]) {
      Err(_) => true
      Ok(_) => false
    },
  )
}

///|
test "reserved flags are rejected on ack and rel packets" {
  // PUBACK / PUBREC / PUBCOMP 低四位必须为 0；PUBREL 固定头必须是 0x62。
  let cases : Array[Array[Int32]] = [
    [0x41, 0x02, 0x00, 0x07], // PUBACK flags=0x01
    [0x51, 0x02, 0x00, 0x07], // PUBREC flags=0x01
    [0x71, 0x02, 0x00, 0x07], // PUBCOMP flags=0x01
    [0x60, 0x02, 0x00, 0x07], // PUBREL flags=0x00（应为 0x02）
    [0x91, 0x04, 0x00, 0x07, 0x01, 0x80], // SUBACK flags=0x01
    [0xB1, 0x02, 0x00, 0x07], // UNSUBACK flags=0x01
  ]
  for data in cases {
    assert_true(
      match @protocol.decode_packet(data) {
        Err(_) => true
        Ok(_) => false
      },
    )
  }
}

///|
test "reserved packet types 0 and 15 are rejected" {
  assert_true(
    match @protocol.decode_packet([0x00, 0x00]) {
      Err(_) => true
      Ok(_) => false
    },
  )
  assert_true(
    match @protocol.decode_packet([0xF0, 0x00]) {
      Err(_) => true
      Ok(_) => false
    },
  )
}

///|
test "publish qos3 in flags field is rejected" {
  // 0x36：flags 里 QoS 位 = 3，规范只允许 0/1/2。
  assert_true(
    match @protocol.decode_publish([0x36, 0x03, 0x00, 0x01, 0x61]) {
      Err(_) => true
      Ok(_) => false
    },
  )
}

///|
test "utf8 decode rejects NUL character" {
  assert_true(
    match @protocol.utf8_decode([0x00], 0, 1) {
      Err(_) => true
      Ok(_) => false
    },
  )
  // 走字符串读取路径：2 字节长度前缀 + 1 字节 NUL。
  let r = @protocol.ByteReader::new([0x00, 0x01, 0x00])
  assert_true(
    match r.read_string(0) {
      Err(_) => true
      Ok(_) => false
    },
  )
}

///|
test "utf8 decode rejects noncharacters FDD0-FDEF FFFE FFFF" {
  // U+FDD0 = EF B7 90
  assert_true(
    match @protocol.utf8_decode([0xEF, 0xB7, 0x90], 0, 3) {
      Err(_) => true
      Ok(_) => false
    },
  )
  // U+FFFE = EF BF BE
  assert_true(
    match @protocol.utf8_decode([0xEF, 0xBF, 0xBE], 0, 3) {
      Err(_) => true
      Ok(_) => false
    },
  )
  // U+FFFF = EF BF BF
  assert_true(
    match @protocol.utf8_decode([0xEF, 0xBF, 0xBF], 0, 3) {
      Err(_) => true
      Ok(_) => false
    },
  )
}

///|
test "utf8 decode still accepts plain ascii and cjk" {
  for s in ["MQTT", "测", "a/b"] {
    let enc = @protocol.utf8_encode(s)
    match @protocol.utf8_decode(enc, 0, enc.length()) {
      Ok(d) => assert_eq(d, s)
      Err(e) => fail("strict decode rejected valid string: " + e)
    }
  }
}

///|
test "topic name length boundary 65535 accepted, 65536 rejected" {
  let ok = "a".repeat(65535)
  let too_long = "a".repeat(65536)
  assert_true(@protocol.validate_topic_name(ok) is Ok(_))
  match @protocol.validate_topic_name(too_long) {
    Err(e) => assert_true(e.contains("too long"))
    Ok(_) => fail("65536-byte topic must be rejected")
  }
}

///|
test "topic filter length boundary 65535 accepted, 65536 rejected" {
  let ok = "a".repeat(65535)
  let too_long = "a".repeat(65536)
  assert_true(@protocol.validate_topic_filter(ok) is Ok(_))
  match @protocol.validate_topic_filter(too_long) {
    Err(e) => assert_true(e.contains("too long"))
    Ok(_) => fail("65536-byte filter must be rejected")
  }
}

///|
test "topic name accepts trailing slash empty level and system prefix" {
  assert_true(@protocol.is_valid_topic_name("a/b/"))
  assert_true(@protocol.is_valid_topic_name("a//b"))
  assert_true(@protocol.is_valid_topic_name("$SYS/broker"))
}

///|
test "topic name rejects wildcard-only names" {
  assert_false(@protocol.is_valid_topic_name("#"))
  assert_false(@protocol.is_valid_topic_name("+"))
}
