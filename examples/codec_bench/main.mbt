///|
fn main {
  let qos = @protocol.qos1()
  let payload = Array::make(1024, 0x5a)
  let packet = @protocol.PublishPacket::new(
    "benchmark/codec", payload, qos, false, false, 7,
  )
  let mut checksum = 0
  for _ in 0..<20000 {
    let frame = @protocol.encode_publish(packet)
    match @protocol.decode_publish(frame) {
      Ok(decoded) => checksum = checksum + decoded.payload.length()
      Err(reason) => {
        println("decode failed: " + reason)
        return
      }
    }
  }
  println(
    "roundtrips=20000 payload_bytes=1024 checksum=" + checksum.to_string(),
  )
}
