from std.testing import TestSuite, assert_equal, assert_true
from std.collections import List, Optional

from surrealdb.rpc import RequestBuilder
from surrealdb.cbor import CborCodec


def test_request_ids_increment() raises:
    var builder = RequestBuilder()
    var one = builder.new_id()
    var two = builder.new_id()
    assert_equal(one, "1")
    assert_equal(two, "2")


def test_begin_commit_cancel_shapes() raises:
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


def test_let_var_shape() raises:
    var builder = RequestBuilder()
    var codec = CborCodec()
    var value_cbor = codec.encode_text("hello")
    var req = builder.let_var("myvar", value_cbor^)
    assert_equal(req.method, "let")
    assert_true(req.has_params)
    assert_equal(len(req.params), 2)


def test_run_fn_shape() raises:
    var builder = RequestBuilder()
    var codec = CborCodec()
    var args = List[List[UInt8]]()
    args.append(codec.encode_text("HELLO"))
    var req = builder.run_fn("string::lowercase", args^)
    assert_equal(req.method, "run")
    assert_true(req.has_params)
    # params = [fn_name, null, args_array]
    assert_equal(len(req.params), 3)


def test_signin_shape() raises:
    var builder = RequestBuilder()
    var codec = CborCodec()
    var creds = codec.encode_text("root")
    var req = builder.signin(creds^)
    assert_equal(req.method, "signin")
    assert_true(req.has_params)
    assert_equal(len(req.params), 1)


def test_live_query_shape() raises:
    var builder = RequestBuilder()
    var req = builder.live_query("person")
    assert_equal(req.method, "live")
    assert_true(req.has_params)
    # params = [table, diff_flag]
    assert_equal(len(req.params), 2)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
