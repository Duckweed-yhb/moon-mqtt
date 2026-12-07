///|
/// Payload-free recovery summary for logs and monitoring.
pub struct SnapshotSummary {
  next_packet_id : Int32
  outbound_inflight : Int32
  inbound_qos2 : Int32
  subscriptions : Int32
}

///|
pub fn summarize(snapshot : @core.ClientSessionSnapshot) -> SnapshotSummary {
  {
    next_packet_id: snapshot.next_id(),
    outbound_inflight: snapshot.outbound().length(),
    inbound_qos2: snapshot.inbound_qos2().length(),
    subscriptions: snapshot.subscriptions().length(),
  }
}

///|
pub fn SnapshotSummary::next_packet_id(self : SnapshotSummary) -> Int32 {
  self.next_packet_id
}

///|
pub fn SnapshotSummary::outbound_inflight(self : SnapshotSummary) -> Int32 {
  self.outbound_inflight
}

///|
pub fn SnapshotSummary::inbound_qos2(self : SnapshotSummary) -> Int32 {
  self.inbound_qos2
}

///|
pub fn SnapshotSummary::subscriptions(self : SnapshotSummary) -> Int32 {
  self.subscriptions
}

///|
/// Number of protocol records that must survive a reconnect. The next packet
/// id is metadata and is intentionally not counted as a recoverable record.
pub fn SnapshotSummary::recovery_records(self : SnapshotSummary) -> Int32 {
  self.outbound_inflight + self.inbound_qos2 + self.subscriptions
}

///|
pub fn SnapshotSummary::requires_recovery(self : SnapshotSummary) -> Bool {
  self.recovery_records() > 0
}

///|
pub fn SnapshotSummary::to_log_line(self : SnapshotSummary) -> String {
  "next_packet_id=" +
  self.next_packet_id.to_string() +
  " outbound_inflight=" +
  self.outbound_inflight.to_string() +
  " inbound_qos2=" +
  self.inbound_qos2.to_string() +
  " subscriptions=" +
  self.subscriptions.to_string() +
  " recovery_records=" +
  self.recovery_records().to_string()
}

///|
/// Stable payload-free JSON for metrics collectors and support bundles.
pub fn SnapshotSummary::to_json(self : SnapshotSummary) -> String {
  "{\"next_packet_id\":" +
  self.next_packet_id.to_string() +
  ",\"outbound_inflight\":" +
  self.outbound_inflight.to_string() +
  ",\"inbound_qos2\":" +
  self.inbound_qos2.to_string() +
  ",\"subscriptions\":" +
  self.subscriptions.to_string() +
  ",\"recovery_records\":" +
  self.recovery_records().to_string() +
  ",\"requires_recovery\":" +
  self.requires_recovery().to_string() +
  "}"
}

///|
/// Payload-free Prometheus exposition. The fixed metric names avoid labels
/// containing client ids, topics or subscription filters; every gauge carries
/// a HELP and a TYPE line.
pub fn SnapshotSummary::to_prometheus(self : SnapshotSummary) -> String {
  "# HELP moon_mqtt_next_packet_id Next available MQTT packet identifier in the persisted session.\n" +
  "# TYPE moon_mqtt_next_packet_id gauge\n" +
  "moon_mqtt_next_packet_id " +
  self.next_packet_id.to_string() +
  "\n" +
  "# HELP moon_mqtt_outbound_inflight Outbound QoS 1/2 publishes still waiting for acknowledgement.\n" +
  "# TYPE moon_mqtt_outbound_inflight gauge\n" +
  "moon_mqtt_outbound_inflight " +
  self.outbound_inflight.to_string() +
  "\n" +
  "# HELP moon_mqtt_inbound_qos2 Inbound QoS 2 publishes awaiting PUBREL.\n" +
  "# TYPE moon_mqtt_inbound_qos2 gauge\n" +
  "moon_mqtt_inbound_qos2 " +
  self.inbound_qos2.to_string() +
  "\n" +
  "# HELP moon_mqtt_subscriptions Confirmed topic subscriptions recorded in the persisted session.\n" +
  "# TYPE moon_mqtt_subscriptions gauge\n" +
  "moon_mqtt_subscriptions " +
  self.subscriptions.to_string() +
  "\n" +
  "# HELP moon_mqtt_recovery_records Protocol records that must survive a reconnect.\n" +
  "# TYPE moon_mqtt_recovery_records gauge\n" +
  "moon_mqtt_recovery_records " +
  self.recovery_records().to_string() +
  "\n"
}
