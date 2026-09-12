from std.testing import TestSuite, assert_equal, assert_true, assert_false
from std.collections import Optional

from surrealdb.events import EventLog, SurrealEvent, SurrealEventKind


def test_event_kind_constants() raises:
    assert_equal(SurrealEventKind.CONNECT, "connect")
    assert_equal(SurrealEventKind.DISCONNECT, "disconnect")
    assert_equal(SurrealEventKind.ERROR, "error")
    assert_equal(SurrealEventKind.AUTH_CHANGE, "auth")
    assert_equal(SurrealEventKind.NS_DB_CHANGE, "using")


def test_event_to_string_no_detail() raises:
    var ev = SurrealEvent(kind=SurrealEventKind.CONNECT)
    assert_equal(ev.to_string(), "connect")


def test_event_to_string_with_detail() raises:
    var ev = SurrealEvent(kind=SurrealEventKind.NS_DB_CHANGE, detail=Optional("ns/db"))
    assert_equal(ev.to_string(), "using: ns/db")


def test_event_log_push_and_drain() raises:
    var log = EventLog()
    assert_true(log.is_empty())

    log.push_kind(SurrealEventKind.CONNECT)
    log.push_kind(SurrealEventKind.NS_DB_CHANGE, Optional("test/test"))
    assert_equal(log.len(), 2)

    var events = log.drain()
    assert_equal(len(events), 2)
    assert_equal(events[0].kind, SurrealEventKind.CONNECT)
    assert_equal(events[1].kind, SurrealEventKind.NS_DB_CHANGE)

    # After drain, log should be empty
    assert_true(log.is_empty())


def test_event_log_drain_empty() raises:
    var log = EventLog()
    var events = log.drain()
    assert_equal(len(events), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
