///|
/// 测试辅助：按稳定标签取回失败类别（避开跨包枚举变体的只读限制）。
fn kind(label : String) -> @persistence.RecoveryFailureKind {
  @persistence.failure_kind_from_label(label).unwrap()
}

///|
test "recovery metrics count outcomes and expose HELP/TYPE without leaking session content" {
  let core = @core.ClientCore::new(@protocol.ConnectPacket::new("priv-guard"))
  let _ = core.feed([0x20, 0x02, 0x00, 0x00])
  let _ = core.publish("factory/private/alarm", [0xDE, 0xAD], @protocol.qos2())
  let summary = @persistence.summarize(core.snapshot_session())
  assert_eq(summary.recovery_records(), 1)

  let metrics = @persistence.RecoveryMetrics::new()
  metrics.record_success(summary)
  metrics.record_failure(kind("snapshot_decode"))
  metrics.record_failure(kind("subscription"))

  assert_eq(metrics.success_count(), 1)
  assert_eq(metrics.failure_count(), 2)
  assert_eq(metrics.records_recovered(), 1)
  assert_eq(metrics.failure_count_of(kind("snapshot_decode")), 1)
  assert_eq(metrics.failure_count_of(kind("subscription")), 1)

  let exposition = metrics.to_prometheus()
  // 每个指标都有 HELP 与 TYPE
  assert_true(exposition.contains("# HELP moon_mqtt_recovery_attempts_total"))
  assert_true(
    exposition.contains("# TYPE moon_mqtt_recovery_attempts_total counter"),
  )
  assert_true(exposition.contains("# HELP moon_mqtt_recovery_failures_total"))
  assert_true(
    exposition.contains("# TYPE moon_mqtt_recovery_failures_total counter"),
  )
  assert_true(
    exposition.contains("# HELP moon_mqtt_recovery_records_recovered_total"),
  )
  assert_true(
    exposition.contains(
      "# TYPE moon_mqtt_recovery_records_recovered_total counter",
    ),
  )
  // 计数样本与分类标签
  assert_true(
    exposition.contains(
      "moon_mqtt_recovery_attempts_total{result=\"success\"} 1",
    ),
  )
  assert_true(
    exposition.contains(
      "moon_mqtt_recovery_attempts_total{result=\"failure\"} 2",
    ),
  )
  assert_true(
    exposition.contains(
      "moon_mqtt_recovery_failures_total{kind=\"snapshot_decode\"} 1",
    ),
  )
  assert_true(
    exposition.contains(
      "moon_mqtt_recovery_failures_total{kind=\"subscription\"} 1",
    ),
  )
  assert_true(
    exposition.contains("moon_mqtt_recovery_records_recovered_total 1"),
  )
  // 五个类别标签固定出现，即使计数为零
  assert_true(exposition.contains("kind=\"outbound_inflight\""))
  assert_true(exposition.contains("kind=\"inbound_qos2\""))
  assert_true(exposition.contains("kind=\"other\""))
  // 不得泄露主题、客户端标识或载荷线索
  assert_false(exposition.contains("factory/private/alarm"))
  assert_false(exposition.contains("priv-guard"))
}

///|
test "classifiers map stable error prefixes to failure kinds" {
  assert_eq(
    @persistence.classify_snapshot_decode_error(
      "invalid session snapshot JSON: syntax error",
    ),
    kind("snapshot_decode"),
  )
  assert_eq(
    @persistence.classify_snapshot_decode_error(
      "unsupported session snapshot format: 2",
    ),
    kind("snapshot_decode"),
  )
  assert_eq(
    @persistence.classify_snapshot_decode_error("unexpected internal error"),
    kind("other"),
  )

  assert_eq(
    @persistence.classify_restore_error(
      "outbound: restore item 0: bad publish bytes: truncated",
    ),
    kind("outbound_inflight"),
  )
  assert_eq(
    @persistence.classify_restore_error("inbound_qos2 item 3: bad packet id"),
    kind("inbound_qos2"),
  )
  assert_eq(
    @persistence.classify_restore_error("subscription item 1: duplicate topic"),
    kind("subscription"),
  )
  assert_eq(
    @persistence.classify_restore_error("unknown: something else"),
    kind("other"),
  )
}

///|
test "recovered records accumulate across successful restores" {
  let core1 = @core.ClientCore::new(@protocol.ConnectPacket::new("acc-1"))
  let _ = core1.feed([0x20, 0x02, 0x00, 0x00])
  let _ = core1.publish("a/one", [0x01], @protocol.qos1())
  let _ = core1.publish("a/two", [0x02], @protocol.qos2())

  let core2 = @core.ClientCore::new(@protocol.ConnectPacket::new("acc-2"))
  let _ = core2.feed([0x20, 0x02, 0x00, 0x00])

  let metrics = @persistence.RecoveryMetrics::new()
  metrics.record_success(@persistence.summarize(core1.snapshot_session()))
  metrics.record_success(@persistence.summarize(core2.snapshot_session()))

  assert_eq(metrics.success_count(), 2)
  assert_eq(metrics.failure_count(), 0)
  // 两条在途 + 空会话：恢复记录总数为 2
  assert_eq(metrics.records_recovered(), 2)
  let exposition = metrics.to_prometheus()
  assert_true(
    exposition.contains("moon_mqtt_recovery_records_recovered_total 2"),
  )
}
