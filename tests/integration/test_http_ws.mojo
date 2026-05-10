from std.testing import TestSuite, assert_true, assert_false, assert_raises
from std.collections import Optional

from surrealdb import AsyncSurrealClient, ConnectOptions, RpcFormat


# Integration tests assume a SurrealDB instance is listening on
# http://localhost:8000/rpc with user/pass root/root (the default for both
# `surreal start ... memory` and the docker-compose.integration.yml fixture).
#
# v1 HTTP transport is implemented on a libc-socket layer (see
# src/surrealdb/transport/_socket.mojo and _http_client.mojo). WebSocket
# is intentionally stubbed for v1.


def test_http_engine_builds():
    var client = AsyncSurrealClient()
    _ = client.connect(
        "http://localhost:8000/rpc",
        ConnectOptions(namespace=Optional(String("test")), database=Optional(String("test"))),
    )
    assert_true(client.is_connected())


def test_http_health_roundtrip():
    var client = AsyncSurrealClient()
    _ = client.connect(
        "http://localhost:8000/rpc",
        ConnectOptions(namespace=Optional(String("test")), database=Optional(String("test"))),
    )
    # The `version` RPC returns the server build string. Hitting it proves
    # request → wire → response → CBOR-decode all work end-to-end.
    var resp = client.version()
    assert_true(resp.is_ok())


def test_http_query_returns_ok():
    # Authenticate via HTTP Basic with the root credentials the test fixture
    # boots SurrealDB with. The client passes the value through verbatim when
    # it carries a known auth scheme prefix.
    var client = AsyncSurrealClient()
    _ = client.connect(
        "http://localhost:8000/rpc",
        ConnectOptions(
            namespace=Optional(String("test")),
            database=Optional(String("test")),
            access_token=Optional(String("Basic cm9vdDpyb290")),  # root:root
        ),
    )
    var resp = client.query("RETURN 1 + 1;")
    assert_true(resp.is_ok())


def test_close_resets_state():
    var client = AsyncSurrealClient()
    _ = client.connect("http://localhost:8000/rpc")
    assert_true(client.is_connected())
    client.close()
    assert_false(client.is_connected())


def test_http_query_returns_ok_json():
    # Same as `test_http_query_returns_ok` but talking JSON-RPC. The
    # transport sets `Content-Type: application/json` and the SDK uses
    # `JsonCodec` for both the request envelope and the response.
    var client = AsyncSurrealClient()
    _ = client.connect(
        "http://localhost:8000/rpc",
        ConnectOptions(
            namespace=Optional(String("test")),
            database=Optional(String("test")),
            access_token=Optional(String("Basic cm9vdDpyb290")),
            format=RpcFormat.JSON,
        ),
    )
    var resp = client.query("RETURN 1 + 1;")
    assert_true(resp.is_ok())


def test_ws_connect_raises_on_first_call():
    # The WS engine is a stub for v1 — every wire call raises. `connect()`
    # itself is lazy (only builds the engine record), so we trigger a call
    # to surface the documented error.
    var client = AsyncSurrealClient()
    _ = client.connect(
        "ws://localhost:8000/rpc",
        ConnectOptions(namespace=Optional(String("test")), database=Optional(String("test"))),
    )
    with assert_raises(contains="websocket transport is not available in v1"):
        _ = client.version()


def main():
    TestSuite.discover_tests[__functions_in_module()]().run()
