from std.collections import List, Optional

from ..transport.websocket import LiveNotificationRaw


struct LiveNotification(Copyable, Movable):
    var query_id: String
    var action: String
    var record_raw: List[UInt8]

    def __init__(out self, query_id: String, action: String, var record_raw: List[UInt8]):
        self.query_id = query_id
        self.action = action
        self.record_raw = record_raw^

    @staticmethod
    def from_raw(raw: LiveNotificationRaw) -> LiveNotification:
        return LiveNotification(
            query_id=raw.query_id,
            action=raw.action,
            record_raw=raw.record_raw.copy(),
        )


struct LiveQuery(Copyable, Movable):
    var query_id: String

    def __init__(out self, query_id: String):
        self.query_id = query_id

    def is_valid(self) -> Bool:
        return self.query_id.byte_length() > 0
