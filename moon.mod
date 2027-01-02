name = "Duckweed/moon-mqtt"

version = "0.7.26"

description = "moon-mqtt：MoonBit 生态的 MQTT 3.1.1 客户端库——QoS0/1/2、持久会话恢复、core/ 纯计算状态机（四后端可测）、浏览器 WebSocket 高层 API；MQTT 5.0 的 M5.1 版本协商、M5.2 Properties 框架与 M5.3 第一/二/三/四/五/六/七/八/九/十/十一/十二/十三段（Session Expiry Interval、SUBSCRIBE 订阅选项、Subscription Identifier 与 14 条 reason code 白名单、Will Properties 六项白名单与 Will Delay、Message Expiry Interval 0x02、请求/响应属性 0x19/0x1A/0x08/0x09、PUBLISH 侧 Payload Format Indicator 0x01 / Content Type 0x03 / User Property 0x26、Topic Alias Maximum 0x22 与 Topic Alias 0x23 映射表、Receive Maximum 0x21 与 Maximum Packet Size 0x27 流控与尺寸协商、CONNECT 0x17 Request Problem Information 编解码与 CONNECT 接受验证、5.0 路径 QoS2 的 PUBREC/PUBREL/PUBCOMP 编解码与 Qos2V5Session 状态机、5.0 UNSUBSCRIBE/UNSUBACK 编解码（0x26 User Property、UNSUBACK Reason Code 合法值表与 0x1F/0x26 属性）、5.0 AUTH 报文（0xF0）与增强认证（Authentication Method 0x15 / Authentication Data 0x16、AuthV5Session 状态机）、CONNACK 服务端连接参数（0x12/0x13）、CONNACK 服务器能力/限制标志（0x24/0x25/0x28/0x29/0x2A）与 DISCONNECT 5.0 完整语义（Reason Code 与 0x11/0x1C/0x1F/0x26 属性））已落地，其余 M5.3 待补"

readme = "README.md"

repository = "https://github.com/Duckweed-yhb/moon-mqtt"

license = "MIT"

keywords = [
  "moonbit",
  "mqtt",
  "iot",
  "messaging",
  "protocol",
  "client",
  "websocket",
  "browser",
  "wasm",
]

import {
  "moonbitstack/moontls@0.10.5",
  "moonbitstack/mooncred@0.8.2",
  "moonbitstack/moonseed@0.2.2",
}
