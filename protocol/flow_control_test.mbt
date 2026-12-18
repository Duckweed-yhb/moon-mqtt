///|
/// MQTT 5.0 M5.3 第九段：Receive Maximum（0x21）与 Maximum Packet Size（0x27）
/// 白盒。
///
/// 覆盖：0x21/0x27 编码边界与精确错误文本、缺省语义（65535 / 不限制）、
/// CONNECT/CONNACK 5.0 编码与混合属性段解码、本地非法值、发送配额达到上限排队、
/// PUBACK/PUBCOMP/错误 PUBREC 释放后继续发送、QoS 0 不占配额、对端上限更新后的
/// 重新计算、出站超尺寸拒发与精确边界、入站 Receive Maximum 0x93 与 Maximum
/// Packet Size 0x95 检查。

///|
fn unwrap_fc_bytes(r : Result[Array[Int32], String]) -> Array[Int32] {
  match r {
    Ok(v) => v
    Err(e) => abort(e)
  }
}

///|
fn unwrap_fc_state(
  r : Result[@protocol.FlowControlState, String],
) -> @protocol.FlowControlState {
  match r {
    Ok(s) => s
    Err(e) => abort(e)
  }
}

///|
fn fc_publish(
  topic : String,
  payload : Array[Int32],
  qos : @protocol.QoS,
  pid : Int32,
) -> @protocol.PublishPacket {
  @protocol.PublishPacket::new(topic, payload, qos, false, false, pid)
}

///|
fn fc_plan(
  state : @protocol.FlowControlState,
  pkt : @protocol.PublishPacket,
) -> @protocol.OutgoingPublishAction {
  match state.plan_outgoing_publish(pkt, 5) {
    Ok(a) => a
    Err(e) => abort(e)
  }
}

///|
test "receive maximum encode boundaries and decode errors" {
  assert_eq(unwrap_fc_bytes(@protocol.encode_receive_maximum(1)), [
    0x21, 0x00, 0x01,
  ])
  assert_eq(unwrap_fc_bytes(@protocol.encode_receive_maximum(256)), [
    0x21, 0x01, 0x00,
  ])
  assert_eq(unwrap_fc_bytes(@protocol.encode_receive_maximum(65535)), [
    0x21, 0xFF, 0xFF,
  ])
  match @protocol.encode_receive_maximum(0) {
    Err(msg) =>
      assert_eq(msg, "receive maximum out of range: 0 (expected 1..65535)")
    Ok(_) => abort("value 0 must be rejected")
  }
  match @protocol.encode_receive_maximum(-1) {
    Err(msg) =>
      assert_eq(msg, "receive maximum out of range: -1 (expected 1..65535)")
    Ok(_) => abort("value -1 must be rejected")
  }
  match @protocol.encode_receive_maximum(65536) {
    Err(msg) =>
      assert_eq(msg, "receive maximum out of range: 65536 (expected 1..65535)")
    Ok(_) => abort("value 65536 must be rejected")
  }
  match @protocol.decode_receive_maximum([]) {
    Ok(None) => ()
    Ok(Some(_)) => abort("empty properties must decode to None")
    Err(e) => abort(e)
  }
  for v in [1, 20, 256, 65535] {
    let raw = unwrap_fc_bytes(@protocol.encode_receive_maximum(v))
    match @protocol.decode_receive_maximum(raw) {
      Ok(Some(decoded)) => assert_eq(decoded, v)
      Ok(None) => abort("encoded property must decode to Some")
      Err(e) => abort(e)
    }
  }
  match @protocol.decode_receive_maximum([0x21, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "receive maximum truncated: need 2 value bytes, got 1")
    Ok(_) => abort("truncated value must be rejected")
  }
  match @protocol.decode_receive_maximum([0x21, 0x00, 0x01, 0x21, 0x00, 0x02]) {
    Err(msg) => assert_eq(msg, "duplicate receive maximum property")
    Ok(_) => abort("duplicate 0x21 must be rejected")
  }
  match @protocol.decode_receive_maximum([0x21, 0x00, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "receive maximum out of range: 0 (expected 1..65535)")
    Ok(_) => abort("value 0 must be rejected on decode")
  }
  match @protocol.decode_receive_maximum([0x27, 0x00, 0x00, 0x00, 0x01]) {
    Err(msg) =>
      assert_eq(msg, "unsupported property id 0x27 in receive maximum parser")
    Ok(_) => abort("unknown property id must be rejected")
  }
}

///|
test "maximum packet size encode boundaries and decode errors" {
  assert_eq(unwrap_fc_bytes(@protocol.encode_maximum_packet_size(1U)), [
    0x27, 0x00, 0x00, 0x00, 0x01,
  ])
  assert_eq(unwrap_fc_bytes(@protocol.encode_maximum_packet_size(2000000U)), [
    0x27, 0x00, 0x1E, 0x84, 0x80,
  ])
  assert_eq(
    unwrap_fc_bytes(@protocol.encode_maximum_packet_size(0xFFFFFFFFU)),
    [0x27, 0xFF, 0xFF, 0xFF, 0xFF],
  )
  match @protocol.encode_maximum_packet_size(0U) {
    Err(msg) =>
      assert_eq(
        msg, "maximum packet size out of range: 0 (expected 1..4294967295)",
      )
    Ok(_) => abort("value 0 must be rejected")
  }
  match @protocol.decode_maximum_packet_size([]) {
    Ok(None) => ()
    Ok(Some(_)) => abort("empty properties must decode to None")
    Err(e) => abort(e)
  }
  for v in [1U, 1024U, 2000000U, 0xFFFFFFFFU] {
    let raw = unwrap_fc_bytes(@protocol.encode_maximum_packet_size(v))
    match @protocol.decode_maximum_packet_size(raw) {
      Ok(Some(decoded)) => assert_eq(decoded, v)
      Ok(None) => abort("encoded property must decode to Some")
      Err(e) => abort(e)
    }
  }
  match @protocol.decode_maximum_packet_size([0x27, 0x00, 0x00, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "maximum packet size truncated: need 4 value bytes, got 3")
    Ok(_) => abort("truncated value must be rejected")
  }
  match
    @protocol.decode_maximum_packet_size([
      0x27, 0x00, 0x00, 0x00, 0x01, 0x27, 0x00, 0x00, 0x00, 0x02,
    ]) {
    Err(msg) => assert_eq(msg, "duplicate maximum packet size property")
    Ok(_) => abort("duplicate 0x27 must be rejected")
  }
  match @protocol.decode_maximum_packet_size([0x27, 0x00, 0x00, 0x00, 0x00]) {
    Err(msg) =>
      assert_eq(
        msg, "maximum packet size out of range: 0 (expected 1..4294967295)",
      )
    Ok(_) => abort("value 0 must be rejected on decode")
  }
  match @protocol.decode_maximum_packet_size([0x21, 0x00, 0x01]) {
    Err(msg) =>
      assert_eq(
        msg, "unsupported property id 0x21 in maximum packet size parser",
      )
    Ok(_) => abort("unknown property id must be rejected")
  }
}

///|
test "connect 5 encodes receive maximum and maximum packet size" {
  let base = @protocol.ConnectPacket::new("c")
  // 默认仍与旧输出逐字节相同
  assert_eq(@protocol.encode_connect_at_level(base, 5), [
    0x10, 0x0E, 0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x05, 0x02, 0x00, 0x3C, 0x00,
    0x00, 0x01, 0x63,
  ])
  let with_rm = base.with_receive_maximum(10)
  let rm_bytes = @protocol.encode_connect_at_level(with_rm, 5)
  assert_eq(rm_bytes, [
    0x10, 0x11, 0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x05, 0x02, 0x00, 0x3C, 0x03,
    0x21, 0x00, 0x0A, 0x00, 0x01, 0x63,
  ])
  match @protocol.decode_connect_receive_maximum(rm_bytes) {
    Ok(Some(v)) => assert_eq(v, 10)
    Ok(None) => abort("0x21 present must decode to Some")
    Err(e) => abort(e)
  }
  match
    @protocol.decode_connect_flow_control(
      @protocol.encode_connect_at_level(base, 5),
    ) {
    Ok((None, None)) => ()
    Ok(_) => abort("absent 0x21/0x27 must decode to (None, None)")
    Err(e) => abort(e)
  }
  let with_mps = base.with_maximum_packet_size(2000000U)
  let mps_bytes = @protocol.encode_connect_at_level(with_mps, 5)
  assert_eq(mps_bytes, [
    0x10, 0x13, 0x00, 0x04, 0x4D, 0x51, 0x54, 0x54, 0x05, 0x02, 0x00, 0x3C, 0x05,
    0x27, 0x00, 0x1E, 0x84, 0x80, 0x00, 0x01, 0x63,
  ])
  match @protocol.decode_connect_maximum_packet_size(mps_bytes) {
    Ok(Some(v)) => assert_eq(v, 2000000U)
    Ok(None) => abort("0x27 present must decode to Some")
    Err(e) => abort(e)
  }
  // 与 0x19 / 0x22 同帧：顺序 0x19 → 0x22 → 0x21 → 0x27
  let combined_pkt = base
    .with_request_response_information(1)
    .with_topic_alias_maximum(5)
    .with_receive_maximum(3)
    .with_maximum_packet_size(1024U)
  let combined = @protocol.encode_connect_at_level(combined_pkt, 5)
  assert_eq(combined[12], 0x0D)
  assert_eq(combined[13], 0x19)
  assert_eq(combined[14], 0x01)
  assert_eq(combined[15], 0x22)
  assert_eq(combined[16], 0x00)
  assert_eq(combined[17], 0x05)
  assert_eq(combined[18], 0x21)
  assert_eq(combined[19], 0x00)
  assert_eq(combined[20], 0x03)
  assert_eq(combined[21], 0x27)
  assert_eq(combined[22], 0x00)
  assert_eq(combined[23], 0x00)
  assert_eq(combined[24], 0x04)
  assert_eq(combined[25], 0x00)
  match @protocol.decode_connect_flow_control(combined) {
    Ok((Some(rm), Some(mps))) => {
      assert_eq(rm, 3)
      assert_eq(mps, 1024U)
    }
    Ok(_) => abort("combined CONNECT must decode both 0x21/0x27")
    Err(e) => abort(e)
  }
  match @protocol.decode_connect_flow_control(@protocol.encode_connect(base)) {
    Err(msg) =>
      assert_eq(msg, "connect flow control requires MQTT 5.0 (level 5), got 4")
    Ok(_) => abort("3.1.1 CONNECT must be rejected")
  }
}

///|
test "connack 5 decodes mixed receive maximum and maximum packet size" {
  // 真实 Mosquitto 2.1.4 属性段：0x22=10、0x27=2000000、0x21=20
  let props = [0x22, 0x00, 0x0A, 0x27, 0x00, 0x1E, 0x84, 0x80, 0x21, 0x00, 0x14]
  let frame : Array[Int32] = [0x20, 0x0E, 0x00, 0x00, 0x0B]
  for b in props {
    frame.push(b)
  }
  match @protocol.decode_connack_flow_control(frame) {
    Ok((Some(rm), Some(mps))) => {
      assert_eq(rm, 20)
      assert_eq(mps, 2000000U)
    }
    Ok(_) => abort("mixed CONNACK must decode both 0x21/0x27")
    Err(e) => abort(e)
  }
  match @protocol.decode_connack_receive_maximum(frame) {
    Ok(Some(v)) => assert_eq(v, 20)
    Ok(None) => abort("0x21 must decode")
    Err(e) => abort(e)
  }
  match @protocol.decode_connack_maximum_packet_size(frame) {
    Ok(Some(v)) => assert_eq(v, 2000000U)
    Ok(None) => abort("0x27 must decode")
    Err(e) => abort(e)
  }
  // 只有 0x22 的 CONNACK：两项缺席
  let frame_only_22 = [0x20, 0x06, 0x00, 0x00, 0x03, 0x22, 0x00, 0x0A]
  match @protocol.decode_connack_flow_control(frame_only_22) {
    Ok((None, None)) => ()
    Ok(_) => abort("CONNACK without 0x21/0x27 must decode to (None, None)")
    Err(e) => abort(e)
  }
  // 重复与未知 id
  match
    @protocol.decode_flow_control_properties([
      0x21, 0x00, 0x01, 0x21, 0x00, 0x02,
    ]) {
    Err(msg) => assert_eq(msg, "duplicate receive maximum property")
    Ok(_) => abort("duplicate 0x21 must be rejected")
  }
  match
    @protocol.decode_flow_control_properties([
      0x27, 0x00, 0x00, 0x00, 0x01, 0x27, 0x00, 0x00, 0x00, 0x02,
    ]) {
    Err(msg) => assert_eq(msg, "duplicate maximum packet size property")
    Ok(_) => abort("duplicate 0x27 must be rejected")
  }
  match @protocol.decode_flow_control_properties([0x21, 0x00, 0x00]) {
    Err(msg) =>
      assert_eq(msg, "receive maximum out of range: 0 (expected 1..65535)")
    Ok(_) => abort("0x21=0 must be rejected")
  }
  match
    @protocol.decode_flow_control_properties([0x27, 0x00, 0x00, 0x00, 0x00]) {
    Err(msg) =>
      assert_eq(
        msg, "maximum packet size out of range: 0 (expected 1..4294967295)",
      )
    Ok(_) => abort("0x27=0 must be rejected")
  }
  match @protocol.decode_flow_control_properties([0x24, 0x01]) {
    Err(msg) =>
      assert_eq(msg, "unsupported property id 0x24 in flow control parser")
    Ok(_) => abort("unknown property id must be rejected")
  }
  // 单属性解析器仍只认自身 id
  match @protocol.decode_receive_maximum([0x22, 0x00, 0x0A, 0x21, 0x00, 0x14]) {
    Err(msg) =>
      assert_eq(msg, "unsupported property id 0x22 in receive maximum parser")
    Ok(_) => abort("single-property parser must reject 0x22")
  }
}

///|
test "flow control state defaults and invalid limits" {
  let state = unwrap_fc_state(@protocol.FlowControlState::new(1, None))
  assert_eq(state.local_receive_maximum(), 1)
  assert_eq(state.local_maximum_packet_size(), None)
  assert_eq(state.peer_receive_maximum(), 65535)
  assert_eq(state.peer_maximum_packet_size(), None)
  assert_eq(state.in_flight_count(), 0)
  assert_eq(state.queued_count(), 0)
  assert_eq(state.send_quota(), 65535)
  assert_eq(state.incoming_unacked_count(), 0)
  match @protocol.FlowControlState::new(0, None) {
    Err(msg) =>
      assert_eq(msg, "receive maximum out of range: 0 (expected 1..65535)")
    Ok(_) => abort("local receive maximum 0 must be rejected")
  }
  match @protocol.FlowControlState::new(65536, None) {
    Err(msg) =>
      assert_eq(msg, "receive maximum out of range: 65536 (expected 1..65535)")
    Ok(_) => abort("local receive maximum 65536 must be rejected")
  }
  match @protocol.FlowControlState::new(1, Some(0U)) {
    Err(msg) =>
      assert_eq(
        msg, "maximum packet size out of range: 0 (expected 1..4294967295)",
      )
    Ok(_) => abort("local maximum packet size 0 must be rejected")
  }
  match state.set_peer_limits(Some(20), Some(2000000U)) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  assert_eq(state.peer_receive_maximum(), 20)
  assert_eq(state.peer_maximum_packet_size(), Some(2000000U))
  assert_eq(state.send_quota(), 20)
  // 非法更新报错且不改当前状态
  match state.set_peer_limits(Some(0), None) {
    Err(msg) =>
      assert_eq(msg, "receive maximum out of range: 0 (expected 1..65535)")
    Ok(_) => abort("peer receive maximum 0 must be rejected")
  }
  match state.set_peer_limits(None, Some(0U)) {
    Err(msg) =>
      assert_eq(
        msg, "maximum packet size out of range: 0 (expected 1..4294967295)",
      )
    Ok(_) => abort("peer maximum packet size 0 must be rejected")
  }
  assert_eq(state.peer_receive_maximum(), 20)
  assert_eq(state.peer_maximum_packet_size(), Some(2000000U))
  // None 回到规范默认
  match state.set_peer_limits(None, None) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  assert_eq(state.peer_receive_maximum(), 65535)
  assert_eq(state.peer_maximum_packet_size(), None)
}

///|
test "outgoing queues at receive maximum and drains after puback" {
  let state = unwrap_fc_state(@protocol.FlowControlState::new(1, None))
  match state.set_peer_limits(Some(2), None) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  let p1 = fc_publish("flow/t", [0x31], @protocol.qos1(), 1)
  let p2 = fc_publish("flow/t", [0x32], @protocol.qos1(), 2)
  let p3 = fc_publish("flow/t", [0x33], @protocol.qos1(), 3)
  match fc_plan(state, p1) {
    Send(frame) => {
      let (decoded, _) = match @protocol.decode_publish_at_level(frame, 5) {
        Ok(x) => x
        Err(e) => abort(e)
      }
      assert_eq(decoded.packet_id, 1)
      assert_eq(decoded.qos, @protocol.qos1())
    }
    Queued => abort("first publish must be sent")
  }
  assert_eq(state.in_flight_count(), 1)
  assert_eq(state.send_quota(), 1)
  match fc_plan(state, p2) {
    Send(_) => ()
    Queued => abort("second publish must be sent")
  }
  assert_eq(state.in_flight_count(), 2)
  assert_eq(state.send_quota(), 0)
  match fc_plan(state, p3) {
    Send(_) => abort("third publish must be queued")
    Queued => ()
  }
  assert_eq(state.queued_count(), 1)
  assert_eq(state.in_flight_count(), 2)
  // QoS 0 不消耗配额、不排队
  let p0 = fc_publish("flow/t", [0x30], @protocol.qos0(), 0)
  match fc_plan(state, p0) {
    Send(frame) => assert_true(frame.length() > 0)
    Queued => abort("qos0 publish must not be queued")
  }
  assert_eq(state.in_flight_count(), 2)
  assert_eq(state.queued_count(), 1)
  // 重复 packet id 拒绝
  let dup_in_flight = fc_publish("flow/t", [0x34], @protocol.qos1(), 1)
  match state.plan_outgoing_publish(dup_in_flight, 5) {
    Err(msg) => assert_eq(msg, "packet id already in flight: 1")
    Ok(_) => abort("duplicate in-flight packet id must be rejected")
  }
  let dup_queued = fc_publish("flow/t", [0x35], @protocol.qos1(), 3)
  match state.plan_outgoing_publish(dup_queued, 5) {
    Err(msg) => assert_eq(msg, "packet id already queued: 3")
    Ok(_) => abort("duplicate queued packet id must be rejected")
  }
  // PUBACK 释放后配额恢复，排队报文继续发送
  match state.on_puback(1) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  assert_eq(state.in_flight_count(), 1)
  assert_eq(state.send_quota(), 1)
  let drained = match state.drain_ready(5) {
    Ok(x) => x
    Err(e) => abort(e)
  }
  assert_eq(drained.length(), 1)
  let (queued_pkt, queued_frame) = drained[0]
  assert_eq(queued_pkt.packet_id, 3)
  let (decoded_queued, _) = match
    @protocol.decode_publish_at_level(queued_frame, 5) {
    Ok(x) => x
    Err(e) => abort(e)
  }
  assert_eq(decoded_queued.packet_id, 3)
  assert_eq(decoded_queued.payload, [0x33])
  assert_eq(state.queued_count(), 0)
  assert_eq(state.in_flight_count(), 2)
  assert_eq(state.send_quota(), 0)
  // 队列空时 drain 返回空
  match state.drain_ready(5) {
    Ok(x) => assert_eq(x.length(), 0)
    Err(e) => abort(e)
  }
  assert_eq(state.on_puback(2), Ok(()))
  assert_eq(state.on_puback(3), Ok(()))
  assert_eq(state.in_flight_count(), 0)
  match state.on_puback(3) {
    Err(msg) => assert_eq(msg, "unknown in-flight packet id: 3")
    Ok(_) => abort("unknown ack must be rejected")
  }
}

///|
test "qos2 ack paths and peer limit update recompute" {
  let state = unwrap_fc_state(@protocol.FlowControlState::new(1, None))
  match state.set_peer_limits(Some(1), None) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  let q2a = fc_publish("flow/q2", [0x41], @protocol.qos2(), 7)
  let q2b = fc_publish("flow/q2", [0x42], @protocol.qos2(), 8)
  let q2c = fc_publish("flow/q2", [0x43], @protocol.qos2(), 9)
  match fc_plan(state, q2a) {
    Send(_) => ()
    Queued => abort("qos2 first publish must be sent")
  }
  match fc_plan(state, q2b) {
    Send(_) => abort("qos2 second publish must be queued")
    Queued => ()
  }
  match fc_plan(state, q2c) {
    Send(_) => abort("qos2 third publish must be queued")
    Queued => ()
  }
  assert_eq(state.queued_count(), 2)
  // PUBREC >= 0x80 释放配额
  match state.on_pubrec_error(7) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  assert_eq(state.in_flight_count(), 0)
  // 对端上限从 1 调到 3：队列两条按原顺序重新计算并发送
  match state.set_peer_limits(Some(3), None) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  let drained = match state.drain_ready(5) {
    Ok(x) => x
    Err(e) => abort(e)
  }
  assert_eq(drained.length(), 2)
  assert_eq(drained[0].0.packet_id, 8)
  assert_eq(drained[1].0.packet_id, 9)
  assert_eq(state.queued_count(), 0)
  assert_eq(state.in_flight_count(), 2)
  assert_eq(state.send_quota(), 1)
  // PUBCOMP 释放一条
  match state.on_pubcomp(8) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  assert_eq(state.in_flight_count(), 1)
  assert_eq(state.send_quota(), 2)
  // 把上限收紧到 1（低于当前在途 1？等于 1）后不产生负配额
  match state.set_peer_limits(Some(1), None) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  assert_eq(state.send_quota(), 0)
  let queued_again = fc_publish("flow/q2", [0x44], @protocol.qos2(), 10)
  match fc_plan(state, queued_again) {
    Send(_) => abort("limit 1 with 1 in flight must queue")
    Queued => ()
  }
  match state.on_pubcomp(9) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  assert_eq(state.send_quota(), 1)
  let drained2 = match state.drain_ready(5) {
    Ok(x) => x
    Err(e) => abort(e)
  }
  assert_eq(drained2.length(), 1)
  assert_eq(drained2[0].0.packet_id, 10)
}

///|
test "outgoing maximum packet size rejects oversize at exact boundary" {
  let state = unwrap_fc_state(@protocol.FlowControlState::new(1, None))
  match state.set_peer_limits(Some(10), None) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  let pkt = fc_publish("flow/t", [1, 2, 3], @protocol.qos0(), 0)
  let frame = @protocol.encode_publish_at_level(pkt, 5)
  let limit = frame.length()
  match state.check_outgoing_packet_size(limit) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  // 恰好等于上限允许发送
  match state.set_peer_limits(Some(10), Some(limit.reinterpret_as_uint())) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  match fc_plan(state, pkt) {
    Send(sent) => assert_eq(sent.length(), limit)
    Queued => abort("qos0 at exact limit must be sent")
  }
  // 上限比报文小 1 字节：明确拒绝，不发送也不占用状态
  match
    state.set_peer_limits(Some(10), Some((limit - 1).reinterpret_as_uint())) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  match state.plan_outgoing_publish(pkt, 5) {
    Err(msg) =>
      assert_eq(
        msg,
        "outgoing packet size " +
        limit.to_string() +
        " exceeds peer maximum packet size " +
        (limit - 1).to_string(),
      )
    Ok(_) => abort("oversize packet must be rejected")
  }
  assert_eq(state.in_flight_count(), 0)
  assert_eq(state.queued_count(), 0)
  // QoS 1 超尺寸同样拒绝且不入队
  let q1 = fc_publish("flow/t", [1, 2, 3], @protocol.qos1(), 11)
  match state.plan_outgoing_publish(q1, 5) {
    Err(_) => ()
    Ok(_) => abort("oversize qos1 must be rejected")
  }
  assert_eq(state.in_flight_count(), 0)
  assert_eq(state.queued_count(), 0)
  // 非 5.0 拒绝
  match state.plan_outgoing_publish(pkt, 4) {
    Err(msg) => assert_eq(msg, "flow control requires MQTT 5.0 level 5")
    Ok(_) => abort("level 4 flow control must be rejected")
  }
  // 队列中报文在尺寸上限收紧后被 drain 拒绝且不被丢弃
  let state2 = unwrap_fc_state(@protocol.FlowControlState::new(1, None))
  match state2.set_peer_limits(Some(1), None) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  let small = fc_publish("flow/t", [1], @protocol.qos1(), 20)
  let big = fc_publish("flow/t", [1, 2, 3], @protocol.qos1(), 21)
  match fc_plan(state2, small) {
    Send(_) => ()
    Queued => abort("first must send")
  }
  match fc_plan(state2, big) {
    Send(_) => abort("second must queue")
    Queued => ()
  }
  let big_limit = @protocol.encode_publish_at_level(big, 5).length()
  match
    state2.set_peer_limits(Some(1), Some((big_limit - 1).reinterpret_as_uint())) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  match state2.on_puback(20) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  match state2.drain_ready(5) {
    Err(msg) => assert_true(msg.contains("exceeds peer maximum packet size"))
    Ok(_) => abort("tightened size limit must reject queued oversize")
  }
  assert_eq(state2.queued_count(), 1)
  // 放宽上限后可重新发出
  match state2.set_peer_limits(Some(1), Some(big_limit.reinterpret_as_uint())) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  let drained = match state2.drain_ready(5) {
    Ok(x) => x
    Err(e) => abort(e)
  }
  assert_eq(drained.length(), 1)
  assert_eq(drained[0].0.packet_id, 21)
}

///|
test "incoming receive maximum and packet size limits" {
  let state = unwrap_fc_state(@protocol.FlowControlState::new(1, Some(100U)))
  assert_eq(state.note_incoming_publish(@protocol.qos0()), Ok(()))
  assert_eq(state.incoming_unacked_count(), 0)
  assert_eq(state.note_incoming_publish(@protocol.qos1()), Ok(()))
  assert_eq(state.incoming_unacked_count(), 1)
  match state.note_incoming_publish(@protocol.qos1()) {
    Err(msg) =>
      assert_eq(
        msg, "receive maximum exceeded: 2 unacknowledged qos>0 publish exceeds local receive maximum 1 (reason 0x93 receive maximum exceeded)",
      )
    Ok(_) => abort("second unacked publish must be rejected")
  }
  assert_eq(state.incoming_unacked_count(), 1)
  assert_eq(state.release_incoming_publish(), Ok(()))
  assert_eq(state.incoming_unacked_count(), 0)
  match state.release_incoming_publish() {
    Err(msg) => assert_eq(msg, "no unacknowledged incoming publish to release")
    Ok(_) => abort("release without unacked must be rejected")
  }
  assert_eq(state.note_incoming_publish(@protocol.qos2()), Ok(()))
  assert_eq(state.incoming_unacked_count(), 1)
  assert_eq(state.release_incoming_publish(), Ok(()))
  // 入站尺寸：恰好等于上限允许，超 1 字节返回 0x95
  assert_eq(state.check_incoming_packet_size(100), Ok(()))
  match state.check_incoming_packet_size(101) {
    Err(msg) =>
      assert_eq(
        msg, "incoming packet size 101 exceeds local maximum packet size 100 (reason 0x95 packet too large)",
      )
    Ok(_) => abort("oversize incoming packet must be rejected")
  }
  // 未声明本端尺寸时不过滤
  let unlimited = unwrap_fc_state(@protocol.FlowControlState::new(5, None))
  assert_eq(unlimited.check_incoming_packet_size(1000000), Ok(()))
  assert_eq(unlimited.local_maximum_packet_size(), None)
}
