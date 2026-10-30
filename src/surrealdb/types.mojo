from std.collections import Dict, List, Optional

from .errors import fail_decode, fail_query, fail_rpc
from .value.value import Value


struct RpcFormat:
    comptime CBOR = "cbor"
    comptime JSON = "json"


struct ReconnectPolicy(Copyable, Movable):
    var enabled: Bool
    var max_attempts: Int
    var base_delay_ms: Int

    def __init__(
        out self,
        enabled: Bool = True,
        max_attempts: Int = 8,
        base_delay_ms: Int = 250,
    ):
        self.enabled = enabled
        self.max_attempts = max_attempts
        self.base_delay_ms = base_delay_ms


struct ClientOptions(Copyable, Movable):
    var timeout_ms: Int
    var reconnect: ReconnectPolicy

    def __init__(
        out self,
        timeout_ms: Int = 10000,
        reconnect: Optional[ReconnectPolicy] = None,
    ):
        self.timeout_ms = timeout_ms
        if reconnect:
            self.reconnect = reconnect.value().copy()
        else:
            self.reconnect = ReconnectPolicy()


struct ConnectOptions(Copyable, Movable):
    var namespace: Optional[String]
    var database: Optional[String]
    var access_token: Optional[String]
    # Disables TLS cert verification. Dev fixtures only.
    var tls_insecure: Bool
    # RpcFormat.CBOR or RpcFormat.JSON.
    var format: String

    def __init__(
        out self,
        namespace: Optional[String] = None,
        database: Optional[String] = None,
        access_token: Optional[String] = None,
        tls_insecure: Bool = False,
        format: String = "cbor",
    ):
        self.namespace = namespace
        self.database = database
        self.access_token = access_token
        self.tls_insecure = tls_insecure
        self.format = format


struct RpcRequest(Copyable, Movable):
    var id: String
    var method: String
    var params: List[List[UInt8]]
    var has_params: Bool
    var session: Optional[String]
    var txn: Optional[String]

    def __init__(
        out self,
        id: String,
        method: String,
        params: Optional[List[List[UInt8]]] = None,
        session: Optional[String] = None,
        txn: Optional[String] = None,
    ):
        self.id = id
        self.method = method
        self.session = session
        self.txn = txn

        if params:
            self.params = params.value().copy()
            self.has_params = True
        else:
            self.params = List[List[UInt8]]()
            self.has_params = False


struct RpcErrorObject(Copyable, Movable):
    var code: Int
    var message: String

    def __init__(out self, code: Int = -1, message: String = ""):
        self.code = code
        self.message = message


struct RpcResponse(Copyable, Movable):
    """One RPC reply. `value()` is the decoded result; `result` is the same
    result rendered as SurrealQL text, and `result_raw` its wire bytes."""

    var id: Optional[String]
    var result_raw: List[UInt8]
    var result: Optional[String]
    var error: Optional[RpcErrorObject]
    var result_value: Value
    # Set when the result bytes could not be decoded; value() raises it.
    var decode_error: Optional[String]

    def __init__(
        out self,
        id: Optional[String] = None,
        result_raw: Optional[List[UInt8]] = None,
        result: Optional[String] = None,
        error: Optional[RpcErrorObject] = None,
    ):
        self.id = id
        if result_raw:
            self.result_raw = result_raw.value().copy()
        else:
            self.result_raw = List[UInt8]()
        self.result = result
        self.error = error
        self.result_value = Value.none()
        self.decode_error = None

    def is_error(self) -> Bool:
        return Bool(self.error)

    def is_ok(self) -> Bool:
        return not self.is_error()

    def has_result(self) -> Bool:
        if self.result:
            return True
        return len(self.result_raw) > 0

    def result_len(self) -> Int:
        return len(self.result_raw)

    def result_text(self) -> Optional[String]:
        return self.result

    def value(self) -> Value:
        """The decoded result. Raises if the server returned an error or the
        result could not be decoded."""
        if self.error:
            var err = self.error.value().copy()
            fail_rpc(err.message + " (code " + String(err.code) + ")")
        if self.decode_error:
            fail_decode(self.decode_error.value())
        return self.result_value.copy()

    def take(self, index: Int) -> Value:
        """The result of statement `index` of a `query` reply. Raises if
        that statement failed."""
        var results = self.value()
        if not results.is_array():
            fail_decode("expected an array of statement results, got " + results.kind)
        if index < 0 or index >= len(results):
            fail_query(
                "no statement " + String(index) + "; the query returned "
                + String(len(results)) + " results"
            )
        var stmt = results[index]
        var status = stmt.get("status")
        if status and status.value().is_string() and status.value().as_string() != "OK":
            var message = stmt["result"]
            if message.is_string():
                fail_query(message.as_string())
            fail_query(message.to_string())
        return stmt["result"]

    def error_message(self) -> Optional[String]:
        if self.error:
            return Optional(self.error.value().message)
        return None

    def error_code(self) -> Optional[Int]:
        if self.error:
            return Optional(self.error.value().code)
        return None


struct QueryResultChunk(Copyable, Movable):
    var query_index: Int
    var status: String
    var raw: List[UInt8]

    def __init__(
        out self,
        query_index: Int,
        status: String,
        raw: Optional[List[UInt8]] = None,
    ):
        self.query_index = query_index
        self.status = status
        if raw:
            self.raw = raw.value().copy()
        else:
            self.raw = List[UInt8]()


struct MethodParams(Copyable, Movable):
    var method: String
    var params: List[List[UInt8]]

    def __init__(out self, method: String, params: Optional[List[List[UInt8]]] = None):
        self.method = method
        if params:
            self.params = params.value().copy()
        else:
            self.params = List[List[UInt8]]()


struct HeaderMap(Copyable, Movable):
    var values: Dict[String, String]

    def __init__(out self):
        self.values = Dict[String, String]()

    def set(mut self, key: String, value: String):
        self.values[key] = value

    def get(self, key: String) -> Optional[String]:
        if key in self.values:
            return self.values[key]
        return None
