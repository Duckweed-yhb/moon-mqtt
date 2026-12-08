///|
/// serve_continue 纯计算单测：受控假标志覆盖退出条件与循环条件。

///|
test "signal exit: signaled ends the loop even in hold mode" {
  assert_false(@core.serve_continue(true, false, false, true))
}

///|
test "signal exit: signaled ends the loop after a message was received" {
  assert_false(@core.serve_continue(false, true, true, true))
}

///|
test "signal exit: flag consumption is idempotent, two reads agree" {
  let first = @core.serve_continue(true, false, false, true)
  let second = @core.serve_continue(true, false, false, true)
  assert_false(first)
  assert_false(second)
}

///|
test "signal exit: no signal keeps holding" {
  assert_true(@core.serve_continue(true, false, false, false))
}

///|
test "signal exit: no signal, once mode waiting for first message" {
  assert_true(@core.serve_continue(false, true, false, false))
}

///|
test "signal exit: no signal, once mode after message received stops" {
  assert_false(@core.serve_continue(false, true, true, false))
}

///|
test "signal exit: no signal, plain mode keeps looping" {
  assert_true(@core.serve_continue(false, false, false, false))
}
