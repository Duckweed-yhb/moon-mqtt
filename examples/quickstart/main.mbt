///|
/// examples/quickstart — 最短可用路径：连 broker、订阅、发布、收一条回声。
///
/// 运行前先起本地 broker（例如 `mosquitto -p 1883`），然后：
///   moon run examples/quickstart --target native
fn main {
  let hits : Array[String] = []
  let client = match @client.connect("127.0.0.1", 1883, "moon-quickstart") {
    Ok(c) => c
    Err(e) => {
      println("connect failed: " + e)
      return
    }
  }
  let _ = client.subscribe_with_handler("demo/hello", @protocol.qos1(), fn(
    topic,
    payload,
  ) {
    hits.push(topic + " -> " + payload.length().to_string() + " 字节")
  })
  let _ = client.publish("demo/hello", [104, 105], @protocol.qos1()) // "hi"
  let _ = client.poll_loop(20, 200)
  println(
    if hits.length() > 0 {
      "收到回声: " + hits[0]
    } else {
      "未收到回声"
    },
  )
  let _ = client.disconnect()
}
