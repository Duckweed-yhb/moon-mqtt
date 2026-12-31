# 0.7.23 MQTT 5.0 AUTH（0xF0）与增强认证证据

- 日期：2026-12-31
- 内容：M5.3 第十三段 —— `protocol/auth_v5.mbt`、`session/auth_v5.mbt` 的 `AuthV5Session`、`protocol/connect.mbt` 的 CONNECT/CONNACK Authentication Method 0x15 / Authentication Data 0x16 增量接入，白盒 11 条（protocol 7 + session 4）。
- 脚本：`python scripts/check_mqtt5_auth.py`（`examples/live_mqtt5_auth` + 真实 Mosquitto 2.1.4 + `scripts/stub_broker_311.py --v5-auth` 测试夹具）。

## 真实 Mosquitto 2.1.4（默认配置，不使用桩）

CONNECT 携带 `Authentication Method=0x15` / `Authentication Data=0x16` 时：

- 客户端收到原始 CONNACK：`20 03 00 8c 00`（ack flags 0，Reason Code **0x8C Bad authentication method**，Properties Length 0）；
- broker `-v` 日志：`Sending CONNACK to moon-mqtt5-auth-… (0, 140)` 与 `disconnected: used disallowed feature (QoS too high, retain not supported, or bad AUTH method).`；
- 示例如实打印 `MOSQUITTO_REJECT reason=0x8c bad_authentication_method`，不伪造认证成功。

## 测试夹具（不是可互操作对端）

`scripts/stub_broker_311.py --v5-auth` 完成协议往返：

1. CONNECT（0x15 `moon-auth-v1` + 0x16 `client-hello`）→ AUTH 0x18 Continue authentication（challenge `server-challenge`）；
2. 客户端 AUTH 0x18（`client-proof`）→ CONNACK 0x00 Success（带 0x15 / 0x16 `server-final`）；
3. PINGREQ/PINGRESP；
4. 客户端 AUTH 0x19 Re-authenticate（`reauth-start`）→ AUTH 0x18（`reauth-challenge`）→ 客户端 AUTH 0x18（`reauth-proof`）→ AUTH 0x00 Success（`reauth-done`）；
5. 再次 PINGREQ/PINGRESP 与 DISCONNECT。

摘要行：`MQTT5_AUTH executed=38 passed=38 failed=0`，日志见 `01-mqtt5-auth.log`。

## 边界

- 真实链路只证明 Mosquitto 2.1.4 默认配置拒绝未知 auth method（CONNACK 0x8C 并断连）；本机没有启用真实增强认证插件，完整 AUTH 0x18/0x19/0x00 往返由测试桩夹具验证，**桩不是可互操作对端**。
- `decode_packet` 仍只做 3.1.1 入站分发；AUTH 与 CONNECT/CONNACK 认证属性只走显式 5.0 入口，未接入 3.1.1/core/高层路径。
- 认证算法语义（SCRAM/Kerberos 等）与 broker 认证插件不在本仓范围；3.1.1 默认路径、既有公开签名与既有帧字节不变。
