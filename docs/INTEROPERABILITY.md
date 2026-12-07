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
| Will message, MoonBit client → local Mosquitto → Paho subscriber | ✅ | ✅ abnormal drop, QoS 1, QoS 0 retained and QoS 2 | — | — | ✅ retains across a new subscription (`retain=1`) | ✅ abnormal drop / retained / clean suppress / no-will / QoS2 end-to-end | CI, local and hermetic |
| Persistent session, MoonBit client ↔ local Mosquitto, native TCP | ✅ | ✅ queued QoS1 redelivered after abnormal drop + reconnect | ✅ queued QoS2 redelivered; cross-process snapshot dedup after PUBREC crash; persistence-on broker restart | — | — | — | ✅ `session_present=1`; broker restart without persistence degrades to `session_present=0`; `persistence true` restart restores `session_present=1` | CI, local and hermetic |
| Scripted Python peer, native TCP | ✅ | ✅ bidirectional | ✅ reconnect/replay | protocol tests | n/a | n/a | CI, loopback; also checks EOF and IPv6 |
| EMQX public broker, browser WebSocket | ✅ | ✅ round trip | page self-check | topic used by test | n/a | n/a | CI; external-network evidence |
| MQTT.js 5.16.1 + local Mosquitto broker, WebSocket (`ws://`, random loopback port) | ✅ | ✅ QoS 1 round trip between two peers | — | — | — | — | local-only; not in CI |

MQTT.js and Eclipse Paho are both design/behaviour references and automated tested peers. The matrix intentionally distinguishes complete bidirectional QoS 2 evidence from one-way evidence. MQTT 5.0, TLS and authentication remain outside the current release scope; TLS currently has only a design draft and an unverified skeleton (`docs/TLS_SCOPE.md`).

The Will row covers five harness cases: (a1) the client process is killed without DISCONNECT and the broker publishes the Will with matching topic, QoS, payload and non-retained flag; (a2) a retained Will reaches the subscriber with the retain flag set; (b) a clean DISCONNECT suppresses the Will; (c) a client that configured no Will produces none; (d) a QoS 2 abnormal-drop Will reaches a QoS 2 subscriber end to end with QoS 2 preserved.

The persistent-session row covers four harness cases. In R2-A the persistent client drops abnormally against a live broker; Paho publishes QoS1/QoS2 while it is offline, and reconnecting with the same client id reports `session_present=1` and receives the queued messages. In R2-B the broker is killed and relaunched without disk persistence; the client reconnects with `session_present=0`, resubscribes, and receives a fresh probe. Mosquitto keeps sessions in memory unless `persistence true` is configured, so R2-B verifies the degraded reconnect path only — it does not claim broker-side session recovery across a restart. In R3-A the client answers PUBREC for an inbound QoS2 PUBLISH, exits before PUBREL, and reloads its on-disk session snapshot on restart; the broker's redelivered DUP PUBLISH is not dispatched a second time, the handshake converges, and the restored dedup set clears after PUBREL. In R2-C a separate broker runs with `persistence true` on an isolated directory and port; after the broker is restarted, the same client id reconnects with `session_present=1` and receives the queued QoS1/QoS2 messages from `mosquitto.db`.

The local Mosquitto job deliberately uses a fresh broker in Mosquitto 2.x local-only mode and a random loopback port. It therefore tests the client rather than depending on a public service or machine-wide broker state. The CLI accepts `--qos 0|1|2`; QoS 1 remains the backward-compatible default. The `sub` and `will` commands accept `--no-clean`, `--hold`, and `--client-id`; `sub` additionally accepts `--snapshot PATH` to load a session snapshot at startup and save it on exit; `will` additionally accepts `--will-qos` and `--will-retain`.

The harness records every executed scenario once and fails if the count or category split drifts from the expected baseline (19 scenarios: 10 core, 5 Will, 4 recovery); a duplicate or missing scenario exits non-zero. Its final line `MOSQUITTO_INTEROP executed=19 core=10 will=5 recovery=4` is grepped by CI, so the run log shows coverage directly instead of only a bare PASS. The broker endpoint is overridable through `MOON_MQTT_BROKER_HOST` (default `127.0.0.1`) and `MOON_MQTT_BROKER_PORT` (default a random free port); the MQTT.js peer reads the host from the same environment variable. No absolute machine paths are used.

A separate script, `scripts/check_websocket_interop.py`, starts an independent Mosquitto `protocol websockets` listener in a temp directory on a random loopback port and round-trips one QoS 1 message between two MQTT.js peers over `ws://`, covering connect, subscribe, publish, receive, and disconnect. Its summary line is `WEBSOCKET_INTEROP executed=1 ws=1`. It deliberately does not share the main harness's count contract, so adding or removing a WS case cannot drift the 19-scenario baseline. The MQTT.js peer selects scheme through `MOON_MQTT_URL_SCHEME` (`mqtt` by default; `ws` for this script), leaving the native-TCP peer path unchanged. This job has been verified locally only: it is not wired into CI yet, because the Ubuntu runner's mosquitto websocket build has not been confirmed. The script proves the local broker ws round trip; it is not a headless browser page over a local WS endpoint — the browser E2E still defaults to the public EMQX.

## Performance regression baseline

`python scripts/check_codec_baseline.py` builds first, then measures 20,000 encode/decode round trips with a 1 KiB QoS 1 PUBLISH. CI uses a deliberately broad eight-second ceiling to detect accidental quadratic regressions on shared runners. The script prints elapsed time and throughput, but those machine-dependent numbers are not presented as a comparison with MQTT.js or Paho.
