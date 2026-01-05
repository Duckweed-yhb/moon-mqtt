///|
/// MQTT 5.0 QoS 2 会话/客户端状态机白盒（M5.3 第十一段，0.7.17）。
///
/// 覆盖：出站 PUBLISH→PUBREC→PUBREL→PUBCOMP 全流程、重复 PUBREC/PUBCOMP 幂等、
/// PUBREC 非成功码 0x87/0x91 释放 packet id 且不发 PUBREL、PUBCOMP 0x92 终结、
/// packet id 复用/在途冲突/分配器跳过在途、DUP 重发与 PUBREL 后禁止重发 PUBLISH；
/// 入站交付一次、重复 PUBLISH 只回 PUBREC、PUBREL→PUBCOMP、重复 PUBREL 回
/// PUBCOMP 0x92、非成功 PUBREC 拒绝后按新消息处理；以及编解码往返联动。

///|
fn q2_phase_is_wait_pubrec(phase : @session.Qos2V5SendPhase?) -> Bool {
  match phase {
    Some(@session.Qos2V5SendPhase::WaitPubrec) => true
    _ => false
  }
}

///|
fn q2_phase_is_wait_pubcomp(phase : @session.Qos2V5SendPhase?) -> Bool {
  match phase {
    Some(@session.Qos2V5SendPhase::WaitPubcomp) => true
    _ => false
  }
}

///|
fn q2_phase_is_none(phase : @session.Qos2V5SendPhase?) -> Bool {
  match phase {
    None => true
    _ => false
  }
}

///|
fn q2_session_packet(pid : Int32) -> @protocol.PublishPacket {
  @protocol.PublishPacket::new(
    "moon/mqtt5/qos2",
    @protocol.utf8_encode("q2-payload"),
    @protocol.qos2(),
    false,
    false,
    pid,
  )
}

///|
test "outbound qos2 happy path duplicate pubrec and duplicate pubcomp" {
  let s = @session.Qos2V5Session::new()
  let pkt = q2_session_packet(1)
  let frame = match s.begin_publish(pkt) {
    Ok(f) => f
    Err(e) => abort(e)
  }
  assert_eq(frame, @protocol.encode_publish_at_level(pkt, 5))
  assert_true(q2_phase_is_wait_pubrec(s.outbound_phase(1)))
  assert_eq(s.outbound_in_flight_count(), 1)
  // 在途 packet id 不能再次 begin
  match s.begin_publish(q2_session_packet(1)) {
    Err(msg) => assert_eq(msg, "packet id already in flight: 1")
    Ok(_) => abort("duplicate in-flight packet id must be rejected")
  }
  // WaitPubrec 下允许 DUP=1 重发 PUBLISH
  match s.retransmit_publish(1) {
    Ok(dup_frame) => {
      assert_eq(dup_frame[0], 0x3C)
      match @protocol.decode_publish_at_level(dup_frame, 5) {
        Ok((p, _)) =>
          if !p.dup || p.packet_id != 1 || p.qos != @protocol.qos2() {
            abort("retransmitted PUBLISH must keep qos2 pid and set dup")
          }
        Err(e) => abort(e)
      }
    }
    Err(e) => abort(e)
  }
  // 首次成功 PUBREC → 发 PUBREL，进入 WaitPubcomp
  match s.on_pubrec(1, 0) {
    Ok(@session.Qos2V5OutboundEvent::SendPubrel(pubrel)) =>
      assert_eq(pubrel, [0x62, 0x02, 0x00, 0x01])
    Ok(_) => abort("expected SendPubrel on success PUBREC")
    Err(e) => abort(e)
  }
  assert_true(q2_phase_is_wait_pubcomp(s.outbound_phase(1)))
  // 已发 PUBREL 后禁止重发 PUBLISH（[MQTT-4.3.3-6]）
  match s.retransmit_publish(1) {
    Err(msg) =>
      assert_eq(msg, "must not resend publish after pubrel: packet id 1")
    Ok(_) => abort("PUBLISH retransmit after PUBREL must be rejected")
  }
  match s.retransmit_pubrel(1) {
    Ok(pubrel) => assert_eq(pubrel, [0x62, 0x02, 0x00, 0x01])
    Err(e) => abort(e)
  }
  // 重复 PUBREC 幂等重发 PUBREL，阶段不变
  match s.on_pubrec(1, 0) {
    Ok(@session.Qos2V5OutboundEvent::SendPubrel(pubrel)) =>
      assert_eq(pubrel, [0x62, 0x02, 0x00, 0x01])
    Ok(_) => abort("duplicate PUBREC must resend PUBREL")
    Err(e) => abort(e)
  }
  assert_eq(s.duplicate_pubrec_count(), 1)
  assert_true(q2_phase_is_wait_pubcomp(s.outbound_phase(1)))
  // PUBCOMP 0x00 完成并释放 pid
  match s.on_pubcomp(1, 0) {
    Ok(@session.Qos2V5OutboundEvent::Completed) => ()
    Ok(_) => abort("expected Completed on PUBCOMP 0")
    Err(e) => abort(e)
  }
  assert_true(q2_phase_is_none(s.outbound_phase(1)))
  assert_eq(s.outbound_in_flight_count(), 0)
  assert_eq(s.outbound_completed_count(), 1)
  // 重复 PUBCOMP 幂等忽略
  match s.on_pubcomp(1, 0) {
    Ok(@session.Qos2V5OutboundEvent::Ignored) => ()
    Ok(_) => abort("duplicate PUBCOMP must be ignored")
    Err(e) => abort(e)
  }
  assert_eq(s.outbound_completed_count(), 1)
  // 重复 PUBREC（已完成）幂等忽略
  match s.on_pubrec(1, 0) {
    Ok(@session.Qos2V5OutboundEvent::Ignored) => ()
    Ok(_) => abort("PUBREC after completion must be ignored")
    Err(e) => abort(e)
  }
}

///|
test "outbound pubrec error 0x87 and 0x91 release packet id without pubrel" {
  let s = @session.Qos2V5Session::new()
  let _ = match s.begin_publish(q2_session_packet(2)) {
    Ok(f) => f
    Err(e) => abort(e)
  }
  match s.on_pubrec(2, 0x87) {
    Ok(@session.Qos2V5OutboundEvent::Rejected(code)) => assert_eq(code, 0x87)
    Ok(_) => abort("0x87 PUBREC must be Rejected")
    Err(e) => abort(e)
  }
  assert_true(q2_phase_is_none(s.outbound_phase(2)))
  assert_eq(s.outbound_in_flight_count(), 0)
  assert_eq(s.outbound_rejected_count(), 1)
  assert_eq(s.outbound_completed_count(), 0)
  // packet id 立刻可复用
  let _ = match s.begin_publish(q2_session_packet(2)) {
    Ok(f) => f
    Err(e) => abort(e)
  }
  match s.on_pubrec(2, 0x91) {
    Ok(@session.Qos2V5OutboundEvent::Rejected(code)) => assert_eq(code, 0x91)
    Ok(_) => abort("0x91 PUBREC must be Rejected")
    Err(e) => abort(e)
  }
  assert_true(q2_phase_is_none(s.outbound_phase(2)))
  assert_eq(s.outbound_rejected_count(), 2)
  // 非法 PUBREC reason（如 0x92）在校验阶段就精确拒绝
  match s.on_pubrec(2, 0x92) {
    Err(msg) =>
      assert_eq(
        msg, "pubrec reason code invalid: 0x92 (expected 0x00, 0x10, 0x80, 0x83, 0x87, 0x90, 0x91, 0x97 or 0x99)",
      )
    Ok(_) => abort("invalid PUBREC reason must be rejected")
  }
}

///|
test "outbound pubcomp 0x92 terminates and releases packet id" {
  let s = @session.Qos2V5Session::new()
  let _ = match s.begin_publish(q2_session_packet(3)) {
    Ok(f) => f
    Err(e) => abort(e)
  }
  match s.on_pubrec(3, 0) {
    Ok(@session.Qos2V5OutboundEvent::SendPubrel(pubrel)) =>
      assert_eq(pubrel, [0x62, 0x02, 0x00, 0x03])
    Ok(_) => abort("expected SendPubrel")
    Err(e) => abort(e)
  }
  match s.on_pubcomp(3, 0x92) {
    Ok(@session.Qos2V5OutboundEvent::Rejected(code)) => assert_eq(code, 0x92)
    Ok(_) => abort("PUBCOMP 0x92 must be Rejected")
    Err(e) => abort(e)
  }
  assert_true(q2_phase_is_none(s.outbound_phase(3)))
  assert_eq(s.outbound_rejected_count(), 1)
  // 释放后可复用同一 id
  let _ = match s.begin_publish(q2_session_packet(3)) {
    Ok(f) => f
    Err(e) => abort(e)
  }
  assert_true(q2_phase_is_wait_pubrec(s.outbound_phase(3)))
  // 非法 PUBCOMP reason（0x87）精确拒绝
  match s.on_pubcomp(3, 0x87) {
    Err(msg) =>
      assert_eq(
        msg, "pubcomp reason code invalid: 0x87 (expected 0x00 or 0x92)",
      )
    Ok(_) => abort("invalid PUBCOMP reason must be rejected")
  }
}

///|
test "packet id allocation skips in-flight and reuse after completion" {
  let s = @session.Qos2V5Session::new()
  let first = match s.allocate_packet_id() {
    Ok(id) => id
    Err(e) => abort(e)
  }
  assert_eq(first, 1)
  let _ = match s.begin_publish(q2_session_packet(first)) {
    Ok(f) => f
    Err(e) => abort(e)
  }
  let second = match s.allocate_packet_id() {
    Ok(id) => id
    Err(e) => abort(e)
  }
  assert_eq(second, 2)
  let _ = match s.begin_publish(q2_session_packet(second)) {
    Ok(f) => f
    Err(e) => abort(e)
  }
  let third = match s.allocate_packet_id() {
    Ok(id) => id
    Err(e) => abort(e)
  }
  assert_eq(third, 3)
  // 完成 id=1 后，手工用同一 id 重新发布可行
  match s.on_pubrec(1, 0) {
    Ok(_) => ()
    Err(e) => abort(e)
  }
  match s.on_pubcomp(1, 0) {
    Ok(@session.Qos2V5OutboundEvent::Completed) => ()
    Ok(_) => abort("expected Completed")
    Err(e) => abort(e)
  }
  match s.begin_publish(q2_session_packet(1)) {
    Ok(_) => ()
    Err(e) => abort("released packet id must be reusable: " + e)
  }
  assert_true(q2_phase_is_wait_pubrec(s.outbound_phase(1)))
}

///|
test "begin publish validates qos packet id and dup flag" {
  let s = @session.Qos2V5Session::new()
  let qos1 = @protocol.PublishPacket::new(
    "moon/mqtt5/qos2",
    @protocol.utf8_encode("x"),
    @protocol.qos1(),
    false,
    false,
    1,
  )
  match s.begin_publish(qos1) {
    Err(msg) => assert_eq(msg, "qos2 publish required, got qos 1")
    Ok(_) => abort("qos1 must be rejected")
  }
  match s.begin_publish(q2_session_packet(0)) {
    Err(msg) => assert_eq(msg, "control packet id must be in 1..65535, got 0")
    Ok(_) => abort("pid 0 must be rejected")
  }
  match s.begin_publish(q2_session_packet(1).with_dup(true)) {
    Err(msg) =>
      assert_eq(msg, "initial qos2 publish must not set dup: packet id 1")
    Ok(_) => abort("initial DUP=1 must be rejected")
  }
  match s.retransmit_publish(1) {
    Err(msg) => assert_eq(msg, "unknown in-flight packet id: 1")
    Ok(_) => abort("unknown retransmit must be rejected")
  }
  match s.retransmit_pubrel(1) {
    Err(msg) => assert_eq(msg, "no active qos2 outbound: packet id 1")
    Ok(_) => abort("unknown pubrel retransmit must be rejected")
  }
  let _ = match s.begin_publish(q2_session_packet(1)) {
    Ok(f) => f
    Err(e) => abort(e)
  }
  match s.retransmit_pubrel(1) {
    Err(msg) => assert_eq(msg, "no pubrel sent yet for packet id: 1")
    Ok(_) => abort("pubrel retransmit before PUBREC must be rejected")
  }
}

///|
test "inbound qos2 delivers once deduplicates publish and answers pubrel" {
  let s = @session.Qos2V5Session::new()
  match s.on_publish(q2_session_packet(5)) {
    Ok((true, pubrec)) => assert_eq(pubrec, [0x50, 0x02, 0x00, 0x05])
    Ok((false, _)) => abort("first qos2 publish must be delivered")
    Err(e) => abort(e)
  }
  assert_true(s.inbound_waiting(5))
  assert_eq(s.inbound_delivered_count(), 1)
  // 重复 PUBLISH（同 id，PUBREL 前）：不再次交付，只重发 PUBREC
  match s.on_publish(q2_session_packet(5)) {
    Ok((false, pubrec)) => assert_eq(pubrec, [0x50, 0x02, 0x00, 0x05])
    Ok((true, _)) => abort("duplicate PUBLISH must not be delivered again")
    Err(e) => abort(e)
  }
  assert_eq(s.duplicate_publish_count(), 1)
  assert_eq(s.inbound_delivered_count(), 1)
  // PUBREL → 清状态并回 PUBCOMP 0x00
  match s.on_pubrel(5, 0) {
    Ok(pubcomp) => assert_eq(pubcomp, [0x70, 0x02, 0x00, 0x05])
    Err(e) => abort(e)
  }
  assert_false(s.inbound_waiting(5))
  // 重复 PUBREL：幂等，回 PUBCOMP 0x92 Packet Identifier not found，不重复交付
  match s.on_pubrel(5, 0) {
    Ok(pubcomp) => assert_eq(pubcomp, [0x70, 0x04, 0x00, 0x05, 0x92, 0x00])
    Err(e) => abort(e)
  }
  assert_eq(s.duplicate_pubrel_count(), 1)
  assert_eq(s.inbound_delivered_count(), 1)
  // PUBCOMP 之后同一 id 的 PUBLISH 按新消息交付（[MQTT-4.3.3-12]）
  match s.on_publish(q2_session_packet(5)) {
    Ok((true, pubrec)) => assert_eq(pubrec, [0x50, 0x02, 0x00, 0x05])
    Ok((false, _)) => abort("new PUBLISH after PUBCOMP must be delivered")
    Err(e) => abort(e)
  }
  assert_eq(s.inbound_delivered_count(), 2)
}

///|
test "inbound rejected pubrec does not track id and validates input" {
  let s = @session.Qos2V5Session::new()
  match s.on_publish_with_reason(q2_session_packet(6), 0x87) {
    Ok((false, pubrec)) =>
      assert_eq(pubrec, [0x50, 0x04, 0x00, 0x06, 0x87, 0x00])
    Ok((true, _)) => abort("rejected publish must not be delivered")
    Err(e) => abort(e)
  }
  assert_false(s.inbound_waiting(6))
  assert_eq(s.inbound_delivered_count(), 0)
  // [MQTT-4.3.3-9] 已回 >=0x80 的 PUBREC 后，同一 id 的后续 PUBLISH 当作新消息
  match s.on_publish(q2_session_packet(6)) {
    Ok((true, pubrec)) => assert_eq(pubrec, [0x50, 0x02, 0x00, 0x06])
    Ok((false, _)) => abort("publish after rejected PUBREC must be delivered")
    Err(e) => abort(e)
  }
  assert_eq(s.inbound_delivered_count(), 1)
  // 非法 PUBREC reason（0x92）精确拒绝
  match s.on_publish_with_reason(q2_session_packet(7), 0x92) {
    Err(msg) =>
      assert_eq(
        msg, "pubrec reason code invalid: 0x92 (expected 0x00, 0x10, 0x80, 0x83, 0x87, 0x90, 0x91, 0x97 or 0x99)",
      )
    Ok(_) => abort("invalid PUBREC reason must be rejected")
  }
  // 入站校验：QoS1、pid 0、非法 PUBREL reason
  let qos1 = @protocol.PublishPacket::new(
    "moon/mqtt5/qos2",
    @protocol.utf8_encode("x"),
    @protocol.qos1(),
    false,
    false,
    1,
  )
  match s.on_publish(qos1) {
    Err(msg) => assert_eq(msg, "qos2 publish required, got qos 1")
    Ok(_) => abort("qos1 must be rejected")
  }
  match s.on_publish(q2_session_packet(0)) {
    Err(msg) => assert_eq(msg, "control packet id must be in 1..65535, got 0")
    Ok(_) => abort("pid 0 must be rejected")
  }
  match s.on_pubrel(6, 0x87) {
    Err(msg) =>
      assert_eq(msg, "pubrel reason code invalid: 0x87 (expected 0x00 or 0x92)")
    Ok(_) => abort("invalid PUBREL reason must be rejected")
  }
}

///|
test "publisher and subscriber sessions roundtrip through wire codecs" {
  let pub_session = @session.Qos2V5Session::new()
  let sub_session = @session.Qos2V5Session::new()
  let publish_frame = match pub_session.begin_publish(q2_session_packet(7)) {
    Ok(f) => f
    Err(e) => abort(e)
  }
  let decoded_publish = match
    @protocol.decode_publish_at_level(publish_frame, 5) {
    Ok((p, _)) => p
    Err(e) => abort(e)
  }
  assert_eq(decoded_publish.packet_id, 7)
  assert_eq(decoded_publish.qos, @protocol.qos2())
  let pubrec_frame = match sub_session.on_publish(decoded_publish) {
    Ok((true, f)) => f
    Ok((false, _)) => abort("subscriber must deliver first publish")
    Err(e) => abort(e)
  }
  let (rec_pid, rec_reason, rec_props) = match
    @protocol.decode_pubrec_v5(pubrec_frame) {
    Ok(x) => x
    Err(e) => abort(e)
  }
  assert_eq(rec_pid, 7)
  assert_eq(rec_reason, 0)
  assert_eq(rec_props.reason_string, None)
  let pubrel_frame = match pub_session.on_pubrec(rec_pid, rec_reason) {
    Ok(@session.Qos2V5OutboundEvent::SendPubrel(f)) => f
    Ok(_) => abort("expected SendPubrel")
    Err(e) => abort(e)
  }
  let (rel_pid, rel_reason, _) = match
    @protocol.decode_pubrel_v5(pubrel_frame) {
    Ok(x) => x
    Err(e) => abort(e)
  }
  assert_eq(rel_pid, 7)
  assert_eq(rel_reason, 0)
  let pubcomp_frame = match sub_session.on_pubrel(rel_pid, rel_reason) {
    Ok(f) => f
    Err(e) => abort(e)
  }
  let (comp_pid, comp_reason, _) = match
    @protocol.decode_pubcomp_v5(pubcomp_frame) {
    Ok(x) => x
    Err(e) => abort(e)
  }
  assert_eq(comp_pid, 7)
  assert_eq(comp_reason, 0)
  match pub_session.on_pubcomp(comp_pid, comp_reason) {
    Ok(@session.Qos2V5OutboundEvent::Completed) => ()
    Ok(_) => abort("expected Completed")
    Err(e) => abort(e)
  }
  assert_eq(pub_session.outbound_completed_count(), 1)
  assert_eq(pub_session.outbound_in_flight_count(), 0)
  assert_eq(sub_session.inbound_waiting_count(), 0)
  assert_eq(sub_session.inbound_delivered_count(), 1)
}
