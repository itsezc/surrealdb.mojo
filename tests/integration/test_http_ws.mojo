from std.testing import TestSuite, assert_true, assert_false
from std.collections import Optional, List
from std.os import getenv

from surrealdb import (
    AsyncSurrealClient,
    CborCodec,
    CborValueDecoder,
    CborValueEncoder,
    ConnectOptions,
    DecodedValue,
    Duration,
    RpcFormat,
    Uuid,
)


# Integration tests assume a SurrealDB instance is listening on
# $SURREAL_HOST (default localhost:8000), over both http:// and ws://.
#
# Both transports are exercised: HTTP via Basic auth (stateless), WS via
# the `signin` RPC followed by `use("test","test")` (stateful session).


def _host() -> String:
    return getenv("SURREAL_HOST", "localhost:8000")


def _http_url() -> String:
    return "http://" + _host() + "/rpc"


def _ws_url() -> String:
    return "ws://" + _host() + "/rpc"


def _root_creds() -> List[UInt8]:
    var codec = CborCodec()
    var pairs = List[Tuple[String, List[UInt8]]]()
    pairs.append(Tuple(String("user"), codec.encode_text("root")))
    pairs.append(Tuple(String("pass"), codec.encode_text("root")))
    return codec.encode_map(pairs)


def test_http_engine_builds():
    var client = AsyncSurrealClient()
    _ = client.connect(
        _http_url(),
        ConnectOptions(namespace=Optional(String("test")), database=Optional(String("test"))),
    )
    assert_true(client.is_connected())


def test_http_query_returns_ok():
    var client = AsyncSurrealClient()
    _ = client.connect(
        _http_url(),
        ConnectOptions(
            namespace=Optional(String("test")),
            database=Optional(String("test")),
            access_token=Optional(String("Basic cm9vdDpyb290")),
        ),
    )
    var resp = client.query("RETURN 1 + 1;")
    assert_true(resp.is_ok())


def test_http_query_returns_ok_json():
    var client = AsyncSurrealClient()
    _ = client.connect(
        _http_url(),
        ConnectOptions(
            namespace=Optional(String("test")),
            database=Optional(String("test")),
            access_token=Optional(String("Basic cm9vdDpyb290")),
            format=RpcFormat.JSON,
        ),
    )
    var resp = client.query("RETURN 1 + 1;")
    assert_true(resp.is_ok())


def test_http_close_resets_state():
    var client = AsyncSurrealClient()
    _ = client.connect(_http_url())
    assert_true(client.is_connected())
    client.close()
    assert_false(client.is_connected())


# ---------- WebSocket ----------


def test_ws_signin_and_query():
    var client = AsyncSurrealClient()
    _ = client.connect(
        _ws_url(),
        ConnectOptions(
            namespace=Optional(String("test")),
            database=Optional(String("test")),
        ),
    )
    var auth = client.signin(_root_creds())
    assert_true(auth.is_ok())
    client.use("test", "test")

    var resp = client.query("RETURN 1 + 1;")
    assert_true(resp.is_ok())


def _ws_client_root() -> AsyncSurrealClient:
    var client = AsyncSurrealClient()
    _ = client.connect(
        _ws_url(),
        ConnectOptions(
            namespace=Optional(String("test")),
            database=Optional(String("test")),
        ),
    )
    _ = client.signin(_root_creds())
    client.use("test", "test")
    # Make sure NS/DB exist. SurrealDB lazy-creates them on first write,
    # but the test relies on them surviving between stateless connections.
    _ = client.query("DEFINE NAMESPACE IF NOT EXISTS test; DEFINE DATABASE IF NOT EXISTS test;")
    return client^


def _http_client_root() -> AsyncSurrealClient:
    var client = AsyncSurrealClient()
    _ = client.connect(
        _http_url(),
        ConnectOptions(
            namespace=Optional(String("test")),
            database=Optional(String("test")),
            access_token=Optional(String("Basic cm9vdDpyb290")),
        ),
    )
    _ = client.query("DEFINE NAMESPACE IF NOT EXISTS test; DEFINE DATABASE IF NOT EXISTS test;")
    return client^


def test_ws_transaction_commit_persists():
    """Handle buffers two CREATEs; commit() flushes them in one
    multi-statement query. Rows are visible on a fresh connection."""
    var client = _ws_client_root()
    _ = client.query("REMOVE TABLE person;")

    var txn = client.begin_transaction()
    _ = txn.query("CREATE person:alice SET age = 30;")
    _ = txn.query("CREATE person:bob   SET age = 31;")
    var commit_resp = txn.commit()
    assert_true(commit_resp.is_ok())

    var reader = _ws_client_root()
    var sel = reader.query("SELECT * FROM person;")
    assert_true(sel.is_ok())
    var raw = sel.result.value() if sel.result else String("")
    assert_true(raw.find("person:alice") >= 0)
    assert_true(raw.find("person:bob") >= 0)


def test_ws_transaction_cancel_rolls_back():
    """cancel() drops the buffered statements before they're sent, so a
    later SELECT must not see the row."""
    var client = _ws_client_root()
    _ = client.query("REMOVE TABLE widget;")

    var txn = client.begin_transaction()
    _ = txn.query("CREATE widget:gizmo SET color = 'red';")
    txn.cancel()

    var reader = _ws_client_root()
    var sel = reader.query("SELECT * FROM widget;")
    assert_true(sel.is_ok())
    var raw = sel.result.value() if sel.result else String("")
    assert_true(raw.find("widget:gizmo") < 0)


def test_http_transaction_via_handle():
    """Same handle, HTTP transport. The buffered statements flush as one
    `transaction_multi` call when commit() runs."""
    var client = _http_client_root()
    _ = client.query("REMOVE TABLE car;")

    var txn = client.begin_transaction()
    _ = txn.query("CREATE car:a SET wheels = 4;")
    _ = txn.query("CREATE car:b SET wheels = 4;")
    var commit_resp = txn.commit()
    assert_true(commit_resp.is_ok())

    var reader = _http_client_root()
    var sel = reader.query("SELECT * FROM car;")
    assert_true(sel.is_ok())
    var raw = sel.result.value() if sel.result else String("")
    assert_true(raw.find("car:a") >= 0)
    assert_true(raw.find("car:b") >= 0)


def test_http_transaction_multi_commit_persists():
    """`transaction_multi` is the imperative one-shot form: wraps the
    supplied statements in BEGIN/COMMIT and sends them as one query."""
    var client = _http_client_root()
    _ = client.query("REMOVE TABLE truck;")
    var stmts = List[String]()
    stmts.append("CREATE truck:a SET wheels = 6;")
    stmts.append("CREATE truck:b SET wheels = 6;")
    var resp = client.transaction_multi(stmts)
    assert_true(resp.is_ok())

    var reader = _http_client_root()
    var sel = reader.query("SELECT * FROM truck;")
    assert_true(sel.is_ok())
    var raw = sel.result.value() if sel.result else String("")
    assert_true(raw.find("truck:a") >= 0)
    assert_true(raw.find("truck:b") >= 0)


def test_http_transaction_inline_cancel_rolls_back():
    """A hand-written `BEGIN; ... ; CANCEL;` batch commits nothing."""
    var client = _http_client_root()
    _ = client.query("REMOVE TABLE bolt;")
    var resp = client.query(
        "BEGIN TRANSACTION;"
        " CREATE bolt:x SET size = 8;"
        " CANCEL TRANSACTION;"
    )
    assert_true(resp.is_ok())

    var reader = _http_client_root()
    var sel = reader.query("SELECT * FROM bolt;")
    assert_true(sel.is_ok())
    var raw = sel.result.value() if sel.result else String("")
    assert_true(raw.find("bolt:x") < 0)


# ---------- Wire types ----------


def _first_result(resp_raw: List[UInt8]) -> DecodedValue:
    """`query` returns [{result, status, time}, ...]; pull the first `result`."""
    var decoder = CborValueDecoder()
    var top = decoder.decode(resp_raw)
    assert_true(top.kind == "array" and len(top.array_items) > 0)
    var stmt = top.array_items[0].copy()
    assert_true(stmt.kind == "map")
    for i in range(0, len(stmt.array_items), 2):
        if stmt.array_items[i].text_val == "result":
            return stmt.array_items[i + 1].copy()
    raise Error("statement has no result")


def test_ws_duration_round_trip():
    """Durations are sent as tag 14 [secs, nanos], which the server reads
    back as the same duration, and decoded from the server's tag 14."""
    var client = _ws_client_root()
    var enc = CborValueEncoder()
    client.set("d", enc.encode_duration(Duration(5401, 500_000_000)))
    var check = client.query("RETURN $d == 1h30m1s500ms;")
    assert_true(_first_result(check.result_raw).bool_val)

    var decoder = CborValueDecoder()
    var echoed = decoder.to_duration(_first_result(client.query("RETURN $d;").result_raw))
    assert_true(echoed.seconds == 5401 and echoed.nanos == 500_000_000)

    var zero = decoder.to_duration(_first_result(client.query("RETURN 0ns;").result_raw))
    assert_true(zero.seconds == 0 and zero.nanos == 0)


def test_ws_uuid_round_trip():
    """The server sends UUIDs as tag 37 bytes; they decode to the canonical
    string and re-encode to a value the server sees as equal."""
    var client = _ws_client_root()
    var text = String("0189f5d8-2a3c-7c0e-9b1d-3f6a5e4c2b1a")
    var decoder = CborValueDecoder()
    var u = decoder.to_uuid(_first_result(client.query("RETURN u'" + text + "';").result_raw))
    assert_true(u.value == text)

    client.set("u", CborValueEncoder().encode_uuid(u))
    var check = client.query("RETURN type::is_uuid($u) AND $u == u'" + text + "';")
    assert_true(_first_result(check.result_raw).bool_val)


def main():
    TestSuite.discover_tests[__functions_in_module()]().run()
