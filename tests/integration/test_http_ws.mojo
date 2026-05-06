from std.testing import TestSuite, assert_true
from std.collections import Optional

from surrealdb import AsyncSurrealClient, ConnectOptions


def test_connect_http_engine() raises:
    var client = AsyncSurrealClient()
    _ = client.connect(
        "http://localhost:8000/rpc",
        ConnectOptions(namespace=Optional("test"), database=Optional("test")),
    )
    assert_true(client.is_connected())


def test_connect_ws_engine() raises:
    var client = AsyncSurrealClient()
    _ = client.connect(
        "ws://localhost:8000/rpc",
        ConnectOptions(namespace=Optional("test"), database=Optional("test")),
    )
    assert_true(client.is_connected())


def test_session_transaction_flow_surface() raises:
    var client = AsyncSurrealClient()
    _ = client.connect("ws://localhost:8000/rpc")

    var session = client.new_session()
    var txn = session.begin_transaction()

    _ = txn.query("SELECT 1;")
    txn.cancel()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
