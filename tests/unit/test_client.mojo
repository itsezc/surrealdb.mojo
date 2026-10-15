from std.testing import TestSuite, assert_false, assert_true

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


def main():
    TestSuite.discover_tests[__functions_in_module()]().run()
