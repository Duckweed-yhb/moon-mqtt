"""极简 MQTT 3.1.1 broker 桩：只认协议级别 4，用来看 5.0 → 3.1.1 的降级链路。

标准库实现，不开外部依赖。它只做降级验收需要的那几件事：

* 收到协议级别 5 的 CONNECT → 默认回 5.0 布局的 CONNACK ``0x84``（Unsupported Protocol
  Version：ack flags 0、reason 0x84、空 Properties Length ``0x00``）；
  带 ``--v5-session-expiry`` 时改为接受 5.0 连接：解析 CONNECT 可变头 Properties 里的
  Session Expiry Interval（0x11），在 5.0 CONNACK 里回显同一个值，之后按 5.0 布局走
  SUBSCRIBE/SUBACK、PUBLISH/PUBACK、回声 PUBLISH 与 DISCONNECT；
  带 ``--v5-subscribe-options`` 时接受 5.0 连接并按 MQTT 5.0 Subscription Options
  （QoS / No Local 0x04 / Retain As Published 0x08 / Retain Handling 0/1/2）回 SUBACK，
  对保留消息按 Retain Handling 0/1/2 决定投递，对已订阅后的转发按 RAP 决定 RETAIN 标志；
  带 ``--v5-subscription-identifier`` 时接受 5.0 连接并解析 SUBSCRIBE Properties 里的
  Subscription Identifier（0x0B），在回送的 PUBLISH 里带上同一 id，按 id 分组投递
  （同一发布命中多个共享同一 id 的订阅时合并为一份 PUBLISH；未带 id 的订阅转发不带
  该属性；默认模式的行为完全不变）；
* 带 ``--v5-auth`` 时作为 MQTT 5.0 增强认证测试夹具：只接受 CONNECT 里的
  Authentication Method 0x15 ``moon-auth-v1`` 与初始 Authentication Data
  ``client-hello``，回 AUTH 0x18 ``server-challenge``，校验客户端 AUTH 0x18
  ``client-proof`` 后回带认证属性的 CONNACK 0x00 Success ``server-final``；
  之后支持 AUTH 0x19 ``reauth-start`` → AUTH 0x18 ``reauth-challenge`` →
  客户端 AUTH 0x18 ``reauth-proof`` → AUTH 0x00 Success ``reauth-done``。
  这是**测试夹具，不是可互操作对端**（真实 Mosquitto 2.1.4 默认拒绝未知
  auth method，用 CONNACK 0x8C bad authentication method 并断连）。
* 收到协议级别 4 的 CONNECT → 回正常的 3.1.1 CONNACK ``0x00``，之后可以走一次
  QoS1 往返（SUBSCRIBE/SUBACK、PUBLISH/PUBACK、按订阅回声 PUBLISH、PINGREQ/PINGRESP、
  DISCONNECT）；
* 其它协议级别 → 回 3.1.1 布局的 CONNACK ``0x01``（Unacceptable protocol version）后断开；
* 每收到一个帧都打一行日志，写明帧类型与**该连接协商到的协议级别**（CONNECT 帧直接
  从可变头里读级别字节）。

它是**测试夹具，不是可互操作对端**：不实现完整 MQTT 3.1.1（没有 QoS2、保留消息、
遗嘱、持久会话、认证），也不跟任何真实 broker 比肩。仓库的互操作证据只有真实
Mosquitto（``scripts/check_mqtt5_interop.py``）；本桩只证明「客户端收到 0x84 后真的
降级到 3.1.1 并把一次 QoS1 往返做完」与「带 Session Expiry Interval 的 5.0 握手/
断开里该属性被逐字节回显」，其它结论都不要拿它引用。``--v5-session-expiry`` 也只解释
0x11 一个属性，其它属性显式报错，不是通用 5.0 broker。

用法：
    python scripts/stub_broker_311.py --port 18831
    python scripts/stub_broker_311.py --port 18832 --v5-session-expiry
    python scripts/stub_broker_311.py --port 18833 --v5-subscribe-options
    python scripts/stub_broker_311.py --port 18834 --v5-subscription-identifier
    python scripts/stub_broker_311.py --port 18835 --v5-auth
启动后先打印 ``stub broker ready: 127.0.0.1:<port> mode=mqtt311-only``（或
``mode=v5-session-expiry`` / ``mode=v5-subscribe-options`` /
``mode=v5-subscription-identifier``），再逐帧打印日志。
"""

from __future__ import annotations

import argparse
import socket
import sys
import threading

STUB_NAME = "stub broker (mqtt311-only)"
CONNECT_LEVEL_311 = 4
CONNECT_LEVEL_5 = 5
CONNACK_RC_UNSUPPORTED_VERSION_5 = 0x84
CONNACK_RC_UNSUPPORTED_VERSION_311 = 0x01
SESSION_EXPIRY_INTERVAL_ID = 0x11
SUBSCRIPTION_IDENTIFIER_ID = 0x0B
AUTHENTICATION_METHOD_ID = 0x15
AUTHENTICATION_DATA_ID = 0x16
AUTH_REASON_SUCCESS = 0x00
AUTH_REASON_CONTINUE = 0x18
AUTH_REASON_REAUTHENTICATE = 0x19
AUTH_CONNECT_METHOD = "moon-auth-v1"
AUTH_CONNECT_DATA = b"client-hello"


def encode_varint(value: int) -> bytes:
    out = bytearray()
    while True:
        byte = value % 128
        value //= 128
        if value:
            byte |= 0x80
        out.append(byte)
        if not value:
            return bytes(out)


def packet(head_byte: int, body: bytes) -> bytes:
    return bytes([head_byte]) + encode_varint(len(body)) + body


def connack_311(return_code: int) -> bytes:
    # ack flags 0 + 3.1.1 return code
    return packet(0x20, bytes([0x00, return_code]))


def connack_v5_unsupported_version() -> bytes:
    # ack flags 0 + reason 0x84 + empty Properties Length
    return packet(0x20, bytes([0x00, CONNACK_RC_UNSUPPORTED_VERSION_5, 0x00]))


def connack_v5_session_expiry(value: int | None) -> bytes:
    """5.0 CONNACK 0x00 Success，带（或省略）Session Expiry Interval 回显。"""
    props = b""
    if value is not None:
        props = bytes([SESSION_EXPIRY_INTERVAL_ID]) + value.to_bytes(4, "big")
    body = bytes([0x00, 0x00]) + encode_varint(len(props)) + props
    return packet(0x20, body)


def _auth_props(method: str, data: bytes | None) -> bytes:
    encoded = method.encode("utf-8")
    props = bytes([AUTHENTICATION_METHOD_ID]) + len(encoded).to_bytes(2, "big") + encoded
    if data is not None:
        props += bytes([AUTHENTICATION_DATA_ID]) + len(data).to_bytes(2, "big") + data
    return props


def auth_packet(reason: int, method: str, data: bytes | None) -> bytes:
    props = _auth_props(method, data)
    body = bytes([reason]) + encode_varint(len(props)) + props
    return packet(0xF0, body)


def connack_v5_auth(method: str, data: bytes | None) -> bytes:
    props = _auth_props(method, data)
    body = bytes([0x00, 0x00]) + encode_varint(len(props)) + props
    return packet(0x20, body)


def connack_v5_bad_auth_method() -> bytes:
    # ack flags 0 + reason 0x8C Bad authentication method + empty Properties Length
    return packet(0x20, bytes([0x00, 0x8C, 0x00]))


def puback(packet_id: int) -> bytes:
    return packet(0x40, packet_id.to_bytes(2, "big"))


def suback(packet_id: int, granted_qos: int) -> bytes:
    return packet(0x90, packet_id.to_bytes(2, "big") + bytes([granted_qos]))


def suback_v5(packet_id: int, granted_qos: int) -> bytes:
    # 5.0 SUBACK：pid + Properties Length(0) + reason code
    return suback_v5_codes(packet_id, [granted_qos])


def suback_v5_codes(packet_id: int, codes: list[int]) -> bytes:
    body = packet_id.to_bytes(2, "big") + bytes([0x00]) + bytes(codes)
    return packet(0x90, body)


def publish_packet(
    topic: str,
    payload: bytes,
    qos: int,
    packet_id: int,
    level: int = 4,
    retain: bool = False,
    props: bytes = b"",
) -> bytes:
    body = len(topic.encode("utf-8")).to_bytes(2, "big") + topic.encode("utf-8")
    if qos > 0:
        body += packet_id.to_bytes(2, "big")
    if level == CONNECT_LEVEL_5:
        body += encode_varint(len(props)) + props
    body += payload
    header = 0x30 | ((qos & 0x03) << 1) | (0x01 if retain else 0)
    return packet(header, body)


class FrameReader:
    """按 MQTT 固定头把一条完整报文从 socket 上读出来。"""

    def __init__(self, sock: socket.socket) -> None:
        self.sock = sock

    def _read_exact(self, count: int) -> bytes:
        chunks = []
        got = 0
        while got < count:
            piece = self.sock.recv(count - got)
            if not piece:
                raise ConnectionError("peer closed")
            chunks.append(piece)
            got += len(piece)
        return b"".join(chunks)

    def next_frame(self) -> tuple[int, bytes]:
        head = self._read_exact(1)[0]
        multiplier = 1
        length = 0
        for _ in range(4):
            byte = self._read_exact(1)[0]
            length += (byte & 0x7F) * multiplier
            if not (byte & 0x80):
                break
            multiplier *= 128
        else:
            raise ValueError("malformed remaining length")
        body = self._read_exact(length) if length else b""
        return head, body


def _read_string(body: bytes, pos: int) -> tuple[str, int]:
    length = int.from_bytes(body[pos:pos + 2], "big")
    pos += 2
    return body[pos:pos + length].decode("utf-8", "replace"), pos + length


def _read_varint(body: bytes, pos: int) -> tuple[int, int]:
    """读变长整数，返回 (值, 下一位置)。5.0 CONNECT 的 Properties Length 用。"""
    multiplier = 1
    value = 0
    for _ in range(4):
        byte = body[pos]
        pos += 1
        value += (byte & 0x7F) * multiplier
        if not (byte & 0x80):
            return value, pos
        multiplier *= 128
    raise ValueError("varint exceeds 4 bytes")


def parse_session_expiry_props(raw: bytes) -> int | None:
    """只解释 Session Expiry Interval（0x11）；其它属性 id 显式报错，不猜长度。"""
    pos = 0
    value = None
    while pos < len(raw):
        prop_id = raw[pos]
        if prop_id != SESSION_EXPIRY_INTERVAL_ID:
            raise ValueError(
                "unsupported property id 0x%02x in session expiry stub" % prop_id
            )
        if value is not None:
            raise ValueError("duplicate session expiry interval property")
        if pos + 5 > len(raw):
            raise ValueError("session expiry interval truncated")
        value = int.from_bytes(raw[pos + 1:pos + 5], "big")
        pos += 5
    return value


def parse_subscription_identifier_props(raw: bytes) -> int | None:
    """只解释 Subscription Identifier（0x0B），拒绝 0/超界/非最小 varint/重复。"""
    pos = 0
    value = None
    while pos < len(raw):
        prop_id = raw[pos]
        if prop_id != SUBSCRIPTION_IDENTIFIER_ID:
            raise ValueError(
                "unsupported property id 0x%02x in subscription identifier stub"
                % prop_id
            )
        if value is not None:
            raise ValueError("duplicate subscription identifier property")
        pos += 1
        val = 0
        mult = 1
        count = 0
        last = 0
        while True:
            if pos >= len(raw):
                raise ValueError("subscription identifier varint truncated")
            if count >= 4:
                raise ValueError("subscription identifier varint exceeds 4 bytes")
            b = raw[pos]
            last = b
            pos += 1
            count += 1
            val += (b & 0x7F) * mult
            if not (b & 0x80):
                break
            mult *= 128
        if count > 1 and (last & 0x7F) == 0:
            raise ValueError(
                "subscription identifier varint not minimal: value %d encoded in %d bytes"
                % (val, count)
            )
        if val < 1 or val > 268435455:
            raise ValueError(
                "subscription identifier out of range: %d (expected 1..268435455)"
                % val
            )
        value = val
    return value


def parse_connect_auth_props(raw: bytes) -> tuple[str, bytes | None]:
    """只解释 Authentication Method 0x15 / Authentication Data 0x16（auth 夹具）。"""
    pos = 0
    method: str | None = None
    data: bytes | None = None
    while pos < len(raw):
        prop_id = raw[pos]
        pos += 1
        if prop_id == AUTHENTICATION_METHOD_ID:
            if method is not None:
                raise ValueError("duplicate authentication method property")
            if pos + 2 > len(raw):
                raise ValueError("authentication method truncated")
            length = int.from_bytes(raw[pos:pos + 2], "big")
            pos += 2
            if pos + length > len(raw):
                raise ValueError("authentication method truncated")
            method = raw[pos:pos + length].decode("utf-8", "replace")
            pos += length
        elif prop_id == AUTHENTICATION_DATA_ID:
            if data is not None:
                raise ValueError("duplicate authentication data property")
            if pos + 2 > len(raw):
                raise ValueError("authentication data truncated")
            length = int.from_bytes(raw[pos:pos + 2], "big")
            pos += 2
            if pos + length > len(raw):
                raise ValueError("authentication data truncated")
            data = raw[pos:pos + length]
            pos += length
        else:
            raise ValueError(
                "unsupported property id 0x%02x in auth connect stub" % prop_id
            )
    if method is None:
        raise ValueError("authentication method is required in auth packet")
    return method, data


def parse_auth_body(body: bytes) -> tuple[int, str, bytes | None]:
    if len(body) < 2:
        raise ValueError("auth remaining length too small for stub auth mode")
    reason = body[0]
    plen, pos = _read_varint(body, 1)
    if pos + plen != len(body):
        raise ValueError("auth properties length does not match remaining length")
    method, data = parse_connect_auth_props(body[pos:pos + plen])
    return reason, method, data


def parse_connect(body: bytes, allow_auth: bool = False) -> dict:
    """CONNECT 可变头/载荷里我们关心的那点：协议级别、client id、5.0 会话过期/认证头。"""
    protocol_name, pos = _read_string(body, 0)
    level = body[pos]
    pos += 1
    flags = body[pos]
    pos += 1
    keep_alive = int.from_bytes(body[pos:pos + 2], "big")
    pos += 2
    session_expiry = None
    auth_method = None
    auth_data = None
    if level == CONNECT_LEVEL_5:
        props_len, pos = _read_varint(body, pos)
        raw_props = body[pos:pos + props_len]
        pos += props_len
        if allow_auth:
            auth_method, auth_data = parse_connect_auth_props(raw_props)
        else:
            session_expiry = parse_session_expiry_props(raw_props)
    client_id = ""
    if pos < len(body):
        client_id, pos = _read_string(body, pos)
    return {
        "protocol_name": protocol_name,
        "level": level,
        "flags": flags,
        "keep_alive": keep_alive,
        "client_id": client_id,
        "session_expiry": session_expiry,
        "auth_method": auth_method,
        "auth_data": auth_data,
    }


def topic_matches(filter_: str, topic: str) -> bool:
    f_parts = filter_.split("/")
    t_parts = topic.split("/")
    for i, f in enumerate(f_parts):
        if f == "#":
            return True
        if i >= len(t_parts):
            return False
        if f != "+" and f != t_parts[i]:
            return False
    return len(f_parts) == len(t_parts)


class StubConnection:
    """一条连接：按连接记住协商到的协议级别与订阅，逐帧处理并打日志。"""

    def __init__(
        self,
        sock: socket.socket,
        addr,
        log,
        accept_v5_session_expiry: bool = False,
        accept_v5_subscribe_options: bool = False,
        retained: dict[str, bytes] | None = None,
        accept_v5_subscription_identifier: bool = False,
        accept_v5_auth: bool = False,
    ) -> None:
        self.sock = sock
        self.addr = addr
        self.log = log
        self.accept_v5_session_expiry = accept_v5_session_expiry
        self.accept_v5_subscribe_options = accept_v5_subscribe_options
        self.accept_v5_subscription_identifier = accept_v5_subscription_identifier
        self.accept_v5_auth = accept_v5_auth
        self.auth_method: str | None = None
        self.auth_state = "idle"
        self.retained = retained if retained is not None else {}
        self.level: int | None = None
        self.subscriptions: list[tuple[str, int]] = []
        # --v5-subscribe-options：每条订阅 (filter, qos, no_local, rap, rh)
        self.subscriptions_v5: list[tuple[str, int, bool, bool, int]] = []
        # --v5-subscription-identifier：每条订阅 (filter, qos, subscription_identifier?)
        self.subscriptions_id: list[tuple[str, int, int | None]] = []
        self.next_echo_id = 1

    def send(self, raw: bytes, note: str) -> None:
        self.sock.sendall(raw)
        self.log(f"stub: sent {note} bytes={len(raw)} hex={raw.hex()}")

    def serve(self) -> None:
        reader = FrameReader(self.sock)
        try:
            while True:
                head, body = reader.next_frame()
                kind = head >> 4
                if kind == 1:  # CONNECT
                    info = parse_connect(body, allow_auth=self.accept_v5_auth)
                    level = info["level"]
                    self.level = level
                    expiry = info.get("session_expiry")
                    expiry_note = (
                        ""
                        if expiry is None
                        else " session_expiry_interval=%d" % expiry
                    )
                    auth_note = ""
                    if self.accept_v5_auth:
                        auth_note = " auth_method=%s auth_data=%s" % (
                            info.get("auth_method") or "-",
                            (info.get("auth_data") or b"").hex() or "-",
                        )
                    self.log(
                        "stub: recv CONNECT protocol_level=%d client_id=%s%s%s bytes=%d"
                        % (
                            level,
                            info["client_id"] or "-",
                            expiry_note,
                            auth_note,
                            len(body) + 2,
                        )
                    )
                    if level == CONNECT_LEVEL_5:
                        if self.accept_v5_auth:
                            method = info.get("auth_method")
                            data = info.get("auth_data")
                            if method != AUTH_CONNECT_METHOD or data != AUTH_CONNECT_DATA:
                                self.send(
                                    connack_v5_bad_auth_method(),
                                    "CONNACK 0x8C Bad authentication method "
                                    "(5.0 layout: ack_flags=0 reason=0x8C properties_length=0)",
                                )
                                return
                            self.auth_method = method
                            self.auth_state = "awaiting_proof"
                            self.send(
                                auth_packet(
                                    AUTH_REASON_CONTINUE,
                                    method,
                                    b"server-challenge",
                                ),
                                "AUTH 0x18 Continue authentication method=%s "
                                "data=server-challenge" % method,
                            )
                            continue
                        if self.accept_v5_session_expiry:
                            self.send(
                                connack_v5_session_expiry(expiry),
                                "CONNACK 0x00 Success session_expiry_interval=%s "
                                "(5.0 layout: ack_flags=0 reason=0x00)"
                                % ("absent" if expiry is None else str(expiry)),
                            )
                            continue
                        if self.accept_v5_subscribe_options:
                            self.send(
                                connack_v5_session_expiry(None),
                                "CONNACK 0x00 Success session_expiry_interval=absent "
                                "(5.0 layout: ack_flags=0 reason=0x00)",
                            )
                            continue
                        if self.accept_v5_subscription_identifier:
                            self.send(
                                connack_v5_session_expiry(None),
                                "CONNACK 0x00 Success session_expiry_interval=absent "
                                "(5.0 layout: ack_flags=0 reason=0x00)",
                            )
                            continue
                        self.send(
                            connack_v5_unsupported_version(),
                            "CONNACK 0x84 Unsupported Protocol Version "
                            "(5.0 layout: ack_flags=0 reason=0x84 properties_length=0)",
                        )
                        continue
                    if level == CONNECT_LEVEL_311:
                        self.send(
                            connack_311(0x00),
                            "CONNACK 0x00 Connection Accepted (3.1.1 layout)",
                        )
                        continue
                    self.send(
                        connack_311(CONNACK_RC_UNSUPPORTED_VERSION_311),
                        "CONNACK 0x01 Unacceptable protocol version (3.1.1 layout)",
                    )
                    return
                level_text = "?" if self.level is None else str(self.level)
                self.log(
                    "stub: recv frame type=%d level=%s bytes=%d"
                    % (kind, level_text, len(body) + 2)
                )
                if kind == 15:  # AUTH
                    if not self.accept_v5_auth:
                        raise ValueError(
                            "unexpected AUTH frame outside --v5-auth mode"
                        )
                    reason, method, data = parse_auth_body(body)
                    self.log(
                        "stub: recv AUTH reason=0x%02x method=%s data=%s"
                        % (
                            reason,
                            method,
                            "-" if data is None else data.decode("utf-8", "replace"),
                        )
                    )
                    if reason == AUTH_REASON_CONTINUE and self.auth_state == "awaiting_proof":
                        if method != self.auth_method or data != b"client-proof":
                            raise ValueError("unexpected client proof data")
                        self.auth_state = "connected"
                        self.send(
                            connack_v5_auth(self.auth_method or "", b"server-final"),
                            "CONNACK 0x00 Success auth_method=%s auth_data=server-final "
                            "(5.0 layout: ack_flags=0 reason=0x00)" % self.auth_method,
                        )
                    elif reason == AUTH_REASON_REAUTHENTICATE and self.auth_state == "connected":
                        if method != self.auth_method or data != b"reauth-start":
                            raise ValueError("unexpected reauth start data")
                        self.auth_state = "awaiting_reauth_proof"
                        self.send(
                            auth_packet(
                                AUTH_REASON_CONTINUE,
                                self.auth_method or "",
                                b"reauth-challenge",
                            ),
                            "AUTH 0x18 Continue authentication method=%s "
                            "data=reauth-challenge" % self.auth_method,
                        )
                    elif reason == AUTH_REASON_CONTINUE and self.auth_state == "awaiting_reauth_proof":
                        if method != self.auth_method or data != b"reauth-proof":
                            raise ValueError("unexpected reauth proof data")
                        self.auth_state = "connected"
                        self.send(
                            auth_packet(
                                AUTH_REASON_SUCCESS,
                                self.auth_method or "",
                                b"reauth-done",
                            ),
                            "AUTH 0x00 Success method=%s data=reauth-done"
                            % self.auth_method,
                        )
                    else:
                        raise ValueError(
                            "unexpected AUTH reason=0x%02x state=%s"
                            % (reason, self.auth_state)
                        )
                    continue
                if kind == 8:  # SUBSCRIBE
                    pos = 2
                    pid = int.from_bytes(body[0:2], "big")
                    subscription_identifier = None
                    if self.level == CONNECT_LEVEL_5:
                        plen, pos = _read_varint(body, pos)
                        raw_props = body[pos:pos + plen]
                        pos += plen
                        if self.accept_v5_subscription_identifier:
                            subscription_identifier = parse_subscription_identifier_props(
                                raw_props
                            )
                    if self.accept_v5_subscription_identifier:
                        codes: list[int] = []
                        while pos < len(body):
                            topic, pos = _read_string(body, pos)
                            opts = body[pos]
                            pos += 1
                            qos = opts & 0x03
                            if qos == 3:
                                raise ValueError("subscribe options bad qos")
                            kept = [
                                s for s in self.subscriptions_id if s[0] != topic
                            ]
                            kept.append((topic, qos, subscription_identifier))
                            self.subscriptions_id = kept
                            self.log(
                                "stub: subscribe filter=%s qos=%d subscription_identifier=%s"
                                % (
                                    topic,
                                    qos,
                                    "absent"
                                    if subscription_identifier is None
                                    else str(subscription_identifier),
                                )
                            )
                            codes.append(1)
                        self.send(
                            suback_v5_codes(pid, codes),
                            "SUBACK packet_id=%d codes=%s reason=0x00 (5.0 layout)"
                            % (pid, ",".join(str(c) for c in codes)),
                        )
                    elif self.accept_v5_subscribe_options:
                        codes: list[int] = []
                        retained_to_send: list[tuple[str, bytes, int, bool]] = []
                        while pos < len(body):
                            topic, pos = _read_string(body, pos)
                            opts = body[pos]
                            pos += 1
                            if (opts & 0xC0) != 0:
                                raise ValueError(
                                    "subscribe options reserved bits must be zero"
                                )
                            qos = opts & 0x03
                            if qos == 3:
                                raise ValueError("subscribe options bad qos")
                            no_local = (opts & 0x04) != 0
                            rap = (opts & 0x08) != 0
                            rh = (opts >> 4) & 0x03
                            if rh > 2:
                                raise ValueError(
                                    "retain handling out of range: %d (expected 0..2)"
                                    % rh
                                )
                            existed = any(
                                s[0] == topic for s in self.subscriptions_v5
                            )
                            kept = [
                                s for s in self.subscriptions_v5 if s[0] != topic
                            ]
                            kept.append((topic, qos, no_local, rap, rh))
                            self.subscriptions_v5 = kept
                            self.log(
                                "stub: subscribe filter=%s qos=%d no_local=%d rap=%d rh=%d existed=%d"
                                % (
                                    topic,
                                    qos,
                                    1 if no_local else 0,
                                    1 if rap else 0,
                                    rh,
                                    1 if existed else 0,
                                )
                            )
                            deliver = rh == 0 or (rh == 1 and not existed)
                            if deliver:
                                for rtopic, rpayload in self.retained.items():
                                    if topic_matches(topic, rtopic):
                                        retained_to_send.append(
                                            (rtopic, rpayload, rh, existed)
                                        )
                            else:
                                self.log(
                                    "stub: no-retained filter=%s rh=%d existed=%d"
                                    % (topic, rh, 1 if existed else 0)
                                )
                            codes.append(1)
                        self.send(
                            suback_v5_codes(pid, codes),
                            "SUBACK packet_id=%d codes=%s (5.0 layout)"
                            % (pid, ",".join(str(c) for c in codes)),
                        )
                        for rtopic, rpayload, rh, existed in retained_to_send:
                            self.send(
                                publish_packet(
                                    rtopic,
                                    rpayload,
                                    0,
                                    0,
                                    level=CONNECT_LEVEL_5,
                                    retain=True,
                                ),
                                "retained PUBLISH topic=%s payload=%s retain=true "
                                "rh=%d existed=%d (5.0 layout)"
                                % (
                                    rtopic,
                                    rpayload.decode("utf-8", "replace"),
                                    rh,
                                    1 if existed else 0,
                                ),
                            )
                    else:
                        while pos < len(body):
                            topic, pos = _read_string(body, pos)
                            qos = body[pos] & 0x03
                            pos += 1
                            self.subscriptions.append((topic, qos))
                            self.log(
                                "stub: subscribe filter=%s qos=%d" % (topic, qos)
                            )
                        granted = 1
                        if self.level == CONNECT_LEVEL_5:
                            self.send(
                                suback_v5(pid, granted),
                                "SUBACK packet_id=%d qos=%d (5.0 layout)"
                                % (pid, granted),
                            )
                        else:
                            self.send(
                                suback(pid, granted),
                                "SUBACK packet_id=%d qos=%d" % (pid, granted),
                            )
                elif kind == 3:  # PUBLISH
                    qos = (head >> 1) & 0x03
                    in_retain = (head & 0x01) != 0
                    topic, pos = _read_string(body, 0)
                    pid = 0
                    if qos > 0:
                        pid = int.from_bytes(body[pos:pos + 2], "big")
                        pos += 2
                    props_bytes = 0
                    if self.level == CONNECT_LEVEL_5:
                        plen, pos = _read_varint(body, pos)
                        pos += plen
                        props_bytes = plen
                    payload = body[pos:]
                    self.log(
                        "stub: publish topic=%s qos=%d packet_id=%d payload_bytes=%d%s"
                        % (
                            topic,
                            qos,
                            pid,
                            len(payload),
                            ""
                            if self.level != CONNECT_LEVEL_5
                            else " properties_bytes=%d" % props_bytes,
                        )
                        + (
                            " retain=%s" % ("true" if in_retain else "false")
                            if self.accept_v5_subscribe_options
                            else ""
                        )
                    )
                    if self.accept_v5_subscription_identifier:
                        if qos == 1:
                            self.send(puback(pid), "PUBACK packet_id=%d" % pid)
                        groups: dict[int | None, int] = {}
                        for filter_, _sub_qos, sid in self.subscriptions_id:
                            if topic_matches(filter_, topic):
                                groups[sid] = groups.get(sid, 0) + 1
                        for sid, matched in groups.items():
                            props = (
                                b""
                                if sid is None
                                else bytes([SUBSCRIPTION_IDENTIFIER_ID])
                                + encode_varint(sid)
                            )
                            self.log(
                                "stub: group subscription_identifier=%s matched=%d"
                                % (
                                    "absent" if sid is None else str(sid),
                                    matched,
                                )
                            )
                            self.send(
                                publish_packet(
                                    topic,
                                    payload,
                                    0,
                                    0,
                                    level=CONNECT_LEVEL_5,
                                    props=props,
                                ),
                                "forward PUBLISH topic=%s subscription_identifier=%s "
                                "(5.0 layout)"
                                % (
                                    topic,
                                    "absent" if sid is None else str(sid),
                                ),
                            )
                    elif self.accept_v5_subscribe_options:
                        if in_retain:
                            self.retained[topic] = payload
                            self.log(
                                "stub: stored retained topic=%s payload_bytes=%d"
                                % (topic, len(payload))
                            )
                        if qos == 1:
                            self.send(puback(pid), "PUBACK packet_id=%d" % pid)
                        for filter_, sub_qos, no_local, rap, _rh in self.subscriptions_v5:
                            if no_local:
                                continue
                            if topic_matches(filter_, topic):
                                eff_retain = bool(rap) and in_retain
                                self.send(
                                    publish_packet(
                                        topic,
                                        payload,
                                        0,
                                        0,
                                        level=CONNECT_LEVEL_5,
                                        retain=eff_retain,
                                    ),
                                    "forward PUBLISH topic=%s retain=%s rap=%d "
                                    "sub_qos=%d (5.0 layout)"
                                    % (
                                        topic,
                                        "true" if eff_retain else "false",
                                        1 if rap else 0,
                                        sub_qos,
                                    ),
                                )
                    else:
                        if qos == 1:
                            self.send(puback(pid), "PUBACK packet_id=%d" % pid)
                        for filter_, _qos in self.subscriptions:
                            if topic_matches(filter_, topic):
                                echo_id = self.next_echo_id
                                self.next_echo_id += 1
                                echo = publish_packet(
                                    topic, payload, 1, echo_id, self.level or 4
                                )
                                echo_note = (
                                    "echo PUBLISH topic=%s packet_id=%d payload_bytes=%d"
                                    % (topic, echo_id, len(payload))
                                )
                                if self.level == CONNECT_LEVEL_5:
                                    echo_note += " (5.0 layout)"
                                self.send(echo, echo_note)
                elif kind == 12:  # PINGREQ
                    self.send(packet(0xD0, b""), "PINGRESP")
                elif kind == 14:  # DISCONNECT
                    if self.level == CONNECT_LEVEL_5:
                        reason = 0
                        expiry = None
                        if len(body) >= 1:
                            reason = body[0]
                        if len(body) >= 2:
                            plen, pos = _read_varint(body, 1)
                            raw_props = body[pos:pos + plen]
                            expiry = parse_session_expiry_props(raw_props)
                        self.log(
                            "stub: recv DISCONNECT level=5 reason=%d%s"
                            % (
                                reason,
                                ""
                                if expiry is None
                                else " session_expiry_interval=%d" % expiry,
                            )
                        )
                    else:
                        self.log("stub: recv DISCONNECT level=%s" % level_text)
                    return
                elif kind == 4:  # PUBACK（客户端确认回声），只记日志
                    pid = int.from_bytes(body[0:2], "big")
                    self.log("stub: recv PUBACK packet_id=%d" % pid)
                else:
                    self.log("stub: ignore frame type=%d" % kind)
        except (ConnectionError, OSError, ValueError) as exc:
            self.log("stub: connection ended: %s: %s" % (type(exc).__name__, exc))
        finally:
            self.close()

    def close(self) -> None:
        try:
            self.sock.close()
        except OSError:
            pass


class StubBroker:
    def __init__(
        self,
        host: str,
        port: int,
        log,
        accept_v5_session_expiry: bool = False,
        accept_v5_subscribe_options: bool = False,
        accept_v5_subscription_identifier: bool = False,
        accept_v5_auth: bool = False,
    ) -> None:
        self.host = host
        self.log = log
        self.accept_v5_session_expiry = accept_v5_session_expiry
        self.accept_v5_subscribe_options = accept_v5_subscribe_options
        self.accept_v5_subscription_identifier = accept_v5_subscription_identifier
        self.accept_v5_auth = accept_v5_auth
        self.retained: dict[str, bytes] = {}
        self._listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self._listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self._listener.bind((host, port))
        self._listener.listen(8)
        self.port = self._listener.getsockname()[1]

    def serve_forever(self) -> None:
        while True:
            try:
                sock, addr = self._listener.accept()
            except OSError:
                return
            self.log("stub: accept from %s:%d" % (addr[0], addr[1]))
            connection = StubConnection(
                sock,
                addr,
                self.log,
                self.accept_v5_session_expiry,
                self.accept_v5_subscribe_options,
                self.retained,
                self.accept_v5_subscription_identifier,
                self.accept_v5_auth,
            )
            threading.Thread(target=connection.serve, daemon=True).start()

    def close(self) -> None:
        try:
            self._listener.close()
        except OSError:
            pass


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=18831)
    parser.add_argument(
        "--v5-session-expiry",
        action="store_true",
        help="接受 5.0 CONNECT 并回显 Session Expiry Interval（0x11）场景（M5.3）",
    )
    parser.add_argument(
        "--v5-subscribe-options",
        action="store_true",
        help="接受 5.0 SUBSCRIBE 订阅选项并按 RH 0/1/2 / RAP 投递保留消息（M5.3 第二段）",
    )
    parser.add_argument(
        "--v5-subscription-identifier",
        action="store_true",
        help="接受 5.0 SUBSCRIBE 的 0x0B 并在回送 PUBLISH 里回传（M5.3 第三段）",
    )
    parser.add_argument(
        "--v5-auth",
        action="store_true",
        help="MQTT 5.0 增强认证夹具（AUTH 0x18/0x19/0x00；测试夹具不是可互操作对端，M5.3 第十三段）",
    )
    args = parser.parse_args()

    def log(line: str) -> None:
        print(line, flush=True)

    broker = StubBroker(
        args.host,
        args.port,
        log,
        accept_v5_session_expiry=args.v5_session_expiry,
        accept_v5_subscribe_options=args.v5_subscribe_options,
        accept_v5_subscription_identifier=args.v5_subscription_identifier,
        accept_v5_auth=args.v5_auth,
    )
    if args.v5_auth:
        mode = "v5-auth"
    elif args.v5_subscription_identifier:
        mode = "v5-subscription-identifier"
    elif args.v5_subscribe_options:
        mode = "v5-subscribe-options"
    elif args.v5_session_expiry:
        mode = "v5-session-expiry"
    else:
        mode = "mqtt311-only"
    print(
        "stub broker ready: %s:%d mode=%s (%s)"
        % (args.host, broker.port, mode, STUB_NAME),
        flush=True,
    )
    try:
        broker.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        broker.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
