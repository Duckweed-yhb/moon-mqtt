///|
/// 故障注入回归：重复应答、错阶段应答、握手不同阶段断线、session_present
/// 真假差异。全部走纯计算核心，四后端可复跑。

///|
fn connected_core() -> @core.ClientCore {
  let core = @core.ClientCore::new(@protocol.ConnectPacket::new("fault-inject"))
  let _ = core.feed([0x20, 0x02, 0x00, 0x00])
  return core
}

///|
fn seed_qos1_store() -> (@session.SessionStore, Int32) {
  let pkt = @protocol.PublishPacket::new(
    "out/t",
    [0xAA],
    @protocol.qos1(),
    false,
    false,
    0,
  )
  return @session.record_outbound(@session.SessionStore::new(), pkt)
}

///|
fn seed_qos2_store() -> (@session.SessionStore, Int32) {
  let pkt = @protocol.PublishPacket::new(
    "out/t",
    [0xAA],
    @protocol.qos2(),
    false,
    false,
    0,
  )
  return @session.record_outbound(@session.SessionStore::new(), pkt)
}

///|
fn feed_inbound_qos2(core : @core.ClientCore, pid : Int32) -> Unit {
  let publish = @protocol.PublishPacket::new(
    "alarm",
    [],
    @protocol.qos2(),
    false,
    false,
    pid,
  )
  let _ = core.feed(@protocol.encode_publish(publish))
}

///|
test "duplicate puback after completion is a no-op" {
  let (store, pid) = seed_qos1_store()
  let core = @core.ClientCore::with_session(
    @protocol.ConnectPacket::new("fault-inject"),
    store,
  )
  let _ = core.feed([0x20, 0x02, 0x01, 0x00])
  let _ = core.feed(@protocol.encode_puback(pid))
  assert_eq(core.session().inflight_count(), 0)
  // 重复 PUBACK：不复活在途、不产生事件或出站字节。
  match core.feed(@protocol.encode_puback(pid)) {
    (events, outgoing) => {
      assert_eq(events.length(), 0)
      assert_eq(outgoing.length(), 0)
    }
  }
  assert_eq(core.session().inflight_count(), 0)
}

///|
test "duplicate pubrec keeps replying pubrel and retains inflight" {
  let (store, pid) = seed_qos2_store()
  let core = @core.ClientCore::with_session(
    @protocol.ConnectPacket::new("fault-inject"),
    store,
  )
  let _ = core.feed([0x20, 0x02, 0x01, 0x00])
  match core.feed(@protocol.encode_pubrec(pid)) {
    (_, outgoing) => assert_eq(outgoing, @protocol.encode_pubrel(pid))
  }
  assert_eq(core.session().inflight_count(), 1)
  // 重复 PUBREC：仍重发 PUBREL，在途条目保留。
  match core.feed(@protocol.encode_pubrec(pid)) {
    (_, outgoing) => assert_eq(outgoing, @protocol.encode_pubrel(pid))
  }
  assert_eq(core.session().inflight_count(), 1)
}

///|
test "duplicate pubcomp after completion is a no-op" {
  let (store, pid) = seed_qos2_store()
  let core = @core.ClientCore::with_session(
    @protocol.ConnectPacket::new("fault-inject"),
    store,
  )
  let _ = core.feed([0x20, 0x02, 0x00, 0x00])
  let _ = core.feed(@protocol.encode_pubrec(pid))
  let _ = core.feed(@protocol.encode_pubcomp(pid))
  assert_eq(core.session().inflight_count(), 0)
  match core.feed(@protocol.encode_pubcomp(pid)) {
    (events, outgoing) => {
      assert_eq(events.length(), 0)
      assert_eq(outgoing.length(), 0)
    }
  }
}

///|
test "puback addressed to a qos2 inflight entry does not clear it" {
  let (store, pid) = seed_qos2_store()
  let core = @core.ClientCore::with_session(
    @protocol.ConnectPacket::new("fault-inject"),
    store,
  )
  let _ = core.feed([0x20, 0x02, 0x01, 0x00])
  // 阶段不匹配的 PUBACK：不能把 WaitPubrec 的 QoS2 条目清掉。
  let _ = core.feed(@protocol.encode_puback(pid))
  assert_eq(core.session().inflight_count(), 1)
  let replay = core.replay_bytes()
  assert_eq(replay.length(), 1)
}

///|
test "duplicate inbound pubrel answers pubcomp without redelivering" {
  let core = connected_core()
  feed_inbound_qos2(core, 7)
  match core.feed(@protocol.encode_pubrel(7)) {
    (_, outgoing) => assert_eq(outgoing, @protocol.encode_pubcomp(7))
  }
  // 第二次 PUBREL：仍回 PUBCOMP，但不再派发 PUBLISH。
  match core.feed(@protocol.encode_pubrel(7)) {
    (events, outgoing) => {
      assert_eq(events.length(), 0)
      assert_eq(outgoing, @protocol.encode_pubcomp(7))
    }
  }
  assert_eq(core.snapshot_session().inbound_qos2().length(), 0)
}

///|
test "reconnect during wait pubcomp replays the pubrel" {
  let (store0, pid) = seed_qos2_store()
  let (store, _) = @session.on_pubrec(store0, pid) // 推进到 WaitPubcomp
  let core = @core.ClientCore::with_session(
    @protocol.ConnectPacket::new("fault-inject"),
    store,
  )
  let _ = core.feed([0x20, 0x02, 0x01, 0x00])
  core.on_transport_close()
  let replay = core.replay_bytes()
  assert_eq(replay, [@protocol.encode_pubrel(pid)])
  let _ = core.reconnect_bytes()
  let _ = core.feed([0x20, 0x02, 0x01, 0x00])
  assert_eq(core.session().inflight_count(), 1)
}

///|
test "disconnect before connack leaves an empty session" {
  let core = @core.ClientCore::new(@protocol.ConnectPacket::new("fault-inject"))
  core.on_transport_close()
  assert_eq(core.session().inflight_count(), 0)
  let _ = core.reconnect_bytes()
  let _ = core.feed([0x20, 0x02, 0x00, 0x00])
  // 没有旧在途可重放；新会话发布 QoS1 正常分配 pid=1。
  assert_eq(core.replay_bytes().length(), 0)
  let frame = core.publish("a/b", [0x01], @protocol.qos1())
  assert_true(frame.length() > 0)
  assert_eq(core.session().inflight_count(), 1)
}

///|
test "session present retains inflight and inbound dedupe; absent discards both" {
  // session_present=1：broker 保留会话，在途与入站去重都保留。
  let (store1, _) = seed_qos1_store()
  let core1 = @core.ClientCore::with_session(
    @protocol.ConnectPacket::new("fault-inject"),
    store1,
  )
  feed_inbound_qos2(core1, 9)
  let _ = core1.feed([0x20, 0x02, 0x01, 0x00])
  assert_eq(core1.session().inflight_count(), 1)
  assert_eq(core1.snapshot_session().inbound_qos2(), [9])

  // session_present=0：本地在途与入站去重一并作废。
  let (store2, _) = seed_qos1_store()
  let core2 = @core.ClientCore::with_session(
    @protocol.ConnectPacket::new("fault-inject"),
    store2,
  )
  feed_inbound_qos2(core2, 9)
  let _ = core2.feed([0x20, 0x02, 0x00, 0x00])
  assert_eq(core2.session().inflight_count(), 0)
  assert_eq(core2.snapshot_session().inbound_qos2(), [])
}
