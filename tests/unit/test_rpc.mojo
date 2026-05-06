from std.testing import TestSuite, assert_equal, assert_true
from std.collections import Optional

from surrealdb.rpc import RequestBuilder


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
    assert_equal(commit.params[0], "txn-1")

    var cancel = builder.cancel("txn-2")
    assert_equal(cancel.method, "cancel")
    assert_equal(cancel.params[0], "txn-2")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
