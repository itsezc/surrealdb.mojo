from std.collections import Dict, Optional


struct SurrealErrorKind:
    comptime CONNECTION = "ConnectionError"
    comptime PROTOCOL = "ProtocolError"
    comptime RPC = "RpcError"
    comptime QUERY = "QueryError"
    comptime AUTH = "AuthError"
    comptime UNSUPPORTED_FEATURE = "UnsupportedFeatureError"
    comptime DECODE = "DecodeError"
    comptime LIVE = "LiveQueryError"
    comptime TIMEOUT = "TimeoutError"
    comptime ENGINE = "EngineError"
    comptime SERIALIZATION = "SerializationError"


struct SurrealError:
    var kind: String
    var message: String
    var code: Int
    var context: String

    def __init__(
        out self,
        kind: String,
        message: String,
        code: Int = -1,
        context: String = "",
    ):
        self.kind = kind
        self.message = message
        self.code = code
        self.context = context

    def to_error(self) -> Error:
        return Error(self.kind + "(" + String(self.code) + "): " + self.message)

    def to_string(self) -> String:
        return self.kind + ": " + self.message


struct SurrealErrorInfo:
    var kind: String
    var message: String
    var details: Dict[String, String]

    def __init__(
        out self,
        kind: String,
        message: String,
        details: Optional[Dict[String, String]] = None,
    ):
        self.kind = kind
        self.message = message
        if details:
            self.details = details.value()
        else:
            self.details = Dict[String, String]()

    def to_string(self) -> String:
        return self.kind + ": " + self.message


def fail(kind: String, message: String) raises:
    raise SurrealError(kind=kind, message=message).to_error()


def fail_connection(message: String) raises:
    fail(SurrealErrorKind.CONNECTION, message)


def fail_protocol(message: String) raises:
    fail(SurrealErrorKind.PROTOCOL, message)


def fail_rpc(message: String) raises:
    fail(SurrealErrorKind.RPC, message)


def fail_query(message: String) raises:
    fail(SurrealErrorKind.QUERY, message)


def fail_auth(message: String) raises:
    fail(SurrealErrorKind.AUTH, message)


def fail_unsupported_feature(message: String) raises:
    fail(SurrealErrorKind.UNSUPPORTED_FEATURE, message)


def fail_decode(message: String) raises:
    fail(SurrealErrorKind.DECODE, message)


def fail_live(message: String) raises:
    fail(SurrealErrorKind.LIVE, message)


def fail_engine(message: String) raises:
    fail(SurrealErrorKind.ENGINE, message)


def fail_serialization(message: String) raises:
    fail(SurrealErrorKind.SERIALIZATION, message)
