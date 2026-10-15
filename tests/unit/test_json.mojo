from std.testing import TestSuite, assert_equal, assert_raises, assert_true
from std.collections import List, Optional

from surrealdb.json import JsonCodec
from surrealdb.json.value import decode_json_value
from surrealdb.types import RpcRequest


fn _as_string(buf: List[UInt8]) -> String:
    var copy = buf.copy()
    return String(unsafe_from_utf8=Span(copy))


def test_encode_string_literal():
    var codec = JsonCodec()
    var out = codec.encode_text("hello")
    assert_equal(_as_string(out), '"hello"')


def test_encode_string_escapes_special_chars():
    var codec = JsonCodec()
    var out = codec.encode_text('a"b\n')
    assert_equal(_as_string(out), '"a\\"b\\n"')


def test_encode_int():
    var codec = JsonCodec()
    var out = codec.encode_int(-42)
    assert_equal(_as_string(out), "-42")


def test_encode_bool():
    var codec = JsonCodec()
    assert_equal(_as_string(codec.encode_bool(True)), "true")
    assert_equal(_as_string(codec.encode_bool(False)), "false")


def test_encode_null():
    var codec = JsonCodec()
    assert_equal(_as_string(codec.encode_null()), "null")


def test_encode_empty_object():
    var codec = JsonCodec()
    assert_equal(_as_string(codec.encode_empty_object()), "{}")


def test_encode_rpc_request_no_params():
    var codec = JsonCodec()
    var req = RpcRequest(id="1", method="ping")
    var out = codec.encode_rpc_request(req)
    assert_equal(_as_string(out), '{"id":"1","method":"ping"}')


def test_encode_rpc_request_with_params():
    var codec = JsonCodec()
    var params = List[List[UInt8]]()
    params.append(codec.encode_text("SELECT 1;"))
    params.append(codec.encode_empty_object())
    var req = RpcRequest(id="42", method="query", params=Optional(params^))
    var out = codec.encode_rpc_request(req)
    assert_equal(_as_string(out), '{"id":"42","method":"query","params":["SELECT 1;",{}]}')


def test_encode_rpc_request_with_session_and_txn():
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


def test_decode_response_ok():
    var codec = JsonCodec()
    var raw = String('{"id":"7","result":[{"x":1}]}')
    var payload = List[UInt8]()
    for b in raw.as_bytes():
        payload.append(b)
    var resp = codec.decode_rpc_response(payload)
    assert_true(resp.is_ok())
    assert_equal(resp.id.value(), "7")
    assert_equal(resp.result.value(), "[{ x: 1 }]")
    assert_equal(resp.value()[0]["x"].as_int(), 1)


def test_decode_response_error():
    var codec = JsonCodec()
    var raw = String('{"id":"1","error":{"code":-32000,"message":"bad request"}}')
    var payload = List[UInt8]()
    for b in raw.as_bytes():
        payload.append(b)
    var resp = codec.decode_rpc_response(payload)
    assert_true(not resp.is_ok())
    assert_equal(resp.error_code().value(), -32000)
    assert_equal(resp.error_message().value(), "bad request")


def _decode(text: String) -> String:
    return decode_json_value(List[UInt8](text.as_bytes())).as_string()


def test_decode_rejects_malformed_json():
    """Malformed input was normalised into a different value."""
    # Numbers follow the JSON grammar.
    for bad in ['01', '1+2', '1.', '-', '1e', '.5', '+1', '--1']:
        with assert_raises(contains="JSON"):
            _ = decode_json_value(List[UInt8](String(bad).as_bytes()))
    assert_equal(decode_json_value(List[UInt8](String("-0.5e+3").as_bytes())).as_float(), -500.0)
    assert_equal(decode_json_value(List[UInt8](String("0").as_bytes())).as_int(), 0)
    # Raw control characters must be escaped.
    with assert_raises(contains="control character"):
        _ = _decode('"a\nb"')
    assert_equal(_decode('"a\\nb"'), "a\nb")
    # A high surrogate must be followed by a low one, and a low one can't
    # stand alone.
    with assert_raises(contains="surrogate"):
        _ = _decode('"\\uD800\\u0000"')
    with assert_raises(contains="surrogate"):
        _ = _decode('"\\uDC00"')
    assert_equal(_decode('"\\uD83D\\uDE00"'), "😀")


def main():
    TestSuite.discover_tests[__functions_in_module()]().run()
