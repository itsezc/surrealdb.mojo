from std.testing import TestSuite, assert_true, assert_false
from std.collections import Optional, List
from std.os import getenv

from surrealdb import (
    AsyncSurrealClient,
    CborCodec,
    CborValueEncoder,
    ConnectOptions,
    DateTime,
    Duration,
    LiveAction,
    LiveNotification,
    RecordId,
    RpcFormat,
    SurrealClient,
    Table,
    Uuid,
    Value,
    ValueKind,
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


def test_ws_duration_round_trip():
    """Durations are sent as tag 14 [secs, nanos], which the server reads
    back as the same duration, and decoded from the server's tag 14."""
    var client = _ws_client_root()
    var enc = CborValueEncoder()
    client.set("d", enc.encode_duration(Duration(5401, 500_000_000)))
    var check = client.query("RETURN $d == 1h30m1s500ms;")
    assert_true(check.take(0).as_bool())

    var echoed = client.query("RETURN $d;").take(0).as_duration()
    assert_true(echoed.seconds == 5401 and echoed.nanos == 500_000_000)

    var zero = client.query("RETURN 0ns;").take(0).as_duration()
    assert_true(zero.seconds == 0 and zero.nanos == 0)


def test_ws_uuid_round_trip():
    """The server sends UUIDs as tag 37 bytes; they decode to the canonical
    string and re-encode to a value the server sees as equal."""
    var client = _ws_client_root()
    var text = String("0189f5d8-2a3c-7c0e-9b1d-3f6a5e4c2b1a")
    var u = client.query("RETURN u'" + text + "';").take(0).as_uuid()
    assert_true(u.value == text)

    client.set("u", CborValueEncoder().encode_uuid(u))
    var check = client.query("RETURN type::is_uuid($u) AND $u == u'" + text + "';")
    assert_true(check.take(0).as_bool())


# ---------- Value model ----------

comptime _TYPES_QUERY = """RETURN {
    int: 42, float: 1.5f, dec: 1.25dec, str: 'it\\'s', bool: true,
    dur: 1h30m, dt: d'2024-02-29T12:00:00.5Z',
    uuid: u'0189f5d8-2a3c-7c0e-9b1d-3f6a5e4c2b1a',
    rid: person:tobie, num_rid: person:42, arr: [1, 'two'],
    none: NONE, null: NULL, point: (1.5, 2.5), range: 1..=5,
    nested: { a: { b: [0.25] } }
};"""


def _check_types(v: Value):
    assert_true(v["int"].as_int() == 42)
    assert_true(v["float"].as_float() == 1.5)
    assert_true(v["dec"].as_decimal().value == "1.25")
    assert_true(v["str"].as_string() == "it's")
    assert_true(v["bool"].as_bool())
    assert_true(v["dur"].as_duration().seconds == 5400)
    var dt = v["dt"].as_datetime()
    assert_true(dt.seconds == 1709208000 and dt.nanos == 500_000_000)
    assert_true(v["uuid"].as_uuid().value == "0189f5d8-2a3c-7c0e-9b1d-3f6a5e4c2b1a")
    assert_true(v["rid"].as_record_id().to_string() == "person:tobie")
    assert_true(v["num_rid"].record_key().as_int() == 42)
    assert_true(v["arr"][1].as_string() == "two")
    assert_true(v["null"].is_null())
    assert_true(v["point"].geometry_type() == "Point")
    assert_true(v["range"].kind == ValueKind.RANGE)
    assert_true(v["nested"]["a"]["b"][0].as_float() == 0.25)


def test_ws_value_model():
    var client = _ws_client_root()
    var resp = client.query(_TYPES_QUERY)
    _check_types(resp.take(0))
    # The text form is SurrealQL: floats used to render as <float64> and
    # UUIDs as tag(37, <bytes len=16>).
    var text = resp.result.value()
    assert_true(text.find("float: 1.5f") >= 0)
    assert_true(text.find("u'0189f5d8-2a3c-7c0e-9b1d-3f6a5e4c2b1a'") >= 0)
    assert_true(text.find("<float") < 0 and text.find("tag(") < 0)


def test_http_value_model():
    var client = _http_client_root()
    _check_types(client.query(_TYPES_QUERY).take(0))


def test_query_error_statement_raises():
    var client = _http_client_root()
    var resp = client.query("RETURN 1; THROW 'boom';")
    assert_true(resp.take(0).as_int() == 1)
    var raised = False
    try:
        _ = resp.take(1)
    except e:
        raised = String(e).find("boom") >= 0
    assert_true(raised)


# ---------- cbor.2 ----------


def _sized_vars() -> Value:
    var vars = Value.object()
    vars.put("a", Value.sized_int(ValueKind.U8, 200))
    vars.put("b", Value.sized_float(ValueKind.F32, 1.5))
    vars.put("c", Value.u64(UInt64.MAX))
    return vars^


def _check_sized_numbers(mut client: AsyncSurrealClient):
    var wire = client.wire_format()
    assert_true(wire == "cbor.2" or wire == "cbor")
    var out = client.query("RETURN [$a, $b, $c];", _sized_vars()).take(0)
    assert_true(out[0].as_int() == 200)
    assert_true(out[1].as_float() == 1.5)
    if wire == "cbor":
        # A server before 4.0: the SDK sent them widened, the u64 as a
        # decimal.
        assert_true(out[2].as_decimal().value == "18446744073709551615")
        print("    skipped the cbor.2 checks: the server answered in plain cbor")
        return
    # cbor.2 keeps each kind both ways.
    assert_true(out[0].kind == ValueKind.U8)
    assert_true(out[1].kind == ValueKind.F32)
    assert_true(out[2].kind == ValueKind.U64 and out[2].as_u64() == UInt64.MAX)
    var lit = client.query("RETURN [-128i8, 65504f16, 0.1f32, t:[5u8, 1.5f32]];").take(0)
    assert_true(lit[0].kind == ValueKind.I8 and lit[0].as_int() == -128)
    assert_true(lit[1].kind == ValueKind.F16 and lit[1].as_float() == 65504.0)
    assert_true(lit[2].kind == ValueKind.F32 and lit[2].as_float() == 0.10000000149011612)
    assert_true(lit[3].record_key()[0].kind == ValueKind.U8)


def test_http_sized_numbers():
    var client = _http_client_root()
    _check_sized_numbers(client)


def test_ws_sized_numbers():
    var client = _ws_client_root()
    _check_sized_numbers(client)


def test_wire_format_agrees_across_transports():
    var http = _http_client_root()
    var ws = _ws_client_root()
    assert_true(http.wire_format() == ws.wire_format())
    var json = AsyncSurrealClient()
    _ = json.connect(_http_url(), ConnectOptions(format=RpcFormat.JSON))
    assert_true(json.wire_format() == "json")


# ---------- Bindings ----------


def _vars() -> Value:
    var vars = Value.object()
    vars.put("name", String("O'Reilly; DROP TABLE person; --"))
    vars.put("n", 41)
    vars.put("d", Duration(90, 0))
    return vars^


def _check_bindings(mut client: AsyncSurrealClient):
    var resp = client.query("RETURN [$name, $n + 1, $d];", _vars())
    var out = resp.take(0)
    assert_true(out[0].as_string() == "O'Reilly; DROP TABLE person; --")
    assert_true(out[1].as_int() == 42)
    assert_true(out[2].as_duration().seconds == 90)
    # Bindings given as JSON text are sent as an object too.
    var legacy = client.query("RETURN $x * 2;", '{"x": 21}')
    assert_true(legacy.take(0).as_int() == 42)


def test_ws_query_bindings():
    var client = _ws_client_root()
    _check_bindings(client)


def test_http_query_bindings():
    var client = _http_client_root()
    _check_bindings(client)


def test_http_query_bindings_json_format():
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
    var vars = Value.object()
    vars.put("x", 21)
    vars.put("s", String("a\"b"))
    var out = client.query("RETURN [$x * 2, $s];", vars).take(0)
    assert_true(out[0].as_int() == 42)
    assert_true(out[1].as_string() == "a\"b")


def test_ws_transaction_bindings():
    var client = _ws_client_root()
    _ = client.query("REMOVE TABLE gadget;")
    var txn = client.begin_transaction()
    var a = Value.object()
    a.put("ga", String("first"))
    var b = Value.object()
    b.put("gb", String("second"))
    _ = txn.query("CREATE gadget:a SET label = $ga;", a)
    _ = txn.query("CREATE gadget:b SET label = $gb;", b)
    assert_true(txn.commit().is_ok())
    var rows = client.query("SELECT VALUE label FROM gadget ORDER BY label;").take(0)
    assert_true(len(rows) == 2 and rows[0].as_string() == "first")


# ---------- CRUD ----------


def _check_crud(mut client: AsyncSurrealClient, table: String):
    _ = client.query("REMOVE TABLE IF EXISTS " + table + "; DEFINE TABLE " + table + ";")

    # Typed targets and data.
    var tobie = Value.object()
    tobie.put("name", String("Tobie"))
    tobie.put("age", 30)
    var created = client.create(RecordId(table, "tobie"), tobie).take(0)
    assert_true(created[0]["name"].as_string() == "Tobie")

    var merge = Value.object()
    merge.put("age", 31)
    _ = client.merge(RecordId(table, "tobie"), merge).take(0)
    var patch = Value.array()
    var op = Value.object()
    op.put("op", String("replace"))
    op.put("path", String("/name"))
    op.put("value", String("T"))
    patch.append(op)
    _ = client.patch(RecordId(table, "tobie"), patch).take(0)
    var row = client.select(RecordId(table, "tobie")).take(0)[0]
    assert_true(row["age"].as_int() == 31 and row["name"].as_string() == "T")

    var many = Value.array()
    var a = Value.object()
    a.put("id", 1)
    var b = Value.object()
    b.put("id", 2)
    many.append(a)
    many.append(b)
    assert_true(len(client.insert(table, many).take(0)) == 2)
    _ = client.upsert(RecordId(table, "u"), Value.object()).take(0)
    assert_true(len(client.select(Table(table)).take(0)) == 4)

    # Text targets and JSON data. A plain string is a table name, so a record
    # is given as a typed target; `table + ":1"` would be a table of that name.
    var one = Value.record_id(table, Value.integer(1))
    var n_one = Value.object()
    n_one.put("n", 1)
    _ = client.update(one, n_one).take(0)
    assert_true(client.select(one).take(0)[0]["n"].as_int() == 1)
    _ = client.delete(one).take(0)
    assert_true(len(client.select(Table(table)).take(0)) == 3)

    # A colon in a text target is part of the table name: not parsed as a key,
    # and escaped, so it cannot inject.
    var evil_name = table + ":x; REMOVE TABLE " + table + "; --"
    var evil = client.create(evil_name, '{"v": 1}').take(0)
    assert_true(evil[0]["id"].record_table() == evil_name)
    # Injection through the data: stored verbatim, not run.
    var data = Value.object()
    data.put("v", String("'}; REMOVE TABLE ") + table + String("; --"))
    _ = client.create(RecordId(table, "quoted"), data).take(0)
    var quoted = client.select(RecordId(table, "quoted")).take(0)[0]
    assert_true(quoted["v"].as_string() == "'}; REMOVE TABLE " + table + "; --")
    # Data that is not JSON is refused before anything is sent.
    var refused = False
    try:
        _ = client.create(table, "{}; REMOVE TABLE " + table)
    except:
        refused = True
    assert_true(refused)
    # The table survived.
    assert_true(len(client.select(Table(table)).take(0)) == 4)


def test_ws_crud_is_escaped_and_bound():
    var client = _ws_client_root()
    _check_crud(client, "crud_ws")


def test_http_crud_is_escaped_and_bound():
    var client = _http_client_root()
    _check_crud(client, "crud_http")


def test_ws_insert_relation():
    var client = _ws_client_root()
    _ = client.query("REMOVE TABLE IF EXISTS likes; DEFINE TABLE likes TYPE RELATION;")
    var edge = Value.object()
    edge.put("in", RecordId("person", "a"))
    edge.put("out", RecordId("person", "b"))
    var out = client.insert_relation("likes", edge).take(0)
    assert_true(out[0]["in"].as_record_id().to_string() == "person:a")


# ---------- api() ----------


def _check_api(mut client: AsyncSurrealClient):
    _ = client.query(
        "DEFINE API OVERWRITE '/echo/:name' FOR get, post THEN {"
        " RETURN { status: 201, headers: { 'x-test': 'yes' },"
        " body: { name: $request.params.name, got: $request.body, q: $request.query } }; };"
    ).take(0)
    var body = Value.object()
    body.put("a", 1)
    var query = Value.object()
    query.put("k", String("v"))
    var res = client.api("/echo/tobie", method="POST", body=body, query=query)
    assert_true(res["status"].as_int() == 201)
    assert_true(res["headers"]["x-test"].as_string() == "yes")
    assert_true(res["body"]["name"].as_string() == "tobie")
    assert_true(res["body"]["got"]["a"].as_int() == 1)
    assert_true(res["body"]["q"]["k"].as_string() == "v")
    # No matching endpoint is a 404 response, not an error.
    assert_true(client.api("/missing")["status"].as_int() == 404)


def test_ws_api_invoke():
    var client = _ws_client_root()
    _check_api(client)


def test_http_api_invoke():
    var client = _http_client_root()
    _check_api(client)


# ---------- Connection state ----------


def _raises(mut client: AsyncSurrealClient, sql: String) -> Bool:
    try:
        _ = client.query(sql).take(0)
    except:
        return True
    return False


def test_http_auth_and_use_stick():
    """HTTP is stateless: the engine used to be built once at connect, so
    signin, authenticate, use and invalidate had no effect on later
    requests."""
    var setup = _http_client_root()
    _ = setup.query("DEFINE NAMESPACE IF NOT EXISTS other; USE NS other; DEFINE DATABASE IF NOT EXISTS db2;")
    var client = AsyncSurrealClient()
    _ = client.connect(
        _http_url(),
        ConnectOptions(namespace=Optional(String("test")), database=Optional(String("test"))),
    )
    # Anonymous: root-only statements fail.
    assert_true(_raises(client, "INFO FOR ROOT;"))

    var auth = client.signin(_root_creds())
    assert_true(auth.is_ok())
    var token = auth.value().as_string()
    assert_true(not _raises(client, "INFO FOR ROOT;"))

    client.use("other", "db2")
    var where_am_i = client.query("RETURN [session::ns(), session::db()];").take(0)
    assert_true(where_am_i[0].as_string() == "other" and where_am_i[1].as_string() == "db2")

    client.invalidate()
    assert_true(_raises(client, "INFO FOR ROOT;"))

    client.authenticate(token)
    assert_true(not _raises(client, "INFO FOR ROOT;"))

    # A rejected token raises and leaves the working one in place.
    var rejected = False
    try:
        client.authenticate("not-a-token")
    except:
        rejected = True
    assert_true(rejected)
    assert_true(not _raises(client, "INFO FOR ROOT;"))


def test_http_scope_follows_signin_and_failed_use():
    """A database user's signin didn't move the HTTP scope to its
    database, and a rejected `use` kept sending the rejected scope."""
    var root = _http_client_root()
    _ = root.query("DEFINE DATABASE IF NOT EXISTS other;").take(0)
    root.use("test", "other")
    _ = root.query("DEFINE USER OVERWRITE scoped ON DATABASE PASSWORD 'pw' ROLES EDITOR;").take(0)

    var client = AsyncSurrealClient()
    _ = client.connect(
        _http_url(),
        ConnectOptions(namespace=Optional(String("test")), database=Optional(String("test"))),
    )
    var codec = CborCodec()
    var pairs = List[Tuple[String, List[UInt8]]]()
    pairs.append(Tuple(String("NS"), codec.encode_text("test")))
    pairs.append(Tuple(String("DB"), codec.encode_text("other")))
    pairs.append(Tuple(String("user"), codec.encode_text("scoped")))
    pairs.append(Tuple(String("pass"), codec.encode_text("pw")))
    assert_true(client.signin(codec.encode_map(pairs)).is_ok())
    assert_true(client.query("RETURN session::db();").take(0).as_string() == "other")
    # A database user can't move to another database; the scope that
    # works is kept.
    var raised = False
    try:
        client.use("test", "test")
    except:
        raised = True
    assert_true(raised)
    assert_true(client.query("RETURN session::db();").take(0).as_string() == "other")


def test_http_variables_stick():
    var client = _http_client_root()
    client.set("greeting", Value(String("hello")))
    client.set_int("n", 41)
    var vars = Value.object()
    vars.put("n", 1)  # a query's own variable wins
    var out = client.query("RETURN [$greeting, $n];", vars).take(0)
    assert_true(out[0].as_string() == "hello" and out[1].as_int() == 1)
    assert_true(client.query("RETURN $n + 1;").take(0).as_int() == 42)
    client.unset("greeting")
    assert_true(client.query("RETURN $greeting;").take(0).is_none())
    # Variables don't outlive the connection they were set on.
    client.set_int("left_over", 1)
    client.close()
    _ = client.connect(
        _http_url(),
        ConnectOptions(
            namespace=Optional(String("test")),
            database=Optional(String("test")),
            access_token=Optional(String("Basic cm9vdDpyb290")),
        ),
    )
    assert_true(client.query("RETURN $left_over;").take(0).is_none())


def test_ws_connect_options_apply():
    """ConnectOptions' namespace, database and token were ignored on WS."""
    var root = _ws_client_root()
    var token = root.signin(_root_creds()).value().as_string()
    var client = AsyncSurrealClient()
    _ = client.connect(
        _ws_url(),
        ConnectOptions(
            namespace=Optional(String("test")),
            database=Optional(String("test")),
            access_token=Optional(token),
        ),
    )
    assert_true(not _raises(client, "INFO FOR ROOT;"))
    var ns = client.query("RETURN session::ns();").take(0)
    assert_true(ns.as_string() == "test")

    # A namespace on its own is applied too.
    var ns_only = AsyncSurrealClient()
    _ = ns_only.connect(
        _ws_url(),
        ConnectOptions(namespace=Optional(String("test")), access_token=Optional(token)),
    )
    var scope = ns_only.query("RETURN [session::ns(), session::db()];").take(0)
    assert_true(scope[0].as_string() == "test")
    assert_true(scope[1].is_nullish())

    # The documented "Bearer <jwt>" form works too.
    var bearer = AsyncSurrealClient()
    _ = bearer.connect(_ws_url(), ConnectOptions(access_token=Optional("Bearer " + token)))
    assert_true(not _raises(bearer, "INFO FOR ROOT;"))
    # Basic credentials can't be sent over WebSocket; say so.
    var basic = AsyncSurrealClient()
    var raised = False
    try:
        _ = basic.connect(_ws_url(), ConnectOptions(access_token=Optional(String("Basic cm9vdDpyb290"))))
    except e:
        raised = String(e).find("signin") >= 0
    assert_true(raised)
    assert_true(not basic.is_connected())
    # A token the server rejects leaves the client closed, too.
    var bad = AsyncSurrealClient()
    raised = False
    try:
        _ = bad.connect(_ws_url(), ConnectOptions(access_token=Optional(String("not-a-jwt"))))
    except:
        raised = True
    assert_true(raised)
    assert_true(not bad.is_connected())


# ---------- Shared client state ----------


def test_http_handle_sees_later_signin():
    """A transaction handle made before signin used to keep its own copy of
    the (empty) token, so its commit ran anonymously."""
    var client = AsyncSurrealClient()
    _ = client.connect(
        _http_url(),
        ConnectOptions(namespace=Optional(String("test")), database=Optional(String("test"))),
    )
    var txn = client.begin_transaction()
    _ = txn.query("INFO FOR ROOT;")
    assert_true(client.signin(_root_creds()).is_ok())
    var resp = txn.commit()
    _ = resp.take(1)  # statement 0 is BEGIN; raises if INFO FOR ROOT failed


def test_ws_session_handle_shares_connection():
    var client = _ws_client_root()
    var token = client.signin(_root_creds()).value().as_string()
    var session = client.new_session()
    # A new session starts unauthenticated, with no namespace.
    session.authenticate(token)
    session.use("test", "test")
    _ = session.query("RETURN 1;").take(0)
    # The parent and the handle keep working over the same socket.
    assert_true(client.query("RETURN 2;").take(0).as_int() == 2)
    assert_true(session.query("RETURN 3;").take(0).as_int() == 3)
    client.close()
    var raised = False
    try:
        _ = session.query("RETURN 4;")
    except:
        raised = True
    assert_true(raised)


def _next(mut client: AsyncSurrealClient, query_id: String) -> LiveNotification:
    var got = client.next_notification(5000, Optional(query_id))
    if not got:
        raise Error("no notification within 5s")
    return got.value().copy()


def test_ws_live_query_notifications():
    """The live id came back as garbage, notifications had an empty query
    id and nothing read the socket between requests."""
    var client = _ws_client_root()
    _ = client.signin(_root_creds())
    client.use("test", "test")
    _ = client.query("DEFINE TABLE OVERWRITE live_cbor SCHEMALESS; DELETE live_cbor;")
    var id = client.live_query("live_cbor")
    assert_true(Uuid(id).to_bytes().__len__() == 16)

    _ = client.query("CREATE live_cbor:a SET n = 1;").take(0)
    # Arrives while another request waits for its response; it is queued.
    assert_true(client.query("RETURN 7;").take(0).as_int() == 7)
    _ = client.query("UPDATE live_cbor:a SET n = 2;")
    _ = client.query("DELETE live_cbor:a;")

    var created = _next(client, id)
    assert_true(created.query_id == id)
    assert_true(created.action == LiveAction.CREATE)
    assert_true(created.record.as_record_id().to_string() == "live_cbor:a")
    assert_true(created.result["n"].as_int() == 1)
    var updated = _next(client, id)
    assert_true(updated.action == LiveAction.UPDATE)
    assert_true(updated.result["n"].as_int() == 2)
    var deleted = _next(client, id)
    assert_true(deleted.action == LiveAction.DELETE)

    # Nothing else is pending: a short wait times out.
    assert_false(client.next_notification(200, Optional(id)).__bool__())

    client.kill(id)
    _ = client.query("CREATE live_cbor:b;")
    var after = client.poll_notifications()
    for n in after:
        assert_true(n.query_id != id or n.is_killed())
    client.close()


def test_ws_live_query_json():
    var client = AsyncSurrealClient()
    _ = client.connect(
        _ws_url(),
        ConnectOptions(
            namespace=Optional(String("test")),
            database=Optional(String("test")),
            format=RpcFormat.JSON,
        ),
    )
    # signin takes credentials already encoded in the wire format.
    _ = client.signin(List[UInt8](String('{"user":"root","pass":"root"}').as_bytes()))
    client.use("test", "test")
    _ = client.query("DEFINE TABLE OVERWRITE live_json SCHEMALESS; DELETE live_json;")
    var id = client.live_query("live_json")
    assert_true(len(id) == 36)
    _ = client.query("CREATE live_json:a SET n = 1;").take(0)
    var created = _next(client, id)
    assert_true(created.query_id == id)
    assert_true(created.action == LiveAction.CREATE)
    assert_true(created.result["n"].as_int() == 1)
    client.kill(id)
    client.close()


def test_ws_live_query_in_session():
    var client = _ws_client_root()
    var token = client.signin(_root_creds()).value().as_string()
    var session = client.new_session()
    session.authenticate(token)
    session.use("test", "test")
    _ = session.query("DEFINE TABLE OVERWRITE live_session SCHEMALESS; DELETE live_session;")
    var id = session.live_query("live_session")
    _ = session.query("CREATE live_session:a;").take(0)
    var got = _next(client, id)
    assert_true(got.action == LiveAction.CREATE)
    assert_true(got.session == session.session_id.value())
    session.kill(id)
    client.close()


def test_http_live_query_unsupported():
    var client = AsyncSurrealClient()
    _ = client.connect(_http_url())
    var raised = False
    try:
        _ = client.next_notification(0)
    except:
        raised = True
    assert_true(raised)


def test_ws_sync_session_handle_authenticates():
    """The synchronous SessionHandle had no signin/authenticate, so a new
    session could never leave the anonymous scope."""
    var root = _ws_client_root()
    var token = root.signin(_root_creds()).value().as_string()
    var client = SurrealClient()
    _ = client.connect(_ws_url())
    var session = client.new_session()
    session.authenticate(token)
    session.use("test", "test")
    assert_true(session.query("RETURN session::ns();").take(0).as_string() == "test")
    _ = session.query("INFO FOR ROOT;").take(0)
    session.invalidate()
    var raised = False
    try:
        _ = session.query("INFO FOR ROOT;").take(0)
    except:
        raised = True
    assert_true(raised)
    client.close()


def main():
    TestSuite.discover_tests[__functions_in_module()]().run()
