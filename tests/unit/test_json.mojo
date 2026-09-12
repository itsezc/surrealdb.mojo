from std.testing import TestSuite, assert_equal, assert_true
from std.collections import List, Optional

from surrealdb.json import JsonCodec
from surrealdb.types import RpcRequest


def _as_string(buf: List[UInt8]) -> String:
    var copy = buf.copy()
    return String(unsafe_from_utf8=Span(copy))


def test_encode_string_literal() raises:
    var codec = JsonCodec()
    var out = codec.encode_text("hello")
    assert_equal(_as_string(out), '"hello"')


def test_encode_string_escapes_special_chars() raises:
    var codec = JsonCodec()
    var out = codec.encode_text('a"b\n')
    assert_equal(_as_string(out), '"a\\"b\\n"')


def test_encode_int() raises:
    var codec = JsonCodec()
    var out = codec.encode_int(-42)
    assert_equal(_as_string(out), "-42")


def test_encode_bool() raises:
    var codec = JsonCodec()
    assert_equal(_as_string(codec.encode_bool(True)), "true")
    assert_equal(_as_string(codec.encode_bool(False)), "false")


def test_encode_null() raises:
    var codec = JsonCodec()
    assert_equal(_as_string(codec.encode_null()), "null")


def test_encode_empty_object() raises:
    var codec = JsonCodec()
    assert_equal(_as_string(codec.encode_empty_object()), "{}")


def test_encode_rpc_request_no_params() raises:
    var codec = JsonCodec()
    var req = RpcRequest(id="1", method="ping")
    var out = codec.encode_rpc_request(req)
    assert_equal(_as_string(out), '{"id":"1","method":"ping"}')


def test_encode_rpc_request_with_params() raises:
    var codec = JsonCodec()
    var params = List[List[UInt8]]()
    params.append(codec.encode_text("SELECT 1;"))
    params.append(codec.encode_empty_object())
    var req = RpcRequest(id="42", method="query", params=Optional(params^))
    var out = codec.encode_rpc_request(req)
    assert_equal(_as_string(out), '{"id":"42","method":"query","params":["SELECT 1;",{}]}')


def test_encode_rpc_request_with_session_and_txn() raises:
    var codec = JsonCodec()
    var req = RpcRequest(
        id="3",
        method="commit",
        session=Optional(String("sess-1")),
        txn=Optional(String("txn-9")),
    )
    var out = codec.encode_rpc_request(req)
    assert_equal(
        _as_string(out),
        '{"id":"3","method":"commit","session":"sess-1","txn":"txn-9"}',
    )


def test_decode_response_ok() raises:
    var codec = JsonCodec()
    var raw = String('{"id":"7","result":[{"x":1}]}')
    var payload = List[UInt8]()
    for b in raw.as_bytes():
        payload.append(b)
    var resp = codec.decode_rpc_response(payload)
    assert_true(resp.is_ok())
    assert_equal(resp.id.value(), "7")
    assert_equal(resp.result.value(), "[{\"x\":1}]")


def test_decode_response_error() raises:
    var codec = JsonCodec()
    var raw = String('{"id":"1","error":{"code":-32000,"message":"bad request"}}')
    var payload = List[UInt8]()
    for b in raw.as_bytes():
        payload.append(b)
    var resp = codec.decode_rpc_response(payload)
    assert_true(not resp.is_ok())
    assert_equal(resp.error_code().value(), -32000)
    assert_equal(resp.error_message().value(), "bad request")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
