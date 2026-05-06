from std.testing import TestSuite, assert_equal, assert_raises

from surrealdb.errors import SurrealErrorInfo, SurrealErrorKind, fail_connection


def test_error_info_to_string() raises:
    var info = SurrealErrorInfo(SurrealErrorKind.CONNECTION, "boom")
    assert_equal(info.to_string(), "ConnectionError: boom")


def test_fail_connection_raises() raises:
    with assert_raises():
        fail_connection("offline")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
