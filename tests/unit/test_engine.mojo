from std.testing import TestSuite, assert_equal, assert_true, assert_false

from surrealdb.transport import ActiveEngine, EngineCapabilities, EngineType
from surrealdb.transport.engine_trait import EngineCapabilities


def test_engine_capabilities_http() raises:
    var caps = EngineCapabilities.http()
    assert_false(caps.live_queries)
    assert_false(caps.sessions)
    assert_false(caps.transactions)
    assert_true(caps.refresh_tokens)
    assert_true(caps.api_rpc)
    assert_false(caps.tls)


def test_engine_capabilities_websocket() raises:
    var caps = EngineCapabilities.websocket()
    assert_true(caps.live_queries)
    assert_true(caps.sessions)
    assert_true(caps.transactions)
    assert_true(caps.refresh_tokens)
    assert_true(caps.api_rpc)


def test_engine_capabilities_default() raises:
    var caps = EngineCapabilities()
    assert_false(caps.live_queries)
    assert_false(caps.sessions)
    assert_false(caps.transactions)
    assert_true(caps.refresh_tokens)
    assert_true(caps.api_rpc)
    assert_false(caps.tls)


def test_engine_type_constants() raises:
    assert_equal(EngineType.HTTP, "http")
    assert_equal(EngineType.WEBSOCKET, "ws")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
