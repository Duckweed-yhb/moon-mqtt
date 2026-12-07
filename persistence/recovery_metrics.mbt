///|
/// 会话恢复失败的稳定分类。分类标签只取枚举映射出的固定 token，
/// 不携带 client id、主题、过滤器或消息载荷，可直接进入监控系统。
#derive(Eq, Debug)
pub enum RecoveryFailureKind {
  SnapshotDecode // JSON 语法 / 字段类型 / 重复键 / 未知格式版本
  OutboundInflight // 出站在途报文损坏或阶段-QoS 错配
  InboundQos2 // 入站 QoS2 去重集合含越界或重复 packet_id
  Subscription // 已确认订阅含非法过滤器、重复主题或非法 QoS
  Other // 无法归入上述类别的其它恢复错误
}

///|
pub extend RecoveryFailureKind with Eq::{not_equal, equal}

///|
pub extend RecoveryFailureKind with @moonbitlang/core/debug.Debug::{to_repr}

///|
/// 稳定的 Prometheus 标签值；新增类别时追加，已有 token 勿改。
pub fn RecoveryFailureKind::to_label(self : RecoveryFailureKind) -> String {
  match self {
    RecoveryFailureKind::SnapshotDecode => "snapshot_decode"
    RecoveryFailureKind::OutboundInflight => "outbound_inflight"
    RecoveryFailureKind::InboundQos2 => "inbound_qos2"
    RecoveryFailureKind::Subscription => "subscription"
    RecoveryFailureKind::Other => "other"
  }
}

///|
/// 标签值反查类别；未知 token 返回 None。与 `to_label` 互为往返。
pub fn failure_kind_from_label(label : String) -> RecoveryFailureKind? {
  match label {
    "snapshot_decode" => Some(RecoveryFailureKind::SnapshotDecode)
    "outbound_inflight" => Some(RecoveryFailureKind::OutboundInflight)
    "inbound_qos2" => Some(RecoveryFailureKind::InboundQos2)
    "subscription" => Some(RecoveryFailureKind::Subscription)
    "other" => Some(RecoveryFailureKind::Other)
    _ => None
  }
}

///|
/// 把 `decode_json` 返回的错误归入稳定类别。解码层错误以固定前缀开头，
/// 分类只看前缀，不把原始错误文本（可能夹带主题等信息）放进指标。
pub fn classify_snapshot_decode_error(e : String) -> RecoveryFailureKind {
  if e.has_prefix("invalid session snapshot JSON") ||
    e.has_prefix("unsupported session snapshot format") {
    RecoveryFailureKind::SnapshotDecode
  } else {
    RecoveryFailureKind::Other
  }
}

///|
/// 把 `ClientCore::restore_session` 返回的错误归入稳定类别。
pub fn classify_restore_error(e : String) -> RecoveryFailureKind {
  if e.has_prefix("outbound:") {
    RecoveryFailureKind::OutboundInflight
  } else if e.has_prefix("inbound_qos2 item") {
    RecoveryFailureKind::InboundQos2
  } else if e.has_prefix("subscription item") {
    RecoveryFailureKind::Subscription
  } else {
    RecoveryFailureKind::Other
  }
}

///|
/// 会话恢复计数累加器：纯计算、四后端可用。记录成功 / 失败次数、失败类别
/// 与成功恢复的记录数；不保存任何主题、过滤器、载荷或客户端标识。
pub struct RecoveryMetrics {
  mut success : Int32
  mut failure : Int32
  mut snapshot_decode : Int32
  mut outbound_inflight : Int32
  mut inbound_qos2 : Int32
  mut subscription : Int32
  mut other : Int32
  mut records_recovered : Int32
}

///|
pub fn RecoveryMetrics::new() -> RecoveryMetrics {
  {
    success: 0,
    failure: 0,
    snapshot_decode: 0,
    outbound_inflight: 0,
    inbound_qos2: 0,
    subscription: 0,
    other: 0,
    records_recovered: 0,
  }
}

///|
/// 记录一次成功恢复；待恢复记录数累加进恢复总量。
pub fn RecoveryMetrics::record_success(
  self : RecoveryMetrics,
  summary : SnapshotSummary,
) -> Unit {
  self.success = self.success + 1
  self.records_recovered = self.records_recovered + summary.recovery_records()
}

///|
/// 记录一次失败恢复，归入给定类别。
pub fn RecoveryMetrics::record_failure(
  self : RecoveryMetrics,
  kind : RecoveryFailureKind,
) -> Unit {
  self.failure = self.failure + 1
  match kind {
    RecoveryFailureKind::SnapshotDecode =>
      self.snapshot_decode = self.snapshot_decode + 1
    RecoveryFailureKind::OutboundInflight =>
      self.outbound_inflight = self.outbound_inflight + 1
    RecoveryFailureKind::InboundQos2 =>
      self.inbound_qos2 = self.inbound_qos2 + 1
    RecoveryFailureKind::Subscription =>
      self.subscription = self.subscription + 1
    RecoveryFailureKind::Other => self.other = self.other + 1
  }
}

///|
pub fn RecoveryMetrics::success_count(self : RecoveryMetrics) -> Int32 {
  return self.success
}

///|
pub fn RecoveryMetrics::failure_count(self : RecoveryMetrics) -> Int32 {
  return self.failure
}

///|
pub fn RecoveryMetrics::records_recovered(self : RecoveryMetrics) -> Int32 {
  return self.records_recovered
}

///|
pub fn RecoveryMetrics::failure_count_of(
  self : RecoveryMetrics,
  kind : RecoveryFailureKind,
) -> Int32 {
  match kind {
    RecoveryFailureKind::SnapshotDecode => self.snapshot_decode
    RecoveryFailureKind::OutboundInflight => self.outbound_inflight
    RecoveryFailureKind::InboundQos2 => self.inbound_qos2
    RecoveryFailureKind::Subscription => self.subscription
    RecoveryFailureKind::Other => self.other
  }
}

///|
/// 无敏感信息的 Prometheus exposition。每个指标都带 HELP 与 TYPE；
/// 标签值仅限固定结果名与失败类别 token。
pub fn RecoveryMetrics::to_prometheus(self : RecoveryMetrics) -> String {
  let lines : Array[String] = []
  lines.push(
    "# HELP moon_mqtt_recovery_attempts_total Total number of persisted session restore attempts.",
  )
  lines.push("# TYPE moon_mqtt_recovery_attempts_total counter")
  lines.push(
    "moon_mqtt_recovery_attempts_total{result=\"success\"} " +
    self.success.to_string(),
  )
  lines.push(
    "moon_mqtt_recovery_attempts_total{result=\"failure\"} " +
    self.failure.to_string(),
  )
  lines.push(
    "# HELP moon_mqtt_recovery_failures_total Failed restore attempts grouped by failure category.",
  )
  lines.push("# TYPE moon_mqtt_recovery_failures_total counter")
  let kinds : Array[RecoveryFailureKind] = [
    RecoveryFailureKind::SnapshotDecode,
    RecoveryFailureKind::OutboundInflight,
    RecoveryFailureKind::InboundQos2,
    RecoveryFailureKind::Subscription,
    RecoveryFailureKind::Other,
  ]
  for kind in kinds {
    let n = self.failure_count_of(kind)
    lines.push(
      "moon_mqtt_recovery_failures_total{kind=\"" +
      kind.to_label() +
      "\"} " +
      n.to_string(),
    )
  }
  lines.push(
    "# HELP moon_mqtt_recovery_records_recovered_total Recovered outbound/inbound/subscription records across successful restores.",
  )
  lines.push("# TYPE moon_mqtt_recovery_records_recovered_total counter")
  lines.push(
    "moon_mqtt_recovery_records_recovered_total " +
    self.records_recovered.to_string(),
  )
  return lines.join("\n") + "\n"
}
