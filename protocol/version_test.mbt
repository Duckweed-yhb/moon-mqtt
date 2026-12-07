///|
test "3.1.1 level 4 is recognized; other levels are not advertised" {
  assert_eq(@protocol.protocol_level_name(4), Some("MQTT 3.1.1"))
  assert_true(@protocol.is_mqtt_311_level(4))
  // MQTT 5.0 = 5 尚未实现，探测接口必须返回 None，不能对外宣称支持。
  assert_eq(@protocol.protocol_level_name(5), None)
  assert_false(@protocol.is_mqtt_311_level(5))
  assert_eq(@protocol.protocol_level_name(3), None)
  assert_eq(@protocol.protocol_level_name(0), None)
}

///|
test "connect encoder emits the 3.1.1 protocol level byte" {
  let pkt = @protocol.ConnectPacket::new("ver-anchor")
  let bytes = @protocol.encode_connect(pkt)
  // 可变头：00 04 "MQTT" 之后紧跟 Protocol Level 字节。
  assert_eq(bytes[8], @protocol.MQTT_311_LEVEL)
}
