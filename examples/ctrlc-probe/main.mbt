///|
/// 见 moon.pkg 的说明：等待运行时取消标记，60 秒内没等到就以 2 退出。
fn main {
  println("ctrlc-probe: waiting for cancellation")
  let mut rounds = 0
  while !@async.is_being_cancelled() {
    rounds = rounds + 1
    if rounds > 1200 {
      println("ctrlc-probe: timeout after 60s, no cancellation")
      @env.exit(2)
    }
    @async.sleep(50)
  }
  println("ctrlc-probe: cancelled after \{rounds} rounds")
}
