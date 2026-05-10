from std.collections import List, Optional

from ..cbor import CborCodec
from ..json import JsonCodec
from ..errors import fail_connection, fail_unsupported_feature
from ..query_builder import (
    CreateBuilder,
    DeleteBuilder,
    InsertBuilder,
    QueryBuilder,
    SelectBuilder,
    UpdateBuilder,
    UpsertBuilder,
)
from ..rpc import FeatureFlag, RequestBuilder
from ..types import ClientOptions, ConnectOptions, QueryResultChunk, RpcRequest, RpcResponse
from ..transport import ActiveEngine, EngineCapabilities, EngineType, HttpTransport, WebSocketTransport
from ..transport.websocket import LiveNotificationRaw


struct AsyncSurrealClient(Copyable, Movable):
    var endpoint: Optional[String]
    var connected: Bool

    var options: ClientOptions
    var request_builder: RequestBuilder
    # Both codecs are constructed up front; `format` selects which one
    # encodes/decodes a given RPC. Keeping both means switching wire
    # format is a runtime knob, not a different client struct.
    var cbor: CborCodec
    var json: JsonCodec
    var format: String

    var namespace: Optional[String]
    var database: Optional[String]
    var access_token: Optional[String]
    var tls_insecure: Bool

    var active_engine: Optional[ActiveEngine]

    def __init__(out self, options: Optional[ClientOptions] = None):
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

        self.namespace = None
        self.database = None
        self.access_token = None
        self.tls_insecure = False
        self.active_engine = None

    def connect(
        mut self,
        endpoint: String,
        connect_options: Optional[ConnectOptions] = None,
    ) -> Bool:
        self.endpoint = Optional(endpoint)

        if connect_options:
            var opts = connect_options.value().copy()
            self.namespace = opts.namespace
            self.database = opts.database
            self.access_token = opts.access_token
            self.tls_insecure = opts.tls_insecure
            self.format = opts.format
            self.request_builder = RequestBuilder(format=opts.format)

        self.active_engine = Optional(self._build_engine(endpoint))
        self.connected = True
        return True

    def close(mut self):
        if self.active_engine:
            self.active_engine.value().close()
        self.connected = False

    def is_connected(self) -> Bool:
        return self.connected

    def capabilities(self) -> EngineCapabilities:
        if self.active_engine:
            return self.active_engine.value().capabilities()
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
        _ = self._send(self.request_builder.health())

    def version(mut self) -> RpcResponse:
        return self._send(self.request_builder.version())

    def use(
        mut self,
        namespace: String,
        database: String,
        session: Optional[String] = None,
    ):
        self.namespace = Optional(namespace)
        self.database = Optional(database)
        var req = self.request_builder.use_ns_db(namespace, database, session=session)
        _ = self._send(req)

    def query(
        mut self,
        query: String,
        bindings_json: String = "{}",
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        var req = self.request_builder.query(query, bindings_json, session=session, txn=txn)
        return self._send(req)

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

    def select(
        mut self,
        thing: String,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self.query("SELECT * FROM " + thing + ";", session=session, txn=txn)

    def create(
        mut self,
        thing: String,
        content_json: String,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self.query("CREATE " + thing + " CONTENT " + content_json + ";", session=session, txn=txn)

    def update(
        mut self,
        thing: String,
        content_json: String,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self.query("UPDATE " + thing + " CONTENT " + content_json + ";", session=session, txn=txn)

    def upsert(
        mut self,
        thing: String,
        content_json: String,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self.query("UPSERT " + thing + " CONTENT " + content_json + ";", session=session, txn=txn)

    def merge(
        mut self,
        thing: String,
        data_json: String,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self.query("UPDATE " + thing + " MERGE " + data_json + ";", session=session, txn=txn)

    def patch(
        mut self,
        thing: String,
        patch_json: String,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self.query("UPDATE " + thing + " PATCH " + patch_json + ";", session=session, txn=txn)

    def delete(
        mut self,
        thing: String,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self.query("DELETE " + thing + ";", session=session, txn=txn)

    def insert(
        mut self,
        table: String,
        data_json: String,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self.query("INSERT INTO " + table + " " + data_json + ";", session=session, txn=txn)

    def insert_relation(
        mut self,
        table: String,
        data_json: String,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self.query("INSERT RELATION INTO " + table + " " + data_json + ";", session=session, txn=txn)

    # --- Session variables ---

    def set(
        mut self,
        name: String,
        var value_cbor: List[UInt8],
        session: Optional[String] = None,
    ):
        _ = self._send(self.request_builder.let_var(name, value_cbor^, session=session))

    def set_string(
        mut self,
        name: String,
        value: String,
        session: Optional[String] = None,
    ):
        self.set(name, self.cbor.encode_text(value), session=session)

    def set_int(
        mut self,
        name: String,
        value: Int,
        session: Optional[String] = None,
    ):
        self.set(name, self.cbor.encode_int(value), session=session)

    def set_bool(
        mut self,
        name: String,
        value: Bool,
        session: Optional[String] = None,
    ):
        self.set(name, self.cbor.encode_bool(value), session=session)

    def unset(
        mut self,
        name: String,
        session: Optional[String] = None,
    ):
        _ = self._send(self.request_builder.unset_var(name, session=session))

    # --- Function invocation ---

    def call(
        mut self,
        fn_name: String,
        var args: List[List[UInt8]],
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        return self._send(self.request_builder.run_fn(fn_name, args^, session=session, txn=txn))

    # --- Auth methods ---

    def signin(
        mut self,
        var credentials_cbor: List[UInt8],
        session: Optional[String] = None,
    ) -> RpcResponse:
        var resp = self._send(self.request_builder.signin(credentials_cbor^, session=session))
        if resp.is_ok() and resp.result:
            self.access_token = resp.result
        return resp^

    def signup(
        mut self,
        var credentials_cbor: List[UInt8],
        session: Optional[String] = None,
    ) -> RpcResponse:
        return self._send(self.request_builder.signup(credentials_cbor^, session=session))

    def authenticate(
        mut self,
        token: String,
        session: Optional[String] = None,
    ):
        self.access_token = Optional(token)
        _ = self._send(self.request_builder.authenticate(token, session=session))

    def invalidate(
        mut self,
        session: Optional[String] = None,
    ):
        self.access_token = None
        _ = self._send(self.request_builder.invalidate(session=session))

    # --- Live queries ---

    def live_raw(
        mut self,
        table: String,
        session: Optional[String] = None,
    ) -> RpcResponse:
        if not self.capabilities().live_queries:
            fail_unsupported_feature("live queries are not supported by this engine")
        return self._send(self.request_builder.live_query(table, session=session))

    def live_query(
        mut self,
        table: String,
        session: Optional[String] = None,
    ) -> String:
        var resp = self.live_raw(table, session=session)
        if resp.result:
            var raw = resp.result.value()
            # Strip surrounding quotes if the result is a JSON string
            if len(raw) >= 2 and raw[0:1] == '"' and raw[len(raw) - 1:len(raw)] == '"':
                return String(raw[1:len(raw) - 1])
            return raw
        return ""

    def kill(
        mut self,
        query_id: String,
        session: Optional[String] = None,
    ):
        if not self.capabilities().live_queries:
            fail_unsupported_feature("kill is not supported by this engine")
        _ = self._send(self.request_builder.kill_query(query_id, session=session))

    def poll_notifications(mut self) -> List[LiveNotificationRaw]:
        var out = List[LiveNotificationRaw]()
        if not self.active_engine:
            return out^
        while True:
            var notif = self.active_engine.value().pop_any_notification()
            if not notif:
                break
            out.append(notif.value().copy())
        return out^

    # --- Sessions ---

    def sessions(mut self) -> RpcResponse:
        if not self.capabilities().sessions:
            fail_unsupported_feature("sessions are not supported by this engine")
        return self._send(self.request_builder.make("sessions"))

    def attach(mut self, session_id: Optional[String] = None) -> String:
        if not self.capabilities().sessions:
            fail_unsupported_feature("attach is not supported by this engine")

        var created = session_id
        if not created:
            created = Optional("session-" + self.request_builder.new_id())

        _ = self._send(self.request_builder.attach(created.value()))
        return created.value()

    def detach(mut self, session_id: String):
        if not self.capabilities().sessions:
            fail_unsupported_feature("detach is not supported by this engine")
        _ = self._send(self.request_builder.detach(session_id))

    def new_session(mut self) -> AsyncSessionHandle:
        var id = self.attach()
        return AsyncSessionHandle(self.copy(), Optional(id))

    # --- Transactions ---

    def begin_transaction(
        mut self,
        session: Optional[String] = None,
    ) -> AsyncTransactionHandle:
        if not self.capabilities().transactions:
            fail_unsupported_feature("transactions are not supported by this engine")

        var req = self.request_builder.begin(session=session)
        _ = self._send(req)
        var txn_id = "txn-" + req.id
        return AsyncTransactionHandle(self.copy(), Optional(txn_id), session)

    def commit_transaction(
        mut self,
        txn: String,
        session: Optional[String] = None,
    ):
        if not self.capabilities().transactions:
            fail_unsupported_feature("transactions are not supported by this engine")
        _ = self._send(self.request_builder.commit(txn, session=session))

    def cancel_transaction(
        mut self,
        txn: String,
        session: Optional[String] = None,
    ):
        if not self.capabilities().transactions:
            fail_unsupported_feature("transactions are not supported by this engine")
        _ = self._send(self.request_builder.cancel(txn, session=session))

    # --- API ---

    def api(
        mut self,
        path: String,
        method: String = "GET",
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) -> RpcResponse:
        if not self.capabilities().api_rpc:
            fail_unsupported_feature("api RPC is not supported by this engine")
        var params = List[List[UInt8]]()
        params.append(self.cbor.encode_text(path))
        params.append(self.cbor.encode_text(method))
        return self._send(self.request_builder.make("api", params=params^, session=session, txn=txn))

    # --- Internal ---

    def _send(mut self, request: RpcRequest) -> RpcResponse:
        if not self.connected:
            fail_connection("client is not connected")

        var payload: List[UInt8]
        if self.format == "json":
            payload = self.json.encode_rpc_request(request)
        else:
            payload = self.cbor.encode_rpc_request(request)

        if not self.active_engine:
            fail_connection("no active engine")
        var response_payload = self.active_engine.value().round_trip(payload)

        if self.format == "json":
            return self.json.decode_rpc_response(response_payload)
        return self.cbor.decode_rpc_response(response_payload)

    def _build_engine(mut self, endpoint: String) -> ActiveEngine:
        if endpoint.startswith("http://") or endpoint.startswith("https://"):
            var auth_header: Optional[String] = None
            if self.access_token:
                var tok = self.access_token.value()
                # Pass through credentials that already carry an auth scheme
                # (Bearer, Basic, etc.); otherwise assume a raw JWT and wrap
                # it in `Bearer`.
                if (
                    tok.startswith("Bearer ")
                    or tok.startswith("Basic ")
                    or tok.startswith("Digest ")
                ):
                    auth_header = Optional(tok)
                else:
                    auth_header = Optional("Bearer " + tok)
            return ActiveEngine.http_engine(
                HttpTransport(
                    endpoint,
                    auth_header=auth_header,
                    namespace=self.namespace,
                    database=self.database,
                    timeout_ms=self.options.timeout_ms,
                    tls_insecure=self.tls_insecure,
                    format=self.format,
                )
            )
        return ActiveEngine.ws_engine(WebSocketTransport(endpoint))


struct AsyncSessionHandle(Copyable, Movable):
    var client: AsyncSurrealClient
    var session_id: Optional[String]

    def __init__(out self, var client: AsyncSurrealClient, session_id: Optional[String]):
        self.client = client^
        self.session_id = session_id

    def use(mut self, namespace: String, database: String):
        self.client.use(namespace, database, session=self.session_id)

    def query(mut self, query: String, bindings_json: String = "{}") -> RpcResponse:
        return self.client.query(query, bindings_json, session=self.session_id)

    def create(mut self, thing: String, content_json: String) -> RpcResponse:
        return self.client.create(thing, content_json, session=self.session_id)

    def select(mut self, thing: String) -> RpcResponse:
        return self.client.select(thing, session=self.session_id)

    def set(mut self, name: String, var value_cbor: List[UInt8]):
        self.client.set(name, value_cbor^, session=self.session_id)

    def set_string(mut self, name: String, value: String):
        self.client.set_string(name, value, session=self.session_id)

    def unset(mut self, name: String):
        self.client.unset(name, session=self.session_id)

    def begin_transaction(mut self) -> AsyncTransactionHandle:
        return self.client.begin_transaction(session=self.session_id)

    def close_session(mut self):
        if self.session_id:
            self.client.detach(self.session_id.value())


struct AsyncTransactionHandle(Copyable, Movable):
    var client: AsyncSurrealClient
    var txn_id: Optional[String]
    var session_id: Optional[String]

    def __init__(
        out self,
        var client: AsyncSurrealClient,
        txn_id: Optional[String],
        session_id: Optional[String],
    ):
        self.client = client^
        self.txn_id = txn_id
        self.session_id = session_id

    def query(mut self, query: String, bindings_json: String = "{}") -> RpcResponse:
        return self.client.query(
            query,
            bindings_json,
            session=self.session_id,
            txn=self.txn_id,
        )

    def create(mut self, thing: String, content_json: String) -> RpcResponse:
        return self.client.create(
            thing,
            content_json,
            session=self.session_id,
            txn=self.txn_id,
        )

    def select(mut self, thing: String) -> RpcResponse:
        return self.client.select(thing, session=self.session_id, txn=self.txn_id)

    def commit(mut self):
        if self.txn_id:
            self.client.commit_transaction(self.txn_id.value(), session=self.session_id)

    def cancel(mut self):
        if self.txn_id:
            self.client.cancel_transaction(self.txn_id.value(), session=self.session_id)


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

    def query(mut self, query: String, bindings_json: String = "{}") -> RpcResponse:
        return self.inner.query(query, bindings_json)

    def set_string(mut self, name: String, value: String):
        self.inner.set_string(name, value)

    def unset(mut self, name: String):
        self.inner.unset(name)

    def begin_transaction(mut self) -> TransactionHandle:
        return TransactionHandle(self.inner.begin_transaction())

    def close_session(mut self):
        self.inner.close_session()


struct TransactionHandle(Copyable, Movable):
    var inner: AsyncTransactionHandle

    def __init__(out self, var inner: AsyncTransactionHandle):
        self.inner = inner^

    def query(mut self, query: String, bindings_json: String = "{}") -> RpcResponse:
        return self.inner.query(query, bindings_json)

    def commit(mut self):
        self.inner.commit()

    def cancel(mut self):
        self.inner.cancel()
