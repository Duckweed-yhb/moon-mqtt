///|
test "JSON snapshot roundtrip preserves complete session state" {
  let core = @core.ClientCore::new(@protocol.ConnectPacket::new("json-session"))
  let _ = core.feed([0x20, 0x02, 0x00, 0x00])
  let _ = core.publish("out/qos2", [0x10, 0x20], @protocol.qos2())
  let _ = core.feed([0x50, 0x02, 0x00, 0x01])
  core.record_subscription("factory/+", @protocol.qos1())
  let incoming = @protocol.encode_publish(
    @protocol.PublishPacket::new(
      "alarm",
      [0x01],
      @protocol.qos2(),
      false,
      false,
      99,
    ),
  )
  let _ = core.feed(incoming)
  let text = @persistence.encode_json(core.snapshot_session())
  assert_true(text.contains("\"format\": 1"))
  match @persistence.decode_json(text) {
    Err(e) => fail(e)
    Ok(snapshot) =>
      match
        @core.ClientCore::restore_session(
          @protocol.ConnectPacket::new("json-session"),
          snapshot,
        ) {
        Err(e) => fail(e)
        Ok(restored) => {
          assert_eq(restored.replay_bytes(), [[0x62, 0x02, 0x00, 0x01]])
          assert_eq(restored.snapshot_session().inbound_qos2(), [99])
          assert_eq(restored.subscriptions().length(), 1)
          assert_eq(restored.subscriptions()[0].topic, "factory/+")
        }
      }
  }
}

///|
test "JSON snapshot decoder rejects malformed, duplicate and future formats" {
  assert_true(@persistence.decode_json("{") is Err(_))
  assert_true(
    @persistence.decode_json(
      "{\"format\":1,\"format\":1,\"next_id\":1," +
      "\"outbound\":[],\"inbound_qos2\":[],\"subscriptions\":[]}",
    )
    is Err(_),
  )
  assert_true(
    @persistence.decode_json(
      "{\"format\":2,\"next_id\":1,\"outbound\":[]," +
      "\"inbound_qos2\":[],\"subscriptions\":[]}",
    )
    is Err(_),
  )
}
