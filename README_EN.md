# moon-mqtt

[中文](./README.md) | English

An MQTT 3.1.1 client library written in MoonBit. Beyond packet codec, it ships a protocol layer, a session state machine, a native TCP client, a browser WebSocket client, and a command-line tool, covering QoS 0/1/2, persistent sessions, reconnect, and in-flight message recovery.

## Release status

The current version is **0.7.23**; the Mooncakes registry and git tag `v0.7.23` point at the same commit, and this document describes that version. 0.7.23 lands **M5.3 thirteenth item: MQTT 5.0 AUTH (0xF0) and enhanced authentication**: `protocol/auth_v5.mbt` (AUTH codec and level entry points; Reason Code table 3-11 0x00/0x18/0x19; Properties 0x15/0x16/0x1F/0x26; minimum RL and exact error text), `protocol/connect.mbt` incremental `ConnectPacket` authentication fields and 5.0 CONNECT 0x15→0x16 writing / CONNACK auth property decoding (default bytes unchanged), `session/auth_v5.mbt` `AuthV5Session` state machine, and 11 white-box tests; real Mosquitto 2.1.4 by default rejects CONNECT 0x15/0x16 with CONNACK 0x8C Bad authentication method and closes the connection (no success is fabricated), while the full AUTH 0x18/0x19/0x00 exchange is verified with the `scripts/stub_broker_311.py --v5-auth` test fixture (not an interoperable peer), `MQTT5_AUTH executed=38 passed=38 failed=0`, evidence `docs/evidence/2026-12-31-mqtt5-auth/`; four-backend test scale 503/429/418/420; existing 3.1.1 default paths, public signatures and protocol bytes are unchanged.

Recent releases:

- **0.7.23**: lands **M5.3 thirteenth item: MQTT 5.0 AUTH and enhanced authentication**: adds `protocol/auth_v5.mbt` and `session/auth_v5.mbt` (AUTH 0xF0 codec, 0x15/0x16/0x1F/0x26 properties, Reason Codes 0x00/0x18/0x19, `AuthV5Session` state machine), incremental CONNECT/CONNACK authentication properties, and 11 white-box tests (protocol 7 + session 4); real Mosquitto 2.1.4 rejects with CONNACK 0x8C and disconnects, while the full exchange is verified with the `--v5-auth` test fixture (not an interoperable peer), `MQTT5_AUTH executed=38 passed=38 failed=0` (evidence `docs/evidence/2026-12-31-mqtt5-auth/`); four-backend test scale 503/429/418/420.
- **0.7.22**: completes the **reconnect / disconnect boundary verification**: adds the four-backend-testable `core.ReconnectPolicy` (at most 3 consecutive failures, reset on success, manual close does not consume quota, stop at the limit, manual reconnect resets quota) and 14 boundary tests (core 7 + async 5 + browser js 2); fixes the async ordering issue where replay frames were queued after auto PUBACK when `CONNACK(session_present=1)` and an inbound PUBLISH arrive in the same batch; four-backend test scale 492/418/407/409 (js includes 2 browser-only white-box tests); existing 3.1.1 paths, public signatures and protocol bytes are unchanged.
- **0.7.21**: completes the **async real QoS 2 chain**: adds `examples/async-qos2` (outbound/inbound QoS2 roundtrip and reconnect `session_present=1` `DUP=1` replay against real Mosquitto 2.1.4, with per-frame WIRE logs) and `scripts/check_async_qos2.py`, 43 checks, `ASYNC_QOS2 executed=43 passed=43 failed=0` (evidence `docs/evidence/2026-12-31-async-qos2/`); four-backend test scale unchanged 480/406/395/395.
- **0.7.20**: completes the **sync / async dual facade**: adds `examples/async-pubsub` real plaintext-TCP QoS1 echo, 3 QoS2 white-box tests in `async/async_qos2_test.mbt` and `scripts/check_async_pubsub.py` (`ASYNC_PUBSUB executed=17 passed=17 failed=0`, evidence `docs/evidence/2026-12-31-async-pubsub/`); four-backend test scale 480/406/395/395.

> **0.7.24**: on top of 0.7.23 this adds the **M5.3 fourteenth item: MQTT 5.0 CONNACK server-assigned/issued connection parameters** (Assigned Client Identifier 0x12 / Server Keep Alive 0x13): `protocol/connack_assignment_v5.mbt`, `session/connack_params_v5.mbt`, `ConnectPacket::with_client_id`; 9 white-box tests (four-backend 512/438/427/429); real Mosquitto 2.1.4 with `max_keepalive 10`, `MQTT5_CONNACK_PARAMS executed=23 passed=23 failed=0` (evidence `docs/evidence/2027-01-01-mqtt5-connack-params/`). It is included since 0.7.24; see `CHANGELOG.md` `[0.7.24]`.

> **Unreleased HEAD (suggested 0.7.25)**: adds the **M5.3 fifteenth item: MQTT 5.0 CONNACK server capability/limit flags** (Maximum QoS 0x24 / Retain Available 0x25 / Wildcard Subscription Available 0x28 / Subscription Identifiers Available 0x29 / Shared Subscription Available 0x2A): `protocol/connack_capabilities_v5.mbt`, `session/connack_capabilities_v5.mbt`; 10 white-box tests (protocol 6 + session 4, four-backend 522/448/437/439); real Mosquitto 2.1.4 with three profiles constructs 0x24/0x25 and absent defaults (0x28/0x29/0x2A zero values are not configurable on the broker and recorded as SKIP), `MQTT5_CONNACK_CAPABILITIES executed=60 passed=57 skipped=3 failed=0` (evidence `docs/evidence/2027-01-01-mqtt5-connack-capabilities/`). See `CHANGELOG.md` `[Unreleased]`.

Current test scale: released 0.7.23 is Native `503/503`; Wasm `429/429`; JS `420/420`; Wasm-GC `418/418`; 0.7.24 is Native `512/512`; Wasm `438/438`; JS `429/429`; Wasm-GC `427/427`; unreleased HEAD (suggested 0.7.25, including 10 M5.3 item-15 white-box tests) is Native `522/522`; Wasm `448/448`; JS `439/439`; Wasm-GC `437/437`. Full per-version changes, history, test counts and evidence index live in [`CHANGELOG.md`](./CHANGELOG.md); the MQTT 5.0 and TLS boundaries remain in their dedicated sections below.

| Scenario | Capabilities | Target | Status |
|---|---|---|---|
| Native apps | TCP, DNS resolution, keep-alive, reconnect, publish and subscribe | Native | Supported |
| Encrypted transport (library API) | MQTT over TLS with broker validation | Native / Wasm | Supported (since 0.4.0) |
| Mutual TLS (library API) | Client certificates, mTLS acceptance and real-broker interop | Native / Wasm | Supported (since 0.5.0) |
| CLI TLS | `--tls` / `--mtls` switches in `cmd/moon-mqtt` (M6) | Native | Supported (0.6.0) |
| Browser apps | WebSocket, auto reconnect, event callbacks, online demo | JS | Supported |
| Custom transports | MQTT codec, session state machine, QoS state transitions | Native / JS / Wasm / Wasm-GC | Supported |
| Async facade | `async/AsyncClient` non-blocking event API (no socket owned), four-backend tests, `examples/async-pubsub` QoS1 example and `examples/async-qos2` real QoS2 chain (including reconnect DUP replay) | Native / JS / Wasm / Wasm-GC | Supported (0.7.21 adds real QoS2) |
| Engineering integration | CLI, four-backend tests, browser E2E, Mosquitto interop | CI | Supported |
| MQTT 5.0 version negotiation (M5.1) | Configurable CONNECT level 4/5, level negotiation from CONNACK, `protocol_level_name(5)` = "MQTT 5.0" | Native / JS / Wasm / Wasm-GC | Supported (0.7.0) |
| MQTT 5.0 properties framework (M5.2) | Variable-length Properties Length read / skip / passthrough, no property interpreted | Native / JS / Wasm / Wasm-GC | Supported (0.7.0) |
| MQTT 5.0 Session Expiry Interval (M5.3 first item) | CONNECT/CONNACK/DISCONNECT 0x11 property codec; rejects truncation, duplicates and unknown ids | Native / JS / Wasm / Wasm-GC | Supported (0.7.3) |
| MQTT 5.0 SUBSCRIBE subscription options (M5.3 second item) | No Local / Retain As Published / Retain Handling options byte and property-style codec; RH 0/1/2 and RAP client helpers (No Local encode-side only, semantics handled by the peer) | Native / JS / Wasm / Wasm-GC | Supported (0.7.4) |
| MQTT 5.0 Subscription Identifier + reason-code whitelist (M5.3 third item) | 0x0B minimal varint (1..268435455) codec and PUBLISH return; 14-entry incremental reason-code whitelist, unknown codes keep raw value and classify as Unknown (not the full table) | Native / JS / Wasm / Wasm-GC | Supported (0.7.5) |
| MQTT 5.0 Will Properties whitelist + Will Delay (M5.3 fourth item) | Six-property whitelist 0x18/0x01/0x03/0x08/0x09/0x26 codec (unknown ids kept verbatim in `unknown_raw` without guessing); CONNECT 5.0 wiring and `decode_connect_will_properties`; real Mosquitto 2.1.4 verification of Will Delay=3s delivery and same-clientId reconnect cancellation | Native / JS / Wasm / Wasm-GC | Supported (0.7.6) |
| MQTT 5.0 Message Expiry Interval (M5.3 fifth item) | PUBLISH property 0x02 (UInt32 seconds, 0 means no expiry); written on publish, exposed on receive; local wait >= remaining lifetime drops delivery and logs the reason; real Mosquitto 2.1.4 property round trip | Native / JS / Wasm / Wasm-GC | Supported (0.7.7) |
| MQTT 5.0 request/response properties (M5.3 sixth item) | CONNECT 0x19 / CONNACK 0x1A / PUBLISH 0x08 Response Topic (wildcards rejected) and 0x09 Correlation Data codecs and wiring; real Mosquitto 2.1.4 forwards 0x08/0x09 verbatim (broker does not send 0x1A, recorded as observed) | Native / JS / Wasm / Wasm-GC | Supported (0.7.8) |
| MQTT 5.0 PUBLISH properties 0x01/0x03/0x26 (M5.3 seventh item) | PUBLISH-side Payload Format Indicator (0/1, other values rejected), Content Type (UTF-8), User Property (UTF-8 string pairs, repeatable and ordered) codecs and wiring; can share a frame with existing 0x02/0x08/0x09/0x0B; real Mosquitto 2.1.4 forwards all three verbatim and preserves the order of 5 User Properties | Native / JS / Wasm / Wasm-GC | Supported (0.7.9) |
| MQTT 5.0 Topic Alias Maximum / Topic Alias (M5.3 eighth item) | CONNECT/CONNACK 0x22 (0..65535, duplicate Protocol Error, absent means 0) and PUBLISH 0x23 (1..65535, 0 illegal); `TopicAliasTable`/`TopicAliasState` tables kept independent per direction, omit topic on hit, establish with full name, wrap over old mappings at the limit; an empty Topic Name requires an alias; real Mosquitto 2.1.4 carries aliases in both directions (client→server 4 frames restored, server→client `wire_alias=1/1/2/1`) | Native / JS / Wasm / Wasm-GC | Supported (0.7.10) |
| MQTT 5.0 Receive Maximum / Maximum Packet Size (M5.3 ninth item) | CONNECT/CONNACK 0x21 (1..65535, duplicate/0 Protocol Error, absent defaults to 65535) and 0x27 (1..4294967295, duplicate/0 Protocol Error, absent means no limit); sender limits in-flight QoS 1/2 by peer Receive Maximum (FIFO queue, resumes after ack) and refuses packets over peer Maximum Packet Size with an explicit error; real Mosquitto 2.1.4 CONNACK parse matches, small limit throttles, oversize refused | Native / JS / Wasm / Wasm-GC | Supported (0.7.11) |
| MQTT 5.0 Request Problem Information (M5.3 tenth item) | CONNECT 0x17 (Byte 0/1, duplicate or non-0/1 Protocol Error, default 1 when absent) codecs; `ConnectPacket.request_problem_information` and `with_request_problem_information`, optional write in 5.0 CONNECT (default None stays byte-identical, level 4 aborts); value-0 suppression of Reason String/User Property is documented only; real Mosquitto 2.1.4 accepts 0x17=0/1 and completes a QoS1 roundtrip (suppression behavior not observable, recorded as boundary) | Native / JS / Wasm / Wasm-GC | Supported (0.7.16) |
| MQTT 5.0 QoS 2 end to end (M5.3 eleventh item) | PUBREC (0x50) / PUBREL (0x62) / PUBCOMP (0x70) codecs (valid Reason Code tables, RL=2/3/properties, 0x1F Reason String / 0x26 User Property, exact error text); outbound/inbound `Qos2V5Session` state machine in `session/qos2_v5.mbt` (duplicate PUBREC/PUBREL idempotence, PUBREC 0x87/0x91 and PUBCOMP 0x92 release the packet id, inbound deliver-once, DUP retransmit and packet id reuse); two QoS 2 roundtrips on real Mosquitto 2.1.4 (including a duplicate PUBREL) | Native / JS / Wasm / Wasm-GC | Supported (0.7.17) |
| MQTT 5.0 UNSUBSCRIBE / UNSUBACK (M5.3 twelfth item) | UNSUBSCRIBE 0xA2 (Packet Identifier + Properties + non-empty Topic Filter list; §3.10.2.1/Table 2-4 allow only the 0x26 User Property, and 0x0B Subscription Identifier is rejected per spec; filters validated); UNSUBACK 0xB0 (Packet Identifier + 0x1F Reason String at most once / repeatable ordered 0x26 User Property + at least one Reason Code: 0x00/0x11/0x80/0x83/0x87/0x8F/0x91; 5.0 has no RL omission rule, minimum RL=4); 3.1.1 default paths and existing signatures unchanged; real Mosquitto 2.1.4 returns 0x00 for an existing subscription (no delivery afterwards) and observed 0x11 for a never-subscribed filter | Native / JS / Wasm / Wasm-GC | Supported (0.7.18) |
| MQTT 5.0 AUTH enhanced authentication (M5.3 thirteenth item) | AUTH 0xF0 codec and level entry points; Reason Code table 3-11 (0x00/0x18/0x19) with exact errors; Properties 0x15 Authentication Method (required exactly once in AUTH) / 0x16 Authentication Data / 0x1F Reason String / 0x26 User Property; incremental CONNECT/CONNACK 0x15/0x16 fields and decoding (default bytes unchanged); `session/auth_v5.mbt` `AuthV5Session` state machine (0x18 continue, 0x19 re-authenticate, 0x00 success, CONNACK accept/reject); real Mosquitto 2.1.4 by default rejects CONNECT 0x15/0x16 with CONNACK 0x8C and disconnects, while the full exchange is verified with the `--v5-auth` test fixture (not an interoperable peer) | Native / JS / Wasm / Wasm-GC | Supported (0.7.23) |
| MQTT 5.0 Assigned Client Identifier / Server Keep Alive (M5.3 fourteenth item, 0.7.24) | CONNACK 0x12 (UTF-8 string; a zero-length ClientID connection must carry a non-empty assigned value; duplicate/empty/truncated/invalid values rejected with exact errors) and 0x13 (Two Byte Integer 0..65535; duplicate/truncated exact errors); strict and mixed property decoding; `session/connack_params_v5.mbt` `ConnectParamsV5Session` adopts the assigned ClientID and builds reconnect CONNECTs with the assigned value and effective Keep Alive, with Server Keep Alive overriding the requested value; real Mosquitto 2.1.4 with `max_keepalive 10` verifies empty ClientID→0x12/0x13=10→reconnect (broker log same ID, k60→k10, second CONNACK without 0x12/0x13) | Native / JS / Wasm / Wasm-GC | Supported (0.7.24) |
| MQTT 5.0 CONNACK server capability/limit flags (M5.3 fifteenth item, unreleased HEAD, suggested 0.7.25) | CONNACK 0x24 Maximum QoS (Byte 0/1, absent defaults to 2, 2/other values rejected), 0x25 Retain Available, 0x28 Wildcard Subscription Available, 0x29 Subscription Identifiers Available, 0x2A Shared Subscription Available (Byte 0/1, absent defaults to supported, duplicate/non-0-1 exact errors); strict and mixed property decoding (skips existing 0x11/0x12/0x13/0x19/0x21/0x22/0x27); outbound policy in `session/connack_capabilities_v5.mbt` `ConnackCapabilitiesV5` (QoS ceiling, retain, wildcard/shared subscription, subscription identifier); real Mosquitto 2.1.4 `max_qos 1/0 + retain_available false` constructs 0x24/0x25 plus absent defaults, while 0x28/0x29/0x2A zero values are not configurable and recorded as SKIP (covered white-box) | Native / JS / Wasm / Wasm-GC | Supported (unreleased HEAD, suggested 0.7.25) |
| MQTT 5.0 remaining property semantics and reason codes (M5.3) | **Not-done list**: shared subscriptions, remaining property semantics (Reason String / User Property in other packets / Server Reference etc.); per-item list beyond 0x11/subscription options/0x0B/0x02/Will Properties/request-response properties/PUBLISH 0x01/0x03/0x26/0x22/0x23/0x21/0x27/0x17/CONNACK 0x12/0x13/CONNACK 0x24/0x25/0x28/0x29/0x2A/5.0 QoS 2 (PUBREC/PUBREL/PUBCOMP)/5.0 UNSUBSCRIBE/UNSUBACK/AUTH (0xF0 and CONNECT/CONNACK 0x15/0x16) in [`docs/MQTT5_COVERAGE.md`](./docs/MQTT5_COVERAGE.md) | — | Pending (M5.3) |
| MQTT 5.0 full reason-code set / full property set | One-shot implementation of every 5.0 reason code or every 5.0 property | — | Never |

Status is one of three words: **Supported** / **Pending** (an M-id is mandatory) / **Never**. "Pending" means implemented or documented but not yet done this cycle — the row note says which; M-id definitions are in [`ROADMAP.md`](./ROADMAP.md), section "里程碑编号".

### TLS in three layers (single source of truth)

> The library API supports TLS and mutual TLS: `transport/tls` and `transport/mtls` complete real handshakes and certificate validation, and `examples/tls-probe`, `examples/mtls-probe` and `examples/mtls-interop` run; evidence is in [`docs/TLS_SCOPE.md`](./docs/TLS_SCOPE.md) and `docs/evidence/`.
> The command-line tool's `--tls` / `--mtls` switches are supported (**M6 done**): `--tls --ca CA.pem` for one-way TLS, `--mtls --cert --key --ca` for mutual TLS; a failed handshake is an error, never a plaintext fallback. Locally measured on 2026-12-14: `CLI_TLS executed=8 passed=8 failed=0` (`TLSv1.3 / TLS_AES_256_GCM_SHA384`), evidence in [`docs/evidence/2026-12-14-cli-tls/`](./docs/evidence/2026-12-14-cli-tls/). `--snapshot` and TLS are mutually exclusive — a TLS session has no snapshot seam.

### MQTT 5.0 boundary (single source of truth)

> The core implementation is still MQTT 3.1.1 (CONNECT protocol level 4), and **3.1.1 is still the only protocol version advertised as supported**. Since 0.7.0 **M5.1 version negotiation** (configurable CONNECT level 4/5, level negotiation from CONNACK, `protocol_level_name(5)` = "MQTT 5.0") and **M5.2 Properties framework** (variable-length Properties Length read / skip / passthrough, no property interpreted) have landed, with real-broker evidence on Mosquitto 2.1.4: one full CONNECT→CONNACK→SUBSCRIBE/SUBACK→PUBLISH(QoS1)/PUBACK→echo→DISCONNECT round trip at 3.1.1 and one at 5.0, where the 11 property bytes the broker sent in CONNACK are skipped and checked byte for byte (`docs/evidence/2026-12-15-mqtt5-properties/`). Since 0.7.3 the first **M5.3 Session Expiry Interval (property 0x11)** item is supported: `protocol/session_expiry.mbt` interprets only that 4-byte big-endian seconds property and wires it into CONNECT/CONNACK/DISCONNECT, with 10 white-box tests plus a stub round trip `MQTT5_SESSION_EXPIRY executed=17 passed=17 failed=0` (`docs/evidence/2026-12-16-mqtt5-session-expiry/`; the stub is not an interoperability peer). Since 0.7.4 the second **M5.3 SUBSCRIBE subscription options** item is supported: No Local / Retain As Published / Retain Handling in the 5.0 options byte, property-style id `0x04`/`0x08`/`0x09` codecs and RH 0/1/2 / RAP client helpers, with 13 white-box tests plus a stub round trip `MQTT5_SUBSCRIBE_OPTIONS executed=30 passed=30 failed=0` and a minimal Mosquitto 2.1.4 round trip exit code 0 (`docs/evidence/2026-12-16-mqtt5-subscribe-options/`); **No Local is encode-side only, its semantics are handled by the peer**. Since 0.7.5 the third **M5.3** item is supported: Subscription Identifier (Property 0x0B) codec and PUBLISH return (`protocol/subscription_identifier.mbt`, 12 white-box tests + stub round trip + minimal Mosquitto 2.1.4 round trip, `docs/evidence/2026-12-16-mqtt5-subscription-identifier/`) and the 14-entry incremental reason-code whitelist in `protocol/reason_codes.mbt` (unknown codes keep their raw value and classify as Unknown without guessing names; **not the full 5.0 table**). Since 0.7.6 the fourth **M5.3** item is supported: the six-property Will Properties whitelist in `protocol/will_properties.mbt` (0x18/0x01/0x03/0x08/0x09/0x26; unknown ids kept verbatim in `unknown_raw` without guessing), `decode_connect_will_properties(frame)`, and two real Mosquitto 2.1.4 measurements (delay delivery `elapsed_ms=3025/3030`, same-clientId reconnect about 1s later cancels the will with 0 frames over a 5000ms window; Mosquitto's whole-second quantization recorded as observed; evidence `docs/evidence/2026-12-16-mqtt5-will-delay/`). Since 0.7.7 the fifth **M5.3** item is supported: Message Expiry Interval (Property 0x02, PUBLISH side, UInt32, 0 = no expiry) codec, `PublishPacket.message_expiry_interval`, local-wait helpers (drop and log `message expiry interval elapsed`), and a real Mosquitto 2.1.4 property round trip (120 / absent 0; only property write/read verified, broker-side expiry drop not constructed; evidence `docs/evidence/2026-12-17-message-expiry/`). Since 0.7.8 the sixth **M5.3** item is supported: request/response properties — CONNECT 0x19 Request Response Information, CONNACK 0x1A Response Information, PUBLISH 0x08 Response Topic and 0x09 Correlation Data codecs and wiring (18 white-box tests; real Mosquitto 2.1.4 forwards 0x08/0x09 verbatim, its CONNACK sends 0x22/0x27/0x21 and no 0x1A, recorded as observed; evidence `docs/evidence/2026-12-17-request-response/`). Since 0.7.9 the seventh **M5.3** item is supported: PUBLISH-side Payload Format Indicator (0x01), Content Type (0x03) and User Property (0x26, repeatable and ordered) (13 white-box tests; real Mosquitto 2.1.4 forwards all three verbatim and preserves the order of 5 User Properties with `props_bytes=137`; evidence `docs/evidence/2026-12-18-publish-properties/`). Since 0.7.10 the eighth **M5.3** item is supported: Topic Alias Maximum (CONNECT/CONNACK 0x22) and Topic Alias (PUBLISH 0x23) codecs, the `TopicAliasTable`/`TopicAliasState` tables and stateful 5.0 publish/receive entry points (13 white-box tests; real Mosquitto 2.1.4 carries aliases in both directions — client→server restores request/request/other/request over 4 frames, server→client sends `wire_alias=1/1/2/1`, `MQTT5_TOPIC_ALIAS executed=20 passed=20 failed=0`, evidence `docs/evidence/2026-12-18-topic-alias/`; illegal alias and max=0 rejection by the real broker were not constructed, covered white-box). Since 0.7.11 the ninth **M5.3** item is supported: Receive Maximum (CONNECT/CONNACK 0x21) and Maximum Packet Size (CONNECT/CONNACK 0x27) codecs plus `FlowControlState` for send quota/queueing and oversize refusal (9 white-box tests; real Mosquitto 2.1.4 CONNACK parses 0x21=20/0x27=2000000 matching the client, with local Receive Maximum=1 the broker sends only one QoS1 until PUBACK, and an oversize size=2000138 > 2000000 is refused with the broker log never seeing that topic; `MQTT5_FLOW_CONTROL executed=28 passed=28 failed=0`, evidence `docs/evidence/2026-12-18-flow-control/`; real 0x93/0x95 disconnects were not constructed, covered white-box). Since 0.7.16 the tenth **M5.3** item is supported: Request Problem Information (CONNECT 0x17, Byte 0/1, duplicate or non-0/1 Protocol Error, default 1 when absent) codec and `ConnectPacket.with_request_problem_information`, optional write in `encode_connect_at_level(…,5)` (default None stays byte-identical, level 4 with the property aborts); the value-0 suppression of Reason String/User Property is documented only; 6 white-box tests plus real Mosquitto 2.1.4 accepting 0x17=0/1 and completing a QoS1 roundtrip (`MQTT5_REQUEST_PROBLEM_INFO executed=18 passed=18 failed=0`, evidence `docs/evidence/2026-12-31-request-problem-information/`; broker suppression behavior is not observable and recorded as boundary). Since 0.7.17 the eleventh **M5.3** item is supported: the MQTT 5.0 path for QoS 2 — PUBREC/PUBREL/PUBCOMP codecs in `protocol/qos2_v5.mbt` (valid Reason Code tables, RL=2/3 and properties, 0x1F Reason String / 0x26 User Property, exact error text; 3.1.1 default encoders and existing signatures unchanged) and the outbound/inbound `Qos2V5Session` state machine in `session/qos2_v5.mbt` (PUBLISH→PUBREC→PUBREL→PUBCOMP, duplicate PUBREC/PUBREL idempotence, PUBREC 0x87/0x91 and PUBCOMP 0x92 handling, inbound deliver-once, DUP retransmit and packet id reuse); 9+8 white-box tests, two QoS 2 roundtrips on real Mosquitto 2.1.4 (including a duplicate PUBREL and a second roundtrip reusing packet_id=1), `MQTT5_QOS2 executed=37 passed=37 failed=0`, evidence `docs/evidence/2026-12-31-mqtt5-qos2/`; boundary: broker-internal dedup/state is not observable and is not claimed (the example prints a BOUNDARY line). Since 0.7.18 the twelfth **M5.3** item is supported: MQTT 5.0 UNSUBSCRIBE / UNSUBACK codecs — UNSUBSCRIBE 0xA2 (Packet Identifier + Properties + non-empty Topic Filter list; per §3.10.2.1 and Table 2-4 only the 0x26 User Property is allowed and 0x0B Subscription Identifier is rejected for UNSUBSCRIBE; Topic Filters validated per §4.7.1.2); UNSUBACK 0xB0 (Packet Identifier + 0x1F Reason String at most once / repeatable ordered 0x26 User Property + at least one Reason Code with valid values 0x00/0x11/0x80/0x83/0x87/0x8F/0x91; 5.0 has no RL omission rule and a minimum RL of 4, the 3.1.1 RL=2 shape is accepted only on level 4; exact error text for invalid reason codes/truncation/duplicates/unknown ids); 3.1.1 existing public signatures and bytes unchanged. 9 white-box tests, two real Mosquitto 2.1.4 paths: subscribed filter returns 0x00 with no delivery afterwards, never-subscribed filter returns observed 0x11 (not preset), `MQTT5_UNSUBSCRIBE executed=27 passed=27 failed=0`, evidence `docs/evidence/2026-12-31-mqtt5-unsubscribe/`; boundary: broker-internal subscription state is not observable (the example prints a BOUNDARY line), other rejection reason codes and non-empty Reason String/User Property on the real link were not constructed and are covered white-box. Since 0.7.23 the thirteenth **M5.3** item is supported: MQTT 5.0 AUTH (0xF0) and enhanced authentication — `protocol/auth_v5.mbt` implements AUTH codec and level entry points (Reason Code table 3-11 0x00/0x18/0x19, Properties 0x15/0x16/0x1F/0x26, RL=0 minimal `F0 00`, RL=1 rejection and exact error text); `protocol/connect.mbt` adds the `ConnectPacket` authentication fields and 5.0 CONNECT 0x15→0x16 writing plus CONNACK auth property decoding (default bytes unchanged); `session/auth_v5.mbt` `AuthV5Session` handles AUTH 0x18 continue, 0x19 re-authenticate, 0x00 success and CONNACK accept/reject; 11 white-box tests; real Mosquitto 2.1.4 by default returns CONNACK 0x8C Bad authentication method and closes the connection for CONNECT 0x15/0x16, while the full exchange is verified with the `scripts/stub_broker_311.py --v5-auth` test fixture (not an interoperable peer), `MQTT5_AUTH executed=38 passed=38 failed=0`, evidence `docs/evidence/2026-12-31-mqtt5-auth/`. Since the 0.7.24 the fourteenth **M5.3** item is supported: MQTT 5.0 CONNACK server-assigned/issued connection parameters — `protocol/connack_assignment_v5.mbt` (Assigned Client Identifier 0x12 / Server Keep Alive 0x13 codec with strict and mixed property decoding and exact error text), `session/connack_params_v5.mbt` `ConnectParamsV5Session` (a zero-length ClientID adopts 0x12 and uses the assigned value in reconnect CONNECTs; 0x13 overrides Keep Alive as `effective_keep_alive`/`ping_due_ms` and carries the effective value into reconnects; rejection/phase/malformed frames rejected without state corruption) and `ConnectPacket::with_client_id`; 9 white-box tests (protocol 5 + session 4); real Mosquitto 2.1.4 with `max_keepalive 10`, `MQTT5_CONNACK_PARAMS executed=23 passed=23 failed=0`, evidence `docs/evidence/2027-01-01-mqtt5-connack-params/`; carried only in the explicit 5.0 layer, not wired into the 3.1.1/core/high-level paths. Since the unreleased HEAD (suggested 0.7.25) the fifteenth **M5.3** item is supported: MQTT 5.0 CONNACK server capability/limit flags — `protocol/connack_capabilities_v5.mbt` (0x24 Maximum QoS, 0x25 Retain Available, 0x28 Wildcard Subscription Available, 0x29 Subscription Identifiers Available, 0x2A Shared Subscription Available codecs, strict and mixed property parsing, exact errors) and the outbound policy in `session/connack_capabilities_v5.mbt` `ConnackCapabilitiesV5` (Maximum QoS ceiling, retain, wildcard/shared subscription, subscription identifier; a pure policy that callers apply before sending); 10 white-box tests (protocol 6 + session 4); real Mosquitto 2.1.4 with three profiles constructs 0x24/0x25 and absent defaults (`MQTT5_CONNACK_CAPABILITIES executed=60 passed=57 skipped=3 failed=0`; 0x28/0x29/0x2A zero values have no broker config option and are recorded as SKIP, covered white-box), evidence `docs/evidence/2027-01-01-mqtt5-connack-capabilities/`; explicit 5.0 layer only. **The rest of M5.3 is pending / not-done list**: shared subscriptions, remaining property semantics (Reason String, User Property in other packets, Server Reference, etc.), and anything beyond 0x11/subscription options/0x0B/0x02/Will Properties/request-response properties/PUBLISH 0x01/0x03/0x26/0x22/0x23/0x21/0x27/0x17/CONNACK 0x12/0x13/CONNACK 0x24/0x25/0x28/0x29/0x2A/5.0 QoS 2 (PUBREC/PUBREL/PUBCOMP)/5.0 UNSUBSCRIBE/UNSUBACK/AUTH (0xF0 and CONNECT/CONNACK 0x15/0x16) remain pending; the default entry points and high-level clients (`client/` `core/` `browser/` `async/`) still send level 4. Per-item status is in [`docs/MQTT5_COVERAGE.md`](./docs/MQTT5_COVERAGE.md). The Never entries are "implementing the complete 5.0 reason-code set in one go" and "implementing the complete 5.0 property set in one go".

## Install

```sh
moon add Duckweed/moon-mqtt@0.7.24
```

## Quick start

Three ways in, pick the one that matches where you run:

| Scenario | Entry point | Imports | Notes |
|---|---|---|---|
| Native program | `@client.connect` + `poll_loop` | `client`, `protocol` | Ships TCP, keep-alive, reconnect and session resumption; **callbacks do not fire on their own — you must pump them with `poll_loop`** (or an equivalent poll) |
| Browser | `@client` (JS target) | same | Uses WebSocket and the same protocol/session implementation, plus a 1 s auto-reconnect |
| Command line | `moon run cmd/moon-mqtt` | none | `sub` / `pub` subcommands, IPv4 / IPv6 / hostnames, TLS and mTLS |

The supported protocol version is **3.1.1**; 5.0 is exposed in the protocol layer milestone by milestone (see "Protocol and session scope" below).

Start a local broker first, for example Mosquitto:

```sh
mosquitto -p 1883
```

Subscribe in one terminal:

```sh
moon run cmd/moon-mqtt --target native -- sub 127.0.0.1 1883 "demo/#" --once
```

Publish in another terminal:

```sh
moon run cmd/moon-mqtt --target native -- pub 127.0.0.1 1883 demo/topic "hello"
```

The CLI supports IPv4, IPv6, and ASCII hostnames; when resolution returns multiple addresses, it tries them in order.

### TLS on the command line (M6)

All three subcommands take one of two TLS flag groups; without either they use plain TCP:

```sh
# One-way TLS: the broker certificate is validated
moon run cmd/moon-mqtt --target native -- sub localhost 8883 "demo/#" --once \
  --tls --ca scripts/tls/generated/ca.pem

# Mutual TLS: also present a client certificate
moon run cmd/moon-mqtt --target native -- pub localhost 8883 demo/topic "hello" \
  --mtls --cert client.pem --key client-key.pem --ca scripts/tls/generated/ca.pem
```

- `--tls`: `--ca CA.pem` (omitted means the system trust store), optional `--sni NAME`;
- `--mtls`: `--cert` and `--key` are mandatory, the rest is the same;
- flags are validated before any network call: a missing file, a certificate without its key, or `--tls` together with `--mtls` all fail there;
- **a failed handshake is an error, never a plaintext fallback** (`scripts/tls/run_cli_tls.py` asserts it with a listener that only records the first byte: the peer sees the TLS handshake record `0x16`, never an MQTT CONNECT `0x10`);
- `--snapshot` and TLS are mutually exclusive: a TLS session has no snapshot seam, so the CLI rejects the combination instead of ignoring it.

Measured locally (Windows, `TLSv1.3 / TLS_AES_256_GCM_SHA384`; the mTLS broker saw client certificate `CN=moon-mqtt-client`):
`CLI_TLS executed=8 passed=8 failed=0`, log in [`docs/evidence/2026-12-14-cli-tls/`](./docs/evidence/2026-12-14-cli-tls/).

## Client and examples

The native client handles the TCP connection, MQTT handshake, keep-alive, and session recovery. A complete handshake example that needs no external network lives in [`examples/scripted-broker`](./examples/scripted-broker):

```sh
moon run examples/scripted-broker --target native
```

The browser side connects to the broker over WebSocket and shares the same protocol and session implementation:

```sh
pwsh scripts/build-demo.ps1
python -m http.server 8765
```

Open `http://127.0.0.1:8765/docs/demo/`. The browser API exposes connect, subscribe, publish, disconnect, and message/status callbacks; after a disconnect it reconnects after a 1-second delay by default, with at most 3 consecutive failures, reset on connect, manual close not consuming quota and manual reconnect resetting the counter (all managed by `core.ReconnectPolicy`).

Online demo: <https://duckweed-yhb.github.io/moon-mqtt/docs/demo/>

## Layered design

| Package | Responsibility |
|---|---|
| `protocol/` | MQTT 3.1.1 packet model, encoding and incremental decoding |
| `session/` | QoS 0/1/2, packet identifiers, persistent session and in-flight state |
| `core/` | I/O-independent client state machine |
| `persistence/` | Versioned JSON session snapshot codec (four backends) |
| `persistence/native/` | Native atomic storage: full-sync temp file plus rename |
| `client/` | Native TCP, parsing, timeouts, keep-alive and reconnect |
| `browser/` | JS WebSocket adapter and browser event interface |
| `transport/tls` | MQTT over TLS, server authentication only (toolchain backend) |
| `transport/mtls` | MQTT over mutual TLS with client certificates |
| `cmd/moon_mqtt/` | Publish, subscribe and interop verification CLI |

The core protocol can be tested without any network API, which also makes it easier to add new transports later.

## Protocol and session scope

- Encoding and decoding of all MQTT 3.1.1 control packets;
- Send and receive state transitions for QoS 0, 1, and 2;
- Clean Session and persistent sessions;
- Replay of in-flight messages after reconnect;
- Pluggable full session snapshot: outbound QoS, inbound QoS 2 deduplication, subscription table and packet-id cursor;
- Keep Alive, PINGREQ / PINGRESP and connection timeout;
- Protocol fields such as subscribe, unsubscribe, will, and retained messages;
- Fragmented input, packet coalescing, malformed remaining length, illegal fixed-header flags, UTF-8 forbidden characters (NUL, surrogate range, noncharacters), and topic name/filter boundary checks; trailing bytes after a frame are rejected as a bad frame.
- Fault-injection and long-running regressions: packet-id wrap-around at 65535, duplicate PUBACK/PUBREC/PUBREL/PUBCOMP idempotency, wrong-stage acknowledgments, disconnect at different handshake phases, and the `session_present` true/false difference.
- The MQTT 5.0 boundary follows the "MQTT 5.0 boundary" paragraph above: per-property status and evidence are in [`docs/MQTT5_COVERAGE.md`](./docs/MQTT5_COVERAGE.md), staging criteria in [`docs/MQTT5_SCOPE.md`](./docs/MQTT5_SCOPE.md); this repo does not interpret 5.0 property semantics — M5.2 only reads the length, skips the bytes and passes them through, and 5.0 frames are parsed only through the explicit `protocol/*_at_level` entry points.
- TLS / mTLS follow the "TLS in three layers" paragraph above; details and evidence are in [`docs/TLS_SCOPE.md`](./docs/TLS_SCOPE.md). When a case count is quoted: of the four cases, three are real server-side interop (trusted certificate handshake, missing certificate rejected with `certificate_required`, untrusted CA rejected with `unknown_ca`) and one (mismatched private key) is rejected locally before any handshake — the latter is not counted as interop.

### MQTT over TLS

`transport/tls` is a separate async subpackage (`native` / `wasm`). The handshake and record-layer crypto come from the toolchain's `moonbitlang/core/async/tls`; this repo does not implement cryptography. `protocol/`, `session/` and `core/` stay unaware of encryption.

```moonbit
let config = @tls.TlsConfig::new("broker.example.com", 8883)
// No with_ca means the system trust store; with_sni overrides SNI;
// without_verification is for local testing only.
let conn = @tls.connect_tls(config) // Err means handshake/validation failed; no plaintext fallback
```

Feed the resulting `TlsConn` into `async.AsyncClient` through `write` / `read_some` — the same state machine as the plaintext path. See `examples/tls-probe` for a runnable example, and `python scripts/tls/run_tls_probe.py` for the local acceptance harness.

### MQTT over mutual TLS

`transport/mtls` adds a client certificate on the same byte seam. The handshake runs on the pure-MoonBit `moonbitstack/moontls` state machine, because the toolchain's `moonbitlang/core/async/tls` client entry point has no parameter for injecting a client certificate; the trade-off is written down in [`docs/TLS_SCOPE.md`](./docs/TLS_SCOPE.md).

```moonbit
let config = @mtls.MtlsConfig::new("broker.example.com", 8883)
  .with_ca("ca.pem")                                    // trust root for the broker
  .with_client_identity("client.pem", "client-key.pem") // chain and key presented to the broker
let conn = @mtls.connect_mtls(config) // a key that does not match the leaf fails at load time
```

Under TLS 1.3 the client finishes its side first and the broker's verdict on the client certificate arrives one step later as an alert, so the first read is the verdict point: `connect_mtls` returning `Ok` and the first read returning `Err("mtls: 读取失败: certificate_required")` means the broker asked for a certificate and got none. Five scenarios, including the three failure paths, live in `examples/mtls-probe`; run `python scripts/tls/run_mtls_probe.py`, which generates the certificates itself so a fresh clone can reproduce it.

### Session recovery across process restarts

`core.ClientCore::snapshot_session()` exports a platform-I/O-free snapshot; the application can write it to JSON, SQLite, KV, or device NVRAM. After restart, `ClientCore::restore_session(opts, snapshot)` restores the session. Recovery validates outbound packets, packet ids, topic filters, QoS, and duplicates; any corrupted entry fails the whole restore, so a half-restored state cannot break QoS semantics.

The snapshot holds outbound QoS 1/2 handshake stages, the inbound QoS 2 deduplication set awaiting PUBREL, confirmed subscriptions, and the packet-id cursor. The storage medium is chosen by the application, so the same API works on Native, JavaScript, Wasm, and Wasm-GC.

Field descriptions, save timing, and recovery branches are in [`docs/SESSION_PERSISTENCE.md`](./docs/SESSION_PERSISTENCE.md).

`persistence.encode_json(snapshot)` produces versioned JSON; `decode_json(text)` rejects syntax errors, duplicate keys, wrong field types, and unknown future versions. A decoded snapshot must still go through `ClientCore::restore_session` for MQTT semantic validation.

Recovery observability does not depend on log scraping: `SnapshotSummary` exports in-flight, inbound QoS2, and subscription counts as a label-free, payload-free Prometheus exposition; `RecoveryMetrics` additionally accumulates restore success/failure counts grouped by failure category (snapshot decode, outbound in-flight, inbound QoS2, subscription, other). Metric labels use fixed enum tokens only and contain no client id, topic, filter, or message payload.

Native applications can call the asynchronous `persistence/native.save_atomic(path, snapshot)` and `load(path)` directly. A save first fully syncs `<path>.tmp`, then renames over the official file; if the process crashes before the rename, the previous official snapshot is still recoverable.

To restore a client directly after a process restart, use `persistence/native.load_client(path, connect)`, which combines file decoding and full MQTT session semantic validation in one operation; it returns a reconnectable `ClientCore` with replayable in-flight QoS packets only when the snapshot is fully valid.

The process entry point can further use `persistence/native.load_or_new(path, connect)`: it creates a new client when the file does not exist, restores strictly when it does, and distinguishes first launch from session restore via the returned boolean. A corrupted file is not silently skipped as a "first launch", so unfinished QoS 1/2 messages are not dropped by accident.

The blocking `MqttClient` exposes the same snapshot seam: `session_snapshot()` exports the in-flight table, the inbound QoS2 deduplication set, and the local subscription filters; `restore_session_snapshot(snapshot)` restores them under the same packet-id / packet / filter / QoS validation; `attach_handler_local(filter, qos, handler)` registers the callback locally without sending another SUBSCRIBE, so a preserved broker-side subscription can be rewired after a persistent-session restart. The file reader adds `persistence/native.load_if_exists(path)`, which returns `None` when the file is absent and still reports a corrupted file as `Err` instead of silently starting a fresh session.

## Reproducible verification

### Local Mosquitto bidirectional interop

CI installs and starts Mosquitto and uses the Mosquitto CLI, MQTT.js 5.16.1, and Eclipse Paho 2.1.0 as independent peers to verify bidirectional publish and subscribe for `moon-mqtt`; the MQTT.js and Paho paths also cover the QoS 2 four-way handshake:

```sh
python scripts/check_mosquitto_interop.py
```

The harness uses temporary ports and a standalone broker process and covers 19 scenarios: 5 Will cases (delivery on abnormal drop, a retained Will replayed with `retain=1` to a new subscription, suppression on clean DISCONNECT, no Will from a client without one configured, and an end-to-end QoS 2 Will delivery) and 4 persistent-session recovery cases (abnormal drop against a live broker, reconnect reports `session_present=1` and receives queued QoS1/QoS2; after a broker restart without disk persistence, the client degrades to `session_present=0`, resubscribes, and receives a fresh probe; the client process crashes after replying PUBREC for an inbound QoS2, reloads the snapshot on restart, and delivers the broker's redelivered DUP PUBLISH only once before converging the handshake; a separate `persistence true` broker restarts and restores its on-disk session with `session_present=1`, delivering queued messages). Note: a broker without persistence keeps sessions in memory and does not retain them across restart; that case verifies the degraded reconnect path only, while on-disk recovery is covered by the persistence-on case. Failures print broker logs and do not depend on external public services. The CLI defaults to QoS 1; `sub` / `will` support `--no-clean`, `--hold`, and `--client-id`, `sub` additionally accepts `--snapshot PATH` to load a session snapshot at start and save it on exit, and `--qos 0|1|2` can be appended to `pub` / `sub`. The full matrix is in [`docs/INTEROPERABILITY.md`](./docs/INTEROPERABILITY.md).

### Local WebSocket interop

Besides the browser demo against the public EMQX, a fully local WebSocket link exists: an independent Mosquitto `protocol websockets` listener on a random loopback port in a temp directory, with an MQTT.js peer completing CONNECT → SUBSCRIBE → PUBLISH → receive → disconnect over `ws://`:

```sh
python scripts/check_websocket_interop.py
```

The script prints the summary `WEBSOCKET_INTEROP executed=1 ws=1`. It is a standalone harness and does not share the main Mosquitto 19-scenario count contract. CI runs it in its own `websocket-interop` job; it passes locally on both Windows (Mosquitto 2.1.4) and Ubuntu 22.04 (mosquitto 2.0.11). It covers local broker ws routing; the headless-browser page over a local WS endpoint is covered by the E2E script below.

### CLI graceful exit (SIGTERM / SIGINT)

```sh
python scripts/check_signal_graceful_exit.py
```

A long-running `sub --hold` / `will --hold` process no longer drops the TCP connection bare on exit signals: the serve loop checks the cancellation flag each round, then saves the snapshot and sends `DISCONNECT` before exiting with code 0. The script starts a local Mosquitto and runs two independent cases, one delivering POSIX `SIGTERM` and one `SIGINT`, each against its own broker; it asserts on the broker's `-v` log line `Received DISCONNECT from moon-sig-graceful` (a bare drop only logs `closed its connection`) plus the exit code; on Linux it reports `SIGNAL_GRACEFUL_EXIT executed=2 sigterm=1 sigint=1`, with both signals exiting code 0 on the same disconnect path. Non-POSIX platforms (including Windows) skip and print `skipped`: on Windows `terminate()` / `taskkill /F` is TerminateProcess and delivers no signal. The agent and CI environments redirect stdin/stdout and have no attached real console, so `CTRL_C_EVENT` cannot be stably injected into the child process group; the real-console Ctrl+C graceful-disconnect path has therefore not been verified locally and is not claimed here.

### Async example

```sh
python scripts/check_async_pubsub.py
python scripts/check_async_qos2.py
```

Both harnesses start real Mosquitto 2.1.4 (no stub) and drive `async.AsyncClient` with `moonbitlang/core/async/socket` `Tcp`: `check_async_pubsub.py` runs `examples/async-pubsub` (plaintext TCP QoS1 echo and PUBACK, `ASYNC_PUBSUB executed=17 passed=17 failed=0`, evidence `docs/evidence/2026-12-31-async-pubsub/`); `check_async_qos2.py` runs `examples/async-qos2` (outbound/inbound QoS2 roundtrip and reconnect `session_present=1` `DUP=1` replay, `ASYNC_QOS2 executed=43 passed=43 failed=0`, evidence `docs/evidence/2026-12-31-async-qos2/`). The 3 white-box tests in `async/async_qos2_test.mbt` still cover offline QoS2 state progression; broker-internal QoS2 state is not observable (the example prints a BOUNDARY line).

### Browser WebSocket E2E

```sh
python scripts/check_browser_e2e.py
```

The test starts the demo page, a headless browser, and a standalone local Mosquitto WebSocket listener; the page connects to the local broker over `ws://127.0.0.1:<random port>` and automatically verifies connect, subscribe, publish, message receipt, disconnect, and reconnect. It passes locally on Windows (Mosquitto 2.1.4); the log endpoint looks like `local 127.0.0.1:<port>`. Endpoint selection: local by default; `MOON_MQTT_E2E_BROKER=public` falls back to the public EMQX `broker.emqx.io:8084` for environments without a local broker; `MOON_MQTT_WS_HOST`/`MOON_MQTT_WS_PORT` inject an external broker directly. The manually opened demo page still defaults to public EMQX; only the E2E harness targets the local endpoint. The page now has a manual publish input (topic / payload / QoS 0/1/2; the Publish button or Enter goes through `@browser.publish`), and the E2E harness actually clicks it and requires the echoed message in the DOM and result block; local evidence is in `docs/evidence/2026-12-19-browser-manual-publish/`.

### Codec baseline

```sh
python scripts/check_codec_baseline.py
```

The script records encode/decode throughput for a fixed packet set to catch regressions. It is a same-version longitudinal baseline, not a substitute for a full cross-language performance evaluation.

### Real-broker throughput baseline

```sh
python scripts/bench_mqtt_qos_throughput.py --build-mode both --output docs/evidence/2026-12-19-throughput/baseline-v2.json
python scripts/compare_paho_qos1.py --qos all --output docs/evidence/2026-12-19-throughput/paho-qos-all.json
```

The script starts a real **Mosquitto 2.1.4** (no stub) and runs `examples/bench_mqtt_qos` (native, `@core.ClientCore` + `@transport.TcpClient`, 3.1.1): QoS 0/1/2 with 10000 messages of 64 B each (window 16), QoS 1 256 KiB × 100 and 1 MiB × 50 (window 8), plus a 5.0 CONNECT probe for the `0x27` limit and a 2 MiB oversize probe. 0.7.14 sets `TCP_NODELAY` on the native socket in `transport/tcp_stub.c`, fixing the old Nagle/delayed-ACK inversion; the old `baseline.json` (QoS0 4661.96 < QoS1 6088.81) is kept and the new schema v2 `baseline-v2.json` lists debug/release side by side: debug 38442.64 / 31356.73 / 20149.45 msg/s (p95 0.461/0.577/1.133 ms), release 42519.68 / 30587.07 / 18039.77 msg/s, large payloads debug 62.38/17.24 and release 121.54/31.49 msg/s, max_unacked 0/17/17 and 8/8, 2 MiB probe frame 2,097,176 B > 2,000,000 gives `peer_size_rejected=true`. For the same QoS 0/1/2 64 B × 10000 cases on the same machine, `python scripts/compare_paho_qos1.py --qos all` runs Paho Python 2.1.0 at 7362.21 / 5296.67 / 2424.60 msg/s (p95 3.097 / 4.260 / 9.598 ms); same-machine comparison across languages and runtimes, no superiority conclusion. **Throughput numbers from 0.7.13 and earlier are depressed by Nagle and must not be used in comparisons or citations; historical values are kept only as a control in `baseline.json`**. **Local numbers are not an upper bound**: they are a same-machine, same-version longitudinal baseline; CI only runs a 2000-message QoS 1 smoke (exit code 0 and throughput > 0, no absolute threshold). See `docs/PERFORMANCE_BASELINE.md` and `docs/evidence/2026-12-19-throughput/`.

## Build and test

```sh
moon update
moon fmt --check
moon check --target native --deny-warn
moon test --target native
moon test --target js
moon test --target wasm-gc
moon test --target wasm
pwsh scripts/check-release.ps1
```

Current test scale: released 0.7.23 is Native `503/503`; Wasm `429/429`; JS `420/420`; Wasm-GC `418/418`; 0.7.24 adds 9 M5.3 item-14 white-box tests on every backend (5 in protocol + 4 in session) for Native `512/512`; Wasm `438/438`; JS `429/429`; Wasm-GC `427/427` (the 0.4.0 release was 293/234/230/230; 0.5.0 added the `transport/mtls` white-box tests, 0.6.0 added 15 native-only CLI TLS argument tests, 0.7.0 added 13 M5.1/M5.2 white-box tests on every backend, 0.7.2 adds 2 fallback white-box tests on every backend, 0.7.3 adds 10 Session Expiry white-box tests on every backend, 0.7.4 adds 13 subscription-options white-box tests on every backend, 0.7.5 adds 12 0x0B/reason-code white-box tests on every backend, 0.7.6 adds 16 Will Properties white-box tests on every backend, 0.7.7 adds 11 Message Expiry white-box tests on every backend, 0.7.8 adds 18 request/response property white-box tests on every backend, and 0.7.9 adds 13 PUBLISH property white-box tests on every backend, 0.7.10 adds 13 Topic Alias white-box tests on every backend, 0.7.11 adds 9 flow-control white-box tests on every backend, 0.7.16 adds 6 Request Problem Information white-box tests on every backend, 0.7.17 adds 17 QoS2 codec/state-machine white-box tests on every backend, and 0.7.18 adds 9 UNSUBSCRIBE/UNSUBACK white-box tests on every backend; 0.7.19 is documentation-only; and 0.7.20 adds 3 async QoS2 white-box tests on every backend; 0.7.21 adds no new white-box tests (adds the async real QoS2 chain example and 43 checks); 0.7.22 adds 12 reconnect-boundary and reconnect-count white-box tests on every backend (7 in core + 5 in async) plus 2 browser reconnect-count white-box tests only on js, for 492/418/407/409 (js is 2 higher because of the browser-only white-box tests); 0.7.23 adds 11 AUTH white-box tests on every backend (7 in protocol + 4 in session), for 503/429/418/420; unreleased HEAD (suggested 0.7.25) adds 10 M5.3 item-15 white-box tests on every backend (6 in protocol + 4 in session), for 522/448/437/439. CI also runs the browser E2E, local Mosquitto interop, local WebSocket interop, MQTT 5.0 interop/fallback/session-expiry/subscribe-options/subscription-identifier/will-delay/message-expiry/request-response/publish-properties/topic-alias/flow-control/request-problem-information/qos2/unsubscribe/auth/connack-params/connack-capabilities (ubuntu), a real-broker QoS throughput smoke (2000 QoS1), TLS handshake acceptance, mutual TLS acceptance (both on Ubuntu and Windows), the real-broker mqtts interop (ubuntu), and release metadata checks. Real TLS handshakes have a separate harness, `python scripts/tls/run_tls_probe.py`, measured locally at 7/7; mutual TLS has `python scripts/tls/run_mtls_probe.py`, measured locally at 5/5.

Run `moon update` once in a clean environment (or in CI) before building: since `0.4.0` this repo has registry dependencies (`moonbitstack/moontls` and friends), and a stale index makes `moon check` / `moon run` fail during dependency resolution.

Three more checkable documents: the throughput and peak-memory baseline is in [`docs/PERFORMANCE_BASELINE.md`](./docs/PERFORMANCE_BASELINE.md) (re-run with `moon run examples/perf-baseline --target native`), the session save / restore / replay latency and memory baseline is in [`docs/SESSION_BASELINE.md`](./docs/SESSION_BASELINE.md) (re-run with `moon run examples/bench-session --target native`), and the API stability and versioning policy is in [`docs/API_STABILITY.md`](./docs/API_STABILITY.md).

An integration shape also exists as a package that only uses the public API surface: `examples/downstream-app` drives a six-step sequence through `protocol/` and `core/` (`moon run examples/downstream-app --target native`). It is a package inside this module and **not an external adoption case**, and it does not prove registry-consumption; external adoption evidence and the mooncakes download count are in [`docs/ADOPTION.md`](./docs/ADOPTION.md).

## Known boundaries

- MQTT 5.0: the core implementation is 3.1.1. M5.1 version negotiation and the M5.2 properties framework shipped in 0.7.0 (length read, skip, pass-through, no property interpreted); 0.7.3 adds the first M5.3 item, Session Expiry Interval (0x11 only), 0.7.4 adds the second, SUBSCRIBE subscription options (No Local / RAP / Retain Handling; No Local is encode-side only, semantics handled by the peer), 0.7.5 adds the third, Subscription Identifier (0x0B) plus a 14-entry incremental reason-code whitelist (unknown codes keep their raw value and classify as Unknown; not the full table), 0.7.6 adds the fourth, the six-property Will Properties whitelist (0x18/0x01/0x03/0x08/0x09/0x26, unknown ids kept verbatim without guessing) plus real Mosquitto 2.1.4 Will Delay delivery/reconnect-cancellation verification (whole-second quantization recorded as observed), 0.7.7 adds the fifth, Message Expiry Interval (0x02, PUBLISH side, 0 = no expiry; real Mosquitto 2.1.4 property round trip only, broker-side expiry drop not constructed; local expiry helpers and example/white-box coverage), 0.7.8 adds the sixth, request/response properties (CONNECT 0x19 / CONNACK 0x1A / PUBLISH 0x08 Response Topic and 0x09 Correlation Data; real Mosquitto 2.1.4 forwards 0x08/0x09 verbatim, the broker does not send 0x1A as recorded), 0.7.9 adds the seventh, PUBLISH-side Payload Format Indicator (0x01), Content Type (0x03) and User Property (0x26, repeatable and ordered; real Mosquitto 2.1.4 forwards all three verbatim and preserves the order of 5 User Properties with `props_bytes=137`), and 0.7.10 adds the eighth, Topic Alias Maximum (CONNECT/CONNACK 0x22) and Topic Alias (PUBLISH 0x23, independent per-direction tables, an empty Topic Name requires an alias; real Mosquitto 2.1.4 carries aliases in both directions — client→server 4 frames restored, server→client `wire_alias=1/1/2/1`; illegal alias and max=0 rejection by the real broker were not constructed, covered white-box), and 0.7.11 adds the ninth, Receive Maximum (CONNECT/CONNACK 0x21, duplicate/0 Protocol Error, absent default 65535) and Maximum Packet Size (CONNECT/CONNACK 0x27, duplicate/0 Protocol Error, absent no limit), with `FlowControlState` limiting in-flight QoS 1/2 by the peer Receive Maximum (FIFO queue without silent drops, resumes after acknowledgements) and refusing packets over the peer Maximum Packet Size; real Mosquitto 2.1.4 CONNACK parses both, with local Receive Maximum=1 the broker sends one at a time until PUBACK, and an oversize size=2000138 > 2000000 is refused with the broker log never seeing that topic (real 0x93/0x95 disconnects not constructed, covered white-box); 0.7.16 adds the tenth item Request Problem Information (CONNECT 0x17, Byte 0/1, default 1 when absent; value-0 suppression is documented only and broker behavior is not observable); 0.7.17 adds the eleventh item, the 5.0 path for QoS 2: `protocol/qos2_v5.mbt` PUBREC/PUBREL/PUBCOMP codecs (Reason Code, property length, 0x1F Reason String, 0x26 User Property, exact error text) and the `session/qos2_v5.mbt` `Qos2V5Session` outbound/inbound state machine (duplicate PUBREC/PUBREL idempotence, 0x87/0x91/0x92 handling, deliver-once, packet id reuse and DUP retransmit), with two QoS 2 roundtrips on real Mosquitto 2.1.4 (including a duplicate PUBREL, `MQTT5_QOS2 executed=37 passed=37 failed=0`, evidence `docs/evidence/2026-12-31-mqtt5-qos2/`; broker-internal dedup/state is not observable and not claimed); 0.7.18 adds the twelfth item MQTT 5.0 UNSUBSCRIBE / UNSUBACK: `protocol/unsubscribe_v5.mbt` (UNSUBSCRIBE 0xA2 allows only the 0x26 User Property per §3.10.2.1/Table 2-4 and rejects 0x0B Subscription Identifier with an exact error, validates the non-empty Topic Filter list; UNSUBACK 0xB0 has Reason Code table 0x00/0x11/0x80/0x83/0x87/0x8F/0x91, 0x1F Reason String at most once / repeatable ordered 0x26 User Property, minimum RL=4 with no omission rule), 3.1.1 default paths unchanged; on real Mosquitto 2.1.4 unsubscribing a subscribed filter returns 0x00 with no delivery afterwards and a never-subscribed filter returns observed 0x11 (`MQTT5_UNSUBSCRIBE executed=27 passed=27 failed=0`, evidence `docs/evidence/2026-12-31-mqtt5-unsubscribe/`; broker-internal subscription state is not observable); Since 0.7.23 the thirteenth **M5.3** item is supported: MQTT 5.0 AUTH (0xF0) and enhanced authentication — `protocol/auth_v5.mbt` implements AUTH codec and level entry points (Reason Codes 0x00/0x18/0x19, Properties 0x15/0x16/0x1F/0x26, RL=0 minimal `F0 00`, RL=1 rejection and exact error text); `protocol/connect.mbt` `ConnectPacket` incremental authentication fields and 5.0 CONNECT 0x15→0x16 writing plus CONNACK auth property decoding (default bytes unchanged); `session/auth_v5.mbt` `AuthV5Session` handles AUTH 0x18 continue, 0x19 re-authenticate, 0x00 success and CONNACK accept/reject (method mismatch, bad phase, rejection freeze); 11 white-box tests; real Mosquitto 2.1.4 by default returns CONNACK 0x8C Bad authentication method and closes the connection for CONNECT 0x15/0x16, while the full exchange is verified with the `scripts/stub_broker_311.py --v5-auth` test fixture (not an interoperable peer), `MQTT5_AUTH executed=38 passed=38 failed=0`, evidence `docs/evidence/2026-12-31-mqtt5-auth/`. Since the 0.7.24 the fourteenth **M5.3** item is supported: MQTT 5.0 CONNACK server-assigned/issued connection parameters — `protocol/connack_assignment_v5.mbt` (Assigned Client Identifier 0x12 / Server Keep Alive 0x13 codec, strict and mixed property parsing, exact errors), `session/connack_params_v5.mbt` `ConnectParamsV5Session` (adopts assigned ClientID for reconnect CONNECTs, applies Server Keep Alive as `effective_keep_alive`/`ping_due_ms` and the reconnect Keep Alive, rejects missing/unexpected/rejected/malformed cases without state corruption) and `ConnectPacket::with_client_id`; 9 white-box tests; real Mosquitto 2.1.4 `max_keepalive 10` `MQTT5_CONNACK_PARAMS executed=23 passed=23 failed=0`, evidence `docs/evidence/2027-01-01-mqtt5-connack-params/`; explicit 5.0 layer only. **not-done list**: shared subscriptions, remaining property semantics (Reason String, User Property in other packets, Server Reference, etc.), and anything beyond 0x11/subscription options/0x0B/0x02/Will Properties/request-response properties/PUBLISH 0x01/0x03/0x26/0x22/0x23/0x21/0x27/0x17/CONNACK 0x12/0x13/CONNACK 0x24/0x25/0x28/0x29/0x2A/5.0 QoS 2 (PUBREC/PUBREL/PUBCOMP)/5.0 UNSUBSCRIBE/UNSUBACK/AUTH (0xF0 and CONNECT/CONNACK 0x15/0x16) remain pending, and the default entry points plus the high-level clients still send level 4 only; "full 5.0 reason-code set in one go" and "full 5.0 property set in one go" are Never. See the "MQTT 5.0 boundary" paragraph above;
- MQTT 5.0 AUTH enhanced authentication (0.7.23): AUTH packets live only at the explicit 5.0 codec/state-machine entry points (`protocol/auth_v5.mbt`, `session/auth_v5.mbt`); `decode_packet` remains 3.1.1-only incoming dispatch and the 3.1.1/core/high-level paths are untouched. Real Mosquitto 2.1.4 with default configuration returns CONNACK 0x8C Bad authentication method and closes the connection for CONNECT 0x15/0x16 (raw frame `2003008c00`); the full AUTH 0x18/0x19/0x00 exchange is verified only by the `scripts/stub_broker_311.py --v5-auth` test fixture (not an interoperable peer); there is no real enhanced-authentication plugin peer, and authentication algorithm semantics (SCRAM/Kerberos etc.) and broker plugins are out of scope.
- MQTT 5.0 Assigned Client Identifier / Server Keep Alive (M5.3 fourteenth item, 0.7.24): carried only in the explicit 5.0 layer (`protocol/connack_assignment_v5.mbt`, `session/connack_params_v5.mbt`); a zero-length ClientID's assigned value is adopted by `ConnectParamsV5Session` and used in reconnects, and Server Keep Alive takes effect through `effective_keep_alive`/`ping_due_ms` and the reconnect packet; not wired into the 3.1.1 `client/`/`core/`/`browser/`/`async/` high-level default paths; the broker-assigned ID format is not assumed; real Mosquitto 2.1.4 verifies the accept path only, while invalid/duplicate/rejected/phase cases are covered white-box; no other 5.0 properties are added.
- MQTT 5.0 CONNACK server capability/limit flags (M5.3 fifteenth item, unreleased HEAD, suggested 0.7.25): carried only in the explicit 5.0 layer (`protocol/connack_capabilities_v5.mbt`, `session/connack_capabilities_v5.mbt`), and the policy helpers are pure functions that callers invoke before sending PUBLISH/SUBSCRIBE; not wired into the 3.1.1 `client/`/`core/`/`browser/`/`async/` high-level default paths, and `decode_packet` is unchanged; real Mosquitto 2.1.4 can only construct the presence and 0/1 values of 0x24/0x25 plus absent defaults, while 0x28/0x29/0x2A zero values have no configuration option (the harness records them as SKIP); duplicate/truncated/out-of-range/non-0-1/unknown ids and policy rejection branches are covered white-box.
- The command line is plain TCP by default; add `--tls` / `--mtls` for encryption (M6, see the "TLS in three layers" paragraph above). `--snapshot` and TLS are mutually exclusive (a TLS session has no snapshot seam), and OCSP, revocation checks, session resumption and passphrase-protected keys are not done;
- Browsers are limited by their security model to WebSocket and cannot open TCP directly;
- The library provides versioned JSON codec and Native atomic file storage; SQLite, KV, browser storage, and device NVRAM are still adapted by the application per deployment environment;
- The standalone local WebSocket broker harness verifies ws round trips and runs in its own `websocket-interop` CI job; the browser E2E harness defaults to a local Mosquitto WS endpoint, with public EMQX kept only as the `MOON_MQTT_E2E_BROKER=public` fallback; the manually opened demo page still defaults to public EMQX;
- The real-console Ctrl+C path on Windows is a **known limitation (environment-dependent)**: re-checked on 2026-12-13 (first run 2026-12-12): the event was delivered successfully on a real console (`CREATE_NEW_CONSOLE` plus `FreeConsole`/`AttachConsole`, then `GenerateConsoleCtrlEvent(CTRL_C_EVENT, 0)`), but the minimal probe `examples/ctrlc-probe` never observed the runtime cancellation flag within 15 seconds, so `cmd/moon-mqtt` does not exit on its own (judged by `scripts/check_windows_console_ctrlc.py`, summary `WINDOWS_CONSOLE_CTRLC probe=0 cli=skipped reason=runtime-no-cancellation-in-15s`). Trigger conditions: Windows + native + a real console; the POSIX SIGTERM / SIGINT cases are unaffected. If the runtime wires console events into the cancellation mask, the same script turns into a real assertion;
- Reconnect and disconnect-count boundary: the auto-reconnect quota is managed by `core.ReconnectPolicy` — at most 3 consecutive failures, reset to zero on a successful connection, manual disconnect does not consume quota, no automatic retry once the limit is reached, and manual reconnect resets the quota. The real headless-browser E2E still covers only one reconnect (`#1` plus auto-resubscribe); repeated failures / the limit / manual close are covered by `core/reconnect_policy_test.mbt` (four backends) and `browser/reconnect_wbtest.mbt` (js). Reconnect with `session_present=1` replays in-flight PUBLISH / PUBREL in original send order without resubscribing; an unacknowledged (no SUBACK yet) subscription is neither replayed on `session_present=1` nor recorded in the local table; `session_present=0` discards old in-flight / inbound QoS2 dedupe / pending subscribes and auto-resubscribes from the local table (with automatic PUBACKs for inbound frames in the same batch queued after it); subscribe / publish / unsubscribe during the Connecting window (before CONNACK) are ignored and emit no bytes.
- The performance baseline is mainly for regression checking; the same-machine Paho QoS1 comparison records numbers only and makes no superiority claim, and a systematic performance report against MQTT.js and Paho has not been produced yet. The measured numbers and their conditions are in [`docs/PERFORMANCE_BASELINE.md`](./docs/PERFORMANCE_BASELINE.md);

## Open source and provenance

This is a native MoonBit implementation; it contains no ported code from MQTT.js, Paho, or Mosquitto. Mosquitto is used only as an independent interop test peer. Provenance and verification records are in the repository documentation and commit history.

## License

MIT, see [`LICENSE`](./LICENSE).


