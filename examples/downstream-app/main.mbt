///|
/// 示例（非外部采用）：只使用 `Duckweed/moon-mqtt` 公开 API 的下游程序形状。
///
/// 它是本模块里的独立包，不 import 任何 `*_wbtest` 私有符号，也不读 `core/`
/// 的内部状态；因此能说明「一个下游程序需要的东西都在公开面上」。它**不是**
/// 另一个 MoonBit 项目，也不经过注册表依赖解析——那部分见
/// `docs/ADOPTION.md`，那里同时写明外部采用证据为「暂无」。
///
/// 模拟的场景是温室网关：连上 broker、发布一条 QoS1 温度读数、订阅 `cmd/#`、
/// 处理一条下发的 QoS0 指令、断开。

///|
/// 把字节数组打成 `xx xx` 形式（十六进制，两位一字节），便于观察线上真的
/// 发出去了什么。
fn hex(bytes : Array[Int32]) -> String {
  let nibbles = [
    "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "a", "b", "c", "d", "e", "f",
  ]
  let mut out = ""
  for i = 0; i < bytes.length(); i = i + 1 {
    if i > 0 {
      out = out + " "
    }
    let b = bytes[i]
    out = out + nibbles[b / 16] + nibbles[b % 16]
  }
  out
}

///|
/// 状态名。CoreState 没有 Show，显式映射一遍，顺便让示例输出稳定。
fn state_name(state : @core.CoreState) -> String {
  match state {
    @core.Disconnected => "Disconnected"
    @core.Connecting => "Connecting"
    @core.Connected => "Connected"
    @core.Disconnecting => "Disconnecting"
  }
}

///|
/// 把事件翻译成一行可读文本。
fn describe(event : @core.CoreEvent) -> String {
  match event {
    @core.ConnackReceived(connack) =>
      "CONNACK rc=" + @debug.to_string(connack.return_code)
    @core.SubackReceived(_) => "SUBACK"
    @core.PublishReceived(packet) =>
      "PUBLISH topic=" +
      packet.topic +
      " payload_len=" +
      packet.payload.length().to_string()
    _ => "其它事件"
  }
}

///|
fn main {
  // 1. 组装 CONNECT。ClientCore 负责 packet id、在途表与会话状态。
  let connect = @protocol.ConnectPacket::new("greenhouse-gw-01")
  let core = @core.ClientCore::new(connect)
  let hello = core.start()
  println("→ CONNECT  " + hex(hello))
  println("  state=" + state_name(core.state()))

  // 2. broker 回 CONNACK(rc=0, session_present=0)。真实链路上这几个字节来自
  //    socket；这里显式写出，是为了让示例不依赖任何 broker 进程。
  let (events, replies) = core.feed([0x20, 0x02, 0x00, 0x00])
  for event in events {
    println("← " + describe(event))
  }
  if replies.length() > 0 {
    println("→ " + hex(replies))
  }
  println("  state=" + state_name(core.state()))

  // 3. 订阅 cmd/#：packet id 由库分配，订阅表登记后 SUBACK 才能对上。
  let sub_pid = core.allocate_control_packet_id()
  let subscriptions = [@protocol.Subscription::new("cmd/#", @protocol.qos1())]
  let subscribe = @protocol.encode_subscribe(
    @protocol.SubscribePacket::new(sub_pid, subscriptions),
  )
  core.record_outbound_subscribe(sub_pid, subscriptions)
  println("→ SUBSCRIBE " + hex(subscribe))
  let (sub_events, _) = core.feed([
    0x90,
    0x03,
    sub_pid / 256 % 256,
    sub_pid % 256,
    0x01,
  ])
  for event in sub_events {
    println("← " + describe(event))
  }

  // 4. 发布一条 QoS1 读数并等 PUBACK。
  let reading : Array[Int32] = [50, 51, 46, 53] // "23.5"
  let publish = core.publish("telemetry/temp", reading, @protocol.qos1())
  println("→ PUBLISH " + hex(publish))
  let publish_id = match @protocol.decode_publish(publish) {
    Ok(packet) => packet.packet_id
    Err(reason) => {
      println("decode own frame failed: " + reason)
      return
    }
  }
  let (pub_events, _) = core.feed([
    0x40,
    0x02,
    publish_id / 256 % 256,
    publish_id % 256,
  ])
  for event in pub_events {
    println("← " + describe(event))
  }

  // 5. broker 下发一条 QoS0 指令。
  let command = @protocol.encode_publish(
    @protocol.PublishPacket::new(
      "cmd/vent",
      [111, 110], // "on"
      @protocol.qos0(),
      false,
      false,
      0,
    ),
  )
  let (cmd_events, _) = core.feed(command)
  for event in cmd_events {
    println("← " + describe(event))
  }

  // 6. 断开并打印最终状态。
  let bye = core.disconnect()
  println("→ DISCONNECT " + hex(bye))
  println("  state=" + state_name(core.state()))
  println(
    "greenhouse-gw: 6 步时序跑完，只用 protocol/ 与 core/ 的公开 API",
  )
}
