# MQTT 3.1.1 interoperability matrix

The matrix separates automated wire-level evidence from API claims. Run the local row with:

```bash
python scripts/check_mosquitto_interop.py
```

| Peer / path | CONNECT | QoS 1 | QoS 2 exact-once flow | `+` wildcard | retained delivery | Will | Automation |
|---|---:|---:|---:|---:|---:|---:|---|
| Mosquitto CLI + local Mosquitto broker, native TCP | ✅ | ✅ bidirectional | core/session tests | ✅ | ✅ | — | CI, local and hermetic |
| MQTT.js 5.16.1 + local Mosquitto broker, native TCP | ✅ | ✅ bidirectional | ✅ bidirectional | — | — | — | CI, local and hermetic |
| Eclipse Paho 2.1.0 + local Mosquitto broker, native TCP | ✅ | ✅ bidirectional | ✅ Paho → MoonBit | — | — | ✅ subscriber | CI, local and hermetic |
| Will message, MoonBit client → local Mosquitto → Paho subscriber | ✅ | ✅ abnormal drop, QoS 1 and QoS 0 retained | — | — | ✅ retains across a new subscription (`retain=1`) | ✅ abnormal drop / clean suppress / no-will | CI, local and hermetic |
| Persistent session, MoonBit client ↔ local Mosquitto, native TCP | ✅ | ✅ queued QoS1 redelivered after abnormal drop + reconnect | ✅ queued QoS2 redelivered | — | — | — | ✅ `session_present=1`; broker restart without persistence degrades to `session_present=0` | CI, local and hermetic |
| Scripted Python peer, native TCP | ✅ | ✅ bidirectional | ✅ reconnect/replay | protocol tests | n/a | n/a | CI, loopback; also checks EOF and IPv6 |
| EMQX public broker, browser WebSocket | ✅ | ✅ round trip | page self-check | topic used by test | n/a | n/a | CI; external-network evidence |

MQTT.js and Eclipse Paho are both design/behaviour references and automated tested peers. The matrix intentionally distinguishes complete bidirectional QoS 2 evidence from one-way evidence. MQTT 5.0, TLS and authentication remain outside the current release scope.

The Will row covers four harness cases: (a1) the client process is killed without DISCONNECT and the broker publishes the Will with matching topic, QoS, payload and non-retained flag; (a2) a retained Will reaches the subscriber with the retain flag set; (b) a clean DISCONNECT suppresses the Will; (c) a client that configured no Will produces none.

The persistent-session row covers two harness cases. In R2-A the persistent client drops abnormally against a live broker; Paho publishes QoS1/QoS2 while it is offline, and reconnecting with the same client id reports `session_present=1` and receives the queued messages. In R2-B the broker is killed and relaunched without disk persistence; the client reconnects with `session_present=0`, resubscribes, and receives a fresh probe. Mosquitto keeps sessions in memory unless `persistence true` is configured, so R2-B verifies the degraded reconnect path only — it does not claim broker-side session recovery across a restart. A persistence-on broker restart (session retained on disk, in-flight redelivered after relaunch) remains an open harness gap.

The local Mosquitto job deliberately uses a fresh broker in Mosquitto 2.x local-only mode and a random loopback port. It therefore tests the client rather than depending on a public service or machine-wide broker state. The CLI accepts `--qos 0|1|2`; QoS 1 remains the backward-compatible default. The `sub` and `will` commands accept `--no-clean`, `--hold`, and `--client-id`; `will` additionally accepts `--will-qos` and `--will-retain`.

The harness records every executed scenario once and fails if the count or category split drifts from the expected baseline (16 scenarios: 10 core, 4 Will, 2 recovery); a duplicate or missing scenario exits non-zero. Its final line `MOSQUITTO_INTEROP executed=16 core=10 will=4 recovery=2` is grepped by CI, so the run log shows coverage directly instead of only a bare PASS. The broker endpoint is overridable through `MOON_MQTT_BROKER_HOST` (default `127.0.0.1`) and `MOON_MQTT_BROKER_PORT` (default a random free port); the MQTT.js peer reads the host from the same environment variable. No absolute machine paths are used.

## Performance regression baseline

`python scripts/check_codec_baseline.py` builds first, then measures 20,000 encode/decode round trips with a 1 KiB QoS 1 PUBLISH. CI uses a deliberately broad eight-second ceiling to detect accidental quadratic regressions on shared runners. The script prints elapsed time and throughput, but those machine-dependent numbers are not presented as a comparison with MQTT.js or Paho.
