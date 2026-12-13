# mosquitto mqtts 双向 TLS 互操作证据
# mosquitto: C:\Program Files\Mosquitto\mosquitto.exe
# config: C:\Users\yhb\AppData\Local\Temp\moon-mqtt-mqtts-wh0du8lh\moon-mqtt-interop.conf
# port: 64548

# probe: E:\future\yhb\03-竞赛\MoonBit-Hackathon\2026-10\moon-mqtt\_build\native\debug\build\examples\mtls-interop\mtls-interop.exe

## case ok: exit=0
OK CONNECT/CONNACK+SUBSCRIBE/SUBACK+PUBLISH/echo on TLSv1.3

## case missing-client-cert: exit=3
ERROR mtls: 读取失败: certificate_required

## case mismatched-key: exit=3
ERROR mtls: 私钥与证书不匹配

## case untrusted-client-cert: exit=3
ERROR mtls: 读取失败: unknown_ca

## mosquitto log
1797164850: mosquitto version 2.1.4 starting
1797164850: Config loaded from C:\Users\yhb\AppData\Local\Temp\moon-mqtt-mqtts-wh0du8lh\moon-mqtt-interop.conf.
1797164850: Bridge support available.
1797164850: Persistence support available.
1797164850: TLS support available.
1797164850: TLS-PSK support available.
1797164850: Websockets support available.
1797164850: Opening ipv4 listen socket on port 64548.
1797164850: mosquitto version 2.1.4 running
1797164851: New connection from 127.0.0.1:64550 on port 64548.
1797164851: New client connected from 127.0.0.1:64550 as moon-mqtt-mosquitto-tls (p4, c1, k60).
1797164851: No will message specified.
1797164851: Client moon-mqtt-mosquitto-tls negotiated TLSv1.3 cipher TLS_AES_256_GCM_SHA384
1797164851: Sending CONNACK to moon-mqtt-mosquitto-tls (0, 0)
1797164851: Received SUBSCRIBE from moon-mqtt-mosquitto-tls
1797164851: 	interop/mtls (QoS 1)
1797164851: moon-mqtt-mosquitto-tls 1 interop/mtls
1797164851: Sending SUBACK to moon-mqtt-mosquitto-tls
1797164851: Received PUBLISH from moon-mqtt-mosquitto-tls (d0, q1, r0, m2, 'interop/mtls', ... (7 bytes))
1797164851: Sending PUBLISH to moon-mqtt-mosquitto-tls (d0, q1, r0, m1, 'interop/mtls', ... (7 bytes))
1797164851: Sending PUBACK to moon-mqtt-mosquitto-tls (m2, rc0)
1797164851: Received PUBACK from moon-mqtt-mosquitto-tls (Mid: 1, RC:0)
1797164851: Received DISCONNECT from moon-mqtt-mosquitto-tls
1797164851: Client moon-mqtt-mosquitto-tls [127.0.0.1:64550] disconnected.
1797164851: New connection from 127.0.0.1:64551 on port 64548.
1797164851: OpenSSL Error while trying to get the error[0]: error:0A0000C7:SSL routines::peer did not return a certificate
1797164851: Client 127.0.0.1 [127.0.0.1:64551] disconnected: protocol error.
1797164851: New connection from 127.0.0.1:64552 on port 64548.
1797164851: OpenSSL Error while trying to get the error[0]: error:0A000086:SSL routines::certificate verify failed
1797164851: Client 127.0.0.1 [127.0.0.1:64552] disconnected: protocol error.
