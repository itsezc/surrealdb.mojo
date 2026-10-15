from std.collections import List, Optional

from ..value.value import Value, ValueKind


struct LiveAction:
    comptime CREATE = "CREATE"
    comptime UPDATE = "UPDATE"
    comptime DELETE = "DELETE"
    # The query was killed; no further notifications follow for it.
    comptime KILLED = "KILLED"
    # The query's WHERE clause or projection failed; `result` holds the
    # message.
    comptime ERROR = "ERROR"


struct LiveNotification(Copyable, Movable):
    """One change pushed by the server for a live query."""

    # The live query's id, as UUID text.
    var query_id: String
    # One of the LiveAction values.
    var action: String
    # The id of the changed record.
    var record: Value
    # The record after the change (or the diff, for `diff=True` queries).
    var result: Value
    # The session the live query belongs to, or "" for the default one.
    var session: String

    def __init__(
        out self,
        query_id: String,
        action: String,
        record: Value,
        result: Value,
        session: String = "",
    ):
        self.query_id = query_id
        self.action = action
        self.record = record.copy()
        self.result = result.copy()
        self.session = session

    @staticmethod
    def from_value(v: Value) -> LiveNotification:
        """Reads the `result` object of a notification message:
        `{ id, action, record, result, session? }`. Raises if `v` is not
        one."""
        if not v.is_object() or not v.contains("id") or not v.contains("action"):
            raise Error("not a live notification: " + v.to_string())
        var record = v.get("record")
        var result = v.get("result")
        return LiveNotification(
            query_id=_id_text(v["id"]),
            action=v["action"].as_string(),
            record=record.value().copy() if record else Value.none(),
            result=result.value().copy() if result else Value.none(),
            session=_id_text(v["session"]) if v.contains("session") else String(""),
        )

    fn is_killed(self) -> Bool:
        return self.action == LiveAction.KILLED


def _id_text(v: Value) -> String:
    # CBOR carries ids as UUIDs, JSON as strings.
    if v.kind == ValueKind.UUID:
        return v.as_uuid().value
    if v.is_string():
        return v.as_string()
    return ""


struct LiveQuery(Copyable, Movable):
    var query_id: String

    def __init__(out self, query_id: String):
        self.query_id = query_id

    def is_valid(self) -> Bool:
        return len(self.query_id) > 0
