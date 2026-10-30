from std.testing import TestSuite, assert_equal, assert_raises, assert_true
from std.collections import List, Optional

from surrealdb.client.core import AsyncSurrealClient
from surrealdb.rpc import RequestBuilder
from surrealdb.cbor import CborCodec, decode_value
from surrealdb.value import Duration, Value, ValueKind


def test_request_ids_increment():
    var builder = RequestBuilder()
    var one = builder.new_id()
    var two = builder.new_id()
    assert_equal(one, "1")
    assert_equal(two, "2")


def test_begin_commit_cancel_shapes():
    var builder = RequestBuilder()
    var begin = builder.begin(session=Optional("session-1"))
    assert_equal(begin.method, "begin")
    assert_true(begin.session)

    var commit = builder.commit("txn-1", session=Optional("session-1"))
    assert_equal(commit.method, "commit")
    assert_true(commit.has_params)
    # params[0] is now List[UInt8] encoding the text "txn-1"
    assert_true(len(commit.params) == 1)
    assert_true(len(commit.params[0]) > 0)

    var cancel = builder.cancel("txn-2")
    assert_equal(cancel.method, "cancel")
    assert_true(len(cancel.params) == 1)


def test_let_var_shape():
    var builder = RequestBuilder()
    var codec = CborCodec()
    var value_cbor = codec.encode_text("hello")
    var req = builder.let_var("myvar", value_cbor^)
    assert_equal(req.method, "let")
    assert_true(req.has_params)
    assert_equal(len(req.params), 2)


def test_run_fn_shape():
    var builder = RequestBuilder()
    var codec = CborCodec()
    var args = List[List[UInt8]]()
    args.append(codec.encode_text("HELLO"))
    var req = builder.run_fn("string::lowercase", args^)
    assert_equal(req.method, "run")
    assert_true(req.has_params)
    # params = [fn_name, null, args_array]
    assert_equal(len(req.params), 3)


def test_signin_shape():
    var builder = RequestBuilder()
    var codec = CborCodec()
    var creds = codec.encode_text("root")
    var req = builder.signin(creds^)
    assert_equal(req.method, "signin")
    assert_true(req.has_params)
    assert_equal(len(req.params), 1)


def test_live_query_shape():
    var builder = RequestBuilder()
    var req = builder.live_query("person")
    assert_equal(req.method, "live")
    assert_true(req.has_params)
    # params = [table, diff_flag]
    assert_equal(len(req.params), 2)


def test_query_vars_are_encoded_as_a_cbor_map():
    """Bindings used to be sent as CBOR text, which the server rejects with
    "Expected vars to be object"."""
    var builder = RequestBuilder()
    var vars = Value.object()
    vars.put("name", String("Tobie"))
    vars.put("age", 30)
    var req = builder.query("RETURN $name;", vars)
    assert_equal(len(req.params), 2)
    var decoded = decode_value(req.params[1])
    assert_equal(decoded.kind, ValueKind.OBJECT)
    assert_equal(decoded["name"].as_string(), "Tobie")
    assert_equal(decoded["age"].as_int(), 30)


def test_query_json_bindings_are_encoded_as_a_cbor_map():
    var builder = RequestBuilder()
    var req = builder.query("RETURN $x;", '{"x": 5, "s": "it\'s"}')
    var decoded = decode_value(req.params[1])
    assert_equal(decoded["x"].as_int(), 5)
    assert_equal(decoded["s"].as_string(), "it's")
    # The default is an empty object, not text.
    var empty = decode_value(builder.query("RETURN 1;").params[1])
    assert_equal(empty.kind, ValueKind.OBJECT)
    assert_equal(len(empty), 0)


def test_query_json_format_bindings():
    var builder = RequestBuilder(format="json")
    var vars = Value.object()
    vars.put("x", 5)
    var req = builder.query("RETURN $x;", vars)
    assert_equal(String(unsafe_from_utf8=Span(req.params[1])), '{"x":5}')
    # Typed values would arrive as strings over JSON, so they are refused.
    var typed = Value.object()
    typed.put("d", Value(Duration(90, 0)))
    with assert_raises(contains="CBOR"):
        _ = builder.query("RETURN $d;", typed)
    # JSON writes NONE as null, which the server reads as NULL.
    var none = Value.object()
    none.put("n", Value.none())
    with assert_raises(contains="CBOR"):
        _ = builder.query("RETURN $n;", none)
    var null = Value.object()
    null.put("n", Value.null())
    _ = builder.query("RETURN $n;", null)


def test_query_rejects_bad_bindings():
    var builder = RequestBuilder()
    with assert_raises(contains="not valid JSON"):
        _ = builder.query("RETURN $x;", "{x: 5")
    # Numbers must follow the JSON grammar.
    for bad in ['{"x":01}', '{"x":1.}', '{"x":-}', '{"x":1e}', '{"x":.5}', '{"x":+1}']:
        with assert_raises(contains="not valid JSON"):
            _ = builder.query("RETURN $x;", bad)
    var ok = builder.query("RETURN $x;", '{"x":-0.5e+3}')
    assert_true(len(ok.params) == 2)
    # A raw newline inside a JSON string is not valid JSON.
    with assert_raises(contains="not valid JSON"):
        _ = builder.query("RETURN $x;", '{"x":"a\nb"}')
    with assert_raises(contains="must be a JSON object"):
        _ = builder.query("RETURN $x;", "[1]")
    with assert_raises(contains="must be an object"):
        _ = builder.query("RETURN $x;", Value.array())


def test_variables_need_a_connection_and_plain_json():
    var client = AsyncSurrealClient()
    # Closed: the value would be dropped by the next connect().
    with assert_raises(contains="not connected"):
        client.set_int("n", 1)
    with assert_raises(contains="not connected"):
        client.unset("n")
    # Over JSON, a typed value is refused as it is for query variables.
    client._s[].format = "json"
    with assert_raises(contains="CBOR"):
        client.set("d", Value(Duration(90, 0)))
    with assert_raises(contains="CBOR"):
        client.set("n", Value.none())


def main():
    TestSuite.discover_tests[__functions_in_module()]().run()
