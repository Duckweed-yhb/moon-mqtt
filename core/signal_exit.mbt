///|
/// 长驻服务循环的纯计算退出判定（不碰 I/O，四后端可测）。
///
/// 退出信号由 MoonBit async 运行时转成全局取消标记，CLI 服务循环每轮读到
/// 取消标记后退出；「取消标记是否让循环结束」这一判定本身是纯函数，用受控
/// 假标志覆盖，不依赖真实信号投递。

///|
/// 服务循环是否继续保持运行。
///
/// - `signaled = true`：已收到退出信号，无条件结束本轮循环，由上层走优雅
///   关闭（发 DISCONNECT、落快照、正常退出码）。
/// - `signaled = false`：沿用原 CLI 判定——`--hold` 持续；`--once` 尚未收到
///   消息则继续；收到消息后退出。
pub fn serve_continue(
  hold : Bool,
  once : Bool,
  received : Bool,
  signaled : Bool,
) -> Bool {
  if signaled {
    false
  } else {
    hold || !once || !received
  }
}
