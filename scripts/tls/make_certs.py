#!/usr/bin/env python3
"""生成本地 MQTT-over-TLS 验收所需的证书材料。

本机无 openssl CLI，用已安装的 ``cryptography`` 生成。产物只写入本目录
``generated/``（已被 .gitignore 排除）；CA 私钥与各服务端私钥不入库，
每次验收前重新生成即可。

证书矩阵与 docs/TLS_SCOPE.md 的验收标准第 3 条对应：

- ``good``：测试 CA 签发，SAN 含 IP 127.0.0.1 与 DNS localhost，有效期正常。
  客户端把该 CA 设为受信根后应握手成功。
- ``self``：自签名自用，SAN 含 IP，有效期正常。链上无受信根，应被拒绝。
- ``mismatch``：测试 CA 签发，SAN 只有 DNS localhost。用 127.0.0.1 连接时
  主机名不匹配，应被拒绝。
- ``expired``：测试 CA 签发，SAN 含 IP，有效期已过。时间校验应拒绝。

双向 TLS 另有两套客户端凭据：

- ``client`` / ``client-key``：测试 CA 签发，EKU 只有 clientAuth。broker 用
  ``--client-ca ca.pem`` 时应握手成功。
- ``rogue-ca`` 签发的 ``rogue-client``：客户端能加载也会出示，但 broker
  不信任这条链，必须拒绝。
- ``client-other-key``：与 ``client.pem`` 不是一对的私钥，只用于本地
  不匹配路径。
"""

from __future__ import annotations

import datetime as dt
import ipaddress
import os

from cryptography import x509
from cryptography.x509.oid import ExtendedKeyUsageOID, NameOID
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa

HERE = os.path.dirname(os.path.abspath(__file__))
OUT_DIR = os.path.join(HERE, "generated")

ONE_DAY = dt.timedelta(days=1)
ONE_YEAR = dt.timedelta(days=365)


def _rsa_key() -> rsa.RSAPrivateKey:
    return rsa.generate_private_key(public_exponent=65537, key_size=2048)


def _cert_builder(subject, public_key, not_before, not_after):
    return (
        x509.CertificateBuilder()
        .subject_name(subject)
        .public_key(public_key)
        .serial_number(x509.random_serial_number())
        .not_valid_before(not_before)
        .not_valid_after(not_after)
    )


def _write_key(path: str, key) -> None:
    pem = key.private_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PrivateFormat.PKCS8,
        encryption_algorithm=serialization.NoEncryption(),
    )
    with open(path, "wb") as f:
        f.write(pem)


def _write_cert(path: str, cert) -> None:
    with open(path, "wb") as f:
        f.write(cert.public_bytes(serialization.Encoding.PEM))


def _server_extensions(builder, san):
    return (
        builder.add_extension(san, critical=False)
        .add_extension(
            x509.KeyUsage(
                digital_signature=True,
                content_commitment=False,
                key_encipherment=True,
                data_encipherment=False,
                key_agreement=False,
                key_cert_sign=False,
                crl_sign=False,
                encipher_only=False,
                decipher_only=False,
            ),
            critical=True,
        )
        .add_extension(
            x509.ExtendedKeyUsage([ExtendedKeyUsageOID.SERVER_AUTH]),
            critical=False,
        )
    )


def _client_extensions(builder):
    """客户端证书：只声明 clientAuth，没有 SAN——broker 认证的是它属于哪条链。"""
    return (
        builder.add_extension(
            x509.KeyUsage(
                digital_signature=True,
                content_commitment=False,
                key_encipherment=True,
                data_encipherment=False,
                key_agreement=False,
                key_cert_sign=False,
                crl_sign=False,
                encipher_only=False,
                decipher_only=False,
            ),
            critical=True,
        )
        .add_extension(
            x509.ExtendedKeyUsage([ExtendedKeyUsageOID.CLIENT_AUTH]),
            critical=False,
        )
    )


def main() -> None:
    os.makedirs(OUT_DIR, exist_ok=True)
    now = dt.datetime.now(dt.timezone.utc)

    ca_subject = x509.Name(
        [x509.NameAttribute(NameOID.COMMON_NAME, "moon-mqtt-test-ca")]
    )
    ca_key = _rsa_key()
    ca_cert = (
        _cert_builder(ca_subject, ca_key.public_key(), now - ONE_DAY, now + 10 * ONE_YEAR)
        .issuer_name(ca_subject)
        .add_extension(x509.BasicConstraints(ca=True, path_length=None), critical=True)
        .add_extension(
            x509.SubjectKeyIdentifier.from_public_key(ca_key.public_key()),
            critical=False,
        )
        .add_extension(
            x509.KeyUsage(
                digital_signature=False,
                content_commitment=False,
                key_encipherment=False,
                data_encipherment=False,
                key_agreement=False,
                key_cert_sign=True,
                crl_sign=True,
                encipher_only=False,
                decipher_only=False,
            ),
            critical=True,
        )
        .sign(ca_key, hashes.SHA256())
    )
    _write_key(os.path.join(OUT_DIR, "ca-key.pem"), ca_key)
    _write_cert(os.path.join(OUT_DIR, "ca.pem"), ca_cert)

    ip_san = x509.SubjectAlternativeName(
        [x509.IPAddress(ipaddress.ip_address("127.0.0.1"))]
    )
    localhost_san = x509.SubjectAlternativeName([x509.DNSName("localhost")])
    ip_and_localhost_san = x509.SubjectAlternativeName(
        [
            x509.IPAddress(ipaddress.ip_address("127.0.0.1")),
            x509.DNSName("localhost"),
        ]
    )

    def _issue(name, cn, san, not_before, not_after, self_signed):
        key = _rsa_key()
        subject = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, cn)])
        builder = _server_extensions(
            _cert_builder(subject, key.public_key(), not_before, not_after), san
        )
        if self_signed:
            builder = builder.add_extension(
                x509.AuthorityKeyIdentifier.from_issuer_public_key(key.public_key()),
                critical=False,
            )
            cert = builder.issuer_name(subject).sign(key, hashes.SHA256())
        else:
            builder = builder.add_extension(
                x509.AuthorityKeyIdentifier.from_issuer_public_key(ca_key.public_key()),
                critical=False,
            )
            cert = builder.issuer_name(ca_subject).sign(ca_key, hashes.SHA256())
        _write_key(os.path.join(OUT_DIR, f"{name}-key.pem"), key)
        _write_cert(os.path.join(OUT_DIR, f"{name}.pem"), cert)

    _issue("good", "moon-mqtt-good", ip_and_localhost_san,
           now - ONE_DAY, now + ONE_YEAR, self_signed=False)
    _issue("self", "moon-mqtt-self", ip_san,
           now - ONE_DAY, now + ONE_YEAR, self_signed=True)
    _issue("mismatch", "moon-mqtt-host-mismatch", localhost_san,
           now - ONE_DAY, now + ONE_YEAR, self_signed=False)
    _issue("expired", "moon-mqtt-expired", ip_san,
           now - 2 * ONE_YEAR, now - ONE_YEAR, self_signed=False)

    # ---- 双向 TLS 的客户端凭据 ----
    #
    # client.*：测试 CA 签发，broker 的 client-ca 就是 ca.pem，握手应通过。
    # rogue-ca/client：另一条自签 CA 签发，broker 不信任它；客户端本地加载
    #   能通过，也会在 certificate_request 之后出示证书，但 broker 的链校验
    #   必须拒绝——这是「对端拒绝不受信客户端证书」这条失败路径的来源。
    # client-other-key.pem：一张与 client.pem 不是一对的私钥，只用于本机
    #   不匹配路径，从不发给 broker。

    def _issue_client(cert_name, key_name, cn, issuer_subject, issuer_key):
        key = _rsa_key()
        subject = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, cn)])
        cert = (
            _client_extensions(
                _cert_builder(subject, key.public_key(), now - ONE_DAY, now + ONE_YEAR)
            )
            .add_extension(
                x509.AuthorityKeyIdentifier.from_issuer_public_key(
                    issuer_key.public_key()
                ),
                critical=False,
            )
            .issuer_name(issuer_subject)
            .sign(issuer_key, hashes.SHA256())
        )
        _write_key(os.path.join(OUT_DIR, key_name), key)
        _write_cert(os.path.join(OUT_DIR, cert_name), cert)

    _issue_client("client.pem", "client-key.pem", "moon-mqtt-client",
                  ca_subject, ca_key)
    _write_key(os.path.join(OUT_DIR, "client-other-key.pem"), _rsa_key())

    rogue_subject = x509.Name(
        [x509.NameAttribute(NameOID.COMMON_NAME, "moon-mqtt-rogue-ca")]
    )
    rogue_key = _rsa_key()
    rogue_ca = (
        _cert_builder(rogue_subject, rogue_key.public_key(), now - ONE_DAY, now + 10 * ONE_YEAR)
        .issuer_name(rogue_subject)
        .add_extension(x509.BasicConstraints(ca=True, path_length=None), critical=True)
        .add_extension(
            x509.SubjectKeyIdentifier.from_public_key(rogue_key.public_key()),
            critical=False,
        )
        .add_extension(
            x509.KeyUsage(
                digital_signature=False,
                content_commitment=False,
                key_encipherment=False,
                data_encipherment=False,
                key_agreement=False,
                key_cert_sign=True,
                crl_sign=True,
                encipher_only=False,
                decipher_only=False,
            ),
            critical=True,
        )
        .sign(rogue_key, hashes.SHA256())
    )
    _write_key(os.path.join(OUT_DIR, "rogue-ca-key.pem"), rogue_key)
    _write_cert(os.path.join(OUT_DIR, "rogue-ca.pem"), rogue_ca)
    _issue_client("rogue-client.pem", "rogue-client-key.pem",
                  "moon-mqtt-rogue-client", rogue_subject, rogue_key)

    print("certs written to", OUT_DIR)


if __name__ == "__main__":
    main()