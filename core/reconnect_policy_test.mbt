///|
/// 断线多次的计数语义：连续失败最多 3 次，成功归零，主动断开不扣配额，
/// 手动重新连接后计数重置。
test "reconnect policy allows three consecutive failures then stops" {
  let policy = @core.ReconnectPolicy::new()
  assert_eq(policy.attempts(), 0)
  assert_eq(@core.ReconnectPolicy::max_attempts(), 3)
  // 首次失败后依次得到重试序号 1 / 2 / 3
  assert_eq(policy.on_closed(false), 1)
  assert_eq(policy.attempts(), 1)
  assert_eq(policy.on_closed(false), 2)
  assert_eq(policy.attempts(), 2)
  assert_eq(policy.on_closed(false), 3)
  assert_eq(policy.attempts(), 3)
  // 达到上限后再断线不再安排重试，计数停在上限
  assert_eq(policy.on_closed(false), 0)
  assert_eq(policy.attempts(), 3)
  assert_eq(policy.on_closed(false), 0)
  assert_eq(policy.attempts(), 3)
}

///|
/// 成功连接后连续失败计数归零；下一次断线重新从 #1 开始。
/// 同时验证 on_connected 的返回值与旧 JS 胶水层的 isReconnect 语义一致。
test "reconnect policy resets to zero after a successful connection" {
  let policy = @core.ReconnectPolicy::new()
  // 首连成功：不是重连
  assert_true(!policy.on_connected())
  assert_eq(policy.attempts(), 0)
  // 两次失败后重连成功：返回值告诉胶水层要发重连 CONNECT
  assert_eq(policy.on_closed(false), 1)
  assert_eq(policy.on_closed(false), 2)
  assert_true(policy.on_connected())
  assert_eq(policy.attempts(), 0)
  // 成功后再次断线，配额已恢复：从 #1 重新计数
  assert_eq(policy.on_closed(false), 1)
  // 成功一次后再连断 3 次，仍能走到 #3
  assert_true(policy.on_connected())
  assert_eq(policy.on_closed(false), 1)
  assert_eq(policy.on_closed(false), 2)
  assert_eq(policy.on_closed(false), 3)
  assert_eq(policy.on_closed(false), 0)
}

///|
/// 主动断开不消耗重连配额；手动重新连接（on_manual_connect）把计数归零，
/// 即使此前已经连败 3 次也重新获得完整配额。
test "reconnect policy ignores manual close and manual connect resets quota" {
  let policy = @core.ReconnectPolicy::new()
  assert_eq(policy.on_closed(false), 1)
  // 主动关闭不扣配额，也不推进序号
  assert_eq(policy.on_closed(true), 0)
  assert_eq(policy.attempts(), 1)
  // 手动重新连接：计数重置，随后断线重新从 #1 开始
  policy.on_manual_connect()
  assert_eq(policy.attempts(), 0)
  assert_eq(policy.on_closed(false), 1)
  // 用满 3 次后手动重新连接仍能恢复完整配额
  assert_eq(policy.on_closed(false), 2)
  assert_eq(policy.on_closed(false), 3)
  assert_eq(policy.on_closed(false), 0)
  policy.on_manual_connect()
  assert_eq(policy.attempts(), 0)
  assert_eq(policy.on_closed(false), 1)
  assert_eq(policy.on_closed(false), 2)
  assert_eq(policy.on_closed(false), 3)
}
