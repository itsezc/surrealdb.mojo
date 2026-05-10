from std.testing import TestSuite, assert_equal, assert_true
from std.collections import List, Optional

from surrealdb.cbor import CborCodec
from surrealdb.types import RpcRequest


def test_encode_rpc_request_minimal():
    var codec = CborCodec()
    var req = RpcRequest(id="1", method="version")
    var bytes = codec.encode_rpc_request(req)

    # map(2) => 0xA2
    assert_true(len(bytes) > 0)
    assert_equal(bytes[0], UInt8(0xA2))


def test_encode_rpc_request_with_params_session_txn():
    var codec = CborCodec()
    var params = List[List[UInt8]]()
    params.append(codec.encode_text("SELECT 1"))
    params.append(codec.encode_text("{}"))

    var req = RpcRequest(
        id="7",
        method="query",
        params=params^,
        session=Optional("session-1"),
        txn=Optional("txn-1"),
    )

    var bytes = codec.encode_rpc_request(req)

    # map(5) => 0xA5
    assert_true(len(bytes) > 0)
    assert_equal(bytes[0], UInt8(0xA5))


def test_encode_text_helper():
    var codec = CborCodec()
    var encoded = codec.encode_text("hi")
    # CBOR text string of length 2: 0x62 0x68 0x69
    assert_equal(len(encoded), 3)
    assert_equal(encoded[0], UInt8(0x62))
    assert_equal(encoded[1], UInt8(0x68))
    assert_equal(encoded[2], UInt8(0x69))


def test_encode_int_helper():
    var codec = CborCodec()
    # CBOR positive int 42 > 23 uses the 1-byte extended form: 0x18 0x2A
    var pos = codec.encode_int(42)
    assert_equal(len(pos), 2)
    assert_equal(pos[0], UInt8(0x18))
    assert_equal(pos[1], UInt8(42))

    # Small positive int 5 fits in the type byte: major type 0, ai=5 => 0x05
    var small = codec.encode_int(5)
    assert_equal(len(small), 1)
    assert_equal(small[0], UInt8(0x05))

    var neg = codec.encode_int(-1)
    # CBOR negative int -1 = major type 1 with value 0 => 0x20
    assert_equal(len(neg), 1)
    assert_equal(neg[0], UInt8(0x20))


def test_encode_bool_helper():
    var codec = CborCodec()
    var t = codec.encode_bool(True)
    assert_equal(t[0], UInt8(0xF5))
    var f = codec.encode_bool(False)
    assert_equal(f[0], UInt8(0xF4))


def test_encode_null_helper():
    var codec = CborCodec()
    var n = codec.encode_null()
    assert_equal(n[0], UInt8(0xF6))


def main():
    TestSuite.discover_tests[__functions_in_module()]().run()
