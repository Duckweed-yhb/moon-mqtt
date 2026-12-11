#!/usr/bin/env python3
"""最小 MQTT 3.1.1 over TLS 验收 broker。

只实现验收链路需要的报文：CONNECT/CONNACK、SUBSCRIBE/SUBACK、
PUBLISH（QoS 0 转发 / QoS 1 回 PUBACK）、PINGREQ/PINGRESP、DISCONNECT。
它不是通用 broker，也不实现 QoS 2、保留消息、遗嘱与持久会话——
那些路径由仓库既有的 Mosquitto 互操作脚本覆盖，本脚本只负责把
TLS 边界上的真实握手与 MQTT 往返固定下来。

用法：
    python scripts/tls/tls_broker.py --cert good --port 18883

启动后先打印一行 ``tls broker ready``，再逐条打印收到的报文与
协商出的 TLS 版本 / 密码套件，供 harness 断言。
"""

from __future__ import annotations

import argparse
import os
import socket
import ssl
import sys
import threading

HERE = os.path.dirname(os.path.abspath(__file__))
CERT_DIR = os.path.join(HERE, "generated")


def _read_exact(conn: ssl.SSLSocket, n: int) -> bytes:
    buf = b""
    while len(buf) < n:
        chunk = conn.recv(n - len(buf))
        if not chunk:
            raise ConnectionError("peer closed mid-frame")
        buf += chunk
    return buf


def _read_packet(conn: ssl.SSLSocket) -> tuple[int, bytes]:
    """读一条 MQTT 固定头 + 剩余长度 + body。"""
    head = _read_exact(conn, 1)[0]
    multiplier = 1
    length = 0
    for _ in range(4):
        byte = _read_exact(conn, 1)[0]
        length += (byte & 0x7F) * multiplier
        if not byte & 0x80:
            break
        multiplier *= 128
    else:
        raise ValueError("malformed remaining length")
    body = _read_exact(conn, length) if length else b""
    return head, body


def _encode_len(n: int) -> bytes:
    out = bytearray()
    while True:
        byte = n % 128
        n //= 128
        if n:
            byte |= 0x80
        out.append(byte)
        if not n:
            return bytes(out)


def _packet(head: int, body: bytes) -> bytes:
    return bytes([head]) + _encode_len(len(body)) + body


def _read_string(body: bytes, pos: int) -> tuple[str, int]:
    n = int.from_bytes(body[pos : pos + 2], "big")
    pos += 2
    return body[pos : pos + n].decode("utf-8"), pos + n


def _topic_matches(filter_: str, topic: str) -> bool:
    f, t = filter_.split("/"), topic.split("/")
    for i, part in enumerate(f):
        if part == "#":
            return True
        if i >= len(t):
            return False
        if part != "+" and part != t[i]:
            return False
    return len(f) == len(t)


class Broker:
    def __init__(self) -> None:
        self.lock = threading.Lock()
        # (conn, topic_filter, qos)
        self.subs: list[tuple[ssl.SSLSocket, str, int]] = []
        # 下行 QoS>0 的 PUBLISH 必须自带 packet id，与上行的 id 空间无关。
        self.next_pid = 1

    def publish(self, topic: str, payload: bytes, qos: int) -> None:
        with self.lock:
            targets = [(c, q) for c, f, q in self.subs if _topic_matches(f, topic)]
        tb = topic.encode("utf-8")
        for conn, sub_qos in targets:
            out_qos = min(qos, sub_qos)
            body = len(tb).to_bytes(2, "big") + tb
            if out_qos:
                with self.lock:
                    pid = self.next_pid
                    self.next_pid = self.next_pid % 65535 + 1
                body += pid.to_bytes(2, "big")
            body += payload
            try:
                conn.sendall(_packet(0x30 | (out_qos << 1), body))
                print(f"forward topic={topic} qos={out_qos} bytes={len(payload)}", flush=True)
            except OSError as exc:
                print(f"forward failed: {exc}", flush=True)

    def serve(self, conn: ssl.SSLSocket, addr) -> None:
        try:
            head, body = _read_packet(conn)
            if head >> 4 != 1:
                print(f"reject: first packet type {head >> 4} is not CONNECT", flush=True)
                return
            proto, pos = _read_string(body, 0)
            level = body[pos]
            print(f"CONNECT proto={proto} level={level}", flush=True)
            if proto != "MQTT" or level != 4:
                conn.sendall(_packet(0x20, bytes([0, 1])))
                print("CONNACK rc=1 (unacceptable protocol)", flush=True)
                return
            conn.sendall(_packet(0x20, bytes([0, 0])))
            print("CONNACK rc=0", flush=True)

            while True:
                head, body = _read_packet(conn)
                kind = head >> 4
                if kind == 8:  # SUBSCRIBE
                    pid = body[:2]
                    pos = 2
                    granted = []
                    while pos < len(body):
                        topic, pos = _read_string(body, pos)
                        qos = body[pos] & 0x03
                        pos += 1
                        with self.lock:
                            self.subs.append((conn, topic, qos))
                        granted.append(qos)
                        print(f"SUBSCRIBE topic={topic} qos={qos}", flush=True)
                    conn.sendall(_packet(0x90, pid + bytes(granted)))
                    print("SUBACK", flush=True)
                elif kind == 3:  # PUBLISH
                    qos = (head >> 1) & 0x03
                    topic, pos = _read_string(body, 0)
                    pid = b""
                    if qos:
                        pid = body[pos : pos + 2]
                        pos += 2
                    payload = body[pos:]
                    print(f"PUBLISH topic={topic} qos={qos} bytes={len(payload)}", flush=True)
                    if qos == 1:
                        conn.sendall(_packet(0x40, pid))
                        print("PUBACK", flush=True)
                    self.publish(topic, payload, qos)
                elif kind == 12:  # PINGREQ
                    conn.sendall(_packet(0xD0, b""))
                    print("PINGRESP", flush=True)
                elif kind == 14:  # DISCONNECT
                    print("DISCONNECT", flush=True)
                    return
                else:
                    print(f"ignore packet type {kind}", flush=True)
        except (ConnectionError, OSError, ssl.SSLError) as exc:
            print(f"session ended: {type(exc).__name__}: {exc}", flush=True)
        finally:
            with self.lock:
                self.subs = [s for s in self.subs if s[0] is not conn]
            try:
                conn.close()
            except OSError:
                pass


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--cert", default="good")
    ap.add_argument("--port", type=int, default=18883)
    ap.add_argument(
        "--client-ca",
        default=None,
        help="要求客户端证书，并把该 PEM 作为受信 CA（双向 TLS）",
    )
    args = ap.parse_args()

    cert = os.path.join(CERT_DIR, f"{args.cert}.pem")
    key = os.path.join(CERT_DIR, f"{args.cert}-key.pem")
    if not (os.path.exists(cert) and os.path.exists(key)):
        print(f"missing cert material: {cert}; run make_certs.py first", file=sys.stderr)
        return 2

    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(cert, key)
    if args.client_ca:
        # 双向 TLS：握手阶段就要客户端证书，且必须能链到 --client-ca。
        # 缺证书与不受信证书都在这里被拒，日志里留下 OpenSSL 的原因。
        ctx.verify_mode = ssl.CERT_REQUIRED
        ctx.load_verify_locations(args.client_ca)

    broker = Broker()
    listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    listener.bind(("127.0.0.1", args.port))
    listener.listen(8)
    print(f"tls broker ready: 127.0.0.1:{args.port} cert={args.cert}"
          f" client-auth={'required' if args.client_ca else 'off'}", flush=True)

    while True:
        raw, addr = listener.accept()
        try:
            conn = ctx.wrap_socket(raw, server_side=True)
        except (ssl.SSLError, OSError) as exc:
            # 客户端在握手中途重置连接（例如校验失败后直接 close）会抛
            # ConnectionResetError，它是 OSError 而不是 SSLError；只捕
            # SSLError 会让整个 accept 循环挂掉，后续场景全部连不上。
            print(f"handshake rejected: {type(exc).__name__}: {exc}", flush=True)
            raw.close()
            continue
        peer = conn.getpeercert() or {}
        subject = " ".join(
            f"{k}={v}" for rdn in peer.get("subject", ()) for k, v in rdn
        )
        print(
            f"handshake ok: version={conn.version()} cipher={conn.cipher()[0]}"
            f" client={subject or '-'}",
            flush=True,
        )
        threading.Thread(target=broker.serve, args=(conn, addr), daemon=True).start()


if __name__ == "__main__":
    sys.exit(main())