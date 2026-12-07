///|
test "snapshot summary reports recovery state without payload data" {
  let core = @core.ClientCore::new(@protocol.ConnectPacket::new("summary"))
  let _ = core.feed([0x20, 0x02, 0x00, 0x00])
  let _ = core.publish("factory/private/alarm", [1, 2, 3], @protocol.qos2())
  let summary = @persistence.summarize(core.snapshot_session())
  assert_eq(summary.outbound_inflight(), 1)
  assert_eq(summary.inbound_qos2(), 0)
  assert_eq(summary.subscriptions(), 0)
  assert_eq(summary.recovery_records(), 1)
  assert_true(summary.requires_recovery())
  let line = summary.to_log_line()
  assert_true(line.contains("outbound_inflight=1"))
  assert_false(line.contains("factory/private/alarm"))
  assert_true(line.contains("recovery_records=1"))
  assert_eq(
    summary.to_json(),
    "{\"next_packet_id\":2,\"outbound_inflight\":1,\"inbound_qos2\":0,\"subscriptions\":0,\"recovery_records\":1,\"requires_recovery\":true}",
  )
  let metrics = summary.to_prometheus()
  assert_true(metrics.contains("moon_mqtt_outbound_inflight 1\n"))
  assert_true(metrics.contains("moon_mqtt_recovery_records 1\n"))
  assert_false(metrics.contains("factory/private/alarm"))
}

///|
test "empty session summary does not request recovery work" {
  let core = @core.ClientCore::new(@protocol.ConnectPacket::new("empty"))
  let summary = @persistence.summarize(core.snapshot_session())
  assert_eq(summary.recovery_records(), 0)
  assert_false(summary.requires_recovery())
  assert_true(summary.to_json().contains("\"requires_recovery\":false"))
}
