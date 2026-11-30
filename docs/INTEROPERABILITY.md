# MQTT 3.1.1 interoperability matrix

The matrix separates automated wire-level evidence from API claims. Run the local row with:

```bash
python scripts/check_mosquitto_interop.py
```

| Peer / path | CONNECT | QoS 1 publish | QoS 1 subscribe | `+` wildcard | retained delivery | Automation |
|---|---:|---:|---:|---:|---:|---|
| Mosquitto CLI + local Mosquitto broker, native TCP | ✅ | ✅ MoonBit → Mosquitto | ✅ Mosquitto → MoonBit | ✅ | ✅ | CI, local and hermetic |
| MQTT.js 5.16.1 + local Mosquitto broker, native TCP | ✅ | ✅ MoonBit → MQTT.js | ✅ MQTT.js → MoonBit | — | — | CI, local and hermetic |
| Eclipse Paho 2.1.0 + local Mosquitto broker, native TCP | ✅ | ✅ MoonBit → Paho | ✅ Paho → MoonBit | — | — | CI, local and hermetic |
| Scripted Python peer, native TCP | ✅ | ✅ | ✅ | protocol tests | n/a | CI, loopback; also checks EOF, IPv6 and QoS 2 reconnect |
| EMQX public broker, browser WebSocket | ✅ | ✅ round trip | ✅ | topic used by test | n/a | CI; external-network evidence |

MQTT.js and Eclipse Paho are design/behaviour references listed in `PROVENANCE.md`; they are not marked as tested peers until an automated run is added. MQTT 5.0, TLS and authentication remain outside the current release scope.

The local Mosquitto job deliberately uses a fresh broker with persistence disabled and a random loopback port. It therefore tests the client rather than depending on a public service or machine-wide broker state.

## Performance regression baseline

`python scripts/check_codec_baseline.py` builds first, then measures 20,000 encode/decode round trips with a 1 KiB QoS 1 PUBLISH. CI uses a deliberately broad eight-second ceiling to detect accidental quadratic regressions on shared runners. The script prints elapsed time and throughput, but those machine-dependent numbers are not presented as a comparison with MQTT.js or Paho.
