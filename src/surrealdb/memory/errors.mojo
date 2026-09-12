# Typed error surface for the AgentMemory client.
#
# The server speaks a unified error body (`ApiErrorResponse { message }`) and
# carries a trace id on the `X-Trace-Id` response header. Non-2xx responses are
# mapped to a `MemoryApiError` whose `kind` mirrors the TypeScript and Python
# reference SDKs: auth (401), scope (403), not-found (404), validation
# (400/422), rate-limit (429), and a server bucket for everything else.

from std.collections import Optional


struct MemoryErrorKind:
    comptime API = "MemoryApiError"
    comptime AUTH = "MemoryAuthError"
    comptime SCOPE = "MemoryScopeError"
    comptime NOT_FOUND = "MemoryNotFoundError"
    comptime VALIDATION = "MemoryValidationError"
    comptime RATE_LIMIT = "MemoryRateLimitError"
    comptime SERVER = "MemoryServerError"
    comptime TRANSPORT = "MemoryTransportError"


def kind_for_status(status: Int) -> String:
    if status == 401:
        return MemoryErrorKind.AUTH
    if status == 403:
        return MemoryErrorKind.SCOPE
    if status == 404:
        return MemoryErrorKind.NOT_FOUND
    if status == 400 or status == 422:
        return MemoryErrorKind.VALIDATION
    if status == 429:
        return MemoryErrorKind.RATE_LIMIT
    if status >= 500:
        return MemoryErrorKind.SERVER
    return MemoryErrorKind.API


struct MemoryApiError(Copyable, Movable):
    """A non-2xx response from the AgentMemory API.

    `kind` is the stable error category; `status` is the HTTP status; `message`
    is the server's `message` field (or the status line when the body is not
    JSON); `trace_id` is the `X-Trace-Id` header when present; `body` is the
    raw response body for callers that need fields the typed surface omits.
    """

    var kind: String
    var status: Int
    var message: String
    var trace_id: Optional[String]
    var body: String

    def __init__(
        out self,
        status: Int,
        message: String,
        trace_id: Optional[String] = None,
        body: String = "",
    ):
        self.kind = kind_for_status(status)
        self.status = status
        self.message = message
        self.trace_id = trace_id
        self.body = body

    def to_string(self) -> String:
        var out = self.kind + "(" + String(self.status) + "): " + self.message
        if self.trace_id:
            out += " [trace=" + self.trace_id.value() + "]"
        return out^

    def to_error(self) -> Error:
        return Error(self.to_string())


def raise_for_status(
    status: Int,
    message: String,
    trace_id: Optional[String] = None,
    body: String = "",
) raises:
    var err = MemoryApiError(status, message, trace_id, body)
    var rendered = err.to_string()
    raise Error(rendered)


def fail_transport(message: String) raises:
    raise Error(MemoryErrorKind.TRANSPORT + "(-1): " + message)
