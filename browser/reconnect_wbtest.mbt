///|
/// 浏览器胶水层把重连计数交给 @core.ReconnectPolicy：连续失败最多 3 次，
/// 连接成功归零，主动断开不消耗配额。这里验证 browser_ws_opened /
/// browser_ws_closed 的接线（纯 js 后端测试，不触碰 WebSocket）。
test "browser reconnect wrappers count consecutive closes and reset on open" {
  g_reconnect[0] = Some(@core.ReconnectPolicy::new())
  // 首连成功：不是重连
  assert_true(!browser_ws_opened())
  // 连续 3 次断线得到 #1/#2/#3，第 4 次不再安排重试
  assert_eq(browser_ws_closed(false), 1)
  assert_eq(browser_ws_closed(false), 2)
  assert_eq(browser_ws_closed(false), 3)
  assert_eq(browser_ws_closed(false), 0)
  // 成功连上后归零，并且返回 true 表示这次是自动重连恢复
  assert_true(browser_ws_opened())
  assert_eq(browser_ws_closed(false), 1)
  // 主动断开不扣配额、不安排重试
  assert_eq(browser_ws_closed(true), 0)
  assert_eq(browser_ws_closed(false), 2)
}

///|
/// 没有活动连接（g_reconnect=None，例如 disconnect 之后）时两个入口安全返回
/// false / 0，不凭空创建计数或安排重试。
test "browser reconnect wrappers are inert without an active connection" {
  g_reconnect[0] = None
  assert_true(!browser_ws_opened())
  assert_eq(browser_ws_closed(false), 0)
  assert_eq(browser_ws_closed(true), 0)
}
