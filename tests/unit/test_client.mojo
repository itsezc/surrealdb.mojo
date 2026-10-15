from std.testing import TestSuite, assert_false, assert_true

from surrealdb.transport.websocket import WebSocketTransport
from surrealdb import AsyncSurrealClient, SurrealClient, Uuid


def test_copies_share_one_connection():
    """Handles used to copy the client by value, so each copy had its own
    connection state."""
    var a = AsyncSurrealClient()
    # HTTP connects lazily, so no server is needed here.
    _ = a.connect("http://127.0.0.1:9/rpc")
    var b = a.copy()
    assert_true(b.is_connected())
    b.close()
    assert_false(a.is_connected())


def test_handles_share_the_client():
    var client = AsyncSurrealClient()
    _ = client.connect("http://127.0.0.1:9/rpc")
    var txn = client.begin_transaction()
    client.close()
    assert_false(txn.client.is_connected())


def test_sync_client_handles_share_the_client():
    var client = SurrealClient()
    _ = client.connect("http://127.0.0.1:9/rpc")
    var txn = client.begin_transaction()
    client.close()
    assert_false(txn.inner.client.is_connected())


def test_session_ids_are_random_uuids():
    """Session ids were "session-<n>", which the server rejects."""
    var a = Uuid.v4()
    var b = Uuid.v4()
    assert_true(a.value != b.value)
    assert_true(len(a.value) == 36)
    assert_true(a.value[14:15] == "4")  # version nibble
    _ = a.to_bytes()  # parses as a UUID



def test_json_error_is_a_top_level_key():
    """A JSON notification whose record has an `error` field was taken for
    the in-flight request's error response."""
    var ws = WebSocketTransport("ws://127.0.0.1:9/rpc", format="json")
    var notification = String(
        '{"result":{"id":"01890a5d-ac96-774b-bcce-b302099a8057","action":"CREATE",'
        + '"record":"t:a","result":{"error":"x"}}}'
    )
    assert_true(ws._queue_if_notification(List[UInt8](notification.as_bytes())))
    var error = String('{"error":{"code":-32000,"message":"boom"}}')
    assert_false(ws._queue_if_notification(List[UInt8](error.as_bytes())))


def main():
    TestSuite.discover_tests[__functions_in_module()]().run()
