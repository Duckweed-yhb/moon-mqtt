///|
const SnapshotFormatVersion : Int32 = 1

///|
#derive(@json.ToJson, @json.FromJson)
priv struct JsonInflight {
  stage : Int32
  wire : Array[Int32]
}

///|
#derive(@json.ToJson, @json.FromJson)
priv struct JsonSubscription {
  topic : String
  qos : Int32
}

///|
#derive(@json.ToJson, @json.FromJson)
priv struct JsonSnapshot {
  format : Int32
  next_id : Int32
  outbound : Array[JsonInflight]
  inbound_qos2 : Array[Int32]
  subscriptions : Array[JsonSubscription]
}

///|
/// 把完整会话快照编码为带版本号的稳定 JSON 文本。
pub fn encode_json(snapshot : @core.ClientSessionSnapshot) -> String {
  let outbound : Array[JsonInflight] = []
  for item in snapshot.outbound() {
    outbound.push({ stage: item.stage(), wire: item.wire(), })
  }
  let subscriptions : Array[JsonSubscription] = []
  for item in snapshot.subscriptions() {
    subscriptions.push({ topic: item.topic(), qos: item.qos(), })
  }
  let dto : JsonSnapshot = {
    format: SnapshotFormatVersion,
    next_id: snapshot.next_id(),
    outbound,
    inbound_qos2: snapshot.inbound_qos2(),
    subscriptions,
  }
  return @json.to_json(dto).stringify(indent=2)
}

///|
/// 解码 JSON 快照。语法、字段类型、重复键和格式版本在此层校验；MQTT
/// 状态语义由 `ClientCore::restore_session` 在真正恢复时继续校验。
pub fn decode_json(
  text : StringView,
) -> Result[@core.ClientSessionSnapshot, String] {
  try {
    let json = @json.parse(text, reject_duplicate_keys=true)
    let dto : JsonSnapshot = @json.from_json(json)
    if dto.format != SnapshotFormatVersion {
      return Err(
        "unsupported session snapshot format: " + dto.format.to_string(),
      )
    }
    let outbound : Array[@session.InflightWire] = []
    for item in dto.outbound {
      outbound.push(@session.InflightWire::new(item.stage, item.wire))
    }
    let subscriptions : Array[@core.SubscriptionWire] = []
    for item in dto.subscriptions {
      subscriptions.push(@core.SubscriptionWire::new(item.topic, item.qos))
    }
    return Ok(
      @core.ClientSessionSnapshot::new(
        dto.next_id,
        outbound,
        dto.inbound_qos2,
        subscriptions,
      ),
    )
  } catch {
    e => Err("invalid session snapshot JSON: " + e.to_string())
  }
}
