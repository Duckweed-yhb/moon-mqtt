///|
/// async 侧 QoS 2：AsyncClient::publish 透传 @core.ClientCore 的 QoS2 状态机。
/// 出站：PUBLISH(QoS2) → PUBREC → 待发队列产出 PUBREL → PUBCOMP 完成。
test "async qos2 publish completes pubrec pubrel pubcomp handshake" {
  let client = @async.AsyncClient::new(
    @protocol.ConnectPacket::new("async-qos2-out"),
  )
  let _ = client.drain_pending()
  client.feed_bytes([0x20, 0x02, 0x00, 0x00])
  let _ = client.drain_events()
  client.publish("qos2/out", [0xAA], @protocol.qos2())
  let publish = client.drain_pending()
  assert_true(publish.length() > 0)
  // PUBLISH 0x30 | QoS2(2 << 1) = 0x34
  assert_eq(publish[0], 0x34)
  let pid = match @protocol.decode_publish(publish) {
    Ok(p) => {
      assert_eq(@protocol.qos_value(p.qos), 2)
      p.packet_id
    }
    Err(e) => abort(e)
  }
  assert_true(pid > 0)
  // broker 回 PUBREC(pid)：async 待发队列应产出 PUBREL(pid)
  client.feed_bytes([0x50, 0x02, (pid >> 8) & 0xFF, pid & 0xFF])
  assert_eq(client.drain_events().length(), 0)
  assert_eq(client.drain_pending(), [0x62, 0x02, (pid >> 8) & 0xFF, pid & 0xFF])
  // broker 回 PUBCOMP(pid)：握手完成，不再有待发字节
  client.feed_bytes([0x70, 0x02, (pid >> 8) & 0xFF, pid & 0xFF])
  assert_eq(client.drain_events().length(), 0)
  assert_eq(client.drain_pending().length(), 0)
}

///|
/// 入站 QoS2：首次 PUBLISH 只派发一次并自动回 PUBREC；PUBREL 前重复 PUBLISH
/// 只重发 PUBREC；收到 PUBREL 自动回 PUBCOMP。
test "async qos2 inbound publish sends pubrec and pubcomp once" {
  let client = @async.AsyncClient::new(
    @protocol.ConnectPacket::new("async-qos2-in"),
  )
  let _ = client.drain_pending()
  client.feed_bytes([0x20, 0x02, 0x00, 0x00])
  let _ = client.drain_events()
  let pkt = @protocol.PublishPacket::new(
    "in/qos2",
    [0x01],
    @protocol.qos2(),
    false,
    false,
    9,
  )
  let frame = @protocol.encode_publish(pkt)
  client.feed_bytes(frame)
  let evs = client.drain_events()
  assert_eq(evs.length(), 1)
  match evs[0] {
    @core.CoreEvent::PublishReceived(p) => {
      assert_eq(p.packet_id, 9)
      assert_eq(@protocol.qos_value(p.qos), 2)
    }
    _ => fail("expected PublishReceived")
  }
  assert_eq(client.drain_pending(), [0x50, 0x02, 0x00, 0x09])
  // PUBREL 前重复 PUBLISH：不再派发，只重发 PUBREC
  client.feed_bytes(frame)
  assert_eq(client.drain_events().length(), 0)
  assert_eq(client.drain_pending(), [0x50, 0x02, 0x00, 0x09])
  // PUBREL → 自动回 PUBCOMP
  client.feed_bytes([0x62, 0x02, 0x00, 0x09])
  assert_eq(client.drain_events().length(), 0)
  assert_eq(client.drain_pending(), [0x70, 0x02, 0x00, 0x09])
}

///|
/// QoS2 在途遇到 session_present=1 重连：async feed_bytes 自动 replay
/// DUP=1 的 QoS2 PUBLISH 帧，随后仍按 PUBREC→PUBREL→PUBCOMP 完成。
test "async qos2 reconnect replays dup publish and completes handshake" {
  let client = @async.AsyncClient::new(
    @protocol.ConnectPacket::new("async-qos2-reconnect").with_clean_session(
      false,
    ),
  )
  let _ = client.drain_pending()
  client.feed_bytes([0x20, 0x02, 0x00, 0x00])
  let _ = client.drain_events()
  client.publish("qos2/replay", [0xCC], @protocol.qos2())
  let publish = client.drain_pending()
  let pid = match @protocol.decode_publish(publish) {
    Ok(p) => p.packet_id
    Err(e) => abort(e)
  }
  client.on_transport_close()
  client.reconnect()
  let connect = client.drain_pending()
  assert_eq(connect[0], 0x10)
  // broker 保留会话 → 自动重放 DUP=1 的 QoS2 PUBLISH（0x30 | 0x08 | 0x04 = 0x3C）
  client.feed_bytes([0x20, 0x02, 0x01, 0x00])
  let _ = client.drain_events()
  let replay = client.drain_pending()
  assert_true(replay.length() > 0)
  assert_eq(replay[0], 0x3C)
  client.feed_bytes([0x50, 0x02, (pid >> 8) & 0xFF, pid & 0xFF])
  let _ = client.drain_events()
  assert_eq(client.drain_pending(), [0x62, 0x02, (pid >> 8) & 0xFF, pid & 0xFF])
  client.feed_bytes([0x70, 0x02, (pid >> 8) & 0xFF, pid & 0xFF])
  assert_eq(client.drain_pending().length(), 0)
}
