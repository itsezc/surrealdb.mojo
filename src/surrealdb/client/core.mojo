from std.collections import List, Optional
from memory import ArcPointer

from ..cbor import CborCodec
from ..json import JsonCodec
from ..errors import fail_connection, fail_live, fail_unsupported_feature
from ..query_builder import (
    CreateBuilder,
    DeleteBuilder,
    InsertBuilder,
    QueryBuilder,
    SelectBuilder,
    UpdateBuilder,
    UpsertBuilder,
    parse_json_data,
    parse_target,
    render_target,
)
from ..rpc import FeatureFlag, RequestBuilder, parse_bindings_json
from ..rpc.envelope import _check_plain_json
from ..types import ClientOptions, ConnectOptions, QueryResultChunk, RpcRequest, RpcResponse
from ..transport import ActiveEngine, EngineCapabilities, EngineType, HttpTransport, WebSocketTransport
from ..live.query import LiveNotification
from ..value.types import Uuid
from ..value.value import Value, ValueKind, escape_ident
from ..cbor.value_codec import decode_value
from ..json.value import decode_json_value


struct _ClientState(Movable):
    """Everything a client knows about its connection. Shared, through an
    ArcPointer, by every copy of the client and every handle it creates."""

    var endpoint: Optional[String]
    var connected: Bool

    var options: ClientOptions
    var request_builder: RequestBuilder
    # Both codecs live on the client; `format` picks which one runs.
    var cbor: CborCodec
    var json: JsonCodec
    var format: String
    # What the server agreed to: "cbor.2", "cbor" or "json"; empty until
    # asked (see AsyncSurrealClient.wire_format).
    var wire: String

    var namespace: Optional[String]
    var database: Optional[String]
    var access_token: Optional[String]
    var tls_insecure: Bool
    # Variables set with `set` on an HTTP connection. HTTP is stateless, so
    # they are kept here and sent with every query.
    var http_vars: Value

    var active_engine: Optional[ActiveEngine]

    def __init__(out self, options: Optional[ClientOptions]):
        self.endpoint = None
        self.connected = False

        if options:
            self.options = options.value().copy()
        else:
            self.options = ClientOptions()

        self.request_builder = RequestBuilder()
        self.cbor = CborCodec()
        self.json = JsonCodec()
        self.format = "cbor"
        self.wire = String("")

        self.namespace = None
        self.database = None
        self.access_token = None
        self.tls_insecure = False
        self.http_vars = Value.object()
        self.active_engine = None

struct AsyncSurrealClient(Copyable, Movable):
    """A connection to SurrealDB. Copies of a client, and the session and
    transaction handles it creates, share one connection and one state:
    signing in or switching namespace through any of them affects all."""

    var _s: ArcPointer[_ClientState]

    def __init__(out self, options: Optional[ClientOptions] = None):
        self._s = ArcPointer(_ClientState(options))

    def connect(
        mut self,
        endpoint: String,
        connect_options: Optional[ConnectOptions] = None,
    ) -> Bool:
        self._s[].endpoint = Optional(endpoint)

        if connect_options:
            var opts = connect_options.value().copy()
            self._s[].namespace = opts.namespace
            self._s[].database = opts.database
            self._s[].access_token = opts.access_token
            self._s[].tls_insecure = opts.tls_insecure
            self._s[].format = opts.format
            self._s[].request_builder = RequestBuilder(format=opts.format)

        self._s[].active_engine = Optional(self._build_engine(endpoint))
        self._s[].connected = True
        # Variables set on an earlier connection don't carry over.
        self._s[].http_vars = Value.object()
        self._s[].wire = String("")
        self._s[].cbor.cbor2 = False
        self._s[].request_builder.cbor.cbor2 = False
        # Agree on cbor.2 before any request is encoded. A server that isn't
        # reachable yet is asked again before the first request, which is
        # then sent as plain cbor (a subset of cbor.2).
        try:
            _ = self.wire_format()
        except:
            pass

        # A WebSocket connection holds its own state, so apply the options
        # now. HTTP sends them as headers on every request instead.
        # If any of it fails, close the socket so is_connected() is false and
        # a retry doesn't leave this one open.
        try:
            if not self._is_http():
                if self._s[].namespace or self._s[].database:
                    # A side that wasn't given is sent as NONE, which leaves it
                    # as it is, so a namespace alone still takes effect.
                    var ns = Value.none()
                    var db = Value.none()
                    if self._s[].namespace:
                        ns = Value(self._s[].namespace.value())
                    if self._s[].database:
                        db = Value(self._s[].database.value())
                    _check(self._send(self._s[].request_builder.use_values(ns, db)))
                if self._s[].access_token:
                    # The upgrade request carries no Authorization header, so
                    # the token is sent with `authenticate` instead.
                    var token = self._s[].access_token.value()
                    if token.startswith("Bearer "):
                        token = String(token[7 : len(token)])
                    elif _is_scheme_token(token):
                        fail_unsupported_feature(
                            "Basic and Digest credentials only work over HTTP;"
                            " over WebSocket use signin() or a token"
                        )
                    _check(self._send(self._s[].request_builder.authenticate(token)))
        except e:
            self.close()
            raise e^
        return True

    def close(mut self):
        if self._s[].active_engine:
            self._s[].active_engine.value().close()
        self._s[].connected = False

    def is_connected(self) -> Bool:
        return self._s[].connected

    def wire_format(mut self) -> String:
        """The format requests and replies use: "cbor.2" (SurrealDB 4.0,
        which carries sized numbers such as `5u8` and `1.5f32` as their
        own kinds), "cbor" (servers before 4.0, which widen them) or
        "json". With the CBOR format the SDK offers cbor.2 and falls back
        to cbor. Asks the server the first time, over HTTP with a
        `version` request."""
        if len(self._s[].wire) == 0:
            if not self._s[].connected or not self._s[].active_engine:
                fail_connection("client is not connected")
            var wire = self._s[].active_engine.value().wire_format()
            var cbor2 = wire == "cbor.2"
            self._s[].cbor.cbor2 = cbor2
            self._s[].request_builder.cbor.cbor2 = cbor2
            self._s[].wire = wire
        return self._s[].wire

    def capabilities(self) -> EngineCapabilities:
        if self._s[].active_engine:
            return self._s[].active_engine.value().capabilities()
        return EngineCapabilities()

    def is_feature_supported(self, feature: String) -> Bool:
        var caps = self.capabilities()
        if feature == FeatureFlag.LIVE:
            return caps.live_queries
        if feature == FeatureFlag.SESSIONS:
            return caps.sessions
        if feature == FeatureFlag.TRANSACTIONS:
            return caps.transactions
        if feature == FeatureFlag.REFRESH_TOKENS:
            return caps.refresh_tokens
        if feature == FeatureFlag.API:
            return caps.api_rpc
        return False

    def health(mut self):
        _ = self._send(self._s[].request_builder.health())

    def version(mut self) -> RpcResponse:
        return self._send(self._s[].request_builder.version())

    def use(
        mut self,
        namespace: String,
        database: String,
        session: Optional[String] = None,
    ):
        var req = self._s[].request_builder.use_ns_db(namespace, database, session=session)
        var previous_ns = self._s[].namespace
        var previous_db = self._s[].database
        if not session:
            # Set first, so an HTTP request already carries the new headers.
            self._s[].namespace = Optional(namespace)
            self._s[].database = Optional(database)
        try:
            _check(self._send(req))
        except e:
            # A rejected scope isn't kept for later requests.
            if not session:
                self._s[].namespace = previous_ns
                self._s[].database = previous_db
            raise e^

    def query(
        mut self,
        query: String,
        vars: Value,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        """Runs `query` with each field of the object `vars` bound as
        `$field`. Prefer this to building SurrealQL from strings."""
        if self._is_http() and len(self._s[].http_vars) > 0 and vars.is_object():
            # Variables from `set`, overridden by this query's own.
            var merged = self._s[].http_vars.copy()
            for key in vars.keys():
                merged.put(key, vars[key])
            return self._send(self._s[].request_builder.query(query, merged, session=session, txn=txn))
        var req = self._s[].request_builder.query(query, vars, session=session, txn=txn)
        return self._send(req)

    def query(
        mut self,
        query: String,
        bindings_json: String = "{}",
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        """As above, with the bindings given as a JSON object."""
        return self.query(query, parse_bindings_json(bindings_json), session=session, txn=txn)

    def new_query(self, table: String) -> QueryBuilder:
        return QueryBuilder(table)

    def select_builder(self, target: String) -> SelectBuilder:
        return SelectBuilder(target)

    def create_builder(self, target: String) -> CreateBuilder:
        return CreateBuilder(target)

    def update_builder(self, target: String) -> UpdateBuilder:
        return UpdateBuilder(target)

    def upsert_builder(self, target: String) -> UpsertBuilder:
        return UpsertBuilder(target)

    def delete_builder(self, target: String) -> DeleteBuilder:
        return DeleteBuilder(target)

    def insert_builder(self, table: String) -> InsertBuilder:
        return InsertBuilder(table)

    def query_builder(
        mut self,
        builder: QueryBuilder,
        bindings_json: String = "{}",
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self.query(builder.build(), bindings_json, session=session, txn=txn)

    def query_select(
        mut self,
        builder: SelectBuilder,
        bindings_json: String = "{}",
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self.query(builder.build(), bindings_json, session=session, txn=txn)

    def query_chunk(
        mut self,
        query: String,
        bindings_json: String = "{}",
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> QueryResultChunk:
        var res = self.query(query, bindings_json, session=session, txn=txn)
        return QueryResultChunk(0, "OK", res.result_raw.copy())

    # --- CRUD ---
    #
    # Compiled to SurrealQL. The target is escaped (see `parse_target` for
    # how a text target is read; pass a `Table` or `RecordId` to be
    # explicit) and the data is bound as `$data`, never spliced into the
    # query. Data given as text must be JSON.

    def select(
        mut self,
        target: Value,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self._crud("SELECT * FROM " + render_target(target), None, session, txn)

    def select(
        mut self,
        thing: String,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self.select(parse_target(thing), session=session, txn=txn)

    def create(
        mut self,
        target: Value,
        content: Value,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self._crud("CREATE " + render_target(target) + " CONTENT $data", Optional(content.copy()), session, txn)

    def create(
        mut self,
        thing: String,
        content_json: String,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self.create(parse_target(thing), parse_json_data(content_json), session=session, txn=txn)

    def update(
        mut self,
        target: Value,
        content: Value,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self._crud("UPDATE " + render_target(target) + " CONTENT $data", Optional(content.copy()), session, txn)

    def update(
        mut self,
        thing: String,
        content_json: String,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self.update(parse_target(thing), parse_json_data(content_json), session=session, txn=txn)

    def upsert(
        mut self,
        target: Value,
        content: Value,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self._crud("UPSERT " + render_target(target) + " CONTENT $data", Optional(content.copy()), session, txn)

    def upsert(
        mut self,
        thing: String,
        content_json: String,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self.upsert(parse_target(thing), parse_json_data(content_json), session=session, txn=txn)

    def merge(
        mut self,
        target: Value,
        data: Value,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self._crud("UPDATE " + render_target(target) + " MERGE $data", Optional(data.copy()), session, txn)

    def merge(
        mut self,
        thing: String,
        data_json: String,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self.merge(parse_target(thing), parse_json_data(data_json), session=session, txn=txn)

    def patch(
        mut self,
        target: Value,
        patches: Value,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        """Applies an array of JSON Patch operations."""
        return self._crud("UPDATE " + render_target(target) + " PATCH $data", Optional(patches.copy()), session, txn)

    def patch(
        mut self,
        thing: String,
        patch_json: String,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self.patch(parse_target(thing), parse_json_data(patch_json), session=session, txn=txn)

    def delete(
        mut self,
        target: Value,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self._crud("DELETE " + render_target(target), None, session, txn)

    def delete(
        mut self,
        thing: String,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self.delete(parse_target(thing), session=session, txn=txn)

    def insert(
        mut self,
        table: String,
        data: Value,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        """Inserts one record (an object) or many (an array) into `table`."""
        return self._crud("INSERT INTO " + escape_ident(table) + " $data", Optional(data.copy()), session, txn)

    def insert(
        mut self,
        table: String,
        data_json: String,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self.insert(table, parse_json_data(data_json), session=session, txn=txn)

    def insert_relation(
        mut self,
        table: String,
        data: Value,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self._crud("INSERT RELATION INTO " + escape_ident(table) + " $data", Optional(data.copy()), session, txn)

    def insert_relation(
        mut self,
        table: String,
        data_json: String,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self.insert_relation(table, parse_json_data(data_json), session=session, txn=txn)

    def _crud(
        mut self,
        statement: String,
        data: Optional[Value],
        session: Optional[String],
        txn: Optional[String],
    ) -> RpcResponse:
        var vars = Value.object()
        if data:
            vars.put("data", data.value())
        return self.query(statement + ";", vars, session=session, txn=txn)

    # --- Session variables ---

    def set(
        mut self,
        name: String,
        var value_cbor: List[UInt8],
        session: Optional[String] = None,
    ):
        """Sets `$name` for later queries. `value_cbor` is the value encoded
        in the client's wire format."""
        if not self._s[].connected:
            fail_connection("client is not connected")
        if self._is_http():
            var value: Value
            if self._s[].format == "json":
                value = decode_json_value(value_cbor)
            else:
                value = decode_value(value_cbor, self._s[].cbor.cbor2)
            self._s[].http_vars.put(name, value)
            return
        _check(self._send(self._s[].request_builder.let_var(name, value_cbor^, session=session)))

    def set(
        mut self,
        name: String,
        value: Value,
        session: Optional[String] = None,
    ):
        """Sets `$name` for later queries."""
        if self._s[].format == "json":
            # As for query variables: a typed value would change type.
            _check_plain_json(value)
        self.set(name, self._s[].request_builder.value(value), session=session)

    def set_string(
        mut self,
        name: String,
        value: String,
        session: Optional[String] = None,
    ):
        self.set(name, Value.string(value), session=session)

    def set_int(
        mut self,
        name: String,
        value: Int,
        session: Optional[String] = None,
    ):
        self.set(name, Value.integer(value), session=session)

    def set_bool(
        mut self,
        name: String,
        value: Bool,
        session: Optional[String] = None,
    ):
        self.set(name, Value.boolean(value), session=session)

    def unset(
        mut self,
        name: String,
        session: Optional[String] = None,
    ):
        if not self._s[].connected:
            fail_connection("client is not connected")
        if self._is_http():
            _ = self._s[].http_vars.remove(name)
            return
        _check(self._send(self._s[].request_builder.unset_var(name, session=session)))

    # --- Function invocation ---

    def call(
        mut self,
        fn_name: String,
        var args: List[List[UInt8]],
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self._send(self._s[].request_builder.run_fn(fn_name, args^, session=session, txn=txn))

    # --- Auth methods ---

    def signin(
        mut self,
        var credentials_cbor: List[UInt8],
        session: Optional[String] = None,
    ) -> RpcResponse:
        var scope = self._scope_of(credentials_cbor)
        var resp = self._send(self._s[].request_builder.signin(credentials_cbor^, session=session))
        if resp.is_ok() and not session:
            var token = _token_of(resp.result_value)
            if token:
                self._s[].access_token = token
            self._take_scope(scope)
        return resp^

    def signup(
        mut self,
        var credentials_cbor: List[UInt8],
        session: Optional[String] = None,
    ) -> RpcResponse:
        var scope = self._scope_of(credentials_cbor)
        var resp = self._send(self._s[].request_builder.signup(credentials_cbor^, session=session))
        if resp.is_ok() and not session:
            var token = _token_of(resp.result_value)
            if token:
                self._s[].access_token = token
            self._take_scope(scope)
        return resp^

    def _scope_of(self, credentials: List[UInt8]) -> Optional[Tuple[Optional[String], Optional[String]]]:
        """The namespace and database named by signin or signup
        credentials (`NS`/`ns`, `DB`/`db`), if they name a namespace."""
        var creds: Value
        try:
            if self._s[].format == "json":
                creds = decode_json_value(credentials)
            else:
                creds = decode_value(credentials, self._s[].cbor.cbor2)
        except:
            return None
        if not creds.is_object():
            return None
        var ns = Optional[String](None)
        var db = Optional[String](None)
        for key in ["NS", "ns"]:
            var v = creds.get(key)
            if not ns and v and v.value().is_string():
                ns = Optional(v.value().as_string())
        for key in ["DB", "db"]:
            var v = creds.get(key)
            if not db and v and v.value().is_string():
                db = Optional(v.value().as_string())
        if not ns:
            return None
        return Optional(Tuple(ns, db))

    def _take_scope(mut self, scope: Optional[Tuple[Optional[String], Optional[String]]]):
        """A namespace or database user is signed in to the scope its
        credentials name, so later HTTP requests carry that scope."""
        if scope:
            self._s[].namespace = scope.value()[0]
            self._s[].database = scope.value()[1]

    def authenticate(
        mut self,
        token: String,
        session: Optional[String] = None,
    ):
        """Authenticates with `token`. Raises, and keeps the previous
        token, if the server rejects it."""
        var previous = self._s[].access_token
        if not session:
            self._s[].access_token = Optional(token)
        try:
            _check(self._send(self._s[].request_builder.authenticate(token, session=session)))
        except e:
            if not session:
                self._s[].access_token = previous
            raise e^

    def invalidate(
        mut self,
        session: Optional[String] = None,
    ):
        if not session:
            self._s[].access_token = None
        _check(self._send(self._s[].request_builder.invalidate(session=session)))

    # --- Live queries ---

    def live_raw(
        mut self,
        table: String,
        diff: Bool = False,
        session: Optional[String] = None,
    ) -> RpcResponse:
        if not self.capabilities().live_queries:
            fail_unsupported_feature("live queries are not supported by this engine")
        return self._send(self._s[].request_builder.live_query(table, diff=diff, session=session))

    def live_query(
        mut self,
        table: String,
        diff: Bool = False,
        session: Optional[String] = None,
    ) -> String:
        """Starts a live query on `table` and returns its id (UUID text).
        With `diff`, notifications carry JSON Patch diffs instead of the
        whole record. Read notifications with next_notification()."""
        var id = self.live_raw(table, diff=diff, session=session).value()
        if id.kind == ValueKind.UUID:
            return id.as_uuid().value
        if id.is_string():
            return id.as_string()
        fail_live("live query returned " + id.to_string() + " instead of an id")
        return ""

    def kill(
        mut self,
        query_id: String,
        session: Optional[String] = None,
    ):
        if not self.capabilities().live_queries:
            fail_unsupported_feature("kill is not supported by this engine")
        _check(self._send(self._s[].request_builder.kill_query(query_id, session=session)))

    def next_notification(
        mut self,
        timeout_ms: Int = -1,
        query_id: Optional[String] = None,
    ) -> Optional[LiveNotification]:
        """The next live notification (for `query_id`, if given), waiting
        up to `timeout_ms` milliseconds for one to arrive; a negative
        timeout waits indefinitely and 0 returns only what has already
        arrived. None on timeout. Notifications that arrive while other
        calls are waiting for their responses are queued, not lost."""
        if not self.capabilities().live_queries:
            fail_unsupported_feature("live queries are not supported by this engine")
        if not self._s[].active_engine:
            return None
        return self._s[].active_engine.value().next_notification(timeout_ms, query_id)

    def poll_notifications(mut self) -> List[LiveNotification]:
        """Every notification that has already arrived, without waiting.
        Returns once what was there is taken, even while more streams in."""
        if not self.capabilities().live_queries:
            fail_unsupported_feature("live queries are not supported by this engine")
        if not self._s[].active_engine:
            return List[LiveNotification]()
        return self._s[].active_engine.value().take_notifications()

    # --- Sessions ---

    def sessions(mut self) -> RpcResponse:
        if not self.capabilities().sessions:
            fail_unsupported_feature("sessions are not supported by this engine")
        return self._send(self._s[].request_builder.make("sessions"))

    def attach(mut self, session_id: Optional[String] = None) -> String:
        if not self.capabilities().sessions:
            fail_unsupported_feature("attach is not supported by this engine")

        # The server only accepts UUIDs as session ids.
        var created = session_id
        if not created:
            created = Optional(Uuid.v4().value)

        _check(self._send(self._s[].request_builder.attach(created.value())))
        return created.value()

    def detach(mut self, session_id: String):
        if not self.capabilities().sessions:
            fail_unsupported_feature("detach is not supported by this engine")
        _check(self._send(self._s[].request_builder.detach(session_id)))

    def new_session(mut self) -> AsyncSessionHandle:
        var id = self.attach()
        return AsyncSessionHandle(self.copy(), Optional(id))

    # --- Transactions ---
    #
    # SurrealDB wraps every `query` RPC in its own implicit BEGIN/COMMIT,
    # so a transaction must live in a single multi-statement query. The
    # handle below buffers statements and flushes them on commit(); the
    # design works the same on HTTP and WS.

    def begin_transaction(
        mut self,
        session: Optional[String] = None,
    ) -> AsyncTransactionHandle:
        return AsyncTransactionHandle(self.copy(), None, session)

    def transaction_multi(
        mut self,
        statements: List[String],
        session: Optional[String] = None,
        vars: Optional[Value] = None,
    ) -> RpcResponse:
        """Wraps `statements` in `BEGIN TRANSACTION;` ... `COMMIT TRANSACTION;`
        and sends as one query, with `vars` bound. Atomic regardless of
        transport."""
        var sql = String("BEGIN TRANSACTION;")
        for i in range(len(statements)):
            sql += " " + statements[i]
            if not statements[i].endswith(";"):
                sql += ";"
        sql += " COMMIT TRANSACTION;"
        if vars:
            return self.query(sql, vars.value(), session=session)
        return self.query(sql, Value.object(), session=session)

    # --- API ---

    def api(
        mut self,
        path: String,
        method: String = "get",
        body: Value = Value.none(),
        headers: Value = Value.object(),
        query: Value = Value.object(),
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> Value:
        """Calls a `DEFINE API` endpoint. The server has no `api` RPC, so this
        compiles to `api::invoke($path, $request)`, as the JS SDK does.

        Returns the response object, `{ status, headers, body, request_id }`.
        A path with no matching endpoint answers with status 404 rather than
        raising."""
        var request = Value.object()
        request.put("method", method.lower())
        if not body.is_none():
            request.put("body", body)
        request.put("headers", headers)
        request.put("query", query)
        var vars = Value.object()
        vars.put("path", path)
        vars.put("request", request^)
        return self.query(
            "RETURN api::invoke($path, $request);", vars, session=session, txn=txn
        ).take(0)

    # --- Internal ---

    def _send(mut self, request: RpcRequest) -> RpcResponse:
        if not self._s[].connected:
            fail_connection("client is not connected")

        _ = self.wire_format()
        var payload: List[UInt8]
        if self._s[].format == "json":
            payload = self._s[].json.encode_rpc_request(request)
        else:
            payload = self._s[].cbor.encode_rpc_request(request)

        if not self._s[].active_engine:
            fail_connection("no active engine")
        self._s[].active_engine.value().set_http_state(
            _auth_header(self._s[].access_token), self._s[].namespace, self._s[].database
        )
        var response_payload = self._s[].active_engine.value().round_trip(payload)

        if self._s[].format == "json":
            return self._s[].json.decode_rpc_response(response_payload)
        return self._s[].cbor.decode_rpc_response(response_payload)

    def _is_http(self) -> Bool:
        if self._s[].endpoint:
            var e = self._s[].endpoint.value()
            return e.startswith("http://") or e.startswith("https://")
        return False

    def _build_engine(mut self, endpoint: String) -> ActiveEngine:
        if endpoint.startswith("http://") or endpoint.startswith("https://"):
            return ActiveEngine.http_engine(
                HttpTransport(
                    endpoint,
                    auth_header=_auth_header(self._s[].access_token),
                    namespace=self._s[].namespace,
                    database=self._s[].database,
                    timeout_ms=self._s[].options.timeout_ms,
                    tls_insecure=self._s[].tls_insecure,
                    format=self._s[].format,
                )
            )
        return ActiveEngine.ws_engine(
            WebSocketTransport(
                endpoint,
                format=self._s[].format,
                tls_insecure=self._s[].tls_insecure,
            )
        )


def _check(resp: RpcResponse):
    """Raises if the server answered with an error."""
    if resp.is_error():
        _ = resp.value()


fn _is_scheme_token(token: String) -> Bool:
    return (
        token.startswith("Bearer ")
        or token.startswith("Basic ")
        or token.startswith("Digest ")
    )


fn _auth_header(token: Optional[String]) -> Optional[String]:
    """The Authorization header for `token`: passed through if it already
    names a scheme, otherwise sent as a bearer token."""
    if not token:
        return None
    var tok = token.value()
    if _is_scheme_token(tok):
        return Optional(tok)
    return Optional("Bearer " + tok)


def _token_of(result: Value) -> Optional[String]:
    """The access token from a signin/signup result: a bare token string, or
    an object with an `access` (or `token`) field."""
    if result.is_string():
        return Optional(result.as_string())
    if result.is_object():
        for field in ["access", "token"]:
            var v = result.get(field)
            if v and v.value().is_string():
                return Optional(v.value().as_string())
    return None


struct AsyncSessionHandle(Copyable, Movable):
    var client: AsyncSurrealClient
    var session_id: Optional[String]

    def __init__(out self, var client: AsyncSurrealClient, session_id: Optional[String]):
        self.client = client^
        self.session_id = session_id

    def use(mut self, namespace: String, database: String):
        self.client.use(namespace, database, session=self.session_id)

    def signin(mut self, var credentials_cbor: List[UInt8]) -> RpcResponse:
        return self.client.signin(credentials_cbor^, session=self.session_id)

    def authenticate(mut self, token: String):
        self.client.authenticate(token, session=self.session_id)

    def invalidate(mut self):
        self.client.invalidate(session=self.session_id)

    def query(mut self, query: String, vars: Value) -> RpcResponse:
        return self.client.query(query, vars, session=self.session_id)

    def query(mut self, query: String, bindings_json: String = "{}") -> RpcResponse:
        return self.client.query(query, bindings_json, session=self.session_id)

    def create(mut self, target: Value, content: Value) -> RpcResponse:
        return self.client.create(target, content, session=self.session_id)

    def create(mut self, thing: String, content_json: String) -> RpcResponse:
        return self.client.create(thing, content_json, session=self.session_id)

    def select(mut self, target: Value) -> RpcResponse:
        return self.client.select(target, session=self.session_id)

    def select(mut self, thing: String) -> RpcResponse:
        return self.client.select(thing, session=self.session_id)

    def set(mut self, name: String, var value_cbor: List[UInt8]):
        self.client.set(name, value_cbor^, session=self.session_id)

    def set_string(mut self, name: String, value: String):
        self.client.set_string(name, value, session=self.session_id)

    def unset(mut self, name: String):
        self.client.unset(name, session=self.session_id)

    def live_query(mut self, table: String, diff: Bool = False) -> String:
        return self.client.live_query(table, diff=diff, session=self.session_id)

    def kill(mut self, query_id: String):
        self.client.kill(query_id, session=self.session_id)

    def begin_transaction(mut self) -> AsyncTransactionHandle:
        return self.client.begin_transaction(session=self.session_id)

    def close_session(mut self):
        if self.session_id:
            self.client.detach(self.session_id.value())


struct AsyncTransactionHandle(Copyable, Movable):
    """Buffers statements between begin and commit. Nothing hits the
    server until `commit()`, so `cancel()` is a local drop. `commit()`
    returns the response for the whole batch."""

    var client: AsyncSurrealClient
    var session_id: Optional[String]
    var statements: List[String]
    # Bindings of every buffered statement, sent together on commit().
    var vars: Value
    var txn_id: Optional[String]  # kept for backwards-compatible field access

    def __init__(
        out self,
        var client: AsyncSurrealClient,
        txn_id: Optional[String],
        session_id: Optional[String],
    ):
        self.client = client^
        self.session_id = session_id
        self.statements = List[String]()
        self.vars = Value.object()
        self.txn_id = txn_id

    def query(mut self, query: String, vars: Value) -> RpcResponse:
        # Buffer for the upcoming COMMIT. The returned response is a
        # synthetic "queued" placeholder; the real per-statement results
        # land in `commit()`'s response. All statements share one set of
        # bindings, so a name bound twice must have the same value.
        if not vars.is_object():
            raise Error("query variables must be an object, got " + vars.kind)
        var keys = vars.keys()
        for key in keys:
            var existing = self.vars.get(key)
            if existing and existing.value() != vars[key]:
                raise Error(
                    "$" + key + " is bound to two different values in one transaction"
                )
        for key in keys:
            self.vars.put(key, vars[key])
        self.statements.append(query)
        return RpcResponse(result=Optional(String("queued")))

    def query(mut self, query: String, bindings_json: String = "{}") -> RpcResponse:
        return self.query(query, parse_bindings_json(bindings_json))

    def create(mut self, target: Value, content: Value) -> RpcResponse:
        # Each buffered statement binds its data under its own name, one
        # the caller hasn't already bound.
        var n = len(self.statements)
        var name = "data_" + String(n)
        while self.vars.get(name):
            n += 1
            name = "data_" + String(n)
        var vars = Value.object()
        vars.put(name, content)
        return self.query("CREATE " + render_target(target) + " CONTENT $" + name + ";", vars)

    def create(mut self, thing: String, content_json: String) -> RpcResponse:
        return self.create(parse_target(thing), parse_json_data(content_json))

    def select(mut self, target: Value) -> RpcResponse:
        return self.query("SELECT * FROM " + render_target(target) + ";", Value.object())

    def select(mut self, thing: String) -> RpcResponse:
        return self.select(parse_target(thing))

    def commit(mut self) -> RpcResponse:
        var stmts = self.statements.copy()
        var vars = self.vars.copy()
        self.statements = List[String]()
        self.vars = Value.object()
        return self.client.transaction_multi(stmts^, session=self.session_id, vars=Optional(vars^))

    def cancel(mut self):
        # Nothing was sent; drop the buffered work.
        self.statements = List[String]()
        self.vars = Value.object()


struct SurrealClient(Copyable, Movable):
    var inner: AsyncSurrealClient

    def __init__(out self, options: Optional[ClientOptions] = None):
        self.inner = AsyncSurrealClient(options)

    def connect(
        mut self,
        endpoint: String,
        connect_options: Optional[ConnectOptions] = None,
    ) -> Bool:
        return self.inner.connect(endpoint, connect_options)

    def close(mut self):
        self.inner.close()

    def use(mut self, namespace: String, database: String):
        self.inner.use(namespace, database)

    def query(mut self, query: String, vars: Value) -> RpcResponse:
        return self.inner.query(query, vars)

    def query(mut self, query: String, bindings_json: String = "{}") -> RpcResponse:
        return self.inner.query(query, bindings_json)

    def new_query(self, table: String) -> QueryBuilder:
        return self.inner.new_query(table)

    def query_builder(
        mut self,
        builder: QueryBuilder,
        bindings_json: String = "{}",
    ) -> RpcResponse:
        return self.inner.query_builder(builder, bindings_json)

    def select_builder(self, target: String) -> SelectBuilder:
        return self.inner.select_builder(target)

    def create_builder(self, target: String) -> CreateBuilder:
        return self.inner.create_builder(target)

    def update_builder(self, target: String) -> UpdateBuilder:
        return self.inner.update_builder(target)

    def delete_builder(self, target: String) -> DeleteBuilder:
        return self.inner.delete_builder(target)

    def insert_builder(self, table: String) -> InsertBuilder:
        return self.inner.insert_builder(table)

    def set_string(mut self, name: String, value: String):
        self.inner.set_string(name, value)

    def set_int(mut self, name: String, value: Int):
        self.inner.set_int(name, value)

    def unset(mut self, name: String):
        self.inner.unset(name)

    def call(
        mut self,
        fn_name: String,
        var args: List[List[UInt8]],
    ) -> RpcResponse:
        return self.inner.call(fn_name, args^)

    def signin(
        mut self,
        var credentials_cbor: List[UInt8],
    ) -> RpcResponse:
        return self.inner.signin(credentials_cbor^)

    def authenticate(mut self, token: String):
        self.inner.authenticate(token)

    def invalidate(mut self):
        self.inner.invalidate()

    def api(
        mut self,
        path: String,
        method: String = "get",
        body: Value = Value.none(),
        headers: Value = Value.object(),
        query: Value = Value.object(),
    ) -> Value:
        return self.inner.api(path, method, body, headers, query)

    def live_query(mut self, table: String, diff: Bool = False) -> String:
        return self.inner.live_query(table, diff=diff)

    def kill(mut self, query_id: String):
        self.inner.kill(query_id)

    def next_notification(
        mut self,
        timeout_ms: Int = -1,
        query_id: Optional[String] = None,
    ) -> Optional[LiveNotification]:
        return self.inner.next_notification(timeout_ms, query_id)

    def poll_notifications(mut self) -> List[LiveNotification]:
        return self.inner.poll_notifications()

    def begin_transaction(mut self) -> TransactionHandle:
        return TransactionHandle(self.inner.begin_transaction())

    def new_session(mut self) -> SessionHandle:
        return SessionHandle(self.inner.new_session())


struct SessionHandle(Copyable, Movable):
    var inner: AsyncSessionHandle

    def __init__(out self, var inner: AsyncSessionHandle):
        self.inner = inner^

    def use(mut self, namespace: String, database: String):
        self.inner.use(namespace, database)

    def query(mut self, query: String, vars: Value) -> RpcResponse:
        return self.inner.query(query, vars)

    def query(mut self, query: String, bindings_json: String = "{}") -> RpcResponse:
        return self.inner.query(query, bindings_json)

    def signin(mut self, var credentials_cbor: List[UInt8]) -> RpcResponse:
        return self.inner.signin(credentials_cbor^)

    def authenticate(mut self, token: String):
        self.inner.authenticate(token)

    def invalidate(mut self):
        self.inner.invalidate()

    def create(mut self, target: Value, content: Value) -> RpcResponse:
        return self.inner.create(target, content)

    def create(mut self, thing: String, content_json: String) -> RpcResponse:
        return self.inner.create(thing, content_json)

    def select(mut self, target: Value) -> RpcResponse:
        return self.inner.select(target)

    def select(mut self, thing: String) -> RpcResponse:
        return self.inner.select(thing)

    def set(mut self, name: String, var value_cbor: List[UInt8]):
        self.inner.set(name, value_cbor^)

    def set_string(mut self, name: String, value: String):
        self.inner.set_string(name, value)

    def unset(mut self, name: String):
        self.inner.unset(name)

    def live_query(mut self, table: String, diff: Bool = False) -> String:
        return self.inner.live_query(table, diff=diff)

    def kill(mut self, query_id: String):
        self.inner.kill(query_id)

    def begin_transaction(mut self) -> TransactionHandle:
        return TransactionHandle(self.inner.begin_transaction())

    def close_session(mut self):
        self.inner.close_session()


struct TransactionHandle(Copyable, Movable):
    var inner: AsyncTransactionHandle

    def __init__(out self, var inner: AsyncTransactionHandle):
        self.inner = inner^

    def query(mut self, query: String, vars: Value) -> RpcResponse:
        return self.inner.query(query, vars)

    def query(mut self, query: String, bindings_json: String = "{}") -> RpcResponse:
        return self.inner.query(query, bindings_json)

    def commit(mut self) -> RpcResponse:
        return self.inner.commit()

    def cancel(mut self):
        self.inner.cancel()
