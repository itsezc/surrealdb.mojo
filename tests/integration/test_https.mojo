from std.testing import TestSuite, assert_true
from std.collections import Optional, List

from surrealdb import AsyncSurrealClient, CborCodec, ConnectOptions


# HTTPS integration tests need a SurrealDB instance running on
# https://127.0.0.1:8443 with a self-signed certificate. The fixture
# script `scripts/run_integration_https.sh` boots one with a freshly
# generated cert.
#
# These tests are gated on the `-D HTTPS=1` build flag and require the
# binary to be linked against OpenSSL. They are run via
# `pixi run test-integration-https`.


def test_https_engine_builds():
    var client = AsyncSurrealClient()
    _ = client.connect(
        "https://localhost:8443/rpc",
        ConnectOptions(
            namespace=Optional(String("test")),
            database=Optional(String("test")),
            access_token=Optional(String("Basic cm9vdDpyb290")),
            tls_insecure=True,
        ),
    )
    assert_true(client.is_connected())


def test_https_health_roundtrip():
    var client = AsyncSurrealClient()
    _ = client.connect(
        "https://localhost:8443/rpc",
        ConnectOptions(
            namespace=Optional(String("test")),
            database=Optional(String("test")),
            access_token=Optional(String("Basic cm9vdDpyb290")),
            tls_insecure=True,
        ),
    )
    var resp = client.version()
    assert_true(resp.is_ok())


def test_https_query_returns_ok():
    var client = AsyncSurrealClient()
    _ = client.connect(
        "https://localhost:8443/rpc",
        ConnectOptions(
            namespace=Optional(String("test")),
            database=Optional(String("test")),
            access_token=Optional(String("Basic cm9vdDpyb290")),
            tls_insecure=True,
        ),
    )
    var resp = client.query("RETURN 1 + 1;")
    assert_true(resp.is_ok())


def test_wss_signin_and_query():
    """End-to-end wss:// flow: TLS handshake, WebSocket upgrade over TLS,
    signin via the WS session, and a basic query."""
    var client = AsyncSurrealClient()
    _ = client.connect(
        "wss://localhost:8443/rpc",
        ConnectOptions(
            namespace=Optional(String("test")),
            database=Optional(String("test")),
            tls_insecure=True,
        ),
    )
    var codec = CborCodec()
    var pairs = List[Tuple[String, List[UInt8]]]()
    pairs.append(Tuple(String("user"), codec.encode_text("root")))
    pairs.append(Tuple(String("pass"), codec.encode_text("root")))
    var auth = client.signin(codec.encode_map(pairs))
    assert_true(auth.is_ok())
    client.use("test", "test")

    var resp = client.query("RETURN 1 + 1;")
    assert_true(resp.is_ok())


def test_wss_live_query():
    """Notifications are read through TLS: OpenSSL can hold decrypted
    bytes that a poll on the socket doesn't see."""
    var client = AsyncSurrealClient()
    _ = client.connect(
        "wss://localhost:8443/rpc",
        ConnectOptions(tls_insecure=True),
    )
    var codec = CborCodec()
    var pairs = List[Tuple[String, List[UInt8]]]()
    pairs.append(Tuple(String("user"), codec.encode_text("root")))
    pairs.append(Tuple(String("pass"), codec.encode_text("root")))
    _ = client.signin(codec.encode_map(pairs))
    _ = client.query("DEFINE NAMESPACE IF NOT EXISTS test; USE NS test; DEFINE DATABASE IF NOT EXISTS test;")
    client.use("test", "test")
    _ = client.query("DEFINE TABLE OVERWRITE live_wss SCHEMALESS; DELETE live_wss;")
    var id = client.live_query("live_wss")
    var created = client.query("CREATE live_wss:a; CREATE live_wss:b;")
    _ = created.take(0)
    _ = created.take(1)
    var a = client.next_notification(5000, Optional(id))
    var b = client.next_notification(5000, Optional(id))
    assert_true(a.__bool__() and b.__bool__())
    # Notifications for one query's statements may arrive in either order.
    var ra = a.value().record.as_record_id().to_string()
    var rb = b.value().record.as_record_id().to_string()
    assert_true(
        (ra == "live_wss:a" and rb == "live_wss:b") or (ra == "live_wss:b" and rb == "live_wss:a")
    )
    client.kill(id)


def main():
    TestSuite.discover_tests[__functions_in_module()]().run()
