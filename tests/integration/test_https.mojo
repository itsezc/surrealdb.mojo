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


def test_https_engine_builds() raises:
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


def test_https_health_roundtrip() raises:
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


def test_https_query_returns_ok() raises:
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


def test_wss_signin_and_query() raises:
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


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
