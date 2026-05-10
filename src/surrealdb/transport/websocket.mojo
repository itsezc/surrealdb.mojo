from std.collections import List, Optional

from ..errors import fail_unsupported_feature
from .engine_trait import EngineCapabilities


struct LiveNotificationRaw(Copyable, Movable):
    var query_id: String
    var action: String
    var record_raw: List[UInt8]

    def __init__(out self, query_id: String, action: String, var record_raw: List[UInt8]):
        self.query_id = query_id
        self.action = action
        self.record_raw = record_raw^


# WebSocket transport is intentionally a stub for v1.
#
# The current lightbug_http (0.26.1.2) TCPConnection type is parameterized by a
# NetworkType and does not implement Movable, so it cannot live inside an
# Optional/struct field with the Mojo 0.26.1.0 toolchain. A proper websocket
# implementation requires either a newer lightbug release or a manually-managed
# raw pointer wrapping. Both are tracked for the v1.x release.
#
# The struct keeps the engine-facing API (connect/close/round_trip/pop_notification)
# so callers compile, but every entrypoint raises an UnsupportedFeature error.
struct WebSocketTransport(Copyable, Movable):
    var endpoint: String
    var connected: Bool
    var pending_notifications: List[LiveNotificationRaw]

    def __init__(out self, endpoint: String):
        self.endpoint = endpoint
        self.connected = False
        self.pending_notifications = List[LiveNotificationRaw]()

    def connect(mut self):
        fail_unsupported_feature(
            "websocket transport is not available in v1; use the http engine"
        )

    def close(mut self):
        self.connected = False

    def round_trip(mut self, payload: List[UInt8]) -> List[UInt8]:
        fail_unsupported_feature(
            "websocket transport is not available in v1; use the http engine"
        )
        return List[UInt8]()

    def is_connected(self) -> Bool:
        return self.connected

    def capabilities(self) -> EngineCapabilities:
        return EngineCapabilities.websocket()

    def pop_notification(mut self, query_id: String) -> Optional[LiveNotificationRaw]:
        return None

    def pop_any_notification(mut self) -> Optional[LiveNotificationRaw]:
        return None
