///|
test "complete session snapshot restores QoS handshakes and subscriptions" {
  let core = @core.ClientCore::new(@protocol.ConnectPacket::new("snapshot-a"))
  let _ = core.feed([0x20, 0x02, 0x00, 0x00])
  let _ = core.publish("out/qos1", [0x2A], @protocol.qos1())
  core.record_subscription("sensors/+", @protocol.qos2())
  let incoming = @protocol.encode_publish(
    @protocol.PublishPacket::new(
      "in/qos2",
      [0x33],
      @protocol.qos2(),
      false,
      false,
      77,
    ),
  )
  let _ = core.feed(incoming)
  let snapshot = core.snapshot_session()
  assert_eq(snapshot.next_id(), 2)
  assert_eq(snapshot.outbound().length(), 1)
  assert_eq(snapshot.inbound_qos2(), [77])
  assert_eq(snapshot.subscriptions().length(), 1)
  assert_eq(snapshot.subscriptions()[0].topic(), "sensors/+")
  assert_eq(snapshot.subscriptions()[0].qos(), 2)

  match
    @core.ClientCore::restore_session(
      @protocol.ConnectPacket::new("snapshot-a"),
      snapshot,
    ) {
    Err(e) => fail(e)
    Ok(restored) => {
      // 出站 QoS1 恢复为 DUP PUBLISH，packet-id 游标不会碰撞。
      let replay = restored.replay_bytes()
      assert_eq(replay.length(), 1)
      assert_eq(replay[0][0], 0x3A)
      let _ = restored.feed([0x20, 0x02, 0x01, 0x00])
      let (_, next_pid) = @session.alloc_control_packet_id(restored.session())
      assert_eq(next_pid, 2)
      // 入站 QoS2 重发仍只确认、不重复投递。
      match restored.feed(incoming) {
        (events, outgoing) => {
          assert_eq(events.length(), 0)
          assert_eq(outgoing, [0x50, 0x02, 0x00, 0x4D])
        }
      }
      assert_eq(restored.subscriptions().length(), 1)
      assert_eq(restored.subscriptions()[0].topic, "sensors/+")
    }
  }
}

///|
test "complete session restore rejects corrupted state atomically" {
  let opts = @protocol.ConnectPacket::new("snapshot-b")
  let empty : Array[@session.InflightWire] = []
  let no_subs : Array[@core.SubscriptionWire] = []
  let bad_pid = @core.ClientSessionSnapshot::new(1, empty, [0], no_subs)
  assert_true(@core.ClientCore::restore_session(opts, bad_pid) is Err(_))

  let duplicate_pid = @core.ClientSessionSnapshot::new(
    1,
    empty,
    [9, 9],
    no_subs,
  )
  assert_true(@core.ClientCore::restore_session(opts, duplicate_pid) is Err(_))

  let bad_filter = @core.ClientSessionSnapshot::new(1, empty, [], [
    @core.SubscriptionWire::new("bad/#/tail", 1),
  ])
  assert_true(@core.ClientCore::restore_session(opts, bad_filter) is Err(_))

  let bad_qos = @core.ClientSessionSnapshot::new(1, empty, [], [
    @core.SubscriptionWire::new("valid/+", 3),
  ])
  assert_true(@core.ClientCore::restore_session(opts, bad_qos) is Err(_))
}

///|
test "session snapshot owns input arrays and returns defensive copies" {
  let inbound = [5]
  let subscriptions = [@core.SubscriptionWire::new("stable/#", 1)]
  let snapshot = @core.ClientSessionSnapshot::new(1, [], inbound, subscriptions)
  inbound.push(6)
  subscriptions.push(@core.SubscriptionWire::new("mutated/#", 0))
  assert_eq(snapshot.inbound_qos2(), [5])
  assert_eq(snapshot.subscriptions().length(), 1)
  let exposed = snapshot.inbound_qos2()
  exposed.push(7)
  assert_eq(snapshot.inbound_qos2(), [5])
}
