///|
async test "atomic file adapter saves, replaces and restores a session" {
  let path = "_build/moon_mqtt_session_atomic_test.json"
  defer @fs.remove(path, allow_missing=true)
  defer @fs.remove(path + ".tmp", allow_missing=true)
  let first = @core.ClientCore::new(@protocol.ConnectPacket::new("file-a"))
  let _ = first.feed([0x20, 0x02, 0x00, 0x00])
  let _ = first.publish("first", [1], @protocol.qos1())
  @native.save_atomic(path, first.snapshot_session())

  let second = @core.ClientCore::new(@protocol.ConnectPacket::new("file-a"))
  let _ = second.feed([0x20, 0x02, 0x00, 0x00])
  let _ = second.publish("second", [2], @protocol.qos2())
  @native.save_atomic(path, second.snapshot_session())
  assert_false(@fs.exists(path + ".tmp"))

  match @native.load(path) {
    Err(e) => fail(e)
    Ok(snapshot) =>
      match
        @core.ClientCore::restore_session(
          @protocol.ConnectPacket::new("file-a"),
          snapshot,
        ) {
        Err(e) => fail(e)
        Ok(restored) => {
          let replay = restored.replay_bytes()
          assert_eq(replay.length(), 1)
          assert_eq(replay[0][0], 0x3C)
        }
      }
  }
}

///|
async test "crash before rename leaves the previous snapshot recoverable" {
  let path = "_build/moon_mqtt_session_crash_test.json"
  let temporary = path + ".tmp"
  defer @fs.remove(path, allow_missing=true)
  defer @fs.remove(temporary, allow_missing=true)
  let core = @core.ClientCore::new(@protocol.ConnectPacket::new("file-b"))
  let _ = core.feed([0x20, 0x02, 0x00, 0x00])
  let _ = core.publish("stable", [9], @protocol.qos1())
  @native.save_atomic(path, core.snapshot_session())

  // 故障注入：模拟下一次保存已写坏临时文件、但进程在 rename 前退出。
  @fs.write_text(temporary, "{truncated", sync=Full)
  match @native.load(path) {
    Err(e) => fail(e)
    Ok(snapshot) =>
      match
        @core.ClientCore::restore_session(
          @protocol.ConnectPacket::new("file-b"),
          snapshot,
        ) {
        Err(e) => fail(e)
        Ok(restored) => assert_eq(restored.replay_bytes()[0][0], 0x3A)
      }
  }
  assert_eq(@fs.read_text(temporary), "{truncated")
}

///|
async test "load reports a corrupt committed snapshot" {
  let path = "_build/moon_mqtt_session_corrupt_test.json"
  defer @fs.remove(path, allow_missing=true)
  @fs.write_text(path, "{\"format\":1}", sync=Full)
  assert_true(@native.load(path) is Err(_))
}
