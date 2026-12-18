///|
/// examples/browser-demo — 浏览器 MQTT 客户端演示
///
/// 用 @browser 高层 API 连接 EMQX broker，订阅主题、发布消息、接收回调。
///
/// 两种模式：
/// - 普通打开：clean_session=false，演示「持久会话」——重连后 broker 回
///   session_present=1，订阅还在，客户端只需重放在途报文。
/// - `?autotest=1`：clean_session=true，演示「应用层会话恢复」——重连后
///   broker 一定回 session_present=0，由 core 自动把本地记录的订阅重订一遍。

// 是否已经手动订阅过：重连时不重复订阅，把重订交给 core 自己做。
let g_subscribed : Array[Bool] = [false]

// 当前客户端实例：页面手动发布输入框经 JS hook 调回 MoonBit `manual_publish`。

///|
let g_client : Array[@browser.Client?] = [None]

///|
fn main {
  // DCE 防护
  let _ = @browser._browser_dce_protect()

  let client_id = demo_client_id()
  let autotest = is_autotest()
  let host = broker_host()
  let port = broker_port()
  println("[demo] client_id=" + client_id)
  if autotest {
    println(
      "[demo] connecting to " +
      host +
      ":" +
      port.to_string() +
      " (clean_session=true, autotest) ...",
    )
  } else {
    println(
      "[demo] connecting to " +
      host +
      ":" +
      port.to_string() +
      " (clean_session=false) ...",
    )
  }
  let client = if autotest {
    @browser.connect(host, port, client_id)
  } else {
    @browser.connect_persistent(host, port, client_id)
  }
  g_client[0] = Some(client)
  install_manual_publish_ffi()
  // manual_publish 只由上面的 extern "js" 字符串按名字调用，MoonBit 编译器
  // 看不到这个引用，JS 后端会把它 DCE 掉。保留一个运行期几乎不可能成立的
  // 分支作为 DCE 防护（不改变正常行为）。
  if host == "__moon_demo_manual_publish_dce_guard__" {
    manual_publish("", [], 0)
  }

  // 注册消息回调
  @browser.on_message(client, fn(topic, payload) {
    println(
      "[demo] recv topic=" +
      topic +
      " payload=" +
      payload.length().to_string() +
      " bytes",
    )
  })

  // 连接成功后订阅。只在首次连接时手动订阅一次：重连后不再重复订阅，
  // 这样 autotest 里看到的第二次 SUBACK 才是 core 自动重订的结果。
  @browser.on_connect(client, fn() {
    if g_subscribed[0] {
      println("[demo] reconnected, rely on core auto-resubscribe")
    } else {
      g_subscribed[0] = true
      println("[demo] connected, subscribing sensors/# QoS1")
      @browser.subscribe(client, "sensors/#", @protocol.qos1())
    }
  })

  // SUBACK 之后再发布，保证 broker 已建立订阅，能收到自己发的消息
  @browser.on_suback(client, fn() {
    println("[demo] suback, publishing QoS1 sensors/hello")
    @browser.publish(client, "sensors/hello", [0x68, 0x69], @protocol.qos1())
  })

  println("[demo] running... (close browser tab to disconnect)")
}

///|
/// 页面手动发布输入框调用的 MoonBit 入口：topic + payload 字节 + QoS（0/1/2）。
pub fn manual_publish(
  topic : String,
  payload : Array[Int32],
  qos_int : Int32,
) -> Unit {
  match g_client[0] {
    Some(client) =>
      match @protocol.qos_from_int(qos_int) {
        Some(qos) => {
          println(
            "[demo] manual publish topic=" +
            topic +
            " payload=" +
            payload.length().to_string() +
            " bytes qos=" +
            qos_int.to_string(),
          )
          @browser.publish(client, topic, payload, qos)
        }
        None =>
          println(
            "[demo] manual publish rejected: qos must be 0, 1 or 2, got " +
            qos_int.to_string(),
          )
      }
    None => println("[demo] manual publish skipped: client not ready")
  }
}

///|
/// 在 window 上装手动发布 hook，把页面输入转成 `manual_publish` 调用。
extern "js" fn install_manual_publish_ffi() -> Unit =
  #|() => {
  #|  if (typeof globalThis === "undefined") return;
  #|  globalThis.moonDemoPublish = function(topic, payloadText, qosInt) {
  #|    const text = (payloadText === undefined || payloadText === null) ? "" : String(payloadText);
  #|    const bytes = new TextEncoder().encode(text);
  #|    const arr = [];
  #|    for (let i = 0; i < bytes.length; i++) arr.push(bytes[i]);
  #|    _M0FP48Duckweed11moon_2dmqtt8examples14browser_2ddemo15manual__publish(
  #|      String(topic === undefined || topic === null ? "" : topic),
  #|      { buf: arr, len: arr.length },
  #|      Number(qosInt) || 0
  #|    );
  #|  };
  #|  console.log("[demo] manual publish hook ready");
  #|}

///|
/// 读 URL 上的 ?autotest 参数：页面自检模式用 clean_session=true。
extern "js" fn is_autotest() -> Bool =
  #|() => {
  #|  if (typeof location === "undefined") return false;
  #|  return new URLSearchParams(location.search).has("autotest");
  #|}

///|
/// 每个页面实例一个随机 client_id：clean_session=false 时重连能拿回同一个会话，
/// 同时避免多个观众用同一个 id 互相踢下线。
extern "js" fn demo_client_id() -> String =
  #|() => "moon-demo-" + Math.random().toString(36).slice(2, 8)

///|
/// broker host 覆盖：URL 参数 `?host=` 优先，默认公共 EMQX。
/// 本地 harness 传 `?host=127.0.0.1&port=8083` 即可指向本地 WebSocket broker。
extern "js" fn broker_host() -> String =
  #|() => {
  #|  if (typeof location === "undefined") return "broker.emqx.io";
  #|  var v = new URLSearchParams(location.search).get("host");
  #|  return v || "broker.emqx.io";
  #|}

///|
/// broker port 覆盖：URL 参数 `?port=`，非法值回退 8084。
extern "js" fn broker_port() -> Int32 =
  #|() => {
  #|  if (typeof location === "undefined") return 8084;
  #|  var v = new URLSearchParams(location.search).get("port");
  #|  var n = Number(v);
  #|  return Number.isInteger(n) && n > 0 && n <= 65535 ? n : 8084;
  #|}
