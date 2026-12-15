/// MQTT 5.0 Properties 框架（M5.2）。
///
/// 这里只做两件事：变长「属性长度」（Variable Byte Integer）的读写，以及把
/// 属性整段跳过并原样交出（透传）。**不解释任何属性标识符或值**——具体属性
/// 落在 M5.3 逐个接入；在那之前，调用方拿到的是一段不透明字节。
///
/// 3.1.1 帧不经过这里：所有 `*_at_level` 入口在 level = 4 时直接走原有 3.1.1
/// 路径，本文件的两个读函数只在 level = 5 分支被调用。

///|
/// 读 Properties Length（变长整数）：每字节 7 位有效、MSB 为续传位，最多 4 字节。
/// 返回 (属性字节长度, 下一字节位置)。
///
/// 拒绝两种畸形：续传位之后再没有字节（截断）、续传超过 4 个字节（超长）。
/// 这两条与 `decode_remaining_length` 的判据一致，错误文本单独写明是 properties，
/// 不把「属性长度坏了」报成「剩余长度坏了」。
pub fn read_properties_length(
  data : Array[Int32],
  start : Int32,
) -> Result[(Int32, Int32), String] {
  let mut multiplier = 1
  let mut value = 0
  let mut pos = start
  let mut count = 0
  while true {
    if pos >= data.length() {
      return Err("properties length truncated")
    }
    if count >= 4 {
      return Err("properties length exceeds 4 bytes")
    }
    let byte = data[pos]
    value = value + (byte & 0x7F) * multiplier
    if (byte & 0x80) == 0 {
      break
    }
    pos = pos + 1
    multiplier = multiplier * 128
    count = count + 1
  }
  return Ok((value, pos + 1))
}

///|
/// 跳过一段 Properties：读长度 → 校验声明的长度没有超出可用字节 → 原样返回
/// 该段字节（不含长度前缀）与段后位置。透传语义，不解释内容。
///
/// 长度声明的字节数超过手上数据时返回 Err——这是截断帧，不能当成「属性为空」。
pub fn skip_properties(
  data : Array[Int32],
  start : Int32,
) -> Result[(Array[Int32], Int32), String] {
  match read_properties_length(data, start) {
    Err(e) => Err(e)
    Ok((len, pos)) => {
      if len < 0 || pos + len > data.length() {
        return Err("properties length exceeds available bytes")
      }
      let raw : Array[Int32] = []
      for i in pos..<(pos + len) {
        raw.push(data[i])
      }
      return Ok((raw, pos + len))
    }
  }
}

///|
/// 编码 Properties Length（与 MQTT 变长整数同一套编码）。供编码侧在 5.0 报文里
/// 写占位长度，或把透传回来的属性段原样重写。
pub fn encode_properties_length(len : Int32) -> Array[Int32] {
  if len < 0 {
    abort("mqtt: properties length out of range: " + len.to_string())
  }
  return encode_remaining_length(len)
}

///|
/// 把一段属性原始字节包成「长度 + 内容」。与 `skip_properties` 的输出配对，
/// 用于把收到的属性段原样回写（透传），内容一个字节不改。
pub fn encode_properties(raw : Array[Int32]) -> Array[Int32] {
  let out = encode_properties_length(raw.length())
  for b in raw {
    out.push(b)
  }
  return out
}
