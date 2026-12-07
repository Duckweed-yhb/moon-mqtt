///|
fn mk_publish(qos_val : Int32) -> @protocol.PublishPacket {
  let qos = @protocol.qos_from_int(qos_val).unwrap()
  return @protocol.PublishPacket::new("t", [0x00], qos, false, false, 0)
}

///|
test "packet id wraps from 65535 back to 1 and skips occupied" {
  // 游标从 65535 起：第一条拿 65535，游标回绕到 1。
  let s0 = @session.SessionStore::from_parts(65535, [])
  let (s1, pid1) = @session.record_outbound(s0, mk_publish(1))
  assert_eq(pid1, 65535)
  assert_eq(s1.next_id(), 1)
  // 第二条拿 1；1 被占用后第三条跳过 1 拿 2。
  let (s2, pid2) = @session.record_outbound(s1, mk_publish(1))
  assert_eq(pid2, 1)
  let (s3, pid3) = @session.record_outbound(s2, mk_publish(1))
  assert_eq(pid3, 2)
  // 在途 id 互不重复，且顺序保留。
  let ids : Array[Int32] = []
  for e in s3.inflight_entries() {
    ids.push(e.packet_id())
  }
  assert_eq(ids, [65535, 1, 2])
}

///|
test "control packet id wraps past 65535 the same way" {
  let s0 = @session.SessionStore::from_parts(65535, [])
  let (s1, pid1) = @session.alloc_control_packet_id(s0)
  assert_eq(pid1, 65535)
  let (s2, pid2) = @session.alloc_control_packet_id(s1)
  assert_eq(pid2, 1)
  assert_eq(s2.next_id(), 2)
}

///|
test "freed packet id is reusable after the ack completes" {
  let s0 = @session.SessionStore::new()
  let (s1, pid1) = @session.record_outbound(s0, mk_publish(1))
  let (s2, pid2) = @session.record_outbound(s1, mk_publish(1))
  // PUBACK 清掉 pid1；游标已前进到 3，已释放的 1 暂不优先复用，
  // 但不能与仍在途的 pid2 撞号。
  let s3 = @session.on_puback(s2, pid1)
  let (s4, pid3) = @session.record_outbound(s3, mk_publish(1))
  assert_eq(pid3, 3)
  let ids : Array[Int32] = []
  for e in s4.inflight_entries() {
    ids.push(e.packet_id())
  }
  assert_eq(ids, [pid2, pid3])
}
