///|
/// 浏览器胶水层的自动重连配额（与 browser/browser.mbt 的 `MAX_RECONNECT=3`
/// 口径一致）：
/// - 连接成功（WebSocket onopen）后把「连续失败」计数归零；
/// - 每次非主动断线累加一次；连续 3 次失败后不再安排下一次重试；
/// - 主动 `disconnect()` 不消耗配额；
/// - 手动重新 `connect`（或显式 `on_manual_connect`）建立新连接时计数归零。
///
/// 纯计算，四后端可测；browser/ 的 JS 胶水层通过导出的 `browser_ws_opened`
/// / `browser_ws_closed` 调用同一套状态转移，不在 JS 里另写一份计数。
pub struct ReconnectPolicy {
  mut attempts : Int32
}

///|
pub fn ReconnectPolicy::new() -> ReconnectPolicy {
  return { attempts: 0, }
}

///|
/// 连续失败重试次数的上限（与 browser `MAX_RECONNECT` 一致）。
pub fn ReconnectPolicy::max_attempts() -> Int32 {
  return 3
}

///|
/// 当前连续失败计数。
pub fn ReconnectPolicy::attempts(self : ReconnectPolicy) -> Int32 {
  return self.attempts
}

///|
/// 连接成功：先记录这次是不是由自动重连恢复的，再把连续失败计数归零。
/// 返回值与旧 JS 胶水层的 `isReconnect` 一致：为 `true` 时应改发重连 CONNECT。
pub fn ReconnectPolicy::on_connected(self : ReconnectPolicy) -> Bool {
  let was_reconnect = self.attempts > 0
  self.attempts = 0
  return was_reconnect
}

///|
/// 连接断开：返回下一次自动重连的序号（1..3）；不需要重连时返回 0。
/// - `manual_close=true`（调用方主动断开）不消耗配额，返回 0；
/// - 已达到上限后返回 0，计数保持在上限；
/// - 否则计数加一并返回新的序号。
pub fn ReconnectPolicy::on_closed(
  self : ReconnectPolicy,
  manual_close : Bool,
) -> Int32 {
  if manual_close {
    return 0
  }
  if self.attempts < ReconnectPolicy::max_attempts() {
    self.attempts = self.attempts + 1
    return self.attempts
  }
  return 0
}

///|
/// 手动重新连接 / 手动建立新连接：计数归零，重新获得完整 3 次配额。
pub fn ReconnectPolicy::on_manual_connect(self : ReconnectPolicy) -> Unit {
  self.attempts = 0
}
