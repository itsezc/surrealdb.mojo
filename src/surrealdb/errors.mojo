from std.collections import Dict, Optional


struct SurrealErrorKind:
    comptime CONNECTION = "ConnectionError"
    comptime PROTOCOL = "ProtocolError"
    comptime RPC = "RpcError"
    comptime QUERY = "QueryError"
    comptime AUTH = "AuthError"
    comptime UNSUPPORTED_FEATURE = "UnsupportedFeatureError"
    comptime DECODE = "DecodeError"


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
    raise Error(kind + ": " + message)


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
