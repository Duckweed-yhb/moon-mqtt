///|
/// 把一段连续字节按 MQTT 帧边界切开（测试里验证待发序列顺序用）。
fn rb_split_frames(bytes : Array[Int32]) -> Array[Array[Int32]] {
  let framer = @core.Framer::new()
  match framer.feed(bytes) {
    Ok(frames) => frames
    Err(e) => abort(e)
  }
}

///|
fn rb_pid(frame : Array[Int32]) -> Int32 {
  return frame[2] * 256 + frame[3]
}

///|
/// session_present=1 重连：在途帧按原始顺序排在新 subscribe / unsubscribe 之前，
/// 不重订已有订阅；同一次待发序列里 SUBSCRIBE / UNSUBSCRIBE 的 packet_id
/// 不与仍在途的 PUBLISH / PUBREL 撞号。
test "async session_present=1 replay precedes new subscribe and unsubscribe" {
  let client = @async.AsyncClient::new(
    @protocol.ConnectPacket::new("rb-async").with_clean_session(false),
  )
  let _ = client.drain_pending()
  client.feed_bytes([0x20, 0x02, 0x00, 0x00])
  let _ = client.drain_events()
  // 两条已确认订阅：rb/a(QoS1)、rb/b(QoS0)
  client.subscribe("rb/a", @protocol.qos1())
  let sub_a = client.drain_pending()
  let pid_a = rb_pid(sub_a)
  client.feed_bytes([0x90, 0x03, (pid_a >> 8) & 0xFF, pid_a & 0xFF, 0x01])
  let _ = client.drain_events()
  client.subscribe("rb/b", @protocol.qos0())
  let sub_b = client.drain_pending()
  let pid_b = rb_pid(sub_b)
  client.feed_bytes([0x90, 0x03, (pid_b >> 8) & 0xFF, pid_b & 0xFF, 0x00])
  let _ = client.drain_events()
  // 两条在途：QoS1（WaitPuback）与 QoS2（先推进到 WaitPubcomp）
  client.publish("rb/q1", [0x01], @protocol.qos1())
  let pub1 = client.drain_pending()
  let p1 = match @protocol.decode_publish(pub1) {
    Ok(p) => p.packet_id
    Err(e) => abort(e)
  }
  client.publish("rb/q2", [0x02], @protocol.qos2())
  let pub2 = client.drain_pending()
  let p2 = match @protocol.decode_publish(pub2) {
    Ok(p) => p.packet_id
    Err(e) => abort(e)
  }
  client.feed_bytes([0x50, 0x02, (p2 >> 8) & 0xFF, p2 & 0xFF])
  assert_eq(client.drain_pending(), @protocol.encode_pubrel(p2))
  let _ = client.drain_events()
  // 断线重连，broker 保留会话
  client.on_transport_close()
  client.reconnect()
  let connect = client.drain_pending()
  assert_eq(connect[0], 0x10)
  client.feed_bytes([0x20, 0x02, 0x01, 0x00])
  let evs = client.drain_events()
  assert_eq(evs.length(), 1)
  // 在 drain 前追加新的订阅与退订：它们必须排在在途重放之后
  client.subscribe("rb/new", @protocol.qos2())
  client.unsubscribe("rb/a")
  let frames = rb_split_frames(client.drain_pending())
  assert_eq(frames.length(), 4)
  // 0：DUP QoS1 PUBLISH
  match @protocol.decode_publish(frames[0]) {
    Ok(p) => {
      assert_true(p.dup)
      assert_eq(@protocol.qos_value(p.qos), 1)
      assert_eq(p.packet_id, p1)
      assert_eq(p.topic, "rb/q1")
    }
    Err(e) => abort(e)
  }
  // 1：WaitPubcomp 的 PUBREL
  assert_eq(frames[1], @protocol.encode_pubrel(p2))
  // 2：新 SUBSCRIBE（在已有订阅之外，不重订 rb/a / rb/b）
  assert_eq(frames[2][0], 0x82)
  let new_pid = rb_pid(frames[2])
  assert_true(
    new_pid != p1 && new_pid != p2 && new_pid != pid_a && new_pid != pid_b,
  )
  assert_eq(
    frames[2],
    @protocol.encode_subscribe(
      @protocol.SubscribePacket::new(new_pid, [
        @protocol.Subscription::new("rb/new", @protocol.qos2()),
      ]),
    ),
  )
  // 3：UNSUBSCRIBE rb/a
  assert_eq(frames[3][0], 0xA2)
  let unsub_pid = rb_pid(frames[3])
  assert_true(unsub_pid != new_pid && unsub_pid != p1 && unsub_pid != p2)
  assert_eq(
    frames[3],
    @protocol.encode_unsubscribe(
      @protocol.UnsubscribePacket::new(unsub_pid, ["rb/a"]),
    ),
  )
  // 下一次 session_present=0：只有已确认且未退订的 rb/b 被重订；
  // 未被 SUBACK 确认的 rb/new 不进入本地表，已退订的 rb/a 不回来。
  client.on_transport_close()
  client.reconnect()
  let _ = client.drain_pending()
  client.feed_bytes([0x20, 0x02, 0x00, 0x00])
  let _ = client.drain_events()
  let resub = rb_split_frames(client.drain_pending())
  assert_eq(resub.length(), 1)
  assert_eq(
    resub[0],
    @protocol.encode_subscribe(
      @protocol.SubscribePacket::new(rb_pid(resub[0]), [
        @protocol.Subscription::new("rb/b", @protocol.qos0()),
      ]),
    ),
  )
}

///|
/// session_present=0 重连：旧在途全部作废，自动重订帧排在新的 subscribe 与
/// publish 之前；旧会话的 PUBLISH 不会被重放，新 publish 拿到独立 packet_id。
test "async session_present=0 resubscribe precedes new subscribe and publish" {
  let client = @async.AsyncClient::new(@protocol.ConnectPacket::new("rb-async"))
  let _ = client.drain_pending()
  client.feed_bytes([0x20, 0x02, 0x00, 0x00])
  let _ = client.drain_events()
  client.subscribe("rb/old", @protocol.qos1())
  let sub = client.drain_pending()
  let pid = rb_pid(sub)
  client.feed_bytes([0x90, 0x03, (pid >> 8) & 0xFF, pid & 0xFF, 0x01])
  let _ = client.drain_events()
  // 旧会话一条未确认的 QoS1
  client.publish("rb/lost", [0x0A], @protocol.qos1())
  let _ = client.drain_pending()
  client.on_transport_close()
  client.reconnect()
  let connect = client.drain_pending()
  assert_eq(connect[0], 0x10)
  // broker 丢了会话：CONNACK 之后自动重订已在待发队列
  client.feed_bytes([0x20, 0x02, 0x00, 0x00])
  let _ = client.drain_events()
  // 在 drain 前追加新的 subscribe 与 publish
  client.subscribe("rb/new", @protocol.qos0())
  client.publish("rb/fresh", [0x0B], @protocol.qos1())
  let frames = rb_split_frames(client.drain_pending())
  assert_eq(frames.length(), 3)
  // 0：自动重订 rb/old（新会话首个控制报文 id）
  assert_eq(
    frames[0],
    @protocol.encode_subscribe(
      @protocol.SubscribePacket::new(rb_pid(frames[0]), [
        @protocol.Subscription::new("rb/old", @protocol.qos1()),
      ]),
    ),
  )
  let resub_pid = rb_pid(frames[0])
  // 1：新订阅 rb/new，id 与重订帧不同
  assert_eq(frames[1][0], 0x82)
  let sub_pid = rb_pid(frames[1])
  assert_true(sub_pid != resub_pid)
  assert_eq(
    frames[1],
    @protocol.encode_subscribe(
      @protocol.SubscribePacket::new(sub_pid, [
        @protocol.Subscription::new("rb/new", @protocol.qos0()),
      ]),
    ),
  )
  // 2：新 publish rb/fresh（QoS1、非 DUP），id 也与前两者不同
  match @protocol.decode_publish(frames[2]) {
    Ok(p) => {
      assert_true(!p.dup)
      assert_eq(@protocol.qos_value(p.qos), 1)
      assert_eq(p.topic, "rb/fresh")
      assert_true(p.packet_id != resub_pid && p.packet_id != sub_pid)
    }
    Err(e) => abort(e)
  }
  // 旧在途已被清掉：再以 session_present=1 重连时只剩新 publish 一条重放
  client.on_transport_close()
  client.reconnect()
  let _ = client.drain_pending()
  client.feed_bytes([0x20, 0x02, 0x01, 0x00])
  let _ = client.drain_events()
  let replay = rb_split_frames(client.drain_pending())
  assert_eq(replay.length(), 1)
  match @protocol.decode_publish(replay[0]) {
    Ok(p) => {
      assert_true(p.dup)
      assert_eq(p.topic, "rb/fresh")
    }
    Err(e) => abort(e)
  }
}

///|
/// 同一次 feed 里 CONNACK(session_present=1) 与入站 QoS1 PUBLISH 粘包：
/// 待发队列里会话在途重放必须排在自动 PUBACK 之前，与 browser 胶水层一致。
test "async reconnect replay precedes auto puback from same feed" {
  let client = @async.AsyncClient::new(
    @protocol.ConnectPacket::new("rb-async").with_clean_session(false),
  )
  let _ = client.drain_pending()
  client.feed_bytes([0x20, 0x02, 0x00, 0x00])
  let _ = client.drain_events()
  client.publish("rb/inflight", [0x01], @protocol.qos1())
  let published = client.drain_pending()
  let pid = match @protocol.decode_publish(published) {
    Ok(p) => p.packet_id
    Err(e) => abort(e)
  }
  client.on_transport_close()
  client.reconnect()
  let _ = client.drain_pending()
  let inbound = @protocol.encode_publish(
    @protocol.PublishPacket::new(
      "rb/in",
      [0x55],
      @protocol.qos1(),
      false,
      false,
      7,
    ),
  )
  let batch : Array[Int32] = [0x20, 0x02, 0x01, 0x00]
  for b in inbound {
    batch.push(b)
  }
  client.feed_bytes(batch)
  let _ = client.drain_events()
  let frames = rb_split_frames(client.drain_pending())
  assert_eq(frames.length(), 2)
  // 先重放在途 QoS1（DUP=1）
  match @protocol.decode_publish(frames[0]) {
    Ok(p) => {
      assert_true(p.dup)
      assert_eq(p.packet_id, pid)
      assert_eq(p.topic, "rb/inflight")
    }
    Err(e) => abort(e)
  }
  // 再回同批入站 PUBLISH 的 PUBACK
  assert_eq(frames[1], [0x40, 0x02, 0x00, 0x07])
}

///|
/// 重连连上但还没收到 CONNACK 的窗口里，subscribe / publish / unsubscribe
/// 全部被忽略（不发任何字节，也不改动本地订阅表）；CONNACK 到达后仍按
/// session_present=0 正常重订。
test "async operations while reconnecting are ignored until connack" {
  let client = @async.AsyncClient::new(@protocol.ConnectPacket::new("rb-async"))
  let _ = client.drain_pending()
  client.feed_bytes([0x20, 0x02, 0x00, 0x00])
  let _ = client.drain_events()
  client.subscribe("rb/keep", @protocol.qos1())
  let sub = client.drain_pending()
  let pid = rb_pid(sub)
  client.feed_bytes([0x90, 0x03, (pid >> 8) & 0xFF, pid & 0xFF, 0x01])
  let _ = client.drain_events()
  client.on_transport_close()
  client.reconnect()
  let connect = client.drain_pending()
  assert_eq(connect[0], 0x10)
  // Connecting 状态：三者都不产生字节
  client.subscribe("rb/early", @protocol.qos1())
  assert_eq(client.drain_pending().length(), 0)
  client.publish("rb/early", [0x01], @protocol.qos1())
  assert_eq(client.drain_pending().length(), 0)
  client.unsubscribe("rb/keep")
  assert_eq(client.drain_pending().length(), 0)
  // CONNACK(session_present=0)：被忽略的 unsubscribe 没有删掉本地订阅
  client.feed_bytes([0x20, 0x02, 0x00, 0x00])
  let _ = client.drain_events()
  let frames = rb_split_frames(client.drain_pending())
  assert_eq(frames.length(), 1)
  assert_eq(
    frames[0],
    @protocol.encode_subscribe(
      @protocol.SubscribePacket::new(rb_pid(frames[0]), [
        @protocol.Subscription::new("rb/keep", @protocol.qos1()),
      ]),
    ),
  )
}

///|
/// 连续两次 reconnect()（中间没收到 CONNACK）：在途保留且重放不重复、
/// 不丢失；每次 reconnect 只留下一条新的 CONNECT。
test "async double reconnect before connack replays inflight exactly once" {
  let client = @async.AsyncClient::new(
    @protocol.ConnectPacket::new("rb-async").with_clean_session(false),
  )
  let _ = client.drain_pending()
  client.feed_bytes([0x20, 0x02, 0x00, 0x00])
  let _ = client.drain_events()
  client.publish("rb/once", [0x01], @protocol.qos1())
  let published = client.drain_pending()
  let pid = match @protocol.decode_publish(published) {
    Ok(p) => p.packet_id
    Err(e) => abort(e)
  }
  client.on_transport_close()
  client.reconnect()
  let first = client.drain_pending()
  assert_eq(first[0], 0x10)
  client.reconnect()
  let second = client.drain_pending()
  assert_eq(second[0], 0x10)
  assert_eq(second.length(), first.length())
  // broker 保留会话：只重放一条 DUP
  client.feed_bytes([0x20, 0x02, 0x01, 0x00])
  let _ = client.drain_events()
  let frames = rb_split_frames(client.drain_pending())
  assert_eq(frames.length(), 1)
  match @protocol.decode_publish(frames[0]) {
    Ok(p) => {
      assert_true(p.dup)
      assert_eq(p.packet_id, pid)
      assert_eq(p.topic, "rb/once")
    }
    Err(e) => abort(e)
  }
}
