///|
test "level 4 is the supported 3.1.1 level; level 5 has a name but is not advertised as supported" {
  assert_eq(@protocol.protocol_level_name(4), Some("MQTT 3.1.1"))
  assert_true(@protocol.is_mqtt_311_level(4))
  // M5.1：级别 5 有名字了（用于版本协商探测），但 is_mqtt_311_level 仍只认 4，
  // 「对外只把 3.1.1 报为受支持」这条不变。
  assert_eq(@protocol.protocol_level_name(5), Some("MQTT 5.0"))
  assert_false(@protocol.is_mqtt_311_level(5))
  assert_true(@protocol.is_mqtt_5_level(5))
  assert_true(@protocol.is_negotiable_level(4))
  assert_true(@protocol.is_negotiable_level(5))
  assert_false(@protocol.is_negotiable_level(3))
  assert_eq(@protocol.protocol_level_name(3), None)
  assert_eq(@protocol.protocol_level_name(0), None)
}

///|
test "connect encoder emits the 3.1.1 protocol level byte" {
  let pkt = @protocol.ConnectPacket::new("ver-anchor")
  let bytes = @protocol.encode_connect(pkt)
  // 可变头：00 04 "MQTT" 之后紧跟 Protocol Level 字节。
  assert_eq(bytes[8], @protocol.MQTT_311_LEVEL)
  // 显式 level=4 的入口与默认入口逐字节相同。
  assert_eq(
    @protocol.encode_connect_at_level(pkt, @protocol.MQTT_311_LEVEL),
    bytes,
  )
}
