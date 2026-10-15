from std.testing import TestSuite, assert_equal, assert_false, assert_raises, assert_true
from std.collections import List, Optional

from surrealdb import (
    LiveAction,
    LiveNotification,
    RecordId,
    Uuid,
    Value,
    encode_json_value,
    encode_value,
)
from surrealdb.transport.websocket import WebSocketTransport, _json_envelope_id


comptime _QID = "01890a5d-ac96-774b-bcce-b302099a8057"


def _notification(id: Value) -> Value:
    """A notification message as the server sends it: no `id` at the top,
    the live query's id inside `result`."""
    var body = Value.object()
    body.put("n", 1)
    var inner = Value.object()
    inner.put("id", id)
    inner.put("action", String("CREATE"))
    inner.put("record", Value(RecordId("person", "a")))
    inner.put("result", body)
    var message = Value.object()
    message.put("result", inner)
    return message^


def test_from_value_reads_cbor_and_json_ids():
    var n = LiveNotification.from_value(_notification(Value(Uuid(_QID)))["result"])
    assert_equal(n.query_id, _QID)
    assert_equal(n.action, LiveAction.CREATE)
    assert_equal(n.record.as_record_id().to_string(), "person:a")
    assert_equal(n.result["n"].as_int(), 1)
    assert_equal(n.session, "")
    assert_false(n.is_killed())
    var j = LiveNotification.from_value(_notification(Value(String(_QID)))["result"])
    assert_equal(j.query_id, _QID)


def test_from_value_rejects_other_objects():
    with assert_raises():
        _ = LiveNotification.from_value(Value(1))
    var o = Value.object()
    o.put("id", String("x"))
    with assert_raises():
        _ = LiveNotification.from_value(o)


def test_json_envelope_id_is_top_level():
    """The nested `result.id` of a JSON notification was taken for the
    envelope id, so notifications were returned as responses."""
    var text = encode_json_value(_notification(Value(String(_QID))))
    assert_false(_json_envelope_id(List[UInt8](text.as_bytes())).__bool__())
    var resp = String('{"id":"7","result":{"id":"x"}}')
    assert_equal(_json_envelope_id(List[UInt8](resp.as_bytes())).value(), "7")


def test_notifications_are_queued_and_filtered():
    var ws = WebSocketTransport("ws://127.0.0.1:9/rpc")
    assert_true(ws._queue_if_notification(encode_value(_notification(Value(Uuid(_QID))))))
    var other = "11111111-2222-4333-8444-555555555555"
    assert_true(ws._queue_if_notification(encode_value(_notification(Value(Uuid(other))))))
    # Responses and errors are not notifications.
    var resp = Value.object()
    resp.put("id", String("1"))
    resp.put("result", 2)
    assert_false(ws._queue_if_notification(encode_value(resp)))
    var err = Value.object()
    err.put("error", Value.object())
    assert_false(ws._queue_if_notification(encode_value(err)))
    # Not connected, so nothing is read from a socket.
    assert_equal(ws.next_notification(0, Optional(String(other))).value().query_id, other)
    assert_equal(ws.next_notification(0).value().query_id, _QID)
    assert_false(ws.next_notification(0).__bool__())



def test_a_dropped_connection_is_not_silently_reopened():
    """After the peer went away, the next request opened a new socket with
    none of the session's namespace, database or authentication."""
    var ws = WebSocketTransport("ws://127.0.0.1:9/rpc")
    ws.opened = True
    ws.receive_buffer.append(UInt8(0x82))
    ws._drop_connection()
    assert_equal(len(ws.receive_buffer), 0)
    with assert_raises(contains="connect the client again"):
        _ = ws.round_trip(List[UInt8]())


def main():
    TestSuite.discover_tests[__functions_in_module()]().run()
