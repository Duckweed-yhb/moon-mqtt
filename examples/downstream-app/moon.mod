name = "example/downstream-app"

version = "0.1.0"

description = "示例（非外部采用）：一个独立 MoonBit 项目把 Duckweed/moon-mqtt 当依赖用起来"

license = "MIT"

// 这个示例只演示 native 下的 MQTT 时序，因此固定 native 目标；
// 本仓四后端的覆盖不依赖它，由仓根目录的 moon test 负责。
preferred_target = "native"

import {
  "Duckweed/moon-mqtt@0.4.0",
}
