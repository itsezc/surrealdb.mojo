from std.collections import List, Optional

from .engine_trait import EngineCapabilities
from .http import HttpTransport
from ..live.query import LiveNotification
from .websocket import WebSocketTransport


struct EngineType:
    comptime HTTP = "http"
    comptime WEBSOCKET = "ws"


struct ActiveEngine(Copyable, Movable):
    var kind: String
    var http: Optional[HttpTransport]
    var websocket: Optional[WebSocketTransport]

    def __init__(out self):
        self.kind = EngineType.WEBSOCKET
        self.http = None
        self.websocket = None

    @staticmethod
    def http_engine(var transport: HttpTransport) -> ActiveEngine:
        var e = ActiveEngine()
        e.kind = EngineType.HTTP
        e.http = Optional(transport^)
        e.websocket = None
        return e^

    @staticmethod
    def ws_engine(var transport: WebSocketTransport) -> ActiveEngine:
        var e = ActiveEngine()
        e.kind = EngineType.WEBSOCKET
        e.http = None
        e.websocket = Optional(transport^)
        return e^

    def round_trip(mut self, payload: List[UInt8]) -> List[UInt8]:
        if self.kind == EngineType.HTTP:
            if not self.http:
                raise Error("ActiveEngine: http transport not initialized")
            return self.http.value().round_trip(payload)
        if not self.websocket:
            raise Error("ActiveEngine: websocket transport not initialized")
        return self.websocket.value().round_trip(payload)

    def wire_format(mut self) -> String:
        """The format the server agreed to: "cbor.2", "cbor" or "json".
        Opens the connection, or asks the server, the first time."""
        if self.kind == EngineType.HTTP:
            if not self.http:
                raise Error("ActiveEngine: http transport not initialized")
            return self.http.value().wire_format()
        if not self.websocket:
            raise Error("ActiveEngine: websocket transport not initialized")
        return self.websocket.value().wire_format()

    def set_http_state(
        mut self,
        auth_header: Optional[String],
        namespace: Optional[String],
        database: Optional[String],
    ):
        """HTTP is stateless, so the client's auth, namespace and database go
        on every request as headers. No-op for other engines."""
        if self.kind == EngineType.HTTP and self.http:
            self.http.value().auth_header = auth_header
            self.http.value().namespace = namespace
            self.http.value().database = database

    def close(mut self):
        if self.kind == EngineType.WEBSOCKET and self.websocket:
            self.websocket.value().close()

    def is_connected(self) -> Bool:
        if self.kind == EngineType.HTTP:
            return Bool(self.http)
        return Bool(self.websocket) and self.websocket.value().connected

    def capabilities(self) -> EngineCapabilities:
        if self.kind == EngineType.HTTP:
            return EngineCapabilities.http()
        return EngineCapabilities.websocket()

    def next_notification(
        mut self,
        timeout_ms: Int,
        query_id: Optional[String] = None,
    ) -> Optional[LiveNotification]:
        if self.kind != EngineType.WEBSOCKET or not self.websocket:
            return None
        return self.websocket.value().next_notification(timeout_ms, query_id)

    def take_notifications(mut self) -> List[LiveNotification]:
        if self.kind != EngineType.WEBSOCKET or not self.websocket:
            return List[LiveNotification]()
        return self.websocket.value().take_notifications()
