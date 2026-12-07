/// 白盒单测：用脚本化假连接驱动 client 层的真实报文交接。
///
/// 为什么不连真 broker：CI 上起不了 broker，`examples/browser-demo` 那种
/// 演示又依赖公共 broker 的实时状态，两者都不能当回归测试。这里把 socket
/// 换成一个按脚本吐字节的假连接，就能断言"客户端到底写出了什么帧、收到
/// 什么帧之后返回什么"——正好补上验收第 7 条里 client 层主路径没有测试
/// 的那个缺口。
///
/// 覆盖：connect 的 CONNACK 接受 / 拒绝 / 错帧 / 半帧超时，QoS0 直发、
/// QoS1 PUBACK、QoS2 四步握手与错帧，SUBACK 接受 / 拒绝，握手等待期间
/// （含 QoS2 等 PUBREC、等 PUBCOMP 两个等待点）插入的业务 PUBLISH 与入站
/// PUBREL 消化，poll_once 的入站派发与 QoS2 去重，poll_loop 自动心跳，
/// disconnect，以及 read_frame 的 16MB 上限
/// 与变长长度溢出。
///
/// 说明：本文件是白盒测试（同一包内），所以能直接用 `Conn` 与 `handshake`，
/// 不需要 `@client.` 前缀；公开 API 一行没改。

///|
/// 假连接：按 `in_bytes` 顺序吐入站字节，把写出的每一帧追加到共享数组
/// `out`（测试用同一个数组断言），`close_count` 记录被关闭的次数。
priv struct FakeConn {
  fail_after : Int32
  in_bytes : Array[Int32]
  mut pos : Int32
  out : Array[Array[Int32]]
  close_count : Array[Int32]
  timeouts : Array[Int32]
}

///|
impl Conn for FakeConn with fn write(self, bytes) {
  if self.out.length() == self.fail_after {
    self.out.push([bytes[0]])
    return Err("interrupted write")
  }
  self.out.push(bytes)
  Ok(())
}

///|
impl Conn for FakeConn with fn read_some(self, max) {
  let remain = self.in_bytes.length() - self.pos
  if remain <= 0 {
    return Err("EOF")
  }
  let n = if remain < max { remain } else { max }
  let chunk : Array[Int32] = []
  let mut i = 0
  while i < n {
    chunk.push(self.in_bytes[self.pos + i])
    i = i + 1
  }
  self.pos = self.pos + n
  Ok(chunk)
}

///|
impl Conn for FakeConn with fn wait_read(self, timeout_ms) {
  self.timeouts.push(timeout_ms)
  Ok(self.pos < self.in_bytes.length())
}

///|
impl Conn for FakeConn with fn close(self) {
  self.close_count.push(1)
}

// ---------- 造帧小工具 ----------

///|
/// CONNACK：`sp` = session_present，`rc` = 返回码。
fn f_connack(sp : Bool, rc : Int32) -> Array[Int32] {
  let flag = if sp { 0x01 } else { 0x00 }
  return [0x20, 0x02, flag, rc]
}

///|
/// 带 packet_id 的两字节载荷帧（PUBACK 0x40 / PUBREC 0x50 / PUBREL 0x62 / PUBCOMP 0x70）。
fn f_pid(header : Int32, pid : Int32) -> Array[Int32] {
  return [header, 0x02, (pid >> 8) & 0xFF, pid & 0xFF]
}

///|
/// SUBACK：`rc` = 0x00 接受 / 0x80 拒绝。
fn f_suback(pid : Int32, rc : Int32) -> Array[Int32] {
  return [0x90, 0x03, (pid >> 8) & 0xFF, pid & 0xFF, rc]
}

///|
/// 拼一个入站脚本。
fn f_script(parts : Array[Array[Int32]]) -> Array[Int32] {
  let s : Array[Int32] = []
  for p in parts {
    for b in p {
      s.push(b)
    }
  }
  return s
}

///|
/// 造一个已完成 CONNACK 握手的 client（用接受码 0、session_present=false）。
fn f_connected(
  tail : Array[Int32],
  out : Array[Array[Int32]],
  closed : Array[Int32],
  fail_after~ : Int32 = -1,
) -> MqttClient raise {
  let script = f_script([f_connack(false, 0), tail])
  let fake : &Conn = FakeConn::{
    fail_after,
    in_bytes: script,
    pos: 0,
    out,
    close_count: closed,
    timeouts: [],
  }
  match
    handshake(
      fake,
      "127.0.0.1",
      1883,
      @protocol.ConnectPacket::new("cli"),
      read_timeout_ms(),
    ) {
    Ok(c) => c
    Err(e) => fail("handshake failed: " + e)
  }
}

// ---------- connect ----------

///|
test "connect sends golden CONNECT frame and reads CONNACK" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let c = f_connected([], out, closed)
  assert_eq(out.length(), 1)
  assert_eq(
    out[0],
    @protocol.encode_connect(@protocol.ConnectPacket::new("cli")),
  )
  assert_true(!c.is_session_present())
  assert_eq(closed.length(), 0)
}

///|
test "connect reports session_present=true from CONNACK" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let fake : &Conn = FakeConn::{
    fail_after: -1,
    in_bytes: f_connack(true, 0),
    pos: 0,
    out,
    close_count: closed,
    timeouts: [],
  }
  match
    handshake(
      fake,
      "h",
      1883,
      @protocol.ConnectPacket::new("cli"),
      read_timeout_ms(),
    ) {
    Ok(c) => assert_true(c.is_session_present())
    Err(e) => fail(e)
  }
}

///|
test "connect closes socket and reports refused CONNACK" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let fake : &Conn = FakeConn::{
    fail_after: -1,
    in_bytes: f_connack(false, 5),
    pos: 0,
    out,
    close_count: closed,
    timeouts: [],
  }
  match
    handshake(
      fake,
      "h",
      1883,
      @protocol.ConnectPacket::new("cli"),
      read_timeout_ms(),
    ) {
    Ok(_) => fail("expected Err for refused CONNACK")
    Err(e) => assert_eq(e, "CONNACK refused: not authorized")
  }
  assert_eq(closed.length(), 1)
}

///|
test "connect rejects a first frame that is not CONNACK" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let fake : &Conn = FakeConn::{
    fail_after: -1,
    in_bytes: [0xD0, 0x00],
    pos: 0,
    out,
    close_count: closed,
    timeouts: [],
  }
  match
    handshake(
      fake,
      "h",
      1883,
      @protocol.ConnectPacket::new("cli"),
      read_timeout_ms(),
    ) {
    Ok(_) => fail("expected Err for PINGRESP as first frame")
    Err(e) => assert_eq(e, "expected CONNACK")
  }
  assert_eq(closed.length(), 1)
}

///|
test "connect times out on a half frame instead of hanging" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let fake : &Conn = FakeConn::{
    fail_after: -1,
    in_bytes: [0x20],
    pos: 0,
    out,
    close_count: closed,
    timeouts: [],
  }
  match
    handshake(
      fake,
      "h",
      1883,
      @protocol.ConnectPacket::new("cli"),
      read_timeout_ms(),
    ) {
    Ok(_) => fail("expected Err for half frame")
    Err(e) => assert_eq(e, "read timeout")
  }
  assert_eq(closed.length(), 1)
}

// ---------- publish ----------

///|
test "publish qos0 writes and returns without waiting for ack" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let c = f_connected([], out, closed)
  match c.publish("a/b", [1, 2], @protocol.qos0()) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  // 只有 CONNECT + PUBLISH，QoS0 不读回包（脚本此刻已经空了）
  assert_eq(out.length(), 2)
  assert_eq(out[1][0], 0x30)
}

///|
test "publish qos1 records inflight and completes on PUBACK" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let c = f_connected(f_pid(0x40, 1), out, closed)
  match c.publish("a/b", [1, 2, 3], @protocol.qos1()) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  assert_eq(out.length(), 2)
  assert_eq(out[1][0], 0x32)
  match @protocol.decode_packet(out[1]) {
    Ok(@protocol.IncomingPacket::Publish(p)) => {
      assert_eq(p.topic, "a/b")
      assert_eq(p.payload, [1, 2, 3])
      assert_eq(p.qos, @protocol.qos1())
      assert_eq(p.packet_id, 1)
    }
    _ => fail("expected the written frame to decode as PUBLISH")
  }
}

///|
test "publish qos1 rejects mismatched PUBACK id" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let c = f_connected(f_pid(0x40, 9), out, closed)
  match c.publish("a/b", [1], @protocol.qos1()) {
    Ok(_) => fail("expected Err for foreign PUBACK id")
    Err(e) => assert_eq(e, "PUBACK id mismatch")
  }
}

///|
test "publish qos1 dispatches inbound publish interleaved before PUBACK" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let got : Array[String] = []
  let inbound = @protocol.encode_publish(
    @protocol.PublishPacket::new(
      "sensors/x",
      [7],
      @protocol.qos0(),
      false,
      false,
      0,
    ),
  )
  // 脚本：SUBACK(pid 1) → 入站业务 PUBLISH → publish 的 PUBACK（pid 2）
  let c = f_connected(
    f_script([f_suback(1, 0x00), inbound, f_pid(0x40, 2)]),
    out,
    closed,
  )
  let h : SubHandler = fn(topic, payload) {
    ignore(payload)
    got.push(topic)
  }
  match c.subscribe_with_handler("sensors/#", @protocol.qos1(), h) {
    Ok(_) => ()
    Err(e) => fail("subscribe failed: " + e)
  }
  match c.publish("sensors/y", [1], @protocol.qos1()) {
    Ok(_) => ()
    Err(e) => fail("publish failed: " + e)
  }
  // 握手等待期间到达的业务消息必须派发出去，而不是被当成「非目标帧」丢掉
  assert_eq(got.length(), 1)
  assert_eq(got[0], "sensors/x")
}

///|
test "publish qos2 runs the full PUBREC/PUBREL/PUBCOMP handshake" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let tail = f_script([f_pid(0x50, 1), f_pid(0x70, 1)])
  let c = f_connected(tail, out, closed)
  match c.publish("a/b", [7], @protocol.qos2()) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  assert_eq(out.length(), 3)
  assert_eq(out[1][0], 0x34) // QoS2 PUBLISH
  assert_eq(out[2], f_pid(0x62, 1)) // PUBREL
}

///|
test "publish qos2 answers interleaved qos1 publish while waiting for PUBREC" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  // 入站 QoS1 PUBLISH(pid=8) 先于目标 PUBREC(pid=1)；随后给 PUBCOMP(pid=1) 走完握手
  let inbound = @protocol.encode_publish(
    @protocol.PublishPacket::new(
      "sensors/x",
      [7],
      @protocol.qos1(),
      false,
      false,
      8,
    ),
  )
  let tail = f_script([inbound, f_pid(0x50, 1), f_pid(0x70, 1)])
  let c = f_connected(tail, out, closed)
  match c.publish("a/b", [7], @protocol.qos2()) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  // 出站序列：CONNECT、QoS2 PUBLISH(1)、插入帧的 PUBACK(8)、PUBREL(1)
  assert_eq(out.length(), 4)
  assert_eq(out[1][0], 0x34)
  assert_eq(out[2], f_pid(0x40, 8))
  assert_eq(out[3], f_pid(0x62, 1))
}

///|
test "publish qos2 answers inbound PUBREL while waiting for PUBCOMP" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  // 先到目标 PUBREC(pid=1)；第二次等待 PUBCOMP 期间先到入站 PUBREL(pid=9)，再到目标 PUBCOMP(pid=1)
  let tail = f_script([f_pid(0x50, 1), f_pid(0x62, 9), f_pid(0x70, 1)])
  let c = f_connected(tail, out, closed)
  match c.publish("a/b", [7], @protocol.qos2()) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  // 出站序列：CONNECT、QoS2 PUBLISH(1)、PUBREL(1)、插入 PUBREL 的 PUBCOMP(9)
  assert_eq(out.length(), 4)
  assert_eq(out[1][0], 0x34)
  assert_eq(out[2], f_pid(0x62, 1))
  assert_eq(out[3], f_pid(0x70, 9))
}

///|
test "publish qos2 rejects PUBACK where PUBREC was expected" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let c = f_connected(f_pid(0x40, 1), out, closed)
  match c.publish("a/b", [7], @protocol.qos2()) {
    Ok(_) => fail("expected Err for PUBACK in qos2 handshake")
    Err(e) => assert_eq(e, "expected PUBREC")
  }
}

///|
test "publish rejects empty topic before touching the socket" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let c = f_connected([], out, closed)
  match c.publish("", [1], @protocol.qos1()) {
    Ok(_) => fail("expected Err for empty topic")
    Err(e) => assert_eq(e, "empty topic")
  }
  assert_eq(out.length(), 1) // 只有 CONNECT
}

// ---------- subscribe ----------

///|
test "subscribe completes on accepted SUBACK" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let c = f_connected(f_suback(1, 0x00), out, closed)
  match c.subscribe("a/b", @protocol.qos1()) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  assert_eq(out.length(), 2)
  assert_eq(out[1][0], 0x82) // SUBSCRIBE
}

///|
test "subscribe reports rejected SUBACK" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let c = f_connected(
    f_script([f_suback(1, 0x80), f_suback(2, 0), f_suback(3, 0x80)]),
    out,
    closed,
  )
  let received = []
  let old_handler : SubHandler = fn(_, _) { received.push("old") }
  let new_handler : SubHandler = fn(_, _) { received.push("new") }
  assert_eq(
    c.subscribe_with_handler("a/b", @protocol.qos1(), new_handler),
    Err("SUBACK rejected"),
  )
  assert_eq(c.subs.length(), 0)
  assert_eq(
    c.subscribe_with_handler("a/b", @protocol.qos1(), old_handler),
    Ok(()),
  )
  assert_eq(
    c.subscribe_with_handler("a/b", @protocol.qos2(), new_handler),
    Err("SUBACK rejected"),
  )
  assert_eq(c.subs.length(), 1)
  (c.subs[0].handler)("a/b", [])
  assert_eq(received, ["old"])
}

///|
test "subscribe prefixes topic errors" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let c = f_connected([], out, closed)
  match c.subscribe("", @protocol.qos1()) {
    Ok(_) => fail("expected Err for empty topic")
    Err(e) => assert_eq(e, "subscribe: empty topic filter")
  }
  // 过滤器规则比 topic name 宽：通配符合法，但 '#' 必须收尾。
  match c.subscribe("a/#/b", @protocol.qos1()) {
    Ok(_) => fail("expected Err for misplaced '#'")
    Err(e) => assert_true(e.contains("last level"))
  }
}

///|
test "subscribe waits SUBACK while dispatching interleaved QoS1 publish" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  // 等待 SUBACK 期间先到一条 QoS1 业务 PUBLISH(pid=9)，再到目标 SUBACK(pid=1)
  let inbound = @protocol.encode_publish(
    @protocol.PublishPacket::new(
      "sensors/x",
      [7],
      @protocol.qos1(),
      false,
      false,
      9,
    ),
  )
  let c = f_connected(f_script([inbound, f_suback(1, 0x00)]), out, closed)
  let received = []
  let handler : SubHandler = fn(topic, payload) {
    received.push((topic, payload))
  }
  match c.subscribe_with_handler("sensors/#", @protocol.qos1(), handler) {
    Ok(_) => ()
    Err(e) => fail("subscribe failed: " + e)
  }
  assert_eq(received, [("sensors/x", [7])])
  // read_control 必须消化插入的业务帧并自动回 PUBACK(9)，不能把它当成「expected SUBACK」丢掉
  assert_eq(out.length(), 3)
  assert_eq(out[1][0], 0x82) // SUBSCRIBE
  assert_eq(out[2], f_pid(0x40, 9)) // 插入帧的 PUBACK
}

// ---------- poll ----------

///|
test "poll_once returns false when nothing arrives" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let c = f_connected([], out, closed)
  match c.poll_once(1) {
    Ok(true) => fail("expected no frame")
    Ok(false) => ()
    Err(e) => fail(e)
  }
}

///|
test "poll_once dispatches qos1 publish and acks it" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let pub_frame = @protocol.encode_publish(
    @protocol.PublishPacket::new(
      "a/b",
      [7, 8],
      @protocol.qos1(),
      false,
      false,
      0,
    ).with_packet_id(5),
  )
  let c = f_connected(f_script([f_suback(1, 0x00), pub_frame]), out, closed)
  let got : Array[String] = []
  let handler : SubHandler = fn(topic, payload) {
    got.push(topic + ":" + payload.length().to_string())
  }
  match c.subscribe_with_handler("a/b", @protocol.qos1(), handler) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  match c.poll_once(1) {
    Ok(true) => ()
    Ok(false) => fail("expected a frame")
    Err(e) => fail(e)
  }
  assert_eq(got.length(), 1)
  assert_eq(got[0], "a/b:2")
  assert_eq(out[out.length() - 1], f_pid(0x40, 5)) // 自动回 PUBACK
}

///|
test "poll_once delivers a duplicate qos2 publish only once" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let pub_frame = @protocol.encode_publish(
    @protocol.PublishPacket::new("a/b", [9], @protocol.qos2(), false, false, 0).with_packet_id(
      6,
    ),
  )
  let c = f_connected(
    f_script([f_suback(1, 0x00), pub_frame, pub_frame]),
    out,
    closed,
  )
  let got : Array[Int32] = []
  let handler : SubHandler = fn(_topic, _payload) { got.push(1) }
  match c.subscribe_with_handler("a/b", @protocol.qos2(), handler) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  for _ in 0..<2 {
    match c.poll_once(1) {
      Ok(true) => ()
      Ok(false) => fail("expected a frame")
      Err(e) => fail(e)
    }
  }
  assert_eq(got.length(), 1) // 同一个 packet_id 只派发一次
  assert_eq(out[out.length() - 1], f_pid(0x50, 6)) // 两次都回了 PUBREC
}

///|
test "poll_once answers inbound PUBREL with PUBCOMP" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let c = f_connected(f_pid(0x62, 8), out, closed)
  match c.poll_once(1) {
    Ok(true) => ()
    Ok(false) => fail("expected a frame")
    Err(e) => fail(e)
  }
  assert_eq(out[out.length() - 1], f_pid(0x70, 8))
}

///|
test "poll loop counts only idle waits toward keep alive" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  // keep_alive=60s、两轮 60s 的 poll；第一轮有入站数据（立刻返回），第二轮空等。
  // 有数据的轮次几乎不耗时，不该计入心跳计时——否则 busy 连接会提前发 PINGREQ。
  let c = f_connected([0xD0, 0x00], out, closed)
  match c.poll_loop(2, 60000) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  assert_eq(c.last_ping_ms[0], 60000)
  // 只写了一帧 CONNECT，没有多余的 PINGREQ
  assert_eq(out.length(), 1)
}

///|
test "poll rejects negative timeout before touching the transport" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let c = f_connected([], out, closed)
  assert_eq(c.poll_once(-1), Err("poll timeout must be non-negative"))
  assert_eq(c.poll_loop(1, -1), Err("poll timeout must be non-negative"))
  assert_eq(c.poll_loop(-1, 1), Err("poll rounds must be non-negative"))
  assert_eq(c.poll_loop(0, 1), Ok(()))
  assert_eq(c.last_ping_ms[0], 0)
}

///|
test "poll loop pings after a full idle keep alive window" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  // 两轮都空等 → 第一轮攒满 60s，第二轮开头到点发 PINGREQ。
  // 脚本里没有 PINGRESP，所以 ping() 会超时返回 Err；这里验证的是「到点就发」。
  let c = f_connected([], out, closed)
  match c.poll_loop(2, 60000) {
    Ok(_) => fail("ping without PINGRESP should fail")
    Err(e) => assert_true(e.contains("timeout"))
  }
  assert_eq(out.length(), 2)
  assert_eq(out[1], [0xC0, 0x00]) // PINGREQ
}

///|
test "ping waits PINGRESP while answering interleaved PUBREL with PUBCOMP" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  // 等待 PINGRESP 期间先到一条入站 PUBREL(pid=5)，再到 PINGRESP
  let c = f_connected(f_script([f_pid(0x62, 5), [0xD0, 0x00]]), out, closed)
  match c.ping() {
    Ok(_) => ()
    Err(e) => fail("ping failed: " + e)
  }
  // PINGREQ 先写出；插入的 PUBREL 被 read_control 消化并自动回 PUBCOMP(5)
  assert_eq(out.length(), 3)
  assert_eq(out[1], [0xC0, 0x00]) // PINGREQ
  assert_eq(out[2], f_pid(0x70, 5)) // 插入 PUBREL 的 PUBCOMP
}

// ---------- disconnect / 分帧边界 ----------

///|
test "disconnect writes DISCONNECT and closes the socket" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let c = f_connected([], out, closed)
  match c.disconnect() {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  assert_eq(out[out.length() - 1], [0xE0, 0x00])
  assert_eq(closed.length(), 1)
}

///|
test "poll_once refuses a frame above the 16MB soft cap" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  // 剩余长度 = 268435455（协议硬上限），超过 16MB 软上限
  let c = f_connected([0x30, 0xFF, 0xFF, 0xFF, 0x7F], out, closed)
  match c.poll_once(1) {
    Ok(_) => fail("expected Err for oversized frame")
    Err(e) => assert_eq(e, "frame too large (>16MB)")
  }
  // 固定头已读完、载荷一个字节没读，帧边界必然丢失：连接必须被判失步，
  // 否则下一次读会把载荷首字节当报文头解出垃圾帧。
  assert_true(c.desynced)
  match c.poll_once(1) {
    Ok(_) => fail("desynchronised connection must not read again")
    Err(e) =>
      assert_eq(
        e, "connection desynchronised after a partial read, reconnect required",
      )
  }
}

///|
test "poll_once refuses an overflowing remaining length" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let c = f_connected([0x30, 0xFF, 0xFF, 0xFF, 0xFF, 0x00], out, closed)
  match c.poll_once(1) {
    Ok(_) => fail("expected Err for overflowing remaining length")
    Err(e) => assert_eq(e, "remaining length overflow")
  }
  // 已经吃掉了首字节与长度字节，同样属于帧边界丢失。
  assert_true(c.desynced)
}

///|
test "subscribe_with_handler records qos for later resubscribe" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let c = f_connected(f_suback(1, 0x00), out, closed)
  let h : SubHandler = fn(topic, payload) {
    ignore(topic)
    ignore(payload)
  }
  match c.subscribe_with_handler("a/#", @protocol.qos1(), h) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  assert_eq(c.subs.length(), 1)
  // 重连时 session_present=false 要靠这条 QoS 重建 SUBSCRIBE
  match c.subs[0].qos {
    @protocol.QoS::AtLeastOnce => ()
    _ => fail("stored qos should be at least once")
  }
}

///|
test "plan_resume: session_present replays without resubscribing" {
  let p = plan_resume(true)
  assert_true(!p.reset_session)
  assert_true(p.replay)
  assert_true(!p.resubscribe)
}

///|
test "plan_resume: lost session resets and resubscribes" {
  let p = plan_resume(false)
  assert_true(p.reset_session)
  assert_true(!p.replay)
  assert_true(p.resubscribe)
}

///|
/// 读到半帧就失败之后，这条连接必须被标记为「不可再用」。
///
/// read_frame 是不带残留缓冲的：超时那一刻已经吃掉的字节找不回来，
/// 帧边界丢了。若不断开，下一次 read 会把载荷字节当报文头解，
/// 读出一堆看起来合法的垃圾帧。
test "partial frame poisons the connection" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  // PUBLISH(QoS0) 声明 5 字节载荷，实际只给 1 字节
  let c = f_connected([0x30, 0x05, 0x00], out, closed)
  match c.read_packet() {
    Ok(_) => fail("partial frame should not decode")
    Err(e) => assert_true(e.contains("timeout"))
  }
  // 第二次读：快速失败，报清楚原因，而不是继续解垃圾
  match c.read_packet() {
    Ok(_) => fail("desynchronised connection must not read")
    Err(e) => assert_true(e.contains("desynchronised"))
  }
  // poll_once 也不能把这条连接当成「只是没数据」
  match c.poll_once(1000) {
    Ok(_) => fail("desynchronised connection must not poll as idle")
    Err(e) => assert_true(e.contains("desynchronised"))
  }
  assert_eq(closed.length(), 1)
  assert_eq(
    c.publish("after/timeout", [1], @protocol.qos1()),
    Err("connection closed"),
  )
  assert_eq(c.replay_frames().length(), 0)
  assert_eq(c.disconnect(), Ok(()))
  assert_eq(out.length(), 1)
  assert_eq(closed.length(), 1)
}

///|
/// native 退订：写出 UNSUBSCRIBE(0xA2)，等到匹配的 UNSUBACK 才删本地 handler。
test "unsubscribe sends UNSUBSCRIBE and drops the handler" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  // store 的 next_id 从 1 开始，connect 不占 id，所以这次退订拿到的 pid = 1。
  let c = f_connected([0xB0, 0x02, 0x00, 0x01], out, closed)
  c.subs.push({
    filter: "a/b",
    qos: @protocol.qos1(),
    handler: fn(_topic, _payload) { () },
  })
  match c.unsubscribe("a/b") {
    Ok(_) => ()
    Err(e) => fail("unsubscribe failed: " + e)
  }
  assert_eq(out.length(), 2) // CONNECT + UNSUBSCRIBE
  assert_eq(out[1][0], 0xA2)
  assert_eq(c.subs.length(), 0)
}

///|
/// UNSUBACK 的 packet id 对不上：报错，且**不能**删本地 handler
/// （broker 那头还在推，本地删了就成了静默丢消息）。
test "unsubscribe keeps the handler when UNSUBACK id mismatches" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  // 期望 pid=1，故意回 pid=7
  let c = f_connected([0xB0, 0x02, 0x00, 0x07], out, closed)
  c.subs.push({
    filter: "a/b",
    qos: @protocol.qos1(),
    handler: fn(_topic, _payload) { () },
  })
  match c.unsubscribe("a/b") {
    Ok(_) => fail("mismatched UNSUBACK should fail")
    Err(e) => assert_true(e.contains("mismatch"))
  }
  assert_eq(c.subs.length(), 1)
}

///|
/// 过滤器非法：不发帧、不占 packet id。
test "unsubscribe rejects an invalid filter before writing" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let c = f_connected([], out, closed)
  match c.unsubscribe("a/#/b") {
    Ok(_) => fail("invalid filter should fail")
    Err(e) => assert_true(e.contains("unsubscribe:"))
  }
  assert_eq(out.length(), 1) // 只有 CONNECT
}

///|
/// 读超时必须真的被记住并用在后续读上：默认 5 秒，显式指定时按指定值。
test "read timeout is configurable and defaults to five seconds" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let timeouts : Array[Int32] = []
  let fake : &Conn = FakeConn::{
    fail_after: -1,
    in_bytes: f_script([f_connack(false, 0)]),
    pos: 0,
    out,
    close_count: closed,
    timeouts,
  }
  let c = match
    handshake(fake, "h", 1883, @protocol.ConnectPacket::new("cli"), 1234) {
    Ok(c) => c
    Err(e) => fail(e)
  }
  assert_eq(c.read_timeout(), 1234)
  // 等待 CONNACK 的握手读也必须用显式超时，而不是仍走默认 5 秒
  assert_true(timeouts.length() > 0)
  for t in timeouts {
    assert_eq(t, 1234)
  }
  // 非正超时回退默认值（5000），而不是「每次读立刻超时」
  let timeouts2 : Array[Int32] = []
  let fake2 : &Conn = FakeConn::{
    fail_after: -1,
    in_bytes: f_script([f_connack(false, 0)]),
    pos: 0,
    out: [],
    close_count: [],
    timeouts: timeouts2,
  }
  let c2 = match
    handshake(fake2, "h", 1883, @protocol.ConnectPacket::new("cli"), 0) {
    Ok(c) => c
    Err(e) => fail(e)
  }
  assert_eq(c2.read_timeout(), 5000)
  for t in timeouts2 {
    assert_eq(t, 5000)
  }
}

///|
test "read_frame chunks a large payload and preserves the next frame" {
  let script = [0x30, 0x81, 0x80, 0x01]
  for i in 0..<16385 {
    script.push(i % 256)
  }
  script.push(0xD0)
  script.push(0)
  let conn : FakeConn = {
    fail_after: -1,
    in_bytes: script,
    pos: 0,
    out: [],
    close_count: [],
    timeouts: [],
  }
  let poison = [false]
  match read_frame(conn, 100, poison) {
    Ok(frame) => assert_eq(frame, script[:16389].to_owned())
    Err(e) => fail(e)
  }
  assert_eq(conn.timeouts.length(), 6)
  assert_eq(read_frame(conn, 100, poison), Ok([0xD0, 0]))
  assert_eq(poison[0], false)
}

///|
test "disconnect closes once and subsequent calls leave the transport alone" {
  let out = []
  let closed = []
  let client = f_connected([], out, closed)
  assert_eq(client.disconnect(), Ok(()))
  assert_eq(client.disconnect(), Ok(()))
  assert_eq(client.ping(), Err("connection closed"))
  assert_eq(client.poll_once(0), Err("connection closed"))
  assert_eq(client.read_packet().map(fn(_) { () }), Err("connection closed"))
  assert_eq(closed.length(), 1)
  assert_eq(out.length(), 2)
}

///|
test "partial QoS1 write closes the stream and preserves the inflight publish" {
  let out = []
  let closed = []
  let client = f_connected([], out, closed, fail_after=1)
  assert_eq(
    client.publish("a/b", [42], @protocol.qos1()),
    Err("interrupted write"),
  )
  assert_eq(closed.length(), 1)
  let replay = client.replay_frames()
  assert_eq(replay.length(), 1)
  assert_eq(replay[0][0], 0x3A)
  assert_eq(client.ping(), Err("connection closed"))
  assert_eq(client.disconnect(), Ok(()))
  assert_eq(closed.length(), 1)
  assert_eq(out.length(), 2)
}

// ---------- 会话快照（跨进程重启恢复） ----------

///|
test "session snapshot restores inbound qos2 dedup on a fresh client" {
  let out1 : Array[Array[Int32]] = []
  let closed1 : Array[Int32] = []
  let pub_frame = @protocol.encode_publish(
    @protocol.PublishPacket::new("a/b", [9], @protocol.qos2(), false, false, 0).with_packet_id(
      6,
    ),
  )
  let c1 = f_connected(f_script([f_suback(1, 0x00), pub_frame]), out1, closed1)
  let got1 : Array[Int32] = []
  let h1 : SubHandler = fn(_, _) { got1.push(1) }
  match c1.subscribe_with_handler("a/b", @protocol.qos2(), h1) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  match c1.poll_once(1) {
    Ok(true) => ()
    _ => fail("expected the qos2 publish")
  }
  assert_eq(got1.length(), 1)
  let snap = c1.session_snapshot()
  assert_eq(snap.inbound_qos2(), [6])
  assert_eq(snap.subscriptions().length(), 1)
  assert_eq(snap.subscriptions()[0].topic(), "a/b")
  assert_eq(snap.subscriptions()[0].qos(), 2)

  // 全新客户端（模拟跨进程重启）：恢复快照，本地挂回回调，不重发 SUBSCRIBE。
  let out2 : Array[Array[Int32]] = []
  let closed2 : Array[Int32] = []
  let c2 = f_connected(f_script([pub_frame]), out2, closed2)
  match c2.restore_session_snapshot(snap) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  let got2 : Array[Int32] = []
  let h2 : SubHandler = fn(_, _) { got2.push(1) }
  c2.attach_handler_local("a/b", @protocol.qos2(), h2)
  match c2.poll_once(1) {
    Ok(true) => ()
    _ => fail("expected the redelivered qos2 publish")
  }
  // 去重集已随快照恢复：重发的 DUP PUBLISH 不再二次派发，仍回 PUBREC。
  assert_eq(got2.length(), 0)
  assert_eq(out2[out2.length() - 1], f_pid(0x50, 6))
}

///|
test "session snapshot exports and restores an outbound inflight entry" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let c = f_connected([], out, closed)
  // 不喂 PUBACK：publish 超时返回 Err，但在途条目已记录进 store。
  ignore(c.publish("a/b", [1], @protocol.qos1()))
  let snap = c.session_snapshot()
  assert_eq(snap.outbound().length(), 1)
  let c2 = f_connected([], out, closed)
  match c2.restore_session_snapshot(snap) {
    Ok(_) => ()
    Err(e) => fail(e)
  }
  assert_eq(c2.replay_frames().length(), 1)
}

///|
test "restore snapshot rejects an out-of-range inbound packet id" {
  let out : Array[Array[Int32]] = []
  let closed : Array[Int32] = []
  let c = f_connected([], out, closed)
  let bad = @core.ClientSessionSnapshot::new(1, [], [0], [])
  assert_true(c.restore_session_snapshot(bad) is Err(_))
}
