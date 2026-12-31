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
/// 用真实 SUBACK 字节确认一条挂起订阅（让 core 把它写进本地订阅表）。
fn rb_ack_subscribe(core : @core.ClientCore, pid : Int32) -> Unit {
  let hi = (pid >> 8) & 0xFF
  let lo = pid & 0xFF
  let _ = core.feed([0x90, 0x03, hi, lo, 0x01])
}

///|
/// session_present=1 重连：在途帧按原发送顺序重放（QoS1 DUP PUBLISH、
/// WaitPubcomp 的 PUBREL、QoS2 DUP PUBLISH），不重订本地订阅，且重放期间
/// 在途 packet_id 仍被占用，新的控制报文不会撞号。
test "reconnect session_present=1 replays inflight in order without resubscribe" {
  let core = @core.ClientCore::new(
    @protocol.ConnectPacket::new("rb-core").with_clean_session(false),
  )
  let _ = core.feed([0x20, 0x02, 0x00, 0x00])
  // 订阅并确认，让本地订阅表有一条记录
  let sub_pid = core.allocate_control_packet_id()
  core.record_outbound_subscribe(sub_pid, [
    @protocol.Subscription::new("rb/sub", @protocol.qos1()),
  ])
  rb_ack_subscribe(core, sub_pid)
  assert_eq(core.subscriptions().length(), 1)
  // 发出三条在途：QoS1、QoS2（后续推进到 WaitPubcomp）、QoS2（保持 WaitPubrec）
  let q1 = core.publish("rb/q1", [0x01], @protocol.qos1())
  let q2 = core.publish("rb/q2", [0x02], @protocol.qos2())
  let q3 = core.publish("rb/q3", [0x03], @protocol.qos2())
  let p1 = match @protocol.decode_publish(q1) {
    Ok(p) => p.packet_id
    Err(e) => abort(e)
  }
  let p2 = match @protocol.decode_publish(q2) {
    Ok(p) => p.packet_id
    Err(e) => abort(e)
  }
  let p3 = match @protocol.decode_publish(q3) {
    Ok(p) => p.packet_id
    Err(e) => abort(e)
  }
  let (_, pubrel) = core.feed(@protocol.encode_pubrec(p2))
  assert_eq(pubrel, @protocol.encode_pubrel(p2))
  assert_eq(core.session().inflight_count(), 3)
  // 断线重连，broker 保留会话
  core.on_transport_close()
  let _ = core.reconnect_bytes()
  let (_, outgoing) = core.feed([0x20, 0x02, 0x01, 0x00])
  // 不重订：CONNACK 本身不产出任何 SUBSCRIBE 字节
  assert_eq(outgoing.length(), 0)
  let replay = core.replay_bytes()
  assert_eq(replay.length(), 3)
  // 顺序与原始发送序一致：PUBLISH(DUP, qos1, p1) → PUBREL(p2) → PUBLISH(DUP, qos2, p3)
  match @protocol.decode_publish(replay[0]) {
    Ok(p) => {
      assert_true(p.dup)
      assert_eq(@protocol.qos_value(p.qos), 1)
      assert_eq(p.packet_id, p1)
      assert_eq(p.topic, "rb/q1")
    }
    Err(e) => abort(e)
  }
  assert_eq(replay[1], @protocol.encode_pubrel(p2))
  match @protocol.decode_publish(replay[2]) {
    Ok(p) => {
      assert_true(p.dup)
      assert_eq(@protocol.qos_value(p.qos), 2)
      assert_eq(p.packet_id, p3)
      assert_eq(p.topic, "rb/q3")
    }
    Err(e) => abort(e)
  }
  // 重放帧对应的 packet_id 仍在途：新分配的控制报文 id 不能与之相同
  let next_ctrl = core.allocate_control_packet_id()
  assert_true(next_ctrl != p1 && next_ctrl != p2 && next_ctrl != p3)
  // 订阅表保留但未被自动重订
  assert_eq(core.subscriptions().length(), 1)
}

///|
/// session_present=0 重连：同一次 feed 里 CONNACK 与入站 QoS1 PUBLISH 粘包时，
/// 自动重订帧必须排在自动 PUBACK 之前，且重订占用的 packet_id 不会被紧接着的
/// 控制报文复用。
test "reconnect session_present=0 resubscribe precedes auto puback in same feed" {
  let core = @core.ClientCore::new(@protocol.ConnectPacket::new("rb-core"))
  let _ = core.feed([0x20, 0x02, 0x00, 0x00])
  core.record_subscription("rb/resub", @protocol.qos1())
  core.on_transport_close()
  let _ = core.reconnect_bytes()
  let inbound = @protocol.encode_publish(
    @protocol.PublishPacket::new(
      "rb/in",
      [0x09],
      @protocol.qos1(),
      false,
      false,
      7,
    ),
  )
  let batch : Array[Int32] = [0x20, 0x02, 0x00, 0x00]
  for b in inbound {
    batch.push(b)
  }
  let (events, outgoing) = core.feed(batch)
  assert_eq(events.length(), 2)
  let frames = rb_split_frames(outgoing)
  assert_eq(frames.length(), 2)
  // 第一帧 = 自动重订 SUBSCRIBE
  assert_eq(frames[0][0], 0x82)
  let resub_pid = frames[0][2] * 256 + frames[0][3]
  assert_eq(
    frames[0],
    @protocol.encode_subscribe(
      @protocol.SubscribePacket::new(resub_pid, [
        @protocol.Subscription::new("rb/resub", @protocol.qos1()),
      ]),
    ),
  )
  // 第二帧 = 对入站 QoS1 的 PUBACK
  assert_eq(frames[1], [0x40, 0x02, 0x00, 0x07])
  // 新控制报文 id 跳过重订帧占用的 id
  let next_ctrl = core.allocate_control_packet_id()
  assert_true(next_ctrl != resub_pid)
}

///|
/// 断线期间（未 Connected）调用 unsubscribe 被忽略：不发帧、本地订阅表也
/// 不删；随后 session_present=0 重连仍会把该订阅重订回来（与 async 文档
/// 「unsubscribe 只在 Connected 状态下生效」一致）。
test "unsubscribe while disconnected is ignored and keeps subscription for resubscribe" {
  let core = @core.ClientCore::new(@protocol.ConnectPacket::new("rb-core"))
  let _ = core.feed([0x20, 0x02, 0x00, 0x00])
  core.record_subscription("rb/keep", @protocol.qos1())
  core.on_transport_close()
  assert_eq(core.unsubscribe("rb/keep").length(), 0)
  assert_eq(core.subscriptions().length(), 1)
  let _ = core.reconnect_bytes()
  let (_, outgoing) = core.feed([0x20, 0x02, 0x00, 0x00])
  let frames = rb_split_frames(outgoing)
  assert_eq(frames.length(), 1)
  assert_eq(frames[0][0], 0x82)
}

///|
/// 尚未收到 SUBACK 的挂起订阅不会在 session_present=1 重连时被重发，
/// 也不会进入本地订阅表；只有已确认的订阅才参与 session_present=0 重订。
test "unacked subscribe is not replayed on session_present=1" {
  let core = @core.ClientCore::new(
    @protocol.ConnectPacket::new("rb-core").with_clean_session(false),
  )
  let _ = core.feed([0x20, 0x02, 0x00, 0x00])
  let pid = core.allocate_control_packet_id()
  core.record_outbound_subscribe(pid, [
    @protocol.Subscription::new("rb/pending", @protocol.qos1()),
  ])
  // 没等 SUBACK 就断线，重连时 broker 保留了会话
  core.on_transport_close()
  let _ = core.reconnect_bytes()
  let (_, outgoing) = core.feed([0x20, 0x02, 0x01, 0x00])
  assert_eq(outgoing.length(), 0)
  assert_eq(core.replay_bytes().length(), 0)
  assert_eq(core.subscriptions().length(), 0)
  // session_present=0 时，本地订阅表为空，也不会产生重订帧
  core.on_transport_close()
  let _ = core.reconnect_bytes()
  let (_, outgoing2) = core.feed([0x20, 0x02, 0x00, 0x00])
  assert_eq(outgoing2.length(), 0)
}
