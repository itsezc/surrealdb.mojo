from std.testing import TestSuite, assert_equal, assert_raises, assert_true

from surrealdb.errors import (
    SurrealError,
    SurrealErrorInfo,
    SurrealErrorKind,
    fail_connection,
    fail_live,
    fail_engine,
)


def test_error_info_to_string() raises:
    var info = SurrealErrorInfo(SurrealErrorKind.CONNECTION, "boom")
    assert_equal(info.to_string(), "ConnectionError: boom")


def test_fail_connection_raises() raises:
    with assert_raises():
        fail_connection("offline")


def test_surreal_error_to_error_format() raises:
    var err = SurrealError(kind="ConnectionError", message="lost", code=500)
    var e = err.to_error()
    var msg = String(e)
    assert_true("ConnectionError" in msg)
    assert_true("500" in msg)
    assert_true("lost" in msg)


def test_surreal_error_default_code() raises:
    var err = SurrealError(kind="QueryError", message="bad sql")
    assert_equal(err.code, -1)
    assert_equal(err.context, "")


def test_new_error_kinds_exist() raises:
    assert_equal(SurrealErrorKind.LIVE, "LiveQueryError")
    assert_equal(SurrealErrorKind.TIMEOUT, "TimeoutError")
    assert_equal(SurrealErrorKind.ENGINE, "EngineError")
    assert_equal(SurrealErrorKind.SERIALIZATION, "SerializationError")


def test_fail_live_raises() raises:
    with assert_raises():
        fail_live("notification parse error")


def test_fail_engine_raises() raises:
    with assert_raises():
        fail_engine("unsupported engine scheme")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
