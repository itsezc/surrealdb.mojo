from std.collections import List, Optional

from ..cbor import CborCodec
from ..errors import fail_connection, fail_unsupported_feature
from ..query_builder import QueryBuilder
from ..rpc import FeatureFlag, RequestBuilder
from ..types import ClientOptions, ConnectOptions, QueryResultChunk, RpcRequest, RpcResponse
from ..transport import EngineFeatures, EngineType, HttpTransport, WebSocketTransport


struct AsyncSurrealClient:
    var endpoint: Optional[String]
    var connected: Bool
    var engine: String

    var options: ClientOptions
    var request_builder: RequestBuilder
    var cbor: CborCodec
    var features: EngineFeatures

    var namespace: Optional[String]
    var database: Optional[String]
    var access_token: Optional[String]

    var http: Optional[HttpTransport]
    var websocket: Optional[WebSocketTransport]

    def __init__(out self, options: Optional[ClientOptions] = None):
        self.endpoint = None
        self.connected = False
        self.engine = EngineType.WEBSOCKET

        if options:
            self.options = options.value()
        else:
            self.options = ClientOptions()

        self.request_builder = RequestBuilder()
        self.cbor = CborCodec()
        self.features = EngineFeatures()

        self.namespace = None
        self.database = None
        self.access_token = None

        self.http = None
        self.websocket = None

    def connect(
        mut self,
        endpoint: String,
        connect_options: Optional[ConnectOptions] = None,
    ) raises -> Bool:
        self.endpoint = Optional(endpoint)
        self.engine = self._detect_engine(endpoint)

        if connect_options:
            var opts = connect_options.value()
            self.namespace = opts.namespace
            self.database = opts.database
            self.access_token = opts.access_token

        self._configure_engine_state(endpoint)
        self._configure_features()

        self.connected = True
        return True

    def close(mut self):
        if self.websocket:
            self.websocket.value().close()
        self.connected = False

    def is_connected(self) -> Bool:
        return self.connected

    def is_feature_supported(self, feature: String) -> Bool:
        return self.features.has(feature)

    def health(self) raises:
        _ = self._send(self.request_builder.health())

    def version(self) raises -> RpcResponse:
        return self._send(self.request_builder.version())

    def use(mut self, namespace: String, database: String, session: Optional[String] = None) raises:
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
    ) raises -> RpcResponse:
        var req = self.request_builder.query(query, bindings_json, session=session, txn=txn)
        return self._send(req)

    def new_query(self, table: String) -> QueryBuilder:
        return QueryBuilder(table)

    def query_builder(
        mut self,
        builder: QueryBuilder,
        bindings_json: String = "{}",
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) raises -> RpcResponse:
        return self.query(builder.build(), bindings_json, session=session, txn=txn)

    def query_chunk(
        mut self,
        query: String,
        bindings_json: String = "{}",
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ) raises -> QueryResultChunk:
        var res = self.query(query, bindings_json, session=session, txn=txn)
        return QueryResultChunk(0, "OK", res.result_raw)

    def select(mut self, thing: String, session: Optional[String] = None, txn: Optional[String] = None) raises -> RpcResponse:
        return self.query("SELECT * FROM " + thing + ";", session=session, txn=txn)

    def create(mut self, thing: String, content_json: String, session: Optional[String] = None, txn: Optional[String] = None) raises -> RpcResponse:
        return self.query("CREATE " + thing + " CONTENT " + content_json + ";", session=session, txn=txn)

    def update(mut self, thing: String, content_json: String, session: Optional[String] = None, txn: Optional[String] = None) raises -> RpcResponse:
        return self.query("UPDATE " + thing + " CONTENT " + content_json + ";", session=session, txn=txn)

    def upsert(mut self, thing: String, content_json: String, session: Optional[String] = None, txn: Optional[String] = None) raises -> RpcResponse:
        return self.query("UPSERT " + thing + " CONTENT " + content_json + ";", session=session, txn=txn)

    def merge(mut self, thing: String, data_json: String, session: Optional[String] = None, txn: Optional[String] = None) raises -> RpcResponse:
        return self.query("UPDATE " + thing + " MERGE " + data_json + ";", session=session, txn=txn)

    def patch(mut self, thing: String, patch_json: String, session: Optional[String] = None, txn: Optional[String] = None) raises -> RpcResponse:
        return self.query("UPDATE " + thing + " PATCH " + patch_json + ";", session=session, txn=txn)

    def delete(mut self, thing: String, session: Optional[String] = None, txn: Optional[String] = None) raises -> RpcResponse:
        return self.query("DELETE " + thing + ";", session=session, txn=txn)

    def insert(mut self, table: String, data_json: String, session: Optional[String] = None, txn: Optional[String] = None) raises -> RpcResponse:
        return self.query("INSERT INTO " + table + " " + data_json + ";", session=session, txn=txn)

    def insert_relation(mut self, table: String, data_json: String, session: Optional[String] = None, txn: Optional[String] = None) raises -> RpcResponse:
        return self.query("INSERT RELATION INTO " + table + " " + data_json + ";", session=session, txn=txn)

    def live(mut self, table: String, session: Optional[String] = None) raises -> RpcResponse:
        if not self.features.has(FeatureFlag.LIVE):
            fail_unsupported_feature("live queries are not supported by this engine")
        var params = List[String]()
        params.append(table)
        return self._send(self.request_builder.make("live", params=params, session=session))

    def kill(mut self, query_id: String, session: Optional[String] = None) raises -> RpcResponse:
        if not self.features.has(FeatureFlag.LIVE):
            fail_unsupported_feature("kill is not supported by this engine")
        var params = List[String]()
        params.append(query_id)
        return self._send(self.request_builder.make("kill", params=params, session=session))

    def api(mut self, path: String, method: String = "GET", session: Optional[String] = None, txn: Optional[String] = None) raises -> RpcResponse:
        if not self.features.has(FeatureFlag.API):
            fail_unsupported_feature("api RPC is not supported by this engine")
        var params = List[String]()
        params.append(path)
        params.append(method)
        return self._send(self.request_builder.make("api", params=params, session=session, txn=txn))

    def run(mut self, fn_name: String, args_json: String = "[]", session: Optional[String] = None, txn: Optional[String] = None) raises -> RpcResponse:
        var params = List[String]()
        params.append(fn_name)
        params.append(args_json)
        return self._send(self.request_builder.make("run", params=params, session=session, txn=txn))

    def sessions(mut self) raises -> RpcResponse:
        if not self.features.has(FeatureFlag.SESSIONS):
            fail_unsupported_feature("sessions are not supported by this engine")
        return self._send(self.request_builder.make("sessions"))

    def attach(mut self, session_id: Optional[String] = None) raises -> String:
        if not self.features.has(FeatureFlag.SESSIONS):
            fail_unsupported_feature("attach is not supported by this engine")

        var created = session_id
        if not created:
            created = Optional("session-" + self.request_builder.new_id())

        _ = self._send(self.request_builder.attach(created.value()))
        return created.value()

    def detach(mut self, session_id: String) raises:
        if not self.features.has(FeatureFlag.SESSIONS):
            fail_unsupported_feature("detach is not supported by this engine")
        _ = self._send(self.request_builder.detach(session_id))

    def new_session(mut self) raises -> AsyncSessionHandle:
        var id = self.attach()
        return AsyncSessionHandle(self, Optional(id))

    def begin_transaction(mut self, session: Optional[String] = None) raises -> AsyncTransactionHandle:
        if not self.features.has(FeatureFlag.TRANSACTIONS):
            fail_unsupported_feature("transactions are not supported by this engine")

        var req = self.request_builder.begin(session=session)
        _ = self._send(req)
        var txn_id = "txn-" + req.id
        return AsyncTransactionHandle(self, Optional(txn_id), session)

    def commit_transaction(mut self, txn: String, session: Optional[String] = None) raises:
        if not self.features.has(FeatureFlag.TRANSACTIONS):
            fail_unsupported_feature("transactions are not supported by this engine")
        _ = self._send(self.request_builder.commit(txn, session=session))

    def cancel_transaction(mut self, txn: String, session: Optional[String] = None) raises:
        if not self.features.has(FeatureFlag.TRANSACTIONS):
            fail_unsupported_feature("transactions are not supported by this engine")
        _ = self._send(self.request_builder.cancel(txn, session=session))

    def _send(mut self, request: RpcRequest) raises -> RpcResponse:
        if not self.connected:
            fail_connection("client is not connected")

        var payload = self.cbor.encode_rpc_request(request)
        var response_payload = self._round_trip(payload)
        return self.cbor.decode_rpc_response(response_payload)

    def _round_trip(mut self, payload: List[UInt8]) raises -> List[UInt8]:
        if self.engine == EngineType.HTTP:
            if not self.http:
                fail_connection("http transport not initialized")
            return self.http.value().round_trip(payload)

        if not self.websocket:
            fail_connection("websocket transport not initialized")
        return self.websocket.value().round_trip(payload)

    def _detect_engine(self, endpoint: String) -> String:
        if endpoint.startswith("http://") or endpoint.startswith("https://"):
            return EngineType.HTTP
        return EngineType.WEBSOCKET

    def _configure_engine_state(mut self, endpoint: String):
        if self.engine == EngineType.HTTP:
            var auth_header: Optional[String] = None
            if self.access_token:
                if self.access_token.value().startswith("Bearer "):
                    auth_header = self.access_token
                else:
                    auth_header = Optional("Bearer " + self.access_token.value())

            self.http = Optional(
                HttpTransport(
                    endpoint,
                    auth_header=auth_header,
                    namespace=self.namespace,
                    database=self.database,
                    timeout_ms=self.options.timeout_ms,
                )
            )
            self.websocket = None
            return

        self.websocket = Optional(WebSocketTransport(endpoint))
        self.http = None

    def _configure_features(mut self):
        self.features = EngineFeatures()
        self.features.set(FeatureFlag.API, True)

        if self.engine == EngineType.HTTP:
            self.features.set(FeatureFlag.LIVE, False)
            self.features.set(FeatureFlag.SESSIONS, False)
            self.features.set(FeatureFlag.TRANSACTIONS, False)
            self.features.set(FeatureFlag.REFRESH_TOKENS, True)
            return

        self.features.set(FeatureFlag.LIVE, True)
        self.features.set(FeatureFlag.SESSIONS, True)
        self.features.set(FeatureFlag.TRANSACTIONS, True)
        self.features.set(FeatureFlag.REFRESH_TOKENS, True)


struct AsyncSessionHandle:
    var client: AsyncSurrealClient
    var session_id: Optional[String]

    def __init__(out self, client: AsyncSurrealClient, session_id: Optional[String]):
        self.client = client
        self.session_id = session_id

    def use(mut self, namespace: String, database: String) raises:
        self.client.use(namespace, database, session=self.session_id)

    def query(mut self, query: String, bindings_json: String = "{}") raises -> RpcResponse:
        return self.client.query(query, bindings_json, session=self.session_id)

    def create(mut self, thing: String, content_json: String) raises -> RpcResponse:
        return self.client.create(thing, content_json, session=self.session_id)

    def select(mut self, thing: String) raises -> RpcResponse:
        return self.client.select(thing, session=self.session_id)

    def begin_transaction(mut self) raises -> AsyncTransactionHandle:
        return self.client.begin_transaction(session=self.session_id)

    def close_session(mut self) raises:
        if self.session_id:
            self.client.detach(self.session_id.value())


struct AsyncTransactionHandle:
    var client: AsyncSurrealClient
    var txn_id: Optional[String]
    var session_id: Optional[String]

    def __init__(
        out self,
        client: AsyncSurrealClient,
        txn_id: Optional[String],
        session_id: Optional[String],
    ):
        self.client = client
        self.txn_id = txn_id
        self.session_id = session_id

    def query(mut self, query: String, bindings_json: String = "{}") raises -> RpcResponse:
        return self.client.query(
            query,
            bindings_json,
            session=self.session_id,
            txn=self.txn_id,
        )

    def create(mut self, thing: String, content_json: String) raises -> RpcResponse:
        return self.client.create(
            thing,
            content_json,
            session=self.session_id,
            txn=self.txn_id,
        )

    def select(mut self, thing: String) raises -> RpcResponse:
        return self.client.select(thing, session=self.session_id, txn=self.txn_id)

    def commit(mut self) raises:
        if self.txn_id:
            self.client.commit_transaction(self.txn_id.value(), session=self.session_id)

    def cancel(mut self) raises:
        if self.txn_id:
            self.client.cancel_transaction(self.txn_id.value(), session=self.session_id)


struct SurrealClient:
    var inner: AsyncSurrealClient

    def __init__(out self, options: Optional[ClientOptions] = None):
        self.inner = AsyncSurrealClient(options)

    def connect(mut self, endpoint: String, connect_options: Optional[ConnectOptions] = None) raises -> Bool:
        return self.inner.connect(endpoint, connect_options)

    def close(mut self):
        self.inner.close()

    def use(mut self, namespace: String, database: String) raises:
        self.inner.use(namespace, database)

    def query(mut self, query: String, bindings_json: String = "{}") raises -> RpcResponse:
        return self.inner.query(query, bindings_json)

    def new_query(self, table: String) -> QueryBuilder:
        return self.inner.new_query(table)

    def query_builder(mut self, builder: QueryBuilder, bindings_json: String = "{}") raises -> RpcResponse:
        return self.inner.query_builder(builder, bindings_json)

    def begin_transaction(mut self) raises -> TransactionHandle:
        return TransactionHandle(self.inner.begin_transaction())

    def new_session(mut self) raises -> SessionHandle:
        return SessionHandle(self.inner.new_session())


struct SessionHandle:
    var inner: AsyncSessionHandle

    def __init__(out self, inner: AsyncSessionHandle):
        self.inner = inner

    def use(mut self, namespace: String, database: String) raises:
        self.inner.use(namespace, database)

    def query(mut self, query: String, bindings_json: String = "{}") raises -> RpcResponse:
        return self.inner.query(query, bindings_json)

    def begin_transaction(mut self) raises -> TransactionHandle:
        return TransactionHandle(self.inner.begin_transaction())

    def close_session(mut self) raises:
        self.inner.close_session()


struct TransactionHandle:
    var inner: AsyncTransactionHandle

    def __init__(out self, inner: AsyncTransactionHandle):
        self.inner = inner

    def query(mut self, query: String, bindings_json: String = "{}") raises -> RpcResponse:
        return self.inner.query(query, bindings_json)

    def commit(mut self) raises:
        self.inner.commit()

    def cancel(mut self) raises:
        self.inner.cancel()
