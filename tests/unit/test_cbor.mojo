from std.testing import TestSuite, assert_equal, assert_true
from std.collections import List, Optional

from surrealdb.cbor import CborCodec
from surrealdb.types import RpcRequest


def test_encode_rpc_request_minimal() raises:
    var codec = CborCodec()
    var req = RpcRequest(id="1", method="version")
    var bytes = codec.encode_rpc_request(req)

    # map(2) => 0xA2
    assert_true(len(bytes) > 0)
    assert_equal(bytes[0], UInt8(0xA2))


def test_encode_rpc_request_with_params_session_txn() raises:
    var codec = CborCodec()
    var params = List[String]()
    params.append("SELECT 1")
    params.append("{}")

    var req = RpcRequest(
        id="7",
        method="query",
        params=params,
        session=Optional("session-1"),
        txn=Optional("txn-1"),
    )

    var bytes = codec.encode_rpc_request(req)

    # map(5) => 0xA5
    assert_true(len(bytes) > 0)
    assert_equal(bytes[0], UInt8(0xA5))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
